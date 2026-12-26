-- Include inventory balances that have no warehouse movement history.
-- Production currently contains warehouse_inventory rows without any warehouse_movements.
-- Returning only grouped movements silently omits those products from the reconciliation RPC.
-- This is read-only: it does not synthesize opening movements or modify stock balances.

create or replace function public.akbms_get_warehouse_ledger_balances()
returns table (
  product_id uuid,
  ledger_quantity numeric,
  unknown_movement_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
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
  with product_ids as (
    select wi.product_id from public.warehouse_inventory wi
    union
    select wm.product_id from public.warehouse_movements wm
  ),
  movement_totals as (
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
    group by wm.product_id
  )
  select
    ids.product_id,
    coalesce(mt.ledger_quantity,0)::numeric,
    coalesce(mt.unknown_movement_count,0)::bigint
  from product_ids ids
  left join movement_totals mt on mt.product_id=ids.product_id;
end;
$function$;

revoke all on function public.akbms_get_warehouse_ledger_balances()
  from public, anon, authenticated;
grant execute on function public.akbms_get_warehouse_ledger_balances()
  to authenticated;
