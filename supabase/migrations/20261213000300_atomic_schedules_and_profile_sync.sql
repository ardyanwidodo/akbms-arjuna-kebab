-- Atomic employee schedule creation and employee/profile synchronization.
-- Review and test against staging before applying to production.

create or replace function public.akbms_save_employee_schedules(
  p_branch_id uuid,
  p_employee_user_id uuid,
  p_schedules jsonb
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_count integer;
  v_row record;
begin
  if auth.uid() is null then
    raise exception 'Login diperlukan.';
  end if;
  if p_branch_id is null or p_employee_user_id is null then
    raise exception 'Outlet dan karyawan wajib dipilih.';
  end if;
  if not public.can_manage_branch(p_branch_id) then
    raise exception 'Anda tidak memiliki kewenangan mengelola jadwal outlet ini.';
  end if;
  if not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active = true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;
  if not exists (
    select 1
    from public.branch_memberships bm
    join public.profiles p on p.id = bm.user_id
    where bm.user_id = p_employee_user_id
      and bm.branch_id = p_branch_id
      and bm.role in ('employee'::public.akbms_role, 'branch_manager'::public.akbms_role)
      and p.is_active = true
      and not exists (
        select 1
        from public.employee_records er
        where er.auth_user_id = bm.user_id
          and er.employment_status <> 'active'
      )
  ) then
    raise exception 'Karyawan tidak memiliki penugasan aktif pada outlet yang dipilih.';
  end if;
  if p_schedules is null or jsonb_typeof(p_schedules) <> 'array' then
    raise exception 'Daftar jadwal harus berupa array.';
  end if;

  v_count := jsonb_array_length(p_schedules);
  if v_count < 1 then
    raise exception 'Tidak ada tanggal jadwal untuk disimpan.';
  end if;
  if v_count > 5000 then
    raise exception 'Maksimal 5.000 jadwal dalam satu kali penyimpanan. Bagi periode menjadi beberapa bagian.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_schedules) as x(
      work_date date,
      start_time time without time zone,
      end_time time without time zone,
      notes text
    )
    where x.work_date is null
       or x.start_time is null
       or x.end_time is null
       or x.end_time <= x.start_time
       or length(coalesce(x.notes, '')) > 500
  ) then
    raise exception 'Ada jadwal dengan tanggal, jam, atau catatan yang tidak valid. Jam selesai harus setelah jam mulai dan catatan maksimal 500 karakter.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_schedules) as x(work_date date)
    group by x.work_date
    having count(*) > 1
  ) then
    raise exception 'Daftar berisi tanggal ganda untuk karyawan yang sama.';
  end if;

  -- Acquire the same per-employee/branch/date advisory locks as the duplicate
  -- guard trigger, in stable order, before checking and inserting the batch.
  for v_row in
    select x.work_date
    from jsonb_to_recordset(p_schedules) as x(work_date date)
    order by x.work_date
  loop
    perform pg_advisory_xact_lock(
      hashtextextended(
        p_employee_user_id::text || ':' || p_branch_id::text || ':' || v_row.work_date::text,
        0
      )
    );
  end loop;

  if exists (
    select 1
    from jsonb_to_recordset(p_schedules) as x(work_date date)
    join public.employee_schedules s
      on s.branch_id = p_branch_id
     and s.employee_user_id = p_employee_user_id
     and s.work_date = x.work_date
  ) then
    raise exception 'Sebagian tanggal sudah memiliki jadwal. Muat ulang daftar jadwal dan coba lagi.';
  end if;

  insert into public.employee_schedules (
    branch_id, employee_user_id, work_date, start_time, end_time, notes, created_by
  )
  select
    p_branch_id,
    p_employee_user_id,
    x.work_date,
    x.start_time,
    x.end_time,
    nullif(trim(x.notes), ''),
    auth.uid()
  from jsonb_to_recordset(p_schedules) as x(
    work_date date,
    start_time time without time zone,
    end_time time without time zone,
    notes text
  )
  order by x.work_date;

  return jsonb_build_object(
    'success', true,
    'inserted_count', v_count,
    'message', 'Semua jadwal berhasil disimpan dalam satu transaksi.'
  );
end;
$function$;

revoke all on function public.akbms_save_employee_schedules(uuid, uuid, jsonb)
  from public, anon;
grant execute on function public.akbms_save_employee_schedules(uuid, uuid, jsonb)
  to authenticated;


