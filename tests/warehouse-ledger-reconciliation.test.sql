set role authenticated;

-- Owner sees both products: the legacy stock-only row must be present with ledger 0.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $test$
declare
 v_count integer;
 v_qty numeric;
begin
 select count(*) into v_count from public.akbms_get_warehouse_ledger_balances();
 if v_count <> 2 then raise exception 'Warehouse ledger omitted a product without movement history'; end if;
 select ledger_quantity into v_qty from public.akbms_get_warehouse_ledger_balances()
 where product_id='70000000-0000-0000-0000-000000000001';
 if v_qty <> 0 then raise exception 'Product without movements should have ledger quantity 0'; end if;
 select ledger_quantity into v_qty from public.akbms_get_warehouse_ledger_balances()
 where product_id='70000000-0000-0000-0000-000000000002';
 if v_qty <> 12 then raise exception 'Movement total incorrect'; end if;
end $test$;

-- Operational Admin gets the same read-only reconciliation view.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
do $test$
begin
 if (select count(*) from public.akbms_get_warehouse_ledger_balances()) <> 2 then
   raise exception 'Operational Admin warehouse ledger read failed';
 end if;
end $test$;

-- Cashier must not be allowed to inspect central warehouse ledger.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
do $test$
begin
 perform * from public.akbms_get_warehouse_ledger_balances();
 raise exception 'Cashier unexpectedly read warehouse ledger';
exception when others then
 if sqlerrm = 'Cashier unexpectedly read warehouse ledger' then raise; end if;
 if sqlerrm not like '%tidak memiliki akses%' then raise; end if;
end $test$;

reset role;
select 'warehouse ledger reconciliation tests passed' as result;
