begin;

-- Reconcile attendance authorization, exact 100m geofence, and GPS accuracy.
-- This migration is intentionally ordered after the integration baseline's 03300.
-- It replaces the RPC and trigger function without weakening the active-profile guard.

create or replace function public.akbms_record_attendance(
  p_branch_id uuid,
  p_attendance_type text,
  p_photo_path text,
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy double precision default null,
  p_notes text default null,
  p_schedule_id uuid default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_branch public.branches%rowtype;
  v_distance double precision;
  v_id uuid;
  v_today date;
  v_is_cashier boolean;
  v_allowed boolean;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau status kepegawaian tidak berlaku. Hubungi Owner.';
  end if;

  v_today := (now() at time zone 'Asia/Jakarta')::date;

  if p_attendance_type <> 'check_in' then
    raise exception 'AKBMS hanya menggunakan satu kali absensi masuk per hari. Absensi pulang tidak diperlukan.';
  end if;

  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'Koordinat GPS tidak valid.';
  end if;

  select * into v_branch
  from public.branches
  where id = p_branch_id and is_active = true;

  if not found then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select
    coalesce(bool_or(bm.role = 'employee' and bm.branch_id = p_branch_id), false),
    coalesce(bool_or(
      (bm.role = 'employee' and bm.branch_id = p_branch_id)
      or (bm.role = 'branch_manager' and (bm.branch_id = p_branch_id or bm.branch_id is null))
      or (bm.role = 'central_admin' and bm.branch_id is null)
    ), false)
  into v_is_cashier, v_allowed
  from public.branch_memberships bm
  where bm.user_id = v_uid;

  if not v_allowed then
    raise exception 'Akun tidak memiliki kewenangan absensi pada outlet ini.';
  end if;

  if p_photo_path is null or split_part(p_photo_path, '/', 1) <> v_uid::text then
    raise exception 'Foto absensi wajib berasal dari folder akun sendiri.';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-photos'
      and name = p_photo_path
      and owner_id = v_uid::text
  ) then
    raise exception 'Foto absensi tidak ditemukan.';
  end if;

  if v_is_cashier then
    if not coalesce(v_branch.geofence_enabled, false)
       or v_branch.latitude is null
       or v_branch.longitude is null then
      raise exception 'Absensi Kasir belum dapat dilakukan: Owner harus mengaktifkan geofence dan melengkapi koordinat outlet terlebih dahulu.';
    end if;

    if v_branch.geofence_radius_m is distinct from 100 then
      raise exception 'Konfigurasi radius absensi Kasir harus tepat 100 meter. Minta Owner memperbaiki pengaturan outlet.';
    end if;

    if p_accuracy is null or p_accuracy < 0 or p_accuracy > 100 then
      raise exception 'Absensi ditolak: akurasi GPS wajib tersedia dan tidak boleh melebihi 100 meter.';
    end if;

    v_distance := 2 * 6371000 * asin(sqrt(least(1,
      power(sin(radians(p_latitude - v_branch.latitude) / 2), 2)
      + cos(radians(v_branch.latitude)) * cos(radians(p_latitude))
      * power(sin(radians(p_longitude - v_branch.longitude) / 2), 2)
    )));

    if v_distance > 100 then
      raise exception 'Absensi Kasir ditolak. Jarak dari outlet sekitar % meter, melebihi radius 100 meter.',
        round(v_distance);
    end if;
  end if;

  if p_schedule_id is not null and not exists (
    select 1
    from public.employee_schedules s
    where s.id = p_schedule_id
      and s.employee_user_id = v_uid
      and s.branch_id = p_branch_id
      and s.work_date = v_today
  ) then
    raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.';
  end if;

  if exists (
    select 1
    from public.attendance_records a
    where a.employee_user_id = v_uid
      and a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date = v_today
  ) then
    raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.';
  end if;

  insert into public.attendance_records(
    branch_id, employee_user_id, schedule_id, attendance_type,
    photo_path, latitude, longitude, location_accuracy_m, notes
  ) values (
    p_branch_id, v_uid, p_schedule_id, 'check_in',
    p_photo_path, p_latitude, p_longitude, p_accuracy,
    nullif(trim(p_notes), '')
  )
  returning id into v_id;

  return v_id;
exception
  when unique_violation then
    raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.';
end;
$function$;

revoke all on function public.akbms_record_attendance(
  uuid, text, text, double precision, double precision,
  double precision, text, uuid
) from public, anon;
grant execute on function public.akbms_record_attendance(
  uuid, text, text, double precision, double precision,
  double precision, text, uuid
) to authenticated;

-- Trigger-side defense in depth for any employee attendance row written
-- through a future trusted server path. Manager/Admin Pusat are exempt unless
-- the same user is also assigned as an employee at the target outlet.
create or replace function public.enforce_attendance_geofence()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lat double precision;
  v_lon double precision;
  v_radius integer;
  v_enabled boolean;
  v_distance double precision;
  v_accuracy double precision;
begin
  if not exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = new.employee_user_id
      and bm.branch_id = new.branch_id
      and bm.role::text = 'employee'
  ) then
    return new;
  end if;

  select b.latitude, b.longitude, b.geofence_radius_m, b.geofence_enabled
  into v_lat, v_lon, v_radius, v_enabled
  from public.branches b
  where b.id = new.branch_id and b.is_active = true;

  if not found then
    raise exception 'Cabang absensi tidak ditemukan atau tidak aktif.';
  end if;

  if not coalesce(v_enabled, false) or v_lat is null or v_lon is null then
    raise exception 'Absensi Kasir ditolak: Owner harus mengatur koordinat dan mengaktifkan geofence outlet.';
  end if;

  if v_radius is distinct from 100 then
    raise exception 'Absensi Kasir ditolak: radius geofence outlet harus tepat 100 meter.';
  end if;

  v_accuracy := new.location_accuracy_m;
  if v_accuracy is null or v_accuracy < 0 or v_accuracy > 100 then
    raise exception 'Absensi ditolak: akurasi GPS wajib tersedia dan tidak boleh melebihi 100 meter.';
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'Absensi ditolak: koordinat GPS wajib tersedia untuk cabang ini.';
  end if;

  v_distance := 2 * 6371000 * asin(sqrt(least(1,
    power(sin(radians(new.latitude - v_lat) / 2), 2)
    + cos(radians(v_lat)) * cos(radians(new.latitude))
    * power(sin(radians(new.longitude - v_lon) / 2), 2)
  )));

  if v_distance > 100 then
    raise exception 'Absensi ditolak: Anda berada sekitar % meter dari titik cabang, di luar radius 100 meter.',
      round(v_distance)::integer;
  end if;

  return new;
end;
$function$;

do $block$
begin
  if not exists (
    select 1
    from pg_catalog.pg_trigger t
    join pg_catalog.pg_class c on c.oid = t.tgrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where t.tgname = 'akbms_attendance_geofence_accuracy_guard'
      and n.nspname = 'public'
      and c.relname = 'attendance_records'
      and not t.tgisinternal
  ) then
    create trigger akbms_attendance_geofence_accuracy_guard
    before insert or update on public.attendance_records
    for each row execute function public.enforce_attendance_geofence();
  end if;
end;
$block$;

commit;
