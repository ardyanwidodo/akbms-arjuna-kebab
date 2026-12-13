-- Execute as authenticated branch manager for Outlet A.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role authenticated;

-- Atomic success: both dates are inserted in one RPC transaction.
select public.akbms_save_employee_schedules(
  '10000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000003',
  '[
    {"work_date":"2099-01-01","start_time":"09:00","end_time":"17:00","notes":"Pagi"},
    {"work_date":"2099-01-02","start_time":"09:00","end_time":"17:00","notes":"Pagi"}
  ]'::jsonb
);

do $test$
declare
  v_count integer;
begin
  select count(*) into v_count
  from public.employee_schedules
  where employee_user_id = '00000000-0000-0000-0000-000000000003';
  if v_count <> 2 then raise exception 'Expected 2 schedules after successful atomic save, got %', v_count; end if;
end;
$test$;

-- A batch containing one existing date must fail without inserting its new date.
do $test$
begin
  begin
    perform public.akbms_save_employee_schedules(
      '10000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000003',
      '[
        {"work_date":"2099-01-01","start_time":"10:00","end_time":"18:00"},
        {"work_date":"2099-01-03","start_time":"10:00","end_time":"18:00"}
      ]'::jsonb
    );
    raise exception 'EXPECTED_DUPLICATE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_DUPLICATE_REJECTION' then raise; end if;
  end;

  if (select count(*) from public.employee_schedules
      where employee_user_id = '00000000-0000-0000-0000-000000000003') <> 2 then
    raise exception 'Duplicate batch was not rolled back atomically';
  end if;
end;
$test$;

-- Branch manager A cannot manage Outlet B.
do $test$
begin
  begin
    perform public.akbms_save_employee_schedules(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000005',
      '[{"work_date":"2099-02-01","start_time":"09:00","end_time":"17:00"}]'::jsonb
    );
    raise exception 'EXPECTED_SCOPE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_SCOPE_REJECTION' then raise; end if;
  end;
end;
$test$;

-- A manager cannot schedule an employee whose employee record is inactive.
do $test$
begin
  begin
    perform public.akbms_save_employee_schedules(
      '10000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000004',
      '[{"work_date":"2099-03-01","start_time":"09:00","end_time":"17:00"}]'::jsonb
    );
    raise exception 'EXPECTED_INACTIVE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_INACTIVE_REJECTION' then raise; end if;
  end;
end;
$test$;

-- Linked employee edits update employee_records and profiles together.
select public.akbms_update_employee_master(
  (select id from public.employee_records where auth_user_id = '00000000-0000-0000-0000-000000000003'),
  'Employee A updated',
  '081234567890',
  'employee-a@example.test',
  'Senior Crew',
  '10000000-0000-0000-0000-000000000001',
  'active',
  'Updated in test'
);

do $test$
begin
  if not exists (
    select 1 from public.employee_records er
    join public.profiles p on p.id = er.auth_user_id
    where er.auth_user_id = '00000000-0000-0000-0000-000000000003'
      and er.full_name = 'Employee A updated'
      and p.full_name = 'Employee A updated'
      and er.phone = '081234567890'
      and p.phone = '081234567890'
  ) then
    raise exception 'Employee record and profile were not synchronized';
  end if;
end;
$test$;

-- A linked employee cannot be marked inactive through the general edit RPC.
do $test$
declare
  v_employee_id uuid;
begin
  select id into v_employee_id from public.employee_records
  where auth_user_id = '00000000-0000-0000-0000-000000000003';

  begin
    perform public.akbms_update_employee_master(
      v_employee_id, 'Employee A updated', '081234567890', 'employee-a@example.test',
      'Senior Crew', '10000000-0000-0000-0000-000000000001', 'inactive', 'Try to deactivate'
    );
    raise exception 'EXPECTED_LINKED_STATUS_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_LINKED_STATUS_REJECTION' then raise; end if;
  end;

  if not exists (
    select 1 from public.employee_records
    where id = v_employee_id and employment_status = 'active'
  ) then
    raise exception 'Linked employee status changed despite rejection';
  end if;
end;
$test$;

-- A mismatched login email and a linked branch reassignment must be rejected.
do $test$
declare
  v_employee_id uuid;
begin
  select id into v_employee_id from public.employee_records
  where auth_user_id = '00000000-0000-0000-0000-000000000003';

  begin
    perform public.akbms_update_employee_master(
      v_employee_id, 'Must Not Save', '081234567890', 'different@example.test',
      'Crew', '10000000-0000-0000-0000-000000000001', 'active', null
    );
    raise exception 'EXPECTED_EMAIL_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_EMAIL_REJECTION' then raise; end if;
  end;

  begin
    perform public.akbms_update_employee_master(
      v_employee_id, 'Must Not Move', '081234567890', 'employee-a@example.test',
      'Crew', '10000000-0000-0000-0000-000000000002', 'active', null
    );
    raise exception 'EXPECTED_BRANCH_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_BRANCH_REJECTION' then raise; end if;
  end;

  if not exists (
    select 1 from public.employee_records
    where id = v_employee_id
      and full_name = 'Employee A updated'
      and branch_id = '10000000-0000-0000-0000-000000000001'
  ) then
    raise exception 'Rejected employee update changed persisted data';
  end if;
end;
$test$;


