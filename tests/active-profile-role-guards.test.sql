-- Owner keeps global administration and branch-management privileges.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
  if not public.is_owner() or not public.is_global_admin() then
    raise exception 'Active Owner lost global role semantics';
  end if;
  if public.is_global_manager() then raise exception 'Owner unexpectedly became global Manager'; end if;
  if not public.can_manage_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Owner cannot manage all branches';
  end if;
  if not public.is_branch_member('10000000-0000-0000-0000-000000000002')
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Owner global access semantics changed';
  end if;
end;
$test$;
reset role;

-- Central Admin retains global-admin and POS/read scope, but not branch management.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or not public.is_global_admin() then
    raise exception 'Central Admin role semantics changed';
  end if;
  if public.can_manage_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Central Admin unexpectedly gained branch-management scope';
  end if;
  if not public.is_branch_member('10000000-0000-0000-0000-000000000002')
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Central Admin global read/POS scope changed';
  end if;
end;
$test$;
reset role;

-- Global Manager keeps the same all-branch management semantics.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or not public.is_global_manager() then
    raise exception 'Global Manager role semantics changed';
  end if;
  if not public.can_manage_branch('10000000-0000-0000-0000-000000000002')
     or not public.is_branch_member('10000000-0000-0000-0000-000000000002')
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Global Manager lost all-branch scope';
  end if;
end;
$test$;
reset role;

-- Branch Manager is restricted to the assigned branch.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
do $test$
begin
  if not public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.can_manage_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Branch Manager branch scope changed';
  end if;
  if not public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000002') then
    raise exception 'Branch Manager membership scope changed';
  end if;
  if not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Branch Manager POS scope changed';
  end if;
end;
$test$;
reset role;

-- Employee retains POS only for the assigned branch, not management rights.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
set role authenticated;
do $test$
begin
  if public.can_manage_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Employee unexpectedly gained management rights';
  end if;
  if not public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or not public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000002') then
    raise exception 'Employee POS branch scope changed';
  end if;
end;
$test$;
reset role;

-- Inactive profile with a lingering branch-manager membership must fail closed.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or public.is_global_manager()
     or public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Inactive profile retained role-helper access';
  end if;
end;
$test$;
reset role;

-- Active profile linked to a resigned employee record must also fail closed.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000007',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or public.is_global_manager()
     or public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Non-active employment retained role-helper access';
  end if;
end;
$test$;
reset role;

-- Active but unassigned account and account without a profile have no role access.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000008',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or public.is_global_manager()
     or public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Unassigned account unexpectedly has role access';
  end if;
end;
$test$;
reset role;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or public.is_global_manager()
     or public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Account without a profile unexpectedly has role access';
  end if;
end;
$test$;
reset role;

-- No authenticated UID must always fail closed.
select set_config('request.jwt.claim.sub','',false);
set role authenticated;
do $test$
begin
  if public.is_owner() or public.is_global_admin() or public.is_global_manager()
     or public.can_manage_branch('10000000-0000-0000-0000-000000000001')
     or public.is_branch_member('10000000-0000-0000-0000-000000000001')
     or public.can_operate_pos_branch('10000000-0000-0000-0000-000000000001') then
    raise exception 'Anonymous context unexpectedly has role access';
  end if;
end;
$test$;
reset role;

-- Public API and private implementation grants remain narrow.
do $test$
declare
  v_private_oid oid;
begin
  if has_function_privilege('anon','public.is_owner()','EXECUTE')
     or has_function_privilege('anon','public.is_global_admin()','EXECUTE')
     or has_function_privilege('anon','public.is_global_manager()','EXECUTE')
     or has_function_privilege('anon','public.can_manage_branch(uuid)','EXECUTE')
     or has_function_privilege('anon','public.is_branch_member(uuid)','EXECUTE')
     or has_function_privilege('anon','public.can_operate_pos_branch(uuid)','EXECUTE') then
    raise exception 'Anonymous execution unexpectedly granted on role helpers';
  end if;
  if not has_function_privilege('authenticated','public.is_owner()','EXECUTE')
     or not has_function_privilege('authenticated','public.is_global_admin()','EXECUTE')
     or not has_function_privilege('authenticated','public.is_global_manager()','EXECUTE')
     or not has_function_privilege('authenticated','public.can_manage_branch(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.is_branch_member(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.can_operate_pos_branch(uuid)','EXECUTE') then
    raise exception 'Authenticated role lost intended role-helper execution';
  end if;

  select p.oid into v_private_oid
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='private' and p.proname='akbms_actor_is_active';
  if v_private_oid is null then raise exception 'Private actor predicate is missing'; end if;
  if has_function_privilege('anon',v_private_oid,'EXECUTE')
     or has_function_privilege('authenticated',v_private_oid,'EXECUTE')
     or has_function_privilege('service_role',v_private_oid,'EXECUTE') then
    raise exception 'Internal actor predicate is directly executable by API roles';
  end if;

  if not exists (
    select 1 from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname='akbms_actor_is_active'
      and p.proconfig @> array['search_path=""']
  ) then
    raise exception 'Private predicate search_path is not empty';
  end if;
end;
$test$;

select 'active-profile-role-guards tests passed' as result;
