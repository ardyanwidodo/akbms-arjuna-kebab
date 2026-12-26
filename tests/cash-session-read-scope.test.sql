-- Two branch sessions allow global and branch-scope checks.
insert into public.cash_sessions(id,branch_id,opened_at,opening_cash,status,opened_by)
values
 ('87100000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000002',
  now()-interval '1 hour',0,'open','00000000-0000-0000-0000-000000000001');

set role authenticated;

-- Owner, Central Admin, global Manager, and operational Admin see all branches.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 2 then raise exception 'Owner should read all cash sessions'; end if;
end $test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000007',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 2 then raise exception 'Central Admin should read all cash sessions'; end if;
end $test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 2 then raise exception 'Global Manager should read all cash sessions'; end if;
end $test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 2 then raise exception 'Operational Admin should read all cash sessions'; end if;
end $test$;

-- Branch Manager sees only its assigned outlet.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 1 then raise exception 'Branch Manager must be limited to its assigned outlet'; end if;
 if exists (select 1 from public.cash_sessions where branch_id='10000000-0000-0000-0000-000000000002') then
  raise exception 'Branch Manager can see a different outlet cash session';
 end if;
end $test$;

-- Cashiers/employees are not allowed to read any cash session.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 0 then raise exception 'Cashier unexpectedly sees cash sessions'; end if;
end $test$;

-- Inactive accounts and resigned employees fail closed even with stale privileged memberships.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 0 then raise exception 'Inactive Owner unexpectedly sees cash sessions'; end if;
end $test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000008',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 0 then raise exception 'Resigned Owner unexpectedly sees cash sessions'; end if;
end $test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000014',false);
do $test$ begin
 if (select count(*) from public.cash_sessions) <> 0 then raise exception 'Inactive operational Admin unexpectedly sees cash sessions'; end if;
end $test$;

reset role;

-- Ensure the broad legacy policy has actually been removed.
do $test$
begin
 if exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='cash_sessions' and policyname='cash_session_read'
 ) then
  raise exception 'Legacy broad cash-session read policy still exists';
 end if;
 if not exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='cash_sessions'
    and policyname='cash_session_read_authorized_roles' and cmd='SELECT'
 ) then
  raise exception 'Authorized-role cash-session read policy is missing';
 end if;
end
$test$;

select 'cash session read-scope tests passed' as result;
