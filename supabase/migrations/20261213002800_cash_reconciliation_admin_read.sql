-- Align the cash reconciliation RPC with the cash-session SELECT policy.
-- Operational Admin is a read-only role but must be able to inspect reconciliation
-- figures for all branches. This function does not mutate or close a cash session.

create or replace function public.akbms_get_cash_reconciliation(p_session_id uuid)
returns table (
  opening_cash numeric,
  cash_sales numeric,
  approved_cash_expenses numeric,
  expected_cash numeric
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_session public.cash_sessions%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  select * into v_session
  from public.cash_sessions
  where id=p_session_id;

  if not found then
    raise exception 'Sesi kas tidak ditemukan.';
  end if;

  if not (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(v_session.branch_id)
  ) then
    raise exception 'Anda tidak memiliki akses rekonsiliasi kas sesi ini.';
  end if;

  return query
  with sales as (
    select coalesce(sum(t.total_amount),0)::numeric as amount
    from public.pos_transactions t
    where t.branch_id=v_session.branch_id
      and t.payment_method='Tunai'
      and t.status='completed'
      and t.created_at>=v_session.opened_at
      and t.created_at<=coalesce(v_session.closed_at,now())
  ),
  expenses as (
    select coalesce(sum(e.amount),0)::numeric as amount
    from public.operational_expenses e
    where e.branch_id=v_session.branch_id
      and e.payment_method='Tunai'
      and e.status='approved'
      and e.approved_at>=v_session.opened_at
      and e.approved_at<=coalesce(v_session.closed_at,now())
  )
  select v_session.opening_cash,sales.amount,expenses.amount,
         v_session.opening_cash+sales.amount-expenses.amount
  from sales,expenses;
end;
$function$;

revoke all on function public.akbms_get_cash_reconciliation(uuid)
  from public, anon;
grant execute on function public.akbms_get_cash_reconciliation(uuid)
  to authenticated;

-- Harden sensitive SECURITY DEFINER routines with an empty search_path.
-- All referenced application objects are schema-qualified in these definitions.
alter function public.akbms_review_operational_expense(uuid,text,text)
  set search_path = '';
alter function public.akbms_adjust_warehouse_stock(uuid,text,numeric,text)
  set search_path = '';
alter function public.akbms_finish_cash_session(uuid,numeric,text,text)
  set search_path = '';
