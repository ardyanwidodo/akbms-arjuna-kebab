-- Link legacy daily recipe consumption to the same FIFO receipt allocation ledger
-- used by POS. This prevents already-consumed direct-use stock from being returned
-- to the warehouse as if it were unused.
--
-- Existing POS allocations remain valid: usage_id stays populated and the new
-- daily_recipe_consumption_id remains NULL for those rows.

alter table public.branch_direct_use_allocations
  alter column usage_id drop not null;

alter table public.branch_direct_use_allocations
  add column daily_recipe_consumption_id uuid
    references public.daily_recipe_consumption(id) on delete restrict;

alter table public.branch_direct_use_allocations
  add constraint branch_direct_use_allocations_exactly_one_source
  check (
    (usage_id is not null) <> (daily_recipe_consumption_id is not null)
  );

create index branch_direct_use_allocations_daily_recipe_idx
  on public.branch_direct_use_allocations(daily_recipe_consumption_id)
  where daily_recipe_consumption_id is not null;

create or replace function public.akbms_allocate_daily_direct_use_fifo()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_mode text;
  v_factor numeric(14,3);
  v_need numeric(14,3);
  v_allocated numeric(14,3);
  v_available numeric(14,3);
  v_take numeric(14,3);
  v_receipt record;
begin
  select p.inventory_mode, p.stock_conversion_factor
    into v_mode, v_factor
  from public.products p
  where p.id = new.ingredient_product_id
  for share;

  if not found then
    raise exception 'Bahan resep tidak ditemukan.';
  end if;

  if v_mode <> 'direct_use' then
    return new;
  end if;

  if v_factor is null or v_factor <= 0 then
    raise exception 'Faktor konversi stok bahan tidak valid.';
  end if;

  if new.quantity_used is null or new.quantity_used <= 0 then
    raise exception 'Jumlah pemakaian bahan tidak valid.';
  end if;

  -- Recipe quantity is already expressed in its base unit (e.g. grams).
  v_need := round(new.quantity_used, 3);

  for v_receipt in
    select r.id, r.quantity_received, r.quantity_returned_base
    from public.branch_direct_use_receipts r
    where r.branch_id = new.branch_id
      and r.product_id = new.ingredient_product_id
    order by r.received_at, r.id
    for update
  loop
    select coalesce(sum(a.quantity_base), 0)
      into v_allocated
    from public.branch_direct_use_allocations a
    where a.receipt_id = v_receipt.id;

    v_available := greatest(
      0,
      round(v_receipt.quantity_received * v_factor, 3)
        - v_receipt.quantity_returned_base
        - v_allocated
    );

    if v_available > 0 and v_need > 0 then
      v_take := least(v_need, v_available);

      insert into public.branch_direct_use_allocations(
        usage_id, daily_recipe_consumption_id, receipt_id, quantity_base
      )
      values (
        null, new.id, v_receipt.id, v_take
      );

      v_need := v_need - v_take;
    end if;

    exit when v_need <= 0;
  end loop;

  if v_need > 0 then
    raise exception 'Stok bahan % tidak mencukupi. Kekurangan % satuan dasar.',
      new.ingredient_product_id, v_need;
  end if;

  return new;
end;
$function$;

revoke all on function public.akbms_allocate_daily_direct_use_fifo() from public, anon, authenticated;

drop trigger if exists trg_akbms_allocate_daily_direct_use_fifo
  on public.daily_recipe_consumption;

create trigger trg_akbms_allocate_daily_direct_use_fifo
after insert on public.daily_recipe_consumption
for each row
execute function public.akbms_allocate_daily_direct_use_fifo();
