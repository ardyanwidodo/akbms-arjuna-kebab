-- The service-only global-admin predicate honors active profile/employment state.
set role service_role;
do $test$
begin
 if not public.akbms_is_global_admin('00000000-0000-0000-0000-000000000001') then raise exception 'Active Owner should be global admin'; end if;
 if not public.akbms_is_global_admin('00000000-0000-0000-0000-000000000007') then raise exception 'Active Central Admin should be global admin'; end if;
 if public.akbms_is_global_admin('00000000-0000-0000-0000-000000000004') then raise exception 'Inactive Owner was accepted'; end if;
 if public.akbms_is_global_admin('00000000-0000-0000-0000-000000000008') then raise exception 'Resigned Owner was accepted'; end if;
 if public.akbms_is_global_admin('00000000-0000-0000-0000-000000000010') then raise exception 'User without profile was accepted'; end if;
end;
$test$;

-- Active Owner may change assignment for an active linked employee.
select public.akbms_apply_employee_assignment(
 '00000000-0000-0000-0000-000000000001',
 '30000000-0000-0000-0000-000000000005',
 '10000000-0000-0000-0000-000000000002',
 'employee'
);
do $test$
begin
 if not exists(select 1 from public.branch_memberships
   where user_id='00000000-0000-0000-0000-000000000005'
     and branch_id='10000000-0000-0000-0000-000000000002' and role='employee') then
  raise exception 'Owner assignment did not update target membership';
 end if;
 if (select branch_id from public.employee_records where id='30000000-0000-0000-0000-000000000005')
   <> '10000000-0000-0000-0000-000000000002' then
  raise exception 'Owner assignment did not update employee branch';
 end if;
end;
$test$;

-- Inactive actor with a stale Owner membership is rejected.
do $test$
begin
 begin
  perform public.akbms_apply_employee_assignment(
   '00000000-0000-0000-0000-000000000004',
   '30000000-0000-0000-0000-000000000006',
   '10000000-0000-0000-0000-000000000001',
   'employee'
  );
  raise exception 'EXPECTED_INACTIVE_ACTOR_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_INACTIVE_ACTOR_DENIAL' then raise; end if;
  if sqlerrm not like 'Akun pemohon tidak aktif%' then raise; end if;
 end;
end;
$test$;

-- Active profile linked to a resigned record is also rejected as actor.
do $test$
begin
 begin
  perform public.akbms_apply_employee_assignment(
   '00000000-0000-0000-0000-000000000008',
   '30000000-0000-0000-0000-000000000006',
   '10000000-0000-0000-0000-000000000001',
   'employee'
  );
  raise exception 'EXPECTED_RESIGNED_ACTOR_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_RESIGNED_ACTOR_DENIAL' then raise; end if;
  if sqlerrm not like 'Akun pemohon tidak aktif%' then raise; end if;
 end;
end;
$test$;

-- A target profile that has been deactivated cannot receive a new assignment.
do $test$
begin
 begin
  perform public.akbms_apply_employee_assignment(
   '00000000-0000-0000-0000-000000000001',
   '30000000-0000-0000-0000-000000000009',
   '10000000-0000-0000-0000-000000000001',
   'employee'
  );
  raise exception 'EXPECTED_INACTIVE_TARGET_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_INACTIVE_TARGET_DENIAL' then raise; end if;
  if sqlerrm not like 'Profil akun karyawan tidak aktif%' then raise; end if;
 end;
end;
$test$;

-- Owner can link a genuinely new Auth account with no profile.
select public.akbms_link_employee_account_atomic(
 '00000000-0000-0000-0000-000000000001',
 '30000000-0000-0000-0000-000000000013',
 '00000000-0000-0000-0000-000000000010',
 '10000000-0000-0000-0000-000000000001',
 'employee'
);
do $test$
begin
 if not exists(select 1 from public.profiles where id='00000000-0000-0000-0000-000000000010' and is_active is true) then
  raise exception 'New account profile was not created active';
 end if;
 if not exists(select 1 from public.branch_memberships where user_id='00000000-0000-0000-0000-000000000010' and role='employee') then
  raise exception 'New account membership was not created';
 end if;
end;
$test$;

-- Owner can link an existing active orphan profile without changing its state.
select public.akbms_link_employee_account_atomic(
 '00000000-0000-0000-0000-000000000001',
 '30000000-0000-0000-0000-000000000015',
 '00000000-0000-0000-0000-000000000012',
 '10000000-0000-0000-0000-000000000001',
 'employee'
);
do $test$
begin
 if (select is_active from public.profiles where id='00000000-0000-0000-0000-000000000012') is not true then
  raise exception 'Active orphan profile changed state';
 end if;
end;
$test$;

-- Linking an existing inactive profile is rejected, never reactivated.
do $test$
begin
 begin
  perform public.akbms_link_employee_account_atomic(
   '00000000-0000-0000-0000-000000000001',
   '30000000-0000-0000-0000-000000000014',
   '00000000-0000-0000-0000-000000000011',
   '10000000-0000-0000-0000-000000000001',
   'employee'
  );
  raise exception 'EXPECTED_INACTIVE_LINK_TARGET_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_INACTIVE_LINK_TARGET_DENIAL' then raise; end if;
  if sqlerrm not like 'Akun ini sudah dinonaktifkan%' then raise; end if;
 end;
end;
$test$;

-- Service-only RPCs remain unavailable to authenticated and anon clients.
do $test$
begin
 if has_function_privilege('authenticated','public.akbms_is_global_admin(uuid)','EXECUTE')
    or has_function_privilege('anon','public.akbms_is_global_admin(uuid)','EXECUTE')
    or not has_function_privilege('service_role','public.akbms_is_global_admin(uuid)','EXECUTE') then
  raise exception 'akbms_is_global_admin grants changed';
 end if;
 if has_function_privilege('authenticated','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE')
    or has_function_privilege('anon','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE')
    or not has_function_privilege('service_role','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE') then
  raise exception 'akbms_apply_employee_assignment grants changed';
 end if;
 if has_function_privilege('authenticated','public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text)','EXECUTE')
    or has_function_privilege('anon','public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text)','EXECUTE')
    or not has_function_privilege('service_role','public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text)','EXECUTE') then
  raise exception 'akbms_link_employee_account_atomic grants changed';
 end if;
end;
$test$;

reset role;
select 'active service-role assignment guard tests passed' as result;
