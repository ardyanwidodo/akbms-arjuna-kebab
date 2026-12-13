do $test$
declare
  v_first numeric(14,3);
  v_second numeric(14,3);
  v_error text;
begin
  -- A daily sales recipe consumption of 120 base units must consume
  -- the oldest receipt's remaining 70, then 50 from the next receipt.
  insert into public.daily_recipe_consumption(
    id,branch_id,ingredient_product_id,quantity_used,quantity_unit
  ) values (
    '50000000-0000-0000-0000-000000000001',
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',120,'Gram'
  );

  select quantity_base into v_first
  from public.branch_direct_use_allocations
  where daily_recipe_consumption_id='50000000-0000-0000-0000-000000000001'
    and receipt_id='20000000-0000-0000-0000-000000000001';

  select quantity_base into v_second
  from public.branch_direct_use_allocations
  where daily_recipe_consumption_id='50000000-0000-0000-0000-000000000001'
    and receipt_id='20000000-0000-0000-0000-000000000002';

  if v_first <> 70 or v_second <> 50 then
    raise exception 'FIFO allocation mismatch: oldest %, next %',v_first,v_second;
  end if;

  -- Standard inventory consumption must not create a direct-use FIFO allocation.
  insert into public.daily_recipe_consumption(
    id,branch_id,ingredient_product_id,quantity_used,quantity_unit
  ) values (
    '50000000-0000-0000-0000-000000000002',
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000002',2,'Pcs'
  );

  if exists (
    select 1 from public.branch_direct_use_allocations
    where daily_recipe_consumption_id='50000000-0000-0000-0000-000000000002'
  ) then
    raise exception 'Standard inventory unexpectedly created a direct-use allocation';
  end if;

  -- Remaining direct-use stock is only 50 base units. An attempted
  -- consumption of 60 must fail atomically without leaving a partial allocation.
  begin
    insert into public.daily_recipe_consumption(
      id,branch_id,ingredient_product_id,quantity_used,quantity_unit
    ) values (
      '50000000-0000-0000-0000-000000000003',
      '30000000-0000-0000-0000-000000000001',
      '10000000-0000-0000-0000-000000000001',60,'Gram'
    );
  exception when others then
    v_error := sqlerrm;
  end;

  if v_error is null or position('tidak mencukupi' in v_error)=0 then
    raise exception 'Insufficient direct-use stock was not rejected as expected: %',v_error;
  end if;

  if exists (
    select 1 from public.daily_recipe_consumption
    where id='50000000-0000-0000-0000-000000000003'
  ) then
    raise exception 'Failed consumption row was not rolled back';
  end if;

  if exists (
    select 1 from public.branch_direct_use_allocations
    where daily_recipe_consumption_id='50000000-0000-0000-0000-000000000003'
  ) then
    raise exception 'Failed consumption left a partial FIFO allocation';
  end if;

  -- Every allocation must point to exactly one usage source.
  if exists (
    select 1 from public.branch_direct_use_allocations
    where (usage_id is not null) = (daily_recipe_consumption_id is not null)
  ) then
    raise exception 'Allocation source XOR constraint was not enforced';
  end if;
end;
$test$;

select 'daily recipe direct-use FIFO allocation tests passed' as result;
