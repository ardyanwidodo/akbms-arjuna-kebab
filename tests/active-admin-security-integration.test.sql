-- Final integrated behavior: active operational Admin can use POS globally.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000013',false);
set role authenticated;
do $test$
begin
  if not public.is_operational_admin() then
    raise exception 'Active operational Admin was not recognized';
  end if;
  if not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001')
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Active operational Admin cannot use POS at all active outlets';
  end if;
end;
$test$;
reset role;

-- An inactive Admin with a lingering global membership must fail closed.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000014',false);
set role authenticated;
do $test$
begin
  if public.is_operational_admin()
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Inactive operational Admin retained access';
  end if;
end;
$test$;
reset role;

-- Owner can assign the new global Admin role to an active linked employee.
set role service_role;
select public.akbms_apply_employee_assignment(
 '00000000-0000-0000-0000-000000000001',
 '30000000-0000-0000-0000-000000000005',
 null,
 'admin'
);
do $test$
begin
  if not exists (
    select 1 from public.branch_memberships
    where user_id='00000000-0000-0000-0000-000000000005'
      and branch_id is null and role='admin'
  ) then
    raise exception 'Owner Admin assignment did not create global Admin membership';
  end if;
  if (select branch_id from public.employee_records
      where id='30000000-0000-0000-0000-000000000005') is not null then
    raise exception 'Global Admin assignment did not clear employee branch';
  end if;
end;
$test$;

-- Global Manager may not assign the protected global Admin role.
do $test$
begin
  begin
    perform public.akbms_apply_employee_assignment(
      '00000000-0000-0000-0000-000000000002',
      '30000000-0000-0000-0000-000000000006',
      null,
      'admin'
    );
    raise exception 'EXPECTED_NON_OWNER_ADMIN_ASSIGNMENT_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_NON_OWNER_ADMIN_ASSIGNMENT_DENIAL' then raise; end if;
    if sqlerrm not like 'Hanya Owner yang dapat menetapkan Manager%' then raise; end if;
  end;
end;
$test$;

-- Inactive actor cannot use a stale Owner membership to assign anyone.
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

-- Active Owner cannot assign a target whose profile is inactive.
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

-- Assignment RPC remains service-role only.
do $test$
begin
  if has_function_privilege('authenticated','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE')
     or has_function_privilege('anon','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE')
     or not has_function_privilege('service_role','public.akbms_apply_employee_assignment(uuid,uuid,uuid,text)','EXECUTE') then
    raise exception 'Assignment RPC execution grants are not least-privilege';
  end if;
end;
$test$;
reset role;

-- Newly assigned Admin is recognized by the final active-gated helper.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
set role authenticated;
do $test$
begin
  if not public.is_operational_admin()
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Owner-assigned Admin did not receive expected active POS access';
  end if;
end;
$test$;
reset role;

select 'active Admin/security integration tests passed' as result;
