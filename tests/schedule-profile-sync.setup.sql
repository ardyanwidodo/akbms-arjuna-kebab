create role anon nologin;
create role authenticated nologin;

create schema auth;

create table auth.users (
  id uuid primary key,
  email text,
  email_confirmed_at timestamptz default now()
);

create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create type public.akbms_role as enum ('owner', 'central_admin', 'branch_manager', 'employee');

create table public.profiles (
  id uuid primary key references auth.users(id),
  full_name text not null,
  phone text,
  is_active boolean not null default true
);

create table public.branches (
  id uuid primary key,
  branch_name text not null,
  is_active boolean not null default true
);

create table public.branch_memberships (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id),
  branch_id uuid references public.branches(id),
  role public.akbms_role not null
);

create table public.employee_records (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text,
  email text,
  position_name text,
  branch_id uuid references public.branches(id),
  employment_status text not null default 'active'
    check (employment_status in ('active', 'inactive', 'resigned')),
  notes text,
  auth_user_id uuid unique references auth.users(id),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  resigned_at timestamptz,
  resignation_note text
);

create table public.employee_schedules (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  employee_user_id uuid not null references public.profiles(id),
  work_date date not null,
  start_time time not null,
  end_time time not null,
  notes text,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint valid_shift_time check (end_time <> start_time)
);

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1 from public.branch_memberships
    where user_id = auth.uid() and branch_id is null and role = 'owner'
  );
$function$;

create or replace function public.is_global_manager()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1 from public.branch_memberships
    where user_id = auth.uid() and branch_id is null and role = 'branch_manager'
  );
$function$;

create or replace function public.can_manage_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select public.is_owner() or public.is_global_manager() or exists (
    select 1 from public.branch_memberships
    where user_id = auth.uid()
      and branch_id = target_branch
      and role = 'branch_manager'
  );
$function$;

create or replace function public.akbms_guard_duplicate_employee_schedule()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $function$
begin
  if tg_op = 'UPDATE'
     and new.employee_user_id is not distinct from old.employee_user_id
     and new.branch_id is not distinct from old.branch_id
     and new.work_date is not distinct from old.work_date then
    return new;
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      new.employee_user_id::text || ':' || new.branch_id::text || ':' || new.work_date::text,
      0
    )
  );

  if exists (
    select 1
    from public.employee_schedules s
    where s.employee_user_id = new.employee_user_id
      and s.branch_id = new.branch_id
      and s.work_date = new.work_date
      and (tg_op = 'INSERT' or s.id <> new.id)
  ) then
    raise exception 'Duplicate schedule';
  end if;

  return new;
end;
$function$;

create trigger trg_akbms_guard_duplicate_employee_schedule
before insert or update on public.employee_schedules
for each row execute function public.akbms_guard_duplicate_employee_schedule();

-- Test fixtures: two branches, one branch manager, two active/inactive employees.
insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-000000000001', 'owner@example.test'),
  ('00000000-0000-0000-0000-000000000002', 'manager-a@example.test'),
  ('00000000-0000-0000-0000-000000000003', 'employee-a@example.test'),
  ('00000000-0000-0000-0000-000000000004', 'inactive-a@example.test'),
  ('00000000-0000-0000-0000-000000000005', 'employee-b@example.test'),
  ('00000000-0000-0000-0000-000000000006', 'manager-b@example.test'),
  ('00000000-0000-0000-0000-000000000007', 'inactive-orphan@example.test'),
  ('00000000-0000-0000-0000-000000000008', 'new-account@example.test'),
  ('00000000-0000-0000-0000-000000000009', 'active-orphan@example.test');

insert into public.profiles(id, full_name, phone) values
  ('00000000-0000-0000-0000-000000000001', 'Owner', '080000000001'),
  ('00000000-0000-0000-0000-000000000002', 'Manager A', '080000000002'),
  ('00000000-0000-0000-0000-000000000003', 'Employee A old', '080000000003'),
  ('00000000-0000-0000-0000-000000000004', 'Inactive A', '080000000004'),
  ('00000000-0000-0000-0000-000000000005', 'Employee B', '080000000005'),
  ('00000000-0000-0000-0000-000000000006', 'Manager B', '080000000006'),
  ('00000000-0000-0000-0000-000000000009', 'Active Orphan', '080000000009');

insert into public.profiles(id, full_name, phone, is_active)
values ('00000000-0000-0000-0000-000000000007', 'Inactive Orphan', '080000000007', false);

insert into public.branches(id, branch_name) values
  ('10000000-0000-0000-0000-000000000001', 'Outlet A'),
  ('10000000-0000-0000-0000-000000000002', 'Outlet B');

insert into public.branch_memberships(user_id, branch_id, role) values
  ('00000000-0000-0000-0000-000000000001', null, 'owner'),
  ('00000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 'branch_manager'),
  ('00000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 'employee'),
  ('00000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000001', 'employee'),
  ('00000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000002', 'employee'),
  ('00000000-0000-0000-0000-000000000006', '10000000-0000-0000-0000-000000000002', 'branch_manager');

insert into public.employee_records(
  full_name, phone, email, position_name, branch_id, employment_status,
  auth_user_id, created_by
) values
  ('Employee A old', '080000000003', 'employee-a@example.test', 'Crew',
   '10000000-0000-0000-0000-000000000001', 'active',
   '00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001'),
  ('Inactive A', '080000000004', 'inactive-a@example.test', 'Crew',
   '10000000-0000-0000-0000-000000000001', 'inactive',
   '00000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000001'),
  ('Employee B', '080000000005', 'employee-b@example.test', 'Crew',
   '10000000-0000-0000-0000-000000000002', 'active',
   '00000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000001');

grant usage on schema public, auth to authenticated;
grant all privileges on all tables in schema public to authenticated;
grant usage on type public.akbms_role to authenticated;
grant execute on function auth.uid() to authenticated;


-- Model the live RLS surface so the migration can verify that RPC-only writes
-- are enforced by grants and policies, not merely by the UI.
alter table public.employee_records enable row level security;
alter table public.employee_schedules enable row level security;

create policy employee_records_owner_manager_manage
  on public.employee_records for all to authenticated
  using (public.can_manage_branch(branch_id))
  with check (public.can_manage_branch(branch_id));

create policy employee_records_read_global
  on public.employee_records for select to authenticated
  using (public.can_manage_branch(branch_id));

create policy schedule_manager_write
  on public.employee_schedules for all to authenticated
  using (public.can_manage_branch(branch_id))
  with check (
    public.can_manage_branch(branch_id)
    and exists (
      select 1 from public.branch_memberships bm
      where bm.user_id=employee_schedules.employee_user_id
        and bm.branch_id=employee_schedules.branch_id
        and bm.role in ('employee'::public.akbms_role,'branch_manager'::public.akbms_role)
    )
  );

create policy schedule_read
  on public.employee_schedules for select to authenticated
  using (public.can_manage_branch(branch_id) or employee_user_id=auth.uid());
