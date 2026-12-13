-- Final integration guard for the operational Admin role.
-- This migration must run after PR #6-#11 and PR #14 migrations.
-- It deliberately reconciles the active-profile protections with Owner-only
-- assignment of the new global operational Admin role.

create or replace function public.is_operational_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id is null
        and bm.role = 'admin'::public.akbms_role
    );
$function$;

revoke all on function public.is_operational_admin() from public, anon;
grant execute on function public.is_operational_admin() to authenticated, service_role;

create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and target_branch is not null
    and exists (
      select 1
      from public.branches b
      where b.id = target_branch and b.is_active is true
    )
    and (
      public.is_global_admin()
      or public.is_global_manager()
      or public.is_operational_admin()
      or public.can_manage_branch(target_branch)
      or exists (
        select 1
        from public.branch_memberships bm
        where bm.user_id = auth.uid()
          and bm.branch_id = target_branch
          and bm.role = 'employee'::public.akbms_role
      )
    );
$function$;

revoke all on function public.can_operate_pos_branch(uuid) from public, anon;
grant execute on function public.can_operate_pos_branch(uuid) to authenticated, service_role;

-- Keep PR #11's account-state checks, advisory lock, and race recheck while
-- allowing Owner to assign the operational Admin role introduced in PR #14.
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
  v_has_membership boolean;
  v_has_protected_role boolean;
begin
  if p_actor_user_id is null or p_employee_id is null then
    raise exception 'Akun pemohon dan karyawan wajib diisi.';
  end if;
  if not private.akbms_profile_is_active(p_actor_user_id) then
    raise exception 'Akun pemohon tidak aktif atau status kepegawaiannya tidak berlaku.';
  end if;
  if p_role is null or p_role not in ('employee','branch_manager','central_admin','admin') then
    raise exception 'Peran tidak valid.';
  end if;
  if p_role = 'employee' and p_branch_id is null then
    raise exception 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  end if;
  if p_role in ('central_admin','admin') and p_branch_id is not null then
    raise exception 'Admin Pusat dan Admin operasional harus memiliki akses global tanpa outlet.';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active is true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'owner' and branch_id is null
  ) into v_is_owner;
  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager' and branch_id is null
  ) into v_is_global_manager;
  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager' and branch_id = p_branch_id
  ) into v_is_branch_manager;

  if not v_is_owner and not v_is_global_manager and not v_is_branch_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  end if;
  if p_role in ('branch_manager','central_admin','admin') and not v_is_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager, Admin Pusat, atau Admin operasional.';
  end if;

  -- Match the target-UID advisory lock order used by transactional offboarding.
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

  -- A branch manager may only change an employee already assigned to that branch.
  if not v_is_owner and not v_is_global_manager and not exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = v_employee.auth_user_id
      and bm.branch_id = p_branch_id
      and bm.role = 'employee'
  ) then
    raise exception 'Manager Cabang hanya dapat mengelola karyawan pada outletnya sendiri.';
  end if;
  if exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id and role = 'owner'
  ) then
    raise exception 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  end if;

  select exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id
  ) into v_has_membership;
  select exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id
      and role in ('owner','central_admin','admin','branch_manager')
  ) into v_has_protected_role;

  if v_has_protected_role and not v_is_owner then
    raise exception 'Hanya Owner yang dapat mengubah akun Owner, Manager, Admin Pusat, atau Admin Operasional.';
  end if;
  if not v_has_membership and not v_is_owner then
    raise exception 'Pendaftaran baru hanya dapat disetujui dan diberi penugasan pertama oleh Owner.';
  end if;

  delete from public.branch_memberships
  where user_id = v_employee.auth_user_id
    and role in ('employee','branch_manager','central_admin','admin');

  insert into public.branch_memberships(user_id,branch_id,role)
  values (v_employee.auth_user_id,p_branch_id,p_role::public.akbms_role);

  update public.employee_records
  set branch_id = p_branch_id, updated_at = now()
  where id = p_employee_id;

  return jsonb_build_object('success',true,'branch_id',p_branch_id,'role',p_role);
end;
$function$;

revoke all on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)
  from public, anon, authenticated, service_role;
grant execute on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)
  to service_role;
