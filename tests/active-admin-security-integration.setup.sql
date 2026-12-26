create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create table auth.users(
 id uuid primary key,
 email text not null,
 email_confirmed_at timestamptz
);

create or replace function auth.uid()
returns uuid language sql stable
as $function$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid;
$function$;

create type public.akbms_role as enum ('owner','central_admin','branch_manager','employee','admin');

create table public.profiles(
 id uuid primary key references auth.users(id),
 full_name text not null,
 phone text,
 is_active boolean not null default true
);

create table public.branches(
 id uuid primary key,
 branch_name text not null,
 is_active boolean not null default true
);

create table public.employee_records(
 id uuid primary key,
 full_name text not null,
 phone text,
 email text,
 branch_id uuid,
 employment_status text not null default 'active',
 auth_user_id uuid unique references auth.users(id),
 created_by uuid not null,
 updated_at timestamptz not null default now()
);

create table public.branch_memberships(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.profiles(id),
 branch_id uuid,
 role public.akbms_role not null
);

insert into auth.users(id,email,email_confirmed_at) values
 ('00000000-0000-0000-0000-000000000001','owner@example.test',now()),
 ('00000000-0000-0000-0000-000000000002','global-manager@example.test',now()),
 ('00000000-0000-0000-0000-000000000003','branch-manager@example.test',now()),
 ('00000000-0000-0000-0000-000000000004','inactive-owner@example.test',now()),
 ('00000000-0000-0000-0000-000000000005','target-a@example.test',now()),
 ('00000000-0000-0000-0000-000000000006','target-b@example.test',now()),
 ('00000000-0000-0000-0000-000000000007','central-admin@example.test',now()),
 ('00000000-0000-0000-0000-000000000008','resigned-owner@example.test',now()),
 ('00000000-0000-0000-0000-000000000009','inactive-target@example.test',now()),
 ('00000000-0000-0000-0000-000000000010','new-target@example.test',now()),
 ('00000000-0000-0000-0000-000000000011','inactive-link-target@example.test',now()),
 ('00000000-0000-0000-0000-000000000012','active-orphan@example.test',now());

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Owner',true),
 ('00000000-0000-0000-0000-000000000002','Global Manager',true),
 ('00000000-0000-0000-0000-000000000003','Branch Manager',true),
 ('00000000-0000-0000-0000-000000000004','Inactive Owner',false),
 ('00000000-0000-0000-0000-000000000005','Target A',true),
 ('00000000-0000-0000-0000-000000000006','Target B',true),
 ('00000000-0000-0000-0000-000000000007','Central Admin',true),
 ('00000000-0000-0000-0000-000000000008','Resigned Owner',true),
 ('00000000-0000-0000-0000-000000000009','Inactive Target',false),
 ('00000000-0000-0000-0000-000000000011','Inactive Link Target',false),
 ('00000000-0000-0000-0000-000000000012','Active Orphan',true);

insert into public.branches(id,branch_name,is_active) values
 ('10000000-0000-0000-0000-000000000001','Outlet A',true),
 ('10000000-0000-0000-0000-000000000002','Outlet B',true);

insert into public.employee_records(
 id,full_name,email,branch_id,employment_status,auth_user_id,created_by
) values
 ('30000000-0000-0000-0000-000000000005','Target A','target-a@example.test','10000000-0000-0000-0000-000000000001','active','00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000006','Target B','target-b@example.test','10000000-0000-0000-0000-000000000001','active','00000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000008','Resigned Owner','resigned-owner@example.test',null,'resigned','00000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000009','Inactive Target','inactive-target@example.test','10000000-0000-0000-0000-000000000001','active','00000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000013','Unlinked New','new-target@example.test',null,'active',null,'00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000014','Unlinked Inactive','inactive-link-target@example.test',null,'active',null,'00000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000015','Unlinked Orphan','active-orphan@example.test',null,'active',null,'00000000-0000-0000-0000-000000000001');

insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001',null,'owner'),
 ('00000000-0000-0000-0000-000000000002',null,'branch_manager'),
 ('00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('00000000-0000-0000-0000-000000000004',null,'owner'),
 ('00000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001','employee'),
 ('00000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000001','employee'),
 ('00000000-0000-0000-0000-000000000007',null,'central_admin'),
 ('00000000-0000-0000-0000-000000000008',null,'owner'),
 ('00000000-0000-0000-0000-000000000009','10000000-0000-0000-0000-000000000001','employee');

grant usage on schema public,auth to anon,authenticated,service_role;
grant execute on function auth.uid() to authenticated;
grant select on public.profiles,public.branches,public.employee_records,public.branch_memberships to service_role;

-- Operational Admin fixtures used by the integration reconciliation test.
insert into auth.users(id,email,email_confirmed_at) values
 ('00000000-0000-0000-0000-000000000013','operational-admin@example.test',now()),
 ('00000000-0000-0000-0000-000000000014','inactive-operational-admin@example.test',now());

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000013','Operational Admin',true),
 ('00000000-0000-0000-0000-000000000014','Inactive Operational Admin',false);

insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000013',null,'admin'),
 ('00000000-0000-0000-0000-000000000014',null,'admin');
