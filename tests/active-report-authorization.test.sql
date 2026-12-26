-- Owner and Admin Pusat retain admin overview access.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
declare v jsonb;
begin
 v := public.akbms_admin_read_overview();
 if not (v ? 'employees' and v ? 'schedules' and v ? 'attendance'
         and v ? 'branch_stock' and v ? 'warehouse_stock' and v ? 'transfers') then
   raise exception 'Admin overview response contract changed';
 end if;
end;
$test$;
reset role;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
select public.akbms_admin_read_overview();
reset role;

-- Branch/global managers and Owner retain financial report scope.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
select public.akbms_get_financial_report(current_date,current_date,null);
reset role;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
select public.akbms_get_financial_report(current_date,current_date,null);
reset role;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
select public.akbms_get_financial_report(current_date,current_date,'10000000-0000-0000-0000-000000000001');
reset role;

-- Admin overview must reject inactive actors even with stale global membership.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_admin_read_overview();
  raise exception 'EXPECTED_INACTIVE_ADMIN_REJECTION';
 exception when others then
  if sqlerrm = 'EXPECTED_INACTIVE_ADMIN_REJECTION' then raise; end if;
  if sqlerrm not like 'Akun tidak aktif atau status kepegawaian tidak berlaku%' then raise; end if;
 end;
end;
$test$;
reset role;

-- A resigned manager with a stale branch membership cannot read financial reports.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_get_financial_report(current_date,current_date,'10000000-0000-0000-0000-000000000001');
  raise exception 'EXPECTED_RESIGNED_MANAGER_REJECTION';
 exception when others then
  if sqlerrm = 'EXPECTED_RESIGNED_MANAGER_REJECTION' then raise; end if;
  if sqlerrm not like 'Akun tidak aktif atau status kepegawaian tidak berlaku%' then raise; end if;
 end;
end;
$test$;
reset role;

-- Active employee is not authorized for admin overview or financial reports.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000007',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_admin_read_overview();
  raise exception 'EXPECTED_EMPLOYEE_ADMIN_OVERVIEW_REJECTION';
 exception when others then
  if sqlerrm = 'EXPECTED_EMPLOYEE_ADMIN_OVERVIEW_REJECTION' then raise; end if;
  if sqlerrm not like 'Akses hanya untuk Owner atau Admin pusat%' then raise; end if;
 end;
 begin
  perform public.akbms_get_financial_report(current_date,current_date,'10000000-0000-0000-0000-000000000001');
  raise exception 'EXPECTED_EMPLOYEE_FINANCIAL_REJECTION';
 exception when others then
  if sqlerrm = 'EXPECTED_EMPLOYEE_FINANCIAL_REJECTION' then raise; end if;
  if sqlerrm not like 'Laporan keuangan hanya dapat diakses Owner dan Manager%' then raise; end if;
 end;
end;
$test$;
reset role;

-- Anonymous callers cannot execute either reporting RPC.
do $test$
begin
 if has_function_privilege('anon','public.akbms_admin_read_overview()','EXECUTE')
    or has_function_privilege('anon','public.akbms_get_financial_report(date,date,uuid)','EXECUTE') then
   raise exception 'Anonymous reporting execution unexpectedly granted';
 end if;
end;
$test$;

select 'active reporting authorization tests passed' as result;
