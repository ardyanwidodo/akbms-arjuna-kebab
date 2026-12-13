-- Ensure invite-only accounts remain pending until Owner assigns their first role/outlet.
-- The assignment RPC is service-role-only; the Edge Function validates the caller.
create or replace function public.akbms_apply_employee_assignment(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_branch_id uuid,
  p_role text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_employee public.employee_records%rowtype;
  v_is_owner boolean;
  v_is_global_manager boolean;
  v_is_branch_manager boolean;
  v_has_membership boolean;
begin
  if p_actor_user_id is null or p_employee_id is null then
    raise exception 'Akun pemohon dan karyawan wajib diisi.';
  end if;
  if p_role not in ('employee','branch_manager','central_admin') then
    raise exception 'Peran tidak valid.';
  end if;
  if p_role = 'employee' and p_branch_id is null then
    raise exception 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  end if;
  if p_role = 'central_admin' and p_branch_id is not null then
    raise exception 'Admin Pusat harus memiliki akses global tanpa outlet.';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches where id=p_branch_id and is_active=true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='owner' and branch_id is null)
    into v_is_owner;
  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='branch_manager' and branch_id is null)
    into v_is_global_manager;
  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='branch_manager' and branch_id=p_branch_id)
    into v_is_branch_manager;

  if not v_is_owner and not v_is_global_manager and not v_is_branch_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  end if;
  if p_role in ('branch_manager','central_admin') and not v_is_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager atau Admin Pusat.';
  end if;

  select * into v_employee
  from public.employee_records
  where id=p_employee_id
  for update;
  if not found then raise exception 'Data karyawan tidak ditemukan.'; end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Penugasan hanya dapat diubah untuk karyawan aktif.';
  end if;
  if v_employee.auth_user_id is null then
    raise exception 'Akun karyawan belum terhubung.';
  end if;

  -- A branch manager may only change an employee who is already assigned
  -- to that same branch. Global managers and Owner retain their broader scope.
  if not v_is_owner and not v_is_global_manager and not exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = v_employee.auth_user_id
      and bm.branch_id = p_branch_id
      and bm.role = 'employee'
  ) then
    raise exception 'Manager Cabang hanya dapat mengelola karyawan pada outletnya sendiri.';
  end if;
  if exists(select 1 from public.branch_memberships
    where user_id=v_employee.auth_user_id and role='owner') then
    raise exception 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  end if;

  select exists(select 1 from public.branch_memberships
    where user_id=v_employee.auth_user_id)
    into v_has_membership;

  -- A newly invited account has no membership until Owner approves its first assignment.
  if not v_has_membership and not v_is_owner then
    raise exception 'Pendaftaran baru hanya dapat disetujui dan diberi penugasan pertama oleh Owner.';
  end if;

  delete from public.branch_memberships
  where user_id=v_employee.auth_user_id
    and role in ('employee','branch_manager','central_admin');

  insert into public.branch_memberships(user_id,branch_id,role)
  values(v_employee.auth_user_id,p_branch_id,p_role::public.akbms_role);

  update public.employee_records
  set branch_id=p_branch_id, updated_at=now()
  where id=p_employee_id;

  return jsonb_build_object('success',true,'branch_id',p_branch_id,'role',p_role);
end;
$function$;

revoke all on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) to service_role;
