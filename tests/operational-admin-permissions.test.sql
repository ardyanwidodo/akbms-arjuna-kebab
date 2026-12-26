create or replace function public.test_expect_admin_stock_movement_denied(
 p_product_id uuid, p_movement_type text, p_expected_fragment text
) returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_error text;
begin
 begin
  perform public.akbms_adjust_warehouse_stock(p_product_id,p_movement_type,1,'uji penolakan');
 exception when others then
  v_error := sqlerrm;
 end;
 if v_error is null then raise exception 'Expected Admin stock mutation to be denied: %',p_movement_type; end if;
 if position(p_expected_fragment in v_error)=0 then
  raise exception 'Unexpected stock RPC error for %: %',p_movement_type,v_error;
 end if;
end;
$function$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
set role authenticated;

-- Admin retains only POS permission and read access, not branch-management membership.
do $test$
begin
 if not public.is_operational_admin() then raise exception 'Operational Admin role not detected'; end if;
 if public.is_owner() or public.is_global_admin() or public.is_global_manager() then
  raise exception 'Operational Admin inherited a protected global role';
 end if;
 if public.is_branch_member('10000000-0000-0000-0000-000000000001')
    or public.can_manage_branch('10000000-0000-0000-0000-000000000001') then
  raise exception 'Operational Admin inherited branch-member or branch-manager mutation scope';
 end if;
 if not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001')
    or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
  raise exception 'Operational Admin lost global POS access';
 end if;
 if (select count(*) from public.branches) <> 2 then raise exception 'Admin cannot read all active branches'; end if;
 if (select count(*) from public.employee_records) = 0 then raise exception 'Admin cannot read employee data'; end if;
 if (select count(*) from public.employee_schedules) <> 1 then raise exception 'Admin cannot read schedules'; end if;
 if (select count(*) from public.attendance_records) <> 1 then raise exception 'Admin cannot read attendance'; end if;
 if (select count(*) from public.employee_pay_settings) <> 1 then raise exception 'Admin cannot read employee pay settings'; end if;
 if (select count(*) from public.payroll_runs) <> 1 or (select count(*) from public.payroll_items) <> 1 then
  raise exception 'Admin cannot read payroll records';
 end if;
 if (select count(*) from public.branch_inventory) <> 1
    or (select count(*) from public.inventory_movements) <> 1 then
  raise exception 'Admin cannot read branch stock and movement records';
 end if;
 if (select count(*) from public.daily_material_usage) <> 1
    or (select count(*) from public.daily_recipe_consumption) <> 1 then
  raise exception 'Admin cannot read material usage records';
 end if;
 if (select count(*) from public.branch_direct_use_receipts) <> 1
    or (select count(*) from public.branch_direct_use_allocations) <> 1 then
  raise exception 'Admin cannot read direct-use stock records';
 end if;
 if (select count(*) from public.stock_transfers) <> 1
    or (select count(*) from public.stock_transfer_items) <> 1 then
  raise exception 'Admin cannot read stock distribution records';
 end if;
 if (select count(*) from public.warehouse_inventory) <> 1
    or (select count(*) from public.warehouse_movements) <> 1 then
  raise exception 'Admin cannot read warehouse stock records';
 end if;
 if (select count(*) from public.pos_transactions) <> 1
    or (select count(*) from public.pos_transaction_items) <> 1
    or (select count(*) from public.pos_transaction_item_addons) <> 1
    or (select count(*) from public.pos_transaction_ingredient_usage) <> 1 then
  raise exception 'Admin cannot read POS transaction details';
 end if;
 if (select count(*) from public.daily_sales) <> 1
    or (select count(*) from public.daily_sales_items) <> 1 then
  raise exception 'Admin cannot read submitted daily sales';
 end if;
 if (select count(*) from public.operational_expenses) <> 2
    or (select count(*) from public.cash_sessions) <> 1 then
  raise exception 'Admin cannot read outlet expenses or cash sessions';
 end if;
end;
$test$;

-- Admin may inspect direct-use stock and the central warehouse ledger.
do $test$
declare
 v_stock record;
 v_ledger record;
 v_cash record;
begin
 select * into v_stock
 from public.akbms_get_branch_direct_use_stock('10000000-0000-0000-0000-000000000001');
 if v_stock.quantity_available <> 0.75 then
  raise exception 'Admin direct-use stock summary returned an incorrect quantity';
 end if;

 select * into v_ledger from public.akbms_get_warehouse_ledger_balances()
 where product_id='70000000-0000-0000-0000-000000000001';
 if v_ledger.ledger_quantity <> 2 or v_ledger.unknown_movement_count <> 0 then
  raise exception 'Admin warehouse ledger summary is incorrect';
 end if;

 select * into v_cash from public.akbms_get_cash_reconciliation('87000000-0000-0000-0000-000000000001');
 if v_cash.opening_cash <> 0 or v_cash.cash_sales <> 100000
    or v_cash.approved_cash_expenses <> 10000 or v_cash.expected_cash <> 90000 then
  raise exception 'Admin cash reconciliation view returned incorrect totals';
 end if;
end;
$test$;

