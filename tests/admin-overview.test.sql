select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;

-- Owner receives the complete monitoring data required by the page, without unused sensitive identifiers.
do $test$
declare
  v_result jsonb;
begin
  v_result := public.akbms_admin_read_overview();

  if jsonb_typeof(v_result->'employees') <> 'array'
     or jsonb_typeof(v_result->'schedules') <> 'array'
     or jsonb_typeof(v_result->'attendance') <> 'array'
     or jsonb_typeof(v_result->'branch_stock') <> 'array'
     or jsonb_typeof(v_result->'warehouse_stock') <> 'array'
     or jsonb_typeof(v_result->'transfers') <> 'array' then
    raise exception 'Monitoring overview is missing one or more data sections';
  end if;

  if exists(select 1 from jsonb_array_elements(v_result->'employees') as t(value)
            where t.value ? 'id' or t.value ? 'auth_user_id' or t.value ? 'branch_code') then
    raise exception 'Employee payload contains an unused identifier';
  end if;
  if exists(select 1 from jsonb_array_elements(v_result->'schedules') as t(value)
            where t.value ? 'id' or t.value ? 'branch_code') then
    raise exception 'Schedule payload contains an unused identifier';
  end if;
  if exists(select 1 from jsonb_array_elements(v_result->'attendance') as t(value)
            where t.value ? 'id' or t.value ? 'latitude' or t.value ? 'longitude' or t.value ? 'branch_code') then
    raise exception 'Attendance payload contains exact GPS or unused identifiers';
  end if;
  if exists(select 1 from jsonb_array_elements(v_result->'branch_stock') as t(value)
            where t.value ? 'branch_code') then
    raise exception 'Branch stock payload contains unused branch code';
  end if;
  if exists(select 1 from jsonb_array_elements(v_result->'transfers') as t(value)
            where t.value ? 'id' or t.value ? 'return_notes' or t.value ? 'branch_code') then
    raise exception 'Transfer payload contains unused fields';
  end if;
  if (v_result->'attendance'->0->>'location_accuracy_m')::numeric <> 8.5 then
    raise exception 'Displayed attendance accuracy was not preserved';
  end if;
end;
$test$;

-- Admin Pusat is also authorized.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
select public.akbms_admin_read_overview();

-- Branch manager and employee must not access the global overview.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $test$
begin
  begin
    perform public.akbms_admin_read_overview();
    raise exception 'EXPECTED_MANAGER_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_MANAGER_REJECTION' then raise; end if;
  end;
end;
$test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
do $test$
begin
  begin
    perform public.akbms_admin_read_overview();
    raise exception 'EXPECTED_EMPLOYEE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_EMPLOYEE_REJECTION' then raise; end if;
  end;
end;
$test$;

select set_config('request.jwt.claim.sub','',false);
do $test$
begin
  begin
    perform public.akbms_admin_read_overview();
    raise exception 'EXPECTED_ANON_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_ANON_REJECTION' then raise; end if;
  end;
end;
$test$;

reset role;
select 'admin-overview tests passed' as result;
