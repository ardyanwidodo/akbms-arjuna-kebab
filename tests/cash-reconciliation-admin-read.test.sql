set role authenticated;

-- Operational Admin is read-only but must be able to inspect the cash reconciliation.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
do $test$
declare
  v_opening numeric;
  v_sales numeric;
  v_expenses numeric;
  v_expected numeric;
begin
  select opening_cash,cash_sales,approved_cash_expenses,expected_cash
  into v_opening,v_sales,v_expenses,v_expected
  from public.akbms_get_cash_reconciliation('87000000-0000-0000-0000-000000000001');

  if v_opening <> 0 then raise exception 'Opening cash must be 0 in fixture'; end if;
  if v_sales <> 100000 then raise exception 'Cash sales total mismatch'; end if;
  if v_expenses <> 10000 then raise exception 'Approved cash expense total mismatch'; end if;
  if v_expected <> 90000 then raise exception 'Expected cash reconciliation total mismatch'; end if;
end $test$;

-- Branch Manager may inspect only a session in their own branch.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $test$
begin
  perform * from public.akbms_get_cash_reconciliation('87000000-0000-0000-0000-000000000001');
end $test$;

-- Cashier has no cash-session read or reconciliation privilege.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
do $test$
begin
  perform * from public.akbms_get_cash_reconciliation('87000000-0000-0000-0000-000000000001');
  raise exception 'Cashier unexpectedly read cash reconciliation';
exception when others then
  if sqlerrm = 'Cashier unexpectedly read cash reconciliation' then raise; end if;
  if sqlerrm not like '%tidak memiliki akses%' and sqlerrm not like '%does not exist%' then raise; end if;
end $test$;

reset role;

do $test$
declare
  v_path text;
begin
  select array_to_string(proconfig,',') into v_path
  from pg_proc where oid='public.akbms_get_cash_reconciliation(uuid)'::regprocedure;
  if v_path not like '%search_path=%' then
    raise exception 'Cash reconciliation search_path is not configured';
  end if;
end $test$;

select 'cash reconciliation authorization tests passed' as result;
