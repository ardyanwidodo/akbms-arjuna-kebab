-- Read-only warehouse ledger aggregation for the stock reconciliation panel.
-- Owner, Global Manager, and operational Admin may inspect the central warehouse ledger.
-- The operational Admin receives no inventory mutation privileges through this RPC.

create or replace function public.akbms_get_warehouse_ledger_balances()
returns table (
  product_id uuid,
  ledger_quantity numeric,
  unknown_movement_count bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null then
    raise exception 'Login diperlukan.';
  end if;

  if not (
    public.is_owner()
    or public.is_global_manager()
    or public.is_operational_admin()
  ) then
    raise exception 'Anda tidak memiliki akses membaca riwayat stok gudang.';
  end if;

  return query
  select
    wm.product_id,
    coalesce(sum(
      case
        when wm.movement_type in ('opening','receipt','adjustment_in','return_from_branch')
          then wm.quantity
        when wm.movement_type in ('adjustment_out','dispatch_to_branch')
          then -wm.quantity
        else 0
      end
    ),0)::numeric as ledger_quantity,
    count(*) filter (
      where wm.movement_type not in (
        'opening','receipt','adjustment_in','adjustment_out',
        'dispatch_to_branch','return_from_branch'
      )
    )::bigint as unknown_movement_count
  from public.warehouse_movements wm
  group by wm.product_id;
end;
$function$;

revoke all on function public.akbms_get_warehouse_ledger_balances() from public, anon;
grant execute on function public.akbms_get_warehouse_ledger_balances() to authenticated;
