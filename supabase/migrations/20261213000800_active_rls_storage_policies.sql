-- Gate self-scoped table and attendance-photo access on active actor state.
-- Depends on private.akbms_actor_is_active() and the six hardened role helpers
-- from migration 00500.

create or replace function public.akbms_current_actor_is_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select private.akbms_actor_is_active();
$function$;

revoke all on function public.akbms_current_actor_is_active()
  from public, anon, authenticated, service_role;
grant execute on function public.akbms_current_actor_is_active()
  to authenticated;


-- Self-read branches are explicitly active-gated. Manager/admin branches
-- continue to use the role helpers, which independently enforce active state.
drop policy if exists attendance_read on public.attendance_records;
create policy attendance_read
  on public.attendance_records
  for select to authenticated
  using (
    public.akbms_current_actor_is_active()
    and (
      public.is_global_admin()
      or public.can_manage_branch(branch_id)
      or employee_user_id = auth.uid()
    )
  );

drop policy if exists membership_read on public.branch_memberships;
create policy membership_read
  on public.branch_memberships
  for select to authenticated
  using (
    public.akbms_current_actor_is_active()
    and (
      user_id = auth.uid()
      or public.is_global_admin()
      or public.can_manage_branch(branch_id)
    )
  );

drop policy if exists schedule_read on public.employee_schedules;
create policy schedule_read
  on public.employee_schedules
  for select to authenticated
  using (
    public.akbms_current_actor_is_active()
    and (
      public.is_global_admin()
      or public.can_manage_branch(branch_id)
      or employee_user_id = auth.uid()
    )
  );

drop policy if exists profile_read_self_or_admin on public.profiles;
create policy profile_read_self_or_admin
  on public.profiles
  for select to authenticated
  using (
    public.akbms_current_actor_is_active()
    and (
      id = auth.uid()
      or public.is_global_admin()
      or public.is_global_manager()
      or exists (
        select 1
        from public.branch_memberships mine
        join public.branch_memberships theirs
          on theirs.branch_id = mine.branch_id
        where mine.user_id = auth.uid()
          and mine.role = 'branch_manager'
          and theirs.user_id = profiles.id
      )
    )
  );


-- Reference data is visible to active signed-in accounts, not inactive users
-- or stale tokens. Existing Owner/Manager write policies remain unchanged.
drop policy if exists material_benchmarks_read_authenticated
  on public.material_revenue_benchmarks;
create policy material_benchmarks_read_authenticated
  on public.material_revenue_benchmarks
  for select to authenticated
  using (public.akbms_current_actor_is_active());

drop policy if exists pos_addon_ingredients_read_authenticated
  on public.pos_addon_ingredients;
create policy pos_addon_ingredients_read_authenticated
  on public.pos_addon_ingredients
  for select to authenticated
  using (public.akbms_current_actor_is_active());

drop policy if exists recipes_read_authenticated
  on public.product_recipes;
create policy recipes_read_authenticated
  on public.product_recipes
  for select to authenticated
  using (public.akbms_current_actor_is_active());

drop policy if exists products_read_authenticated
  on public.products;
create policy products_read_authenticated
  on public.products
  for select to authenticated
  using (public.akbms_current_actor_is_active());


-- Attendance-photo upload/read is gated. Existing manager read scope remains.
drop policy if exists attendance_photo_insert_own on storage.objects;
create policy attendance_photo_insert_own
  on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'attendance-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
    and public.akbms_current_actor_is_active()
  );

drop policy if exists attendance_photo_read_own_or_manager on storage.objects;
create policy attendance_photo_read_own_or_manager
  on storage.objects
  for select to authenticated
  using (
    bucket_id = 'attendance-photos'
    and public.akbms_current_actor_is_active()
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_global_admin()
      or exists (
        select 1
        from public.attendance_records ar
        where ar.photo_path = objects.name
          and public.can_manage_branch(ar.branch_id)
      )
    )
  );
