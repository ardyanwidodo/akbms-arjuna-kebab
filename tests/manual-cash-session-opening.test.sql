-- Authenticated clients cannot bypass the server-side opening RPC.
do $test$
begin
  if has_table_privilege('authenticated','public.cash_sessions','INSERT') then
    raise exception 'Authenticated still has direct INSERT on cash_sessions';
  end if;
  if has_function_privilege('anon','public.akbms_open_cash_session(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.akbms_open_cash_session(uuid)','EXECUTE') then
    raise exception 'Cash-session opening RPC grants are not least-privilege';
  end if;
end;
$test$;

-- Active branch manager can open a session; all metadata is server-derived.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $test$
declare v_id uuid; v_row public.cash_sessions%rowtype;
begin
  v_id := public.akbms_open_cash_session('10000000-0000-0000-0000-000000000001');
  select * into v_row from public.cash_sessions where id=v_id;
  if v_row.opened_by <> auth.uid()
     or v_row.opening_cash <> 0
     or v_row.status <> 'open'
     or v_row.opening_source <> 'manual'
     or v_row.opened_automatically is not false
     or v_row.opening_business_date is not null
     or v_row.closed_by is not null
     or v_row.closed_at is not null
     or v_row.expected_cash is not null
     or v_row.counted_cash is not null
     or v_row.variance is not null then
    raise exception 'Manual cash session contains invalid or client-controlled metadata';
  end if;

  begin
    perform public.akbms_open_cash_session('10000000-0000-0000-0000-000000000001');
    raise exception 'EXPECTED_DUPLICATE_OPEN_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_DUPLICATE_OPEN_DENIAL' then raise; end if;
    if sqlerrm not like 'Sesi kas outlet ini sudah terbuka%' then raise; end if;
  end;
end;
$test$;
reset role;

-- Inactive branch manager cannot use a stale membership.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_open_cash_session('10000000-0000-0000-0000-000000000001');
    raise exception 'EXPECTED_INACTIVE_ACTOR_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_INACTIVE_ACTOR_DENIAL' then raise; end if;
    if sqlerrm not like 'Akun tidak aktif%' then raise; end if;
  end;
end;
$test$;
reset role;

-- An active user without branch authority cannot open a session.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_open_cash_session('10000000-0000-0000-0000-000000000002');
    raise exception 'EXPECTED_SCOPE_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_SCOPE_DENIAL' then raise; end if;
    if sqlerrm not like 'Anda tidak memiliki hak membuka sesi kas%' then raise; end if;
  end;
end;
$test$;
reset role;

-- Owner retains authority to open another active branch.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
declare v_id uuid;
begin
  v_id := public.akbms_open_cash_session('10000000-0000-0000-0000-000000000002');
  if not exists(select 1 from public.cash_sessions where id=v_id and opened_by=auth.uid() and opening_cash=0) then
    raise exception 'Owner could not open the second branch session';
  end if;
end;
$test$;
reset role;

select 'secure manual cash-session opening tests passed' as result;
