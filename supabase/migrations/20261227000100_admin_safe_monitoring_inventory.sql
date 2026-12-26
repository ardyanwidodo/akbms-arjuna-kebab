-- Add safe read-only inventory and transfer summaries for operational Admin.
-- Do not expose raw movement notes, employee IDs, or write capabilities.
begin;

create or replace function public.akbms_admin_read_branch_stock()
returns table(
  branch_id uuid,
  branch_name text,
  product_id uuid,
  product_name text,
  unit text,
  quantity_available numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;

  return query
  select b.id, b.branch_name, p.id, p.product_name, p.unit,
         coalesce(bi.quantity, 0)::numeric
  from public.branches b
  cross join public.products p
  left join public.branch_inventory bi
    on bi.branch_id = b.id and bi.product_id = p.id
  where b.is_active is true
    and p.is_active is true
    and p.product_type = 'ingredient'
    and coalesce(p.inventory_mode, '') <> 'direct_use'

  union all

  select b.id, b.branch_name, p.id, p.product_name, p.unit,
         coalesce(sum(greatest(
           0,
           round(r.quantity_received * p.stock_conversion_factor, 3)
             - r.quantity_returned_base
             - coalesce(u.used_base, 0)
         )), 0) / nullif(p.stock_conversion_factor, 0)
  from public.branches b
  cross join public.products p
  left join public.branch_direct_use_receipts r
    on r.branch_id = b.id and r.product_id = p.id
  left join lateral (
    select sum(a.quantity_base) as used_base
    from public.branch_direct_use_allocations a
    where a.receipt_id = r.id
  ) u on true
  where b.is_active is true
    and p.is_active is true
    and p.product_type = 'ingredient'
    and p.inventory_mode = 'direct_use'
  group by b.id, b.branch_name, p.id, p.product_name, p.unit, p.stock_conversion_factor
  order by 2, 4;
end;
$function$;

create or replace function public.akbms_admin_read_warehouse_stock()
returns table(
  product_id uuid,
  product_name text,
  unit text,
  ledger_quantity numeric,
  unknown_movement_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;

  return query
  with movement_totals as (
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
      ), 0)::numeric as ledger_quantity,
      count(*) filter (
        where wm.movement_type not in (
          'opening','receipt','adjustment_in','adjustment_out',
          'dispatch_to_branch','return_from_branch'
        )
      )::bigint as unknown_movement_count
    from public.warehouse_movements wm
    group by wm.product_id
  )
  select p.id, p.product_name, p.unit,
         coalesce(mt.ledger_quantity, 0)::numeric,
         coalesce(mt.unknown_movement_count, 0)::bigint
  from public.products p
  left join movement_totals mt on mt.product_id = p.id
  where p.is_active is true and p.product_type = 'ingredient'
  order by p.product_name;
end;
$function$;

create or replace function public.akbms_admin_read_transfers(
  p_from date default ((now() at time zone 'Asia/Jakarta')::date - 30),
  p_to date default (now() at time zone 'Asia/Jakarta')::date
)
returns table(
  transfer_id uuid,
  branch_id uuid,
  branch_name text,
  transfer_date date,
  status text,
  issued_at timestamptz,
  returned_at timestamptz,
  item_count bigint,
  total_quantity numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 90 then
    raise exception 'Rentang distribusi maksimal 91 hari.';
  end if;

  return query
  select st.id, st.branch_id, b.branch_name, st.transfer_date, st.status,
         st.issued_at, st.returned_at,
         count(sti.id)::bigint,
         coalesce(sum(sti.quantity_sent), 0)::numeric
  from public.stock_transfers st
  join public.branches b on b.id = st.branch_id
  left join public.stock_transfer_items sti on sti.transfer_id = st.id
  where st.transfer_date between p_from and p_to
  group by st.id, st.branch_id, b.branch_name, st.transfer_date,
           st.status, st.issued_at, st.returned_at
  order by st.transfer_date desc, st.issued_at desc;
end;
$function$;

revoke all on function public.akbms_admin_read_branch_stock() from public, anon;
revoke all on function public.akbms_admin_read_warehouse_stock() from public, anon;
revoke all on function public.akbms_admin_read_transfers(date,date) from public, anon;

grant execute on function public.akbms_admin_read_branch_stock() to authenticated;
grant execute on function public.akbms_admin_read_warehouse_stock() to authenticated;
grant execute on function public.akbms_admin_read_transfers(date,date) to authenticated;

commit;
