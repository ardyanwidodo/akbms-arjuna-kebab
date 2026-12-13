create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;

create table auth.users (
  id uuid primary key,
  email text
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
  is_active boolean not null default true
);

create table public.branches (
  id uuid primary key,
  branch_name text not null,
  is_active boolean not null default true
);

create table public.branch_memberships (
  id uuid primary key,
  user_id uuid not null references public.profiles(id),
  branch_id uuid references public.branches(id),
  role public.akbms_role not null
);

create table public.employee_records (
  id uuid primary key,
  auth_user_id uuid unique references auth.users(id),
  employment_status text not null
    check (employment_status in ('active', 'inactive', 'resigned'))
);

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','owner@example.test'),
 ('00000000-0000-0000-0000-000000000002','central-admin@example.test'),
 ('00000000-0000-0000-0000-000000000003','global-manager@example.test'),
 ('00000000-0000-0000-0000-000000000004','branch-manager@example.test'),
 ('00000000-0000-0000-0000-000000000005','employee@example.test'),
 ('00000000-0000-0000-0000-000000000006','inactive-manager@example.test'),
 ('00000000-0000-0000-0000-000000000007','resigned-employee@example.test'),
 ('00000000-0000-0000-0000-000000000008','active-unassigned@example.test'),
 ('00000000-0000-0000-0000-000000000009','missing-profile@example.test');

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Owner',true),
 ('00000000-0000-0000-0000-000000000002','Central Admin',true),
 ('00000000-0000-0000-0000-000000000003','Global Manager',true),
 ('00000000-0000-0000-0000-000000000004','Branch Manager',true),
 ('00000000-0000-0000-0000-000000000005','Employee',true),
 ('00000000-0000-0000-0000-000000000006','Inactive Manager',false),
 ('00000000-0000-0000-0000-000000000007','Resigned Employee',true),
 ('00000000-0000-0000-0000-000000000008','Active Unassigned',true);

insert into public.branches(id,branch_name) values
 ('10000000-0000-0000-0000-000000000001','Outlet A'),
 ('10000000-0000-0000-0000-000000000002','Outlet B');

insert into public.branch_memberships(id,user_id,branch_id,role) values
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001',null,'owner'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',null,'central_admin'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003',null,'branch_manager'),
 ('20000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000001','employee');

insert into public.employee_records(id,auth_user_id,employment_status) values
 ('30000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005','active'),
 ('30000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007','resigned');

grant usage on schema public to anon, authenticated;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