create or replace function public.akbms_update_employee_master(
  p_employee_id uuid,
  p_full_name text,
  p_phone text,
  p_email text,
  p_position_name text,
  p_branch_id uuid,
  p_employment_status text,
  p_notes text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_employee public.employee_records%rowtype;
  v_auth_email text;
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;
  if p_employee_id is null then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;
  if nullif(trim(coalesce(p_full_name, '')), '') is null
     or length(trim(p_full_name)) > 120 then
    raise exception 'Nama karyawan wajib diisi (maksimal 120 karakter).';
  end if;
  if length(coalesce(p_phone, '')) > 30
     or length(coalesce(p_email, '')) > 254
     or length(coalesce(p_position_name, '')) > 120
     or length(coalesce(p_notes, '')) > 1000 then
    raise exception 'Salah satu data melebihi batas panjang yang diizinkan.';
  end if;
  if p_employment_status is null or p_employment_status not in ('active', 'inactive') then
    raise exception 'Status hanya dapat diubah menjadi Aktif atau Tidak aktif melalui form ini. Proses resign menggunakan alur arsip karyawan.';
  end if;

  select *
  into v_employee
  from public.employee_records
  where id = p_employee_id
  for update;

  if not found then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;
  if v_employee.employment_status = 'resigned' then
    raise exception 'Data karyawan yang sudah resign harus dikelola melalui arsip karyawan.';
  end if;
  if not public.can_manage_branch(v_employee.branch_id) then
    raise exception 'Anda tidak memiliki kewenangan mengubah data karyawan ini.';
  end if;

  -- Employment status is also an access-control signal. Until a dedicated
  -- deactivation workflow revokes/blocks all operational roles consistently,
  -- this form must not mark a linked login account inactive.
  if v_employee.auth_user_id is not null
     and p_employment_status is distinct from v_employee.employment_status then
    raise exception 'Status karyawan yang sudah terhubung ke akun login harus diubah melalui proses penonaktifan akses khusus. Perubahan status dari form Data Master diblokir.';
  end if;

  if v_employee.auth_user_id is not null then
    if p_branch_id is distinct from v_employee.branch_id then
      raise exception 'Outlet akun yang sudah terhubung hanya dapat diubah melalui menu Simpan Penugasan.';
    end if;

    select lower(email)
    into v_auth_email
    from auth.users
    where id = v_employee.auth_user_id;

    if v_auth_email is null then
      raise exception 'Email akun login tidak ditemukan.';
    end if;
    if lower(coalesce(p_email, '')) <> v_auth_email then
      raise exception 'Email akun login tidak dapat diubah dari Data Master. Ubah melalui pengaturan akun autentikasi.';
    end if;

    -- Keep the public profile synchronized with the employee master record.
    insert into public.profiles (id, full_name, phone)
    values (
      v_employee.auth_user_id,
      trim(p_full_name),
      nullif(trim(coalesce(p_phone, '')), '')
    )
    on conflict (id) do update
      set full_name = excluded.full_name,
          phone = excluded.phone;
  else
    if p_branch_id is not null then
      if not public.can_manage_branch(p_branch_id) then
        raise exception 'Anda tidak memiliki kewenangan menempatkan karyawan pada outlet tujuan.';
      end if;
      if not exists (
        select 1 from public.branches
        where id = p_branch_id and is_active = true
      ) then
        raise exception 'Outlet tujuan tidak ditemukan atau tidak aktif.';
      end if;
    elsif not (public.is_owner() or public.is_global_manager()) then
      raise exception 'Hanya Owner atau Manager Global yang dapat mengosongkan penempatan outlet.';
    end if;

    if nullif(trim(coalesce(p_email, '')), '') is not null
       and exists (
         select 1 from public.employee_records other
         where other.id <> v_employee.id
           and lower(other.email) = lower(trim(p_email))
       ) then
      raise exception 'Email sudah digunakan pada data karyawan lain.';
    end if;
  end if;

  update public.employee_records
  set full_name = trim(p_full_name),
      phone = nullif(trim(coalesce(p_phone, '')), ''),
      email = nullif(lower(trim(coalesce(p_email, ''))), ''),
      position_name = nullif(trim(coalesce(p_position_name, '')), ''),
      branch_id = p_branch_id,
      employment_status = p_employment_status,
      notes = nullif(trim(coalesce(p_notes, '')), ''),
      updated_at = now()
  where id = v_employee.id;

  return jsonb_build_object(
    'success', true,
    'profile_synced', v_employee.auth_user_id is not null,
    'message', case
      when v_employee.auth_user_id is not null
        then 'Data karyawan dan profil akun berhasil diperbarui bersama.'
      else 'Data karyawan berhasil diperbarui.'
    end
  );
end;
$function$;

revoke all on function public.akbms_update_employee_master(uuid, text, text, text, text, uuid, text, text)
  from public, anon;
grant execute on function public.akbms_update_employee_master(uuid, text, text, text, text, uuid, text, text)
  to authenticated;


-- Route schedule creation and employee-master updates through the validated,
-- atomic SECURITY DEFINER RPCs. The schedule page still deletes individual
-- schedules directly, so retain DELETE but remove INSERT/UPDATE from clients.
revoke insert, update on table public.employee_schedules from authenticated;
drop policy if exists schedule_manager_write on public.employee_schedules;
create policy schedule_manager_delete
  on public.employee_schedules
  for delete to authenticated
  using (public.can_manage_branch(branch_id));

-- Keep direct INSERT for unlinked employee master records (the existing
-- sensitive-field trigger rejects account linking/resignation), but require
-- linked/unlinked edits to use akbms_update_employee_master so profile sync
-- and validation cannot be bypassed with PostgREST table UPDATE.
revoke update on table public.employee_records from authenticated;
drop policy if exists employee_records_owner_manager_manage on public.employee_records;
create policy employee_records_manager_insert
  on public.employee_records
  for insert to authenticated
  with check (
    public.can_manage_branch(branch_id)
    and created_by = auth.uid()
    and auth_user_id is null
    and employment_status in ('active', 'inactive')
  );


-- Ordinary assignment must never reactivate an existing inactive profile.
-- Serialize by target UID so an offboarding/assignment race cannot silently
-- recreate or reactivate the same account.
create or replace function public.akbms_assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_phone text,
  p_branch_id uuid,
  p_role text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_email text;
  v_profile public.profiles%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Login diperlukan.';
  end if;
  if not exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.is_active is true
  ) then
    raise exception 'Akun Anda tidak aktif atau profil tidak ditemukan.';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Pilih akun karyawan yang berbeda dari akun Anda.';
  end if;
  if p_role not in ('employee', 'branch_manager') then
    raise exception 'Peran tidak valid.';
  end if;
  if nullif(trim(coalesce(p_full_name, '')), '') is null
     or length(trim(p_full_name)) > 120
     or length(coalesce(p_phone, '')) > 30 then
    raise exception 'Nama atau nomor telepon tidak valid.';
  end if;
  if p_branch_id is null or not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active is true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select lower(u.email) into v_email
  from auth.users u
  where u.id = p_user_id and u.email_confirmed_at is not null;
  if v_email is null then
    raise exception 'Akun pengguna tidak ditemukan atau email belum diverifikasi.';
  end if;

  if not (
    public.is_owner()
    or public.is_global_manager()
    or exists (
      select 1 from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id = p_branch_id
        and bm.role = 'branch_manager'
    )
  ) then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengelola penugasan.';
  end if;
  if p_role = 'branch_manager' and not public.is_owner() then
    raise exception 'Hanya Owner yang dapat menetapkan Manager.';
  end if;
  if exists (select 1 from public.branch_memberships bm where bm.user_id = p_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses. Gunakan menu ubah penugasan.';
  end if;
  if exists (select 1 from public.employee_records er where er.auth_user_id = p_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan.';
  end if;
  if exists (select 1 from public.employee_records er where lower(er.email) = v_email) then
    raise exception 'Data karyawan dengan email ini sudah ada. Gunakan Data Master untuk menghubungkan akun ke data karyawan tersebut.';
  end if;

  select * into v_profile
  from public.profiles p
  where p.id = p_user_id
  for update;

  if found then
    if v_profile.is_active is not true then
      raise exception 'Akun ini sudah dinonaktifkan. Hanya Owner yang dapat mengaktifkannya melalui proses reaktivasi khusus.';
    end if;
    update public.profiles
    set full_name = trim(p_full_name),
        phone = nullif(trim(coalesce(p_phone, '')), '')
    where id = p_user_id;
  else
    insert into public.profiles(id, full_name, phone, is_active)
    values (p_user_id, trim(p_full_name), nullif(trim(coalesce(p_phone, '')), ''), true);
  end if;

  insert into public.employee_records(
    full_name, phone, email, branch_id, employment_status, auth_user_id, created_by
  ) values (
    trim(p_full_name), nullif(trim(coalesce(p_phone, '')), ''),
    v_email, p_branch_id, 'active', p_user_id, auth.uid()
  );

  insert into public.branch_memberships(user_id, branch_id, role)
  values (p_user_id, p_branch_id, p_role::public.akbms_role);

  return jsonb_build_object('success', true, 'message', 'Profil, data karyawan, dan penugasan tersimpan.');
end;
$function$;

revoke all on function public.akbms_assign_employee(uuid, text, text, uuid, text)
  from public, anon;
grant execute on function public.akbms_assign_employee(uuid, text, text, uuid, text)
  to authenticated;
