-- Active employee can read their own profile, membership, schedule,
-- attendance, reference data, and attendance photo.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.profiles where id=auth.uid()) <> 1 then raise exception 'Active employee cannot read own profile'; end if;
 if (select count(*) from public.branch_memberships where user_id=auth.uid()) <> 1 then raise exception 'Active employee cannot read own membership'; end if;
 if (select count(*) from public.employee_schedules where employee_user_id=auth.uid()) <> 1 then raise exception 'Active employee cannot read own schedule'; end if;
 if (select count(*) from public.attendance_records where employee_user_id=auth.uid()) <> 1 then raise exception 'Active employee cannot read own attendance'; end if;
 if (select count(*) from public.products) <> 1 then raise exception 'Active employee cannot read reference products'; end if;
 if (select count(*) from storage.objects where name like auth.uid()::text || '/%') <> 1 then raise exception 'Active employee cannot read own attendance photo'; end if;
end;
$test$;
insert into storage.objects(bucket_id,name,owner_id)
values ('attendance-photos','00000000-0000-0000-0000-000000000001/new.jpg','00000000-0000-0000-0000-000000000001');
reset role;

-- Inactive employee with stale membership and an active-looking record cannot
-- read self-scoped data/reference rows or upload/read attendance photos.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.profiles where id=auth.uid()) <> 0 then raise exception 'Inactive user can read own profile'; end if;
 if (select count(*) from public.branch_memberships where user_id=auth.uid()) <> 0 then raise exception 'Inactive user can read own membership'; end if;
 if (select count(*) from public.employee_schedules where employee_user_id=auth.uid()) <> 0 then raise exception 'Inactive user can read own schedule'; end if;
 if (select count(*) from public.attendance_records where employee_user_id=auth.uid()) <> 0 then raise exception 'Inactive user can read own attendance'; end if;
 if (select count(*) from public.products) <> 0 then raise exception 'Inactive user can read reference products'; end if;
 if (select count(*) from storage.objects where name like auth.uid()::text || '/%') <> 0 then raise exception 'Inactive user can read own attendance photo'; end if;
 begin
  insert into storage.objects(bucket_id,name,owner_id)
  values ('attendance-photos',auth.uid()::text || '/blocked.jpg',auth.uid()::text);
  raise exception 'EXPECTED_INACTIVE_STORAGE_INSERT_DENIAL';
 exception when others then
  if sqlerrm = 'EXPECTED_INACTIVE_STORAGE_INSERT_DENIAL' then raise; end if;
  if sqlstate <> '42501' then raise; end if;
 end;
end;
$test$;
reset role;

-- Active profile linked to resigned employment is also denied.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.profiles where id=auth.uid()) <> 0 then raise exception 'Resigned user can read own profile'; end if;
 if (select count(*) from public.branch_memberships where user_id=auth.uid()) <> 0 then raise exception 'Resigned user can read own membership'; end if;
 if (select count(*) from public.employee_schedules where employee_user_id=auth.uid()) <> 0 then raise exception 'Resigned user can read own schedule'; end if;
 if (select count(*) from public.attendance_records where employee_user_id=auth.uid()) <> 0 then raise exception 'Resigned user can read own attendance'; end if;
 if (select count(*) from public.products) <> 0 then raise exception 'Resigned user can read reference products'; end if;
end;
$test$;
reset role;

-- Branch Manager sees branch data/photos, but not another branch.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.attendance_records) <> 3 then raise exception 'Branch Manager lost assigned-branch attendance read'; end if;
 if (select count(*) from public.profiles) <> 4 then raise exception 'Branch Manager profile scope changed'; end if;
 if (select count(*) from storage.objects where bucket_id='attendance-photos') <> 3 then raise exception 'Branch Manager lost assigned-branch photo read'; end if;
end;
$test$;
reset role;

-- Active unassigned account can read public reference data but no employee data.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
set role authenticated;
do $test$
begin
 if (select count(*) from public.products) <> 1 then raise exception 'Active unassigned account cannot read reference products'; end if;
 if (select count(*) from public.profiles where id=auth.uid()) <> 1 then raise exception 'Active unassigned account cannot read own profile'; end if;
 if (select count(*) from public.attendance_records) <> 0 then raise exception 'Active unassigned account can read attendance'; end if;
end;
$test$;
reset role;

-- Anonymous callers cannot invoke the wrapper.
do $test$
begin
 if has_function_privilege('anon','public.akbms_current_actor_is_active()','EXECUTE') then
  raise exception 'Anonymous access to actor-state wrapper unexpectedly granted';
 end if;
 if not has_function_privilege('authenticated','public.akbms_current_actor_is_active()','EXECUTE') then
  raise exception 'Authenticated actor-state wrapper execution missing';
 end if;
end;
$test$;

select 'active RLS and Storage policy tests passed' as result;
