-- Harden trusted service-role assignment RPCs. Edge Functions must continue
-- verifying the caller JWT and deriving p_actor_user_id from that JWT.

create or replace function private.akbms_profile_is_active(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select p_user_id is not null
    and exists (
      select 1
      from public.profiles p
      where p.id = p_user_id
        and p.is_active is true
    )
    and not exists (
      select 1
      from public.employee_records er
      where er.auth_user_id = p_user_id
        and er.employment_status <> 'active'
    );
$function$;

revoke all on function private.akbms_profile_is_active(uuid)
  from public, anon, authenticated, service_role;


create or replace function public.akbms_is_global_admin(check_user_id uuid)
returns boolean
language sql
security definer
set search_path = ''
as $function$
  select private.akbms_profile_is_active(check_user_id)
    and exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = check_user_id
        and bm.branch_id is null
        and bm.role in ('owner', 'central_admin')
    );
$function$;

revoke all on function public.akbms_is_global_admin(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.akbms_is_global_admin(uuid) to service_role;


create or replace function public.akbms_apply_employee_assignment(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_branch_id uuid,
  p_role text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employee public.employee_records%rowtype;
  v_initial_user uuid;
  v_is_owner boolean;
  v_is_global_manager boolean;
  v_is_branch_manager boolean;
begin
  if p_actor_user_id is null or p_employee_id is null then
    raise exception 'Akun pemohon dan karyawan wajib diisi.';
  end if;
  if not private.akbms_profile_is_active(p_actor_user_id) then
    raise exception 'Akun pemohon tidak aktif atau status kepegawaiannya tidak berlaku.';
  end if;
  if p_role is null or p_role not in ('employee', 'branch_manager', 'central_admin') then
    raise exception 'Peran tidak valid.';
  end if;
  if p_role = 'employee' and p_branch_id is null then
    raise exception 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  end if;
  if p_role = 'central_admin' and p_branch_id is not null then
    raise exception 'Admin Pusat harus memiliki akses global tanpa outlet.';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active is true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists(
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'owner' and branch_id is null
  ) into v_is_owner;
  select exists(
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager' and branch_id is null
  ) into v_is_global_manager;
  select exists(
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager'
      and branch_id = p_branch_id
  ) into v_is_branch_manager;

  if not v_is_owner and not v_is_global_manager and not v_is_branch_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  end if;
  if p_role in ('branch_manager', 'central_admin') and not v_is_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager atau Admin Pusat.';
  end if;

  -- Match the same target-UID advisory lock order used by offboarding.
  select er.auth_user_id into v_initial_user
  from public.employee_records er
  where er.id = p_employee_id;

  if not found then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;

  if v_initial_user is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_initial_user::text, 0));
  end if;

  select * into v_employee
  from public.employee_records er
  where er.id = p_employee_id
  for update;

  if not found then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;
  if v_employee.auth_user_id is distinct from v_initial_user then
    raise exception 'Penautan akun berubah saat proses berjalan. Ulangi penugasan.';
  end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Penugasan hanya dapat diubah untuk karyawan aktif.';
  end if;
  if v_employee.auth_user_id is null then
    raise exception 'Akun karyawan belum terhubung.';
  end if;
  if not private.akbms_profile_is_active(v_employee.auth_user_id) then
    raise exception 'Profil akun karyawan tidak aktif atau status kepegawaiannya tidak berlaku.';
  end if;
  if exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id
      and role = 'owner'
  ) then
    raise exception 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  end if;

  delete from public.branch_memberships
  where user_id = v_employee.auth_user_id
    and role in ('employee', 'branch_manager', 'central_admin');

  insert into public.branch_memberships(user_id, branch_id, role)
  values (v_employee.auth_user_id, p_branch_id, p_role::public.akbms_role);

  update public.employee_records
  set branch_id = p_branch_id, updated_at = now()
  where id = p_employee_id;

  return jsonb_build_object('success', true, 'branch_id', p_branch_id, 'role', p_role);
end;
$function$;

revoke all on function public.akbms_apply_employee_assignment(uuid, uuid, uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.akbms_apply_employee_assignment(uuid, uuid, uuid, text)
  to service_role;


create or replace function public.akbms_link_employee_account_atomic(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_auth_user_id uuid,
  p_branch_id uuid,
  p_role text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employee public.employee_records%rowtype;
  v_email text;
  v_profile_active boolean;
begin
  if p_actor_user_id is null or p_employee_id is null
     or p_auth_user_id is null or p_branch_id is null then
    raise exception 'Owner, data karyawan, akun login, dan outlet wajib diisi.';
  end if;
  if not private.akbms_profile_is_active(p_actor_user_id) then
    raise exception 'Akun pemohon tidak aktif atau status kepegawaiannya tidak berlaku.';
  end if;
  if not exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'owner' and branch_id is null
  ) then
    raise exception 'Hanya Owner yang dapat menghubungkan akun karyawan.';
  end if;
  if p_role is null or p_role not in ('employee', 'branch_manager') then
    raise exception 'Peran pengaitan akun tidak valid. Admin Pusat ditetapkan melalui alur penugasan Owner.';
  end if;
  if not exists (
    select 1 from public.branches where id = p_branch_id and is_active is true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  -- Serialize account linking with ordinary assignment and offboarding.
  perform pg_advisory_xact_lock(hashtextextended(p_auth_user_id::text, 0));

  select lower(u.email) into v_email
  from auth.users u
  where u.id = p_auth_user_id and u.email_confirmed_at is not null;
  if v_email is null then
    raise exception 'Akun belum memiliki email terverifikasi.';
  end if;

  select p.is_active into v_profile_active
  from public.profiles p
  where p.id = p_auth_user_id
  for update;

  if found and v_profile_active is not true then
    raise exception 'Akun ini sudah dinonaktifkan. Hanya Owner yang dapat mengaktifkannya melalui proses reaktivasi khusus.';
  end if;

  select * into v_employee
  from public.employee_records er
  where er.id = p_employee_id
  for update;

  if not found then
    raise exception 'Karyawan tidak ditemukan.';
  end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Hanya karyawan aktif yang dapat dihubungkan.';
  end if;
  if v_employee.auth_user_id is not null then
    raise exception 'Karyawan sudah terhubung dengan akun login.';
  end if;
  if exists (
    select 1 from public.employee_records
    where auth_user_id = p_auth_user_id
  ) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan lain.';
  end if;
  if exists (
    select 1 from public.branch_memberships
    where user_id = p_auth_user_id
  ) then
    raise exception 'Akun ini sudah memiliki penugasan akses.';
  end if;

  insert into public.profiles(id, full_name)
  values (p_auth_user_id, v_employee.full_name)
  on conflict (id) do update
    set full_name = excluded.full_name;

  insert into public.branch_memberships(user_id, branch_id, role)
  values (p_auth_user_id, p_branch_id, p_role::public.akbms_role);

  update public.employee_records
  set auth_user_id = p_auth_user_id,
      email = v_email,
      branch_id = p_branch_id,
      updated_at = now()
  where id = p_employee_id;

  return jsonb_build_object(
    'success', true, 'email', v_email, 'role', p_role, 'branch_id', p_branch_id
  );
end;
$function$;

revoke all on function public.akbms_link_employee_account_atomic(uuid, uuid, uuid, uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.akbms_link_employee_account_atomic(uuid, uuid, uuid, uuid, text)
  to service_role;
