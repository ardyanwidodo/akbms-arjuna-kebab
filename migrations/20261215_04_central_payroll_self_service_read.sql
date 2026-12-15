-- Allow central employees to read only their own payroll detail and its run header.
-- Owner retains full central payroll visibility; no write permission is added.
begin;

drop policy if exists central_payroll_items_self_read on public.central_payroll_items;
create policy central_payroll_items_self_read
on public.central_payroll_items
for select
to authenticated
using (employee_user_id = auth.uid());

drop policy if exists central_payroll_runs_self_read on public.central_payroll_runs;
create policy central_payroll_runs_self_read
on public.central_payroll_runs
for select
to authenticated
using (
  public.is_owner()
  or exists (
    select 1
    from public.central_payroll_items pi
    where pi.payroll_run_id = central_payroll_runs.id
      and pi.employee_user_id = auth.uid()
  )
);

commit;
