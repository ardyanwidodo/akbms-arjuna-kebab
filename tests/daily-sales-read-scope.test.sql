set role authenticated;

do $test$
declare
  v_count integer;
begin
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 2 then raise exception 'Owner must read all daily sales rows'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 2 then raise exception 'Central Admin must read all daily sales rows'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 2 then raise exception 'Global Manager must read all daily sales rows'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 2 then raise exception 'Operational Admin must read all daily sales rows'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 1 then raise exception 'Branch Manager must read only assigned branch sales'; end if;
  select count(*) into v_count from public.daily_sales_items;
  if v_count <> 1 then raise exception 'Branch Manager must read only assigned branch sales items'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
  select count(*) into v_count from public.daily_sales;
  if v_count <> 0 then raise exception 'Cashier must not read daily sales management reports'; end if;
  select count(*) into v_count from public.daily_sales_items;
  if v_count <> 0 then raise exception 'Cashier must not read daily sales items'; end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
  update public.profiles set is_active=false where id=auth.uid();
  select count(*) into v_count from public.daily_sales;
  if v_count <> 0 then raise exception 'Inactive cashier must not read daily sales'; end if;
end;
$test$;

reset role;
select 'Daily sales visibility is restricted to authorized management roles' as result;
