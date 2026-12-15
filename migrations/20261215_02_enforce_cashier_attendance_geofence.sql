-- Enforce the configured outlet geofence for every employee/cashier check-in.
-- Employees must not be able to bypass the 100m rule by leaving geofence_enabled=false
-- or by leaving outlet coordinates empty. Managers/Admin Pusat remain exempt unless
-- the same account is also assigned as an employee at the target outlet.
begin;

create or replace function public.akbms_record_attendance(
 p_branch_id uuid,
 p_attendance_type text,
 p_photo_path text,
 p_latitude double precision,
 p_longitude double precision,
 p_accuracy double precision default null,
 p_notes text default null,
 p_schedule_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path to 'public','auth','storage','pg_temp'
as $function$
declare
 v_uid uuid:=auth.uid();
 v_branch public.branches%rowtype;
 v_distance double precision;
 v_id uuid;
 v_today date;
 v_is_cashier boolean;
 v_allowed boolean;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 v_today:=(now() at time zone 'Asia/Jakarta')::date;
 if p_attendance_type<>'check_in' then
  raise exception 'AKBMS hanya menggunakan satu kali absensi masuk per hari. Absensi pulang tidak diperlukan.';
 end if;
 if p_latitude is null or p_longitude is null
    or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  raise exception 'Koordinat GPS tidak valid.';
 end if;

 select * into v_branch
 from public.branches
 where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;

 select
  coalesce(bool_or(bm.role::text='employee' and bm.branch_id=p_branch_id),false),
  coalesce(bool_or(
   (bm.role::text='employee' and bm.branch_id=p_branch_id)
   or (bm.role::text='branch_manager' and (bm.branch_id=p_branch_id or bm.branch_id is null))
   or (bm.role::text='central_admin' and bm.branch_id is null)
  ),false)
 into v_is_cashier,v_allowed
 from public.branch_memberships bm
 where bm.user_id=v_uid;

 if not v_allowed then
  raise exception 'Akun tidak memiliki kewenangan absensi pada outlet ini.';
 end if;

 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then
  raise exception 'Foto absensi wajib berasal dari folder akun sendiri.';
 end if;
 if not exists(
  select 1 from storage.objects
  where bucket_id='attendance-photos'
    and name=p_photo_path
    and owner_id=v_uid::text
 ) then
  raise exception 'Foto absensi tidak ditemukan.';
 end if;

 -- Fail closed for employee/cashier accounts until Owner configures outlet GPS.
 if v_is_cashier then
  if not coalesce(v_branch.geofence_enabled,false)
     or v_branch.latitude is null
     or v_branch.longitude is null then
   raise exception 'Absensi Kasir belum dapat dilakukan. Owner harus mengatur koordinat dan mengaktifkan geofence outlet 100 meter.';
  end if;

  v_distance:=2*6371000*asin(sqrt(least(1,
   power(sin(radians(p_latitude-v_branch.latitude)/2),2)
   +cos(radians(v_branch.latitude))*cos(radians(p_latitude))
    *power(sin(radians(p_longitude-v_branch.longitude)/2),2)
  )));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then
   raise exception 'Absensi Kasir ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',
    round(v_distance),coalesce(v_branch.geofence_radius_m,100);
  end if;
 end if;

 if p_schedule_id is not null and not exists(
  select 1 from public.employee_schedules s
  where s.id=p_schedule_id
    and s.employee_user_id=v_uid
    and s.branch_id=p_branch_id
    and s.work_date=v_today
 ) then
  raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.';
 end if;

 if exists(
  select 1 from public.attendance_records a
  where a.employee_user_id=v_uid
    and a.attendance_type='check_in'
    and (a.recorded_at at time zone 'Asia/Jakarta')::date=v_today
 ) then
  raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.';
 end if;

 insert into public.attendance_records(
  branch_id,employee_user_id,schedule_id,attendance_type,photo_path,
  latitude,longitude,location_accuracy_m,notes
 )
 values(
  p_branch_id,v_uid,p_schedule_id,'check_in',p_photo_path,
  p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),'')
 )
 returning id into v_id;
 return v_id;
exception when unique_violation then
 raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.';
end
$function$;

-- Defense-in-depth trigger: enforce the geofence for employee membership
-- at the exact outlet; do not exempt an employee merely because they also
-- hold a manager role elsewhere.
create or replace function public.enforce_attendance_geofence()
returns trigger
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
 v_lat double precision;
 v_lon double precision;
 v_radius integer;
 v_enabled boolean;
 v_distance double precision;
 v_accuracy double precision;
begin
 if not exists(
  select 1 from public.branch_memberships bm
  where bm.user_id=new.employee_user_id
    and bm.branch_id=new.branch_id
    and bm.role::text='employee'
 ) then
  return new;
 end if;

 select latitude,longitude,geofence_radius_m,geofence_enabled
 into v_lat,v_lon,v_radius,v_enabled
 from public.branches
 where id=new.branch_id and is_active=true;

 if not found then
  raise exception 'Cabang absensi tidak ditemukan atau tidak aktif.';
 end if;

 if not coalesce(v_enabled,false) or v_lat is null or v_lon is null then
  raise exception 'Absensi Kasir ditolak: Owner harus mengatur koordinat dan mengaktifkan geofence outlet.';
 end if;

 v_radius:=coalesce(v_radius,100);
 v_accuracy:=coalesce(new.location_accuracy_m,999999);
 if v_accuracy<0 or v_accuracy>v_radius then
  raise exception 'Absensi ditolak: akurasi GPS tidak memenuhi batas cabang.';
 end if;

 if new.latitude is null or new.longitude is null then
  raise exception 'Absensi ditolak: koordinat GPS wajib tersedia untuk cabang ini.';
 end if;

 v_distance:=6371000*2*asin(sqrt(least(1,
  power(sin(radians(new.latitude-v_lat)/2),2)
  +cos(radians(v_lat))*cos(radians(new.latitude))
   *power(sin(radians(new.longitude-v_lon)/2),2)
 )));
 if v_distance>v_radius then
  raise exception 'Absensi ditolak: Anda berada sekitar % m dari titik cabang, di luar radius % m.',
   round(v_distance)::integer,v_radius;
 end if;
 return new;
end;
$function$;

commit;
