-- Prevent POS transactions from being recorded against inactive branches.
-- The existing helper remains the single authorization gate for the POS RPC.
-- Function signature and existing EXECUTE grants are preserved by CREATE OR REPLACE.

begin;

create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1
    from public.branches b
    where b.id = target_branch
      and b.is_active = true
  )
  and (
    public.is_global_admin()
    or exists (
      select 1
      from public.branch_memberships admin_membership
      join public.employee_records admin_employee
        on admin_employee.auth_user_id = admin_membership.user_id
       and admin_employee.employment_status = 'active'
      where admin_membership.user_id = auth.uid()
        and admin_membership.branch_id is null
        and admin_membership.role::text = 'admin'
    )
    or public.can_manage_branch(target_branch)
    or exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id = target_branch
        and bm.role = 'employee'
    )
  );
$function$;

commit;
