-- Close a SECURITY DEFINER stock-summary path that bypasses stock-ledger RLS.
-- Cashiers may use POS and submit expenses, but must not inspect stock.
-- Also make the financial-report RPC reject inactive actors before checking memberships.

create or replace function public.akbms_get_branch_direct_use_stock(p_branch_id uuid)
returns table(product_id uuid, quantity_available numeric)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau tidak memiliki penugasan aktif.';
  end if;
  if not (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(p_branch_id)
  ) then
    raise exception 'Anda tidak memiliki akses ke stok outlet ini.';
  end if;

  return query
  select p.id,
    coalesce(sum(greatest(
      0,
      round(r.quantity_received * p.stock_conversion_factor,3)
      - r.quantity_returned_base
      - coalesce(u.used_base,0)
    )),0) / nullif(p.stock_conversion_factor,0) as quantity_available
  from public.products p
  left join public.branch_direct_use_receipts r
    on r.product_id=p.id and r.branch_id=p_branch_id
  left join lateral (
    select sum(a.quantity_base) as used_base
    from public.branch_direct_use_allocations a
    where a.receipt_id=r.id
  ) u on true
  where p.inventory_mode='direct_use'
  group by p.id,p.stock_conversion_factor;
end;
$function$;

revoke all on function public.akbms_get_branch_direct_use_stock(uuid)
  from public, anon;
grant execute on function public.akbms_get_branch_direct_use_stock(uuid)
  to authenticated;

create or replace function public.akbms_get_financial_report(
  p_from date,
  p_to date,
  p_branch_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_owner boolean;
  v_global_manager boolean;
  v_branch_manager boolean;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;
  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau tidak memiliki penugasan aktif.';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to-p_from > 366 then
    raise exception 'Periode laporan tidak valid (maksimal 367 hari).';
  end if;

  select exists(
    select 1 from public.branch_memberships
    where user_id=v_uid and branch_id is null and role='owner'
  ) into v_owner;
  select exists(
    select 1 from public.branch_memberships
    where user_id=v_uid and branch_id is null and role='branch_manager'
  ) into v_global_manager;
  select exists(
    select 1 from public.branch_memberships
    where user_id=v_uid and role='branch_manager'
      and branch_id=p_branch_id and p_branch_id is not null
  ) into v_branch_manager;

  if not v_owner and not v_global_manager and not v_branch_manager then
    raise exception 'Laporan keuangan hanya dapat diakses Owner dan Manager.';
  end if;
  if p_branch_id is null and not v_owner and not v_global_manager then
    raise exception 'Manager hanya dapat melihat outlet yang ditugaskan.';
  end if;

  select jsonb_build_object(
    'sales_daily',coalesce((select jsonb_agg(to_jsonb(x)) from (
      select * from public.v_akbms_sales_daily_by_source
      where transaction_date between p_from and p_to
        and (p_branch_id is null or branch_id=p_branch_id)
      order by transaction_date desc,branch_name,source_system
    ) x),'[]'::jsonb),
    'payment_summary',coalesce((select jsonb_agg(to_jsonb(x)) from (
      select * from public.v_akbms_payment_summary_by_source
      where transaction_date between p_from and p_to
        and (p_branch_id is null or branch_id=p_branch_id)
      order by transaction_date desc,branch_name,payment_method
    ) x),'[]'::jsonb),
    'pos_details',coalesce((select jsonb_agg(to_jsonb(x)) from (
      select * from public.v_akbms_pos_transaction_detail
      where transaction_date between p_from and p_to
        and status='completed'
        and (p_branch_id is null or branch_id=p_branch_id)
      order by transaction_date desc,transaction_no
    ) x),'[]'::jsonb),
    'menu_profit',coalesce((select jsonb_agg(to_jsonb(x)) from (
      select * from public.v_akbms_gross_profit_by_menu
      where sales_date between p_from and p_to
        and (p_branch_id is null or branch_id=p_branch_id)
      order by sales_date desc,menu_name
    ) x),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

revoke all on function public.akbms_get_financial_report(date,date,uuid)
  from public, anon;
grant execute on function public.akbms_get_financial_report(date,date,uuid)
  to authenticated;