-- The one permitted warehouse exception: receipt of ingredient stock.
select public.akbms_adjust_warehouse_stock(
 '70000000-0000-0000-0000-000000000001','receipt',3,'Penerimaan supplier uji'
);
select public.test_expect_admin_stock_movement_denied(
 '70000000-0000-0000-0000-000000000001','opening','Admin hanya boleh mencatat barang masuk'
);
select public.test_expect_admin_stock_movement_denied(
 '70000000-0000-0000-0000-000000000001','adjustment_in','Admin hanya boleh mencatat barang masuk'
);
select public.test_expect_admin_stock_movement_denied(
 '70000000-0000-0000-0000-000000000001','adjustment_out','Admin hanya boleh mencatat barang masuk'
);
select public.test_expect_admin_stock_movement_denied(
 '70000000-0000-0000-0000-000000000002','receipt','Produk bahan baku tidak ditemukan atau tidak aktif'
);
reset role;

-- The successful receipt creates exactly one ledger row and updates inventory.
do $test$
begin
 if (select quantity from public.warehouse_inventory
     where product_id='70000000-0000-0000-0000-000000000001') <> 5 then
  raise exception 'Admin warehouse receipt did not add the expected quantity';
 end if;
 if (select count(*) from public.warehouse_movements
     where movement_type='receipt' and notes='Penerimaan supplier uji') <> 1 then
  raise exception 'Admin warehouse receipt did not create a single ledger movement';
 end if;
end;
$test$;

-- Admin can view the pending expense but must not approve or reject it.
do $test$
declare v_error text;
begin
 begin
  perform public.akbms_review_operational_expense(
   '86000000-0000-0000-0000-000000000002','approved',null
  );
 exception when others then v_error := sqlerrm;
 end;
 if v_error is null or position('tidak memiliki hak meninjau' in lower(v_error))=0 then
  raise exception 'Operational Admin must not review expenses; got: %',v_error;
 end if;
 if (select status from public.operational_expenses
     where id='86000000-0000-0000-0000-000000000002') <> 'pending' then
  raise exception 'Operational Admin changed the pending expense status';
 end if;
end
$test$;

-- Admin cannot bypass the read-only policies with direct table writes.
set role authenticated;
do $test$
declare v_rows integer;
begin
 begin
  insert into public.warehouse_inventory(product_id,quantity)
  values ('90000000-0000-0000-0000-000000000001',99);
  raise exception 'EXPECTED_ADMIN_WAREHOUSE_INSERT_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_ADMIN_WAREHOUSE_INSERT_DENIAL' then raise; end if;
  if sqlstate <> '42501' then raise; end if;
 end;

 begin
  insert into public.operational_expenses(
   id,branch_id,expense_date,category,description,amount,status,created_by
  ) values (
   '91000000-0000-0000-0000-000000000001',
   '10000000-0000-0000-0000-000000000001',
   current_date,'Tes','Tidak boleh',1,'pending',auth.uid()
  );
  raise exception 'EXPECTED_ADMIN_EXPENSE_INSERT_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_ADMIN_EXPENSE_INSERT_DENIAL' then raise; end if;
  if sqlstate <> '42501' then raise; end if;
 end;

 update public.branch_inventory set quantity=999
 where branch_id='10000000-0000-0000-0000-000000000001'
   and product_id='70000000-0000-0000-0000-000000000001';
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Admin unexpectedly updated branch inventory'; end if;

 delete from public.stock_transfers
 where id='7c000000-0000-0000-0000-000000000001';
 get diagnostics v_rows = row_count;
 if v_rows <> 0 then raise exception 'Admin unexpectedly deleted a stock transfer'; end if;
end;
$test$;
reset role;

-- The assigned Branch Manager can review the same pending expense.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
select public.akbms_review_operational_expense(
 '86000000-0000-0000-0000-000000000002','approved',null
);
reset role;

do $test$
begin
 if (select status from public.operational_expenses
     where id='86000000-0000-0000-0000-000000000002') <> 'approved' then
  raise exception 'Branch Manager could not approve expense in own branch';
 end if;
 if (select approved_by from public.operational_expenses
     where id='86000000-0000-0000-0000-000000000002') <> '00000000-0000-0000-0000-000000000003' then
  raise exception 'Expense reviewer identity was not recorded correctly';
 end if;
end
$test$;

do $test$
begin
 if (select quantity from public.branch_inventory
     where branch_id='10000000-0000-0000-0000-000000000001'
       and product_id='70000000-0000-0000-0000-000000000001') <> 8 then
  raise exception 'Read-only Admin test changed branch stock';
 end if;
 if (select count(*) from public.stock_transfers) <> 1 then
  raise exception 'Read-only Admin test changed stock transfer history';
 end if;
 if (select count(*) from public.operational_expenses) <> 2 then
  raise exception 'Read-only Admin test wrote an expense';
 end if;
end;
$test$;

-- Private actor-state helpers remain private; only the public Admin predicate is callable.
do $test$
begin
 if has_function_privilege('authenticated','private.akbms_actor_is_active()','EXECUTE')
    or has_function_privilege('anon','private.akbms_actor_is_active()','EXECUTE') then
  raise exception 'Authenticated/anonymous execution was granted on internal actor helper';
 end if;
 if not has_function_privilege('authenticated','public.is_operational_admin()','EXECUTE') then
  raise exception 'Authenticated role cannot evaluate operational Admin status';
 end if;
end;
$test$;

select 'operational Admin read-only and warehouse receipt tests passed' as result;
