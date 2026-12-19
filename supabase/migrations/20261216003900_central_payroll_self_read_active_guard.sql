-- Restrict central payroll self-service to active AKBMS actors.
-- The private predicate is intentionally not executable by authenticated users.
-- Expose only its boolean result through a tightly-scoped SECURITY DEFINER wrapper.

begin;

create or replace function public.akbms_actor_is_active_for_rls()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active();
$function$;

revoke all on function public.akbms_actor_is_active_for_rls()
  from public, anon;
grant execute on function public.akbms_actor_is_active_for_rls()
  to authenticated;

drop policy if exists central_payroll_items_self_read on public.central_payroll_items;
create policy central_payroll_items_self_read
on public.central_payroll_items
for select
to authenticated
using (
  (select public.akbms_actor_is_active_for_rls())
  and employee_user_id = (select auth.uid())
);

drop policy if exists central_payroll_runs_self_read on public.central_payroll_runs;
create policy central_payroll_runs_self_read
on public.central_payroll_runs
for select
to authenticated
using (
  (select public.akbms_actor_is_active_for_rls())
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
