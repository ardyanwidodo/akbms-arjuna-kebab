-- Cashier: POS and expense access remain available, but stock ledgers are hidden.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
do $test$
begin
 if (select count(*) from public.branch_inventory) <> 0 then raise exception 'Cashier can read branch inventory'; end if;
 if (select count(*) from public.inventory_movements) <> 0 then raise exception 'Cashier can read inventory movements'; end if;
 if (select count(*) from public.daily_material_usage) <> 0 then raise exception 'Cashier can read material usage'; end if;
 if (select count(*) from public.daily_recipe_consumption) <> 0 then raise exception 'Cashier can read recipe consumption'; end if;
 if (select count(*) from public.branch_direct_use_receipts) <> 0 then raise exception 'Cashier can read direct-use receipts'; end if;
 if (select count(*) from public.branch_direct_use_allocations) <> 0 then raise exception 'Cashier can read direct-use allocations'; end if;
 if (select count(*) from public.pos_transaction_ingredient_usage) <> 0 then raise exception 'Cashier can read ingredient usage ledger'; end if;
 if (select count(*) from public.stock_transfers) <> 0 then raise exception 'Cashier can read stock transfers'; end if;
 if (select count(*) from public.stock_transfer_items) <> 0 then raise exception 'Cashier can read stock transfer items'; end if;
 if (select count(*) from public.pos_transactions) = 0 then raise exception 'Cashier lost POS transaction visibility'; end if;
 if (select count(*) from public.operational_expenses) = 0 then raise exception 'Cashier lost outlet expense visibility'; end if;
end $test$;

-- Branch Manager: only records for the assigned branch.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $test$
begin
 if (select count(*) from public.branch_inventory) <> 1 then raise exception 'Branch Manager inventory scope incorrect'; end if;
 if (select count(*) from public.inventory_movements) <> 1 then raise exception 'Branch Manager movement scope incorrect'; end if;
 if (select count(*) from public.daily_material_usage) <> 1 then raise exception 'Branch Manager material usage scope incorrect'; end if;
 if (select count(*) from public.daily_recipe_consumption) <> 1 then raise exception 'Branch Manager recipe scope incorrect'; end if;
 if (select count(*) from public.branch_direct_use_receipts) <> 1 then raise exception 'Branch Manager direct-use receipt scope incorrect'; end if;
 if (select count(*) from public.stock_transfers) <> 1 then raise exception 'Branch Manager transfer scope incorrect'; end if;
 if (select count(*) from public.stock_transfer_items) <> 1 then raise exception 'Branch Manager transfer item scope incorrect'; end if;
end $test$;

-- Operational Admin: read-only access across all outlets.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
do $test$
begin
 if (select count(*) from public.branch_inventory) <> 2 then raise exception 'Operational Admin inventory cross-branch read failed'; end if;
 if (select count(*) from public.inventory_movements) <> 2 then raise exception 'Operational Admin movement cross-branch read failed'; end if;
 if (select count(*) from public.daily_material_usage) <> 2 then raise exception 'Operational Admin material usage cross-branch read failed'; end if;
 if (select count(*) from public.daily_recipe_consumption) <> 2 then raise exception 'Operational Admin recipe cross-branch read failed'; end if;
 if (select count(*) from public.branch_direct_use_receipts) <> 2 then raise exception 'Operational Admin direct-use receipt cross-branch read failed'; end if;
 if (select count(*) from public.branch_direct_use_allocations) <> 2 then raise exception 'Operational Admin direct-use allocation cross-branch read failed'; end if;
 if (select count(*) from public.pos_transaction_ingredient_usage) <> 2 then raise exception 'Operational Admin ingredient usage cross-branch read failed'; end if;
 if (select count(*) from public.stock_transfers) <> 2 then raise exception 'Operational Admin transfer cross-branch read failed'; end if;
 if (select count(*) from public.stock_transfer_items) <> 2 then raise exception 'Operational Admin transfer item cross-branch read failed'; end if;
end $test$;

-- Owner retains global read access.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $test$
begin
 if (select count(*) from public.branch_inventory) <> 2 then raise exception 'Owner lost global inventory access'; end if;
 if (select count(*) from public.stock_transfers) <> 2 then raise exception 'Owner lost global transfer access'; end if;
end $test$;
reset role;

-- The broad legacy membership policies must no longer exist.
do $test$
declare v_count integer;
begin
 select count(*) into v_count
 from pg_policies
 where schemaname='public'
 and policyname in (
  'branch_inventory_read_member','inventory_movements_read_member',
  'daily_material_usage_read_member','recipe_consumption_read_scope',
  'direct_use_receipts_read_scope','branch_direct_use_allocations_read_scope',
  'pos_ingredient_usage_read_member','stock_transfers_read_scope',
  'stock_transfer_items_read_scope'
 );
 if v_count <> 0 then raise exception 'One or more broad stock membership policies remain'; end if;
end $test$;

select 'stock ledger read-scope tests passed' as result;
