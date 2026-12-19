-- Restrict central payroll self-service to active AKBMS actors.
-- Depends on private.akbms_actor_is_active() from the canonical active-profile guards.
-- This adds no write privileges and does not broaden Owner's existing policies.

begin;

drop policy if exists central_payroll_items_self_read on public.central_payroll_items;
create policy central_payroll_items_self_read
on public.central_payroll_items
for select
to authenticated
using (
  private.akbms_actor_is_active()
  and employee_user_id = (select auth.uid())
);

drop policy if exists central_payroll_runs_self_read on public.central_payroll_runs;
create policy central_payroll_runs_self_read
on public.central_payroll_runs
for select
to authenticated
using (
  private.akbms_actor_is_active()
  and (
    public.is_owner()
    or exists (
      select 1
      from public.central_payroll_items pi
      where pi.payroll_run_id = central_payroll_runs.id
        and pi.employee_user_id = (select auth.uid())
    )
  )
);

commit;
