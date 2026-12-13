-- Owner can atomically offboard a linked employee.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
declare v jsonb; v_audit uuid;
begin
 v := public.akbms_offboard_employee(
   '30000000-0000-0000-0000-000000000002',
   'Resignasi sesuai keputusan Owner',
   '90000000-0000-0000-0000-000000000001'
 );
 if (v->>'success')::boolean is not true or (v->>'already_offboarded')::boolean is not false then
   raise exception 'First offboarding result unexpected: %',v;
 end if;
 v_audit := (v->>'audit_id')::uuid;
 if (select employment_status from public.employee_records where id='30000000-0000-0000-0000-000000000002') <> 'resigned' then
   raise exception 'Employee record was not resigned';
 end if;
 if (select is_active from public.profiles where id='00000000-0000-0000-0000-000000000002') is not false then
   raise exception 'Target profile remains active';
 end if;
 if exists(select 1 from public.branch_memberships where user_id='00000000-0000-0000-0000-000000000002') then
   raise exception 'Target branch memberships were not removed';
 end if;
 if exists(select 1 from public.employee_invitations where invited_auth_user_id='00000000-0000-0000-0000-000000000002' and status='pending') then
   raise exception 'Target pending invitations were not revoked';
 end if;
 if not exists(select 1 from public.employee_invitations where invited_auth_user_id='00000000-0000-0000-0000-000000000002' and status='revoked' and expires_at<=now()) then
   raise exception 'Invitation expiry was not forced';
 end if;
 if not exists(select 1 from public.employee_access_audit where id=v_audit and action='offboard'
   and created_by=auth.uid() and target_auth_user_id='00000000-0000-0000-0000-000000000002'
   and reason='Resignasi sesuai keputusan Owner'
   and branch_role_snapshot @> '[{"role":"employee"}]'::jsonb) then
   raise exception 'Immutable audit event missing or incomplete';
 end if;

 -- Same request ID is idempotent and does not duplicate audit rows.
 v := public.akbms_offboard_employee(
   '30000000-0000-0000-0000-000000000002',
   'Resignasi sesuai keputusan Owner',
   '90000000-0000-0000-0000-000000000001'
 );
 if (v->>'already_offboarded')::boolean is not true or (v->>'audit_id')::uuid <> v_audit then
   raise exception 'Idempotent retry did not return original audit event';
 end if;
 if (select count(*) from public.employee_access_audit where target_employee_id='30000000-0000-0000-0000-000000000002') <> 1 then
   raise exception 'Duplicate audit event created on retry';
 end if;

 -- A new request after completion returns safely and does not add another event.
 v := public.akbms_offboard_employee(
   '30000000-0000-0000-0000-000000000002',
   'Retry after completion',
   '90000000-0000-0000-0000-000000000002'
 );
 if (v->>'already_offboarded')::boolean is not true then
   raise exception 'Already-offboarded retry was not recognized';
 end if;
end;
$test$;
reset role;

-- Manager cannot offboard even an unlinked employee record.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_offboard_employee('30000000-0000-0000-0000-000000000006','test','90000000-0000-0000-0000-000000000003');
  raise exception 'EXPECTED_MANAGER_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_MANAGER_DENIAL' then raise; end if;
  if sqlerrm not like 'Hanya Owner aktif%' then raise; end if;
 end;
 if (select employment_status from public.employee_records where id='30000000-0000-0000-0000-000000000006') <> 'active' then
  raise exception 'Manager changed employee record';
 end if;
end;
$test$;
reset role;

-- Inactive Owner with a stale Owner membership is denied.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_offboard_employee('30000000-0000-0000-0000-000000000006','test','90000000-0000-0000-0000-000000000004');
  raise exception 'EXPECTED_INACTIVE_OWNER_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_INACTIVE_OWNER_DENIAL' then raise; end if;
  if sqlerrm not like 'Hanya Owner aktif%' then raise; end if;
 end;
end;
$test$;
reset role;

-- Owner cannot offboard an account that itself holds the global Owner role.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
 begin
  perform public.akbms_offboard_employee('30000000-0000-0000-0000-000000000005','test','90000000-0000-0000-0000-000000000005');
  raise exception 'EXPECTED_OWNER_TARGET_DENIAL';
 exception when others then
  if sqlerrm='EXPECTED_OWNER_TARGET_DENIAL' then raise; end if;
  if sqlerrm not like 'Akun Owner tidak dapat dinonaktifkan%' then raise; end if;
 end;
 if (select is_active from public.profiles where id='00000000-0000-0000-0000-000000000005') is not true then
  raise exception 'Owner target profile was changed';
 end if;
end;
$test$;

-- Owner may offboard an unlinked employee record without deleting it.
do $test$
declare v jsonb;
begin
 v := public.akbms_offboard_employee(
   '30000000-0000-0000-0000-000000000006',
   'Pekerjaan berakhir sebelum akun dibuat',
   '90000000-0000-0000-0000-000000000006'
 );
 if (v->>'success')::boolean is not true then raise exception 'Unlinked employee offboarding failed'; end if;
 if (select employment_status from public.employee_records where id='30000000-0000-0000-0000-000000000006') <> 'resigned' then
  raise exception 'Unlinked employee record was deleted or not resigned';
 end if;
end;
$test$;
reset role;

-- Only Owner can read the audit table; no authenticated direct write access.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.employee_access_audit) <> 2 then
  raise exception 'Owner cannot read audit history';
 end if;
 if has_table_privilege('authenticated','public.employee_access_audit','INSERT')
    or has_table_privilege('authenticated','public.employee_access_audit','UPDATE')
    or has_table_privilege('authenticated','public.employee_access_audit','DELETE') then
  raise exception 'Authenticated direct audit mutation privilege exists';
 end if;
 if has_function_privilege('anon','public.akbms_offboard_employee(uuid,text,uuid)','EXECUTE') then
  raise exception 'Anonymous offboarding execution unexpectedly granted';
 end if;
end;
$test$;
reset role;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.employee_access_audit) <> 0 then
  raise exception 'Manager can read Owner audit history';
 end if;
end;
$test$;
reset role;

select 'transactional employee offboarding tests passed' as result;