-- Verify that client-side table writes cannot bypass the atomic RPCs.
do $test$
begin
  if has_table_privilege('authenticated','public.employee_schedules','INSERT')
     or has_column_privilege('authenticated','public.employee_schedules','work_date','INSERT') then
    raise exception 'Direct schedule INSERT must be revoked';
  end if;
  if has_table_privilege('authenticated','public.employee_schedules','UPDATE')
     or has_column_privilege('authenticated','public.employee_schedules','start_time','UPDATE') then
    raise exception 'Direct schedule UPDATE must be revoked';
  end if;
  if not has_table_privilege('authenticated','public.employee_schedules','DELETE') then
    raise exception 'Schedule DELETE must remain available for the current manager UI';
  end if;
  if has_table_privilege('authenticated','public.employee_records','UPDATE')
     or has_column_privilege('authenticated','public.employee_records','full_name','UPDATE') then
    raise exception 'Direct employee-record UPDATE must be revoked';
  end if;
  if not has_table_privilege('authenticated','public.employee_records','INSERT') then
    raise exception 'Direct INSERT for unlinked employee master records must remain available';
  end if;
end;
$test$;


-- Direct INSERT is retained only for unlinked employee master rows and must
-- attribute creation to the authenticated manager. Account linking remains
-- exclusively in the invitation/onboarding flow.
insert into public.employee_records(
  full_name, branch_id, employment_status, auth_user_id, created_by
) values (
  'New Unlinked Employee',
  '10000000-0000-0000-0000-000000000001',
  'active',
  null,
  auth.uid()
);

do $test$
begin
  begin
    insert into public.employee_records(
      full_name, branch_id, employment_status, auth_user_id, created_by
    ) values (
      'Spoofed Creator',
      '10000000-0000-0000-0000-000000000001',
      'active',
      null,
      '00000000-0000-0000-0000-000000000001'
    );
    raise exception 'EXPECTED_CREATOR_MISMATCH_REJECTION';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.employee_records(
      full_name, branch_id, employment_status, auth_user_id, created_by
    ) values (
      'Direct Linked Account',
      '10000000-0000-0000-0000-000000000001',
      'active',
      '00000000-0000-0000-0000-000000000003',
      auth.uid()
    );
    raise exception 'EXPECTED_DIRECT_LINK_REJECTION';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

-- The current manager page deletes a schedule directly; branch scope remains enforced.
do $test$
declare
  v_deleted integer;
begin
  delete from public.employee_schedules
  where employee_user_id='00000000-0000-0000-0000-000000000003'
    and work_date='2099-01-02';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 1 then
    raise exception 'Manager could not delete a schedule in the managed branch';
  end if;
end;
$test$;

reset role;
select 'schedule-profile-sync tests passed' as result;


-- Ordinary assignment rejects an inactive orphan profile without reactivating it.
do $test$
begin
  begin
    perform public.akbms_assign_employee(
      '00000000-0000-0000-0000-000000000007',
      'Inactive Orphan', '080000000007',
      '10000000-0000-0000-0000-000000000001', 'employee'
    );
    raise exception 'EXPECTED_INACTIVE_ASSIGNMENT_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_INACTIVE_ASSIGNMENT_REJECTION' then raise; end if;
  end;
  if (select is_active from public.profiles where id='00000000-0000-0000-0000-000000000007') is not false then
    raise exception 'Inactive profile was reactivated by ordinary assignment';
  end if;
  if exists (select 1 from public.branch_memberships where user_id='00000000-0000-0000-0000-000000000007') then
    raise exception 'Inactive profile received a branch membership';
  end if;
end;
$test$;

-- A genuinely new Auth user without a profile can be assigned.
select public.akbms_assign_employee(
  '00000000-0000-0000-0000-000000000008',
  'New Account', '080000000008',
  '10000000-0000-0000-0000-000000000001', 'employee'
);

do $test$
begin
  if not exists (
    select 1 from public.profiles
    where id='00000000-0000-0000-0000-000000000008' and is_active is true
  ) then raise exception 'New account profile was not created as active'; end if;
  if not exists (
    select 1 from public.branch_memberships
    where user_id='00000000-0000-0000-0000-000000000008'
      and branch_id='10000000-0000-0000-0000-000000000001' and role='employee'
  ) then raise exception 'New account membership was not created'; end if;
end;
$test$;

-- An existing active orphan profile may be assigned without changing its active flag.
select public.akbms_assign_employee(
  '00000000-0000-0000-0000-000000000009',
  'Active Orphan Assigned', '080000000009',
  '10000000-0000-0000-0000-000000000001', 'employee'
);

do $test$
begin
  if not exists (
    select 1 from public.profiles
    where id='00000000-0000-0000-0000-000000000009'
      and is_active is true and full_name='Active Orphan Assigned'
  ) then raise exception 'Existing active profile was not safely updated'; end if;
end;
$test$;


-- An inactive manager cannot use ordinary assignment privileges, even if a
-- stale branch-membership row remains. This models an old JWT after offboarding.
insert into public.branch_memberships(user_id, branch_id, role)
values (
  '00000000-0000-0000-0000-000000000007',
  '10000000-0000-0000-0000-000000000001',
  'branch_manager'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000007', false);
set role authenticated;

do $test$
begin
  begin
    perform public.akbms_assign_employee(
      '00000000-0000-0000-0000-000000000008',
      'Attempted by inactive manager', '080000000008',
      '10000000-0000-0000-0000-000000000001', 'employee'
    );
    raise exception 'EXPECTED_INACTIVE_ACTOR_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_INACTIVE_ACTOR_REJECTION' then raise; end if;
    if sqlerrm not like 'Akun Anda tidak aktif%' then raise; end if;
  end;
end;
$test$;

reset role;
