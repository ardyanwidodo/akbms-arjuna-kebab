-- Fail closed when the current Auth user has no active AKBMS profile or
-- has a linked employee record that is not actively employed.
-- This migration preserves role semantics for active accounts while making
-- all six shared authorization helpers honor the same account-state gate.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create or replace function private.akbms_actor_is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
    and exists (
      select 1
      from public.profiles p
      where p.id = auth.uid()
        and p.is_active is true
    )
    and not exists (
      select 1
      from public.employee_records er
      where er.auth_user_id = auth.uid()
        and er.employment_status <> 'active'
    );
$function$;

revoke all on function private.akbms_actor_is_active()
  from public, anon, authenticated, service_role;


create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id is null
        and bm.role = 'owner'
    );
$function$;

create or replace function public.is_global_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id is null
        and bm.role in ('owner', 'central_admin')
    );
$function$;

create or replace function public.is_global_manager()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = auth.uid()
        and bm.branch_id is null
        and bm.role = 'branch_manager'
    );
$function$;

create or replace function public.can_manage_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and (
      public.is_owner()
      or public.is_global_manager()
      or exists (
        select 1
        from public.branch_memberships bm
        where bm.user_id = auth.uid()
          and bm.branch_id = target_branch
          and bm.role = 'branch_manager'
      )
    );
$function$;

create or replace function public.is_branch_member(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and (
      public.is_global_admin()
      or public.is_global_manager()
      or exists (
        select 1
        from public.branch_memberships bm
        where bm.user_id = auth.uid()
          and bm.branch_id = target_branch
      )
    );
$function$;

create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active()
    and (
      public.is_global_admin()
      or public.can_manage_branch(target_branch)
      or exists (
        select 1
        from public.branch_memberships bm
        where bm.user_id = auth.uid()
          and bm.branch_id = target_branch
          and bm.role = 'employee'
      )
    );
$function$;

-- Preserve the existing intended API: authenticated may call these six
-- authorization helpers, while anonymous/public callers may not.
revoke all on function public.is_owner() from public, anon;
revoke all on function public.is_global_admin() from public, anon;
revoke all on function public.is_global_manager() from public, anon;
revoke all on function public.can_manage_branch(uuid) from public, anon;
revoke all on function public.is_branch_member(uuid) from public, anon;
revoke all on function public.can_operate_pos_branch(uuid) from public, anon;

grant execute on function public.is_owner() to authenticated;
grant execute on function public.is_global_admin() to authenticated;
grant execute on function public.is_global_manager() to authenticated;
grant execute on function public.can_manage_branch(uuid) to authenticated;
grant execute on function public.is_branch_member(uuid) to authenticated;
grant execute on function public.can_operate_pos_branch(uuid) to authenticated;
