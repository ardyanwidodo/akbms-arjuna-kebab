-- Regression tests for SECURITY DEFINER stock and financial-report RPCs.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
set role authenticated;
do $test$
declare v_error text;
begin
  begin
    perform * from public.akbms_get_branch_direct_use_stock(
      '10000000-0000-0000-0000-000000000001'
    );
  exception when others then v_error := sqlerrm;
  end;
  if v_error is null or position('tidak memiliki akses ke stok' in lower(v_error))=0 then
    raise exception 'Cashier must be denied the SECURITY DEFINER direct-use stock RPC; got: %',v_error;
  end if;
end
$test$;

-- Operational Admin keeps cross-branch read-only stock-summary access.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
do $test$
declare v_stock record;
begin
  select * into v_stock from public.akbms_get_branch_direct_use_stock(
    '10000000-0000-0000-0000-000000000001'
  );
  if v_stock.quantity_available <> 0.75 then
    raise exception 'Operational Admin direct-use stock summary changed unexpectedly';
  end if;
end
$test$;

-- Branch Manager retains only the assigned branch's stock summary.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $test$
declare v_stock record; v_error text;
begin
  select * into v_stock from public.akbms_get_branch_direct_use_stock(
    '10000000-0000-0000-0000-000000000001'
  );
  if v_stock.quantity_available <> 0.75 then
    raise exception 'Branch Manager lost own-branch stock summary';
  end if;
  begin
    perform * from public.akbms_get_branch_direct_use_stock(
      '10000000-0000-0000-0000-000000000002'
    );
  exception when others then v_error := sqlerrm;
  end;
  if v_error is null then raise exception 'Branch Manager read another branch stock summary'; end if;
end
$test$;

-- Inactive Owner must be rejected before any financial report view is accessed.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
do $test$
declare v_error text;
begin
  begin
    perform public.akbms_get_financial_report(current_date,current_date,null);
  exception when others then v_error := sqlerrm;
  end;
  if v_error is null or position('Akun tidak aktif' in v_error)=0 then
    raise exception 'Inactive Owner must be denied by financial-report RPC; got: %',v_error;
  end if;
end
$test$;
reset role;

do $test$
begin
  if not has_function_privilege('authenticated',
    'public.akbms_get_branch_direct_use_stock(uuid)','EXECUTE') then
    raise exception 'Authenticated role lost stock summary RPC execution';
  end if;
  if has_function_privilege('anon',
    'public.akbms_get_branch_direct_use_stock(uuid)','EXECUTE') then
    raise exception 'Anonymous execution remains on stock summary RPC';
  end if;
end
$test$;

select 'stock-summary and financial-report active-actor tests passed' as result;
