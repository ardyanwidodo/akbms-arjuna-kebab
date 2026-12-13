create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create table auth.users(id uuid primary key,email text);

create or replace function auth.uid()
returns uuid language sql stable
as $function$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid;
$function$;

create type public.akbms_role as enum ('owner','central_admin','branch_manager','employee');

create table public.profiles(
 id uuid primary key references auth.users(id),
 full_name text not null,
 is_active boolean not null default true
);

create table public.employee_records(
 id uuid primary key,
 full_name text not null,
 phone text,
 email text,
 position_name text,
 branch_id uuid,
 employment_status text not null default 'active',
 notes text,
 auth_user_id uuid unique references auth.users(id),
 created_by uuid not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 resigned_at timestamptz,
 resignation_note text
);

create table public.branch_memberships(
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.profiles(id),
 branch_id uuid,
 role public.akbms_role not null,
 created_at timestamptz not null default now()
);

create table public.employee_invitations(
 id uuid primary key default gen_random_uuid(),
 email text not null,
 invited_auth_user_id uuid,
 invited_by uuid not null,
 status text not null default 'pending',
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default now() + interval '7 days',
 accepted_at timestamptz
);

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','owner@example.test'),
 ('00000000-0000-0000-0000-000000000002','employee@example.test'),
 ('00000000-0000-0000-0000-000000000003','manager@example.test'),
 ('00000000-0000-0000-0000-000000000004','inactive-owner@example.test'),
 ('00000000-0000-0000-0000-000000000005','owner-target@example.test');

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Owner',true),
 ('00000000-0000-0000-0000-000000000002','Employee',true),
 ('00000000-0000-0000-0000-000000000003','Manager',true),
 ('00000000-0000-0000-0000-000000000004','Inactive Owner',false),
 ('00000000-0000-0000-0000-000000000005','Owner Target',true);

insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001',null,'owner'),
 ('00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','employee'),
 ('00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('00000000-0000-0000-0000-000000000004',null,'owner'),
 ('00000000-0000-0000-0000-000000000005',null,'owner');

insert into public.employee_records(
 id,full_name,email,employment_status,auth_user_id,created_by,branch_id
) values
 ('30000000-0000-0000-0000-000000000002','Employee','employee@example.test','active','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000005','Owner Target','owner-target@example.test','active','00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000001',null),
 ('30000000-0000-0000-0000-000000000006','Unlinked Employee',null,'active',null,'00000000-0000-0000-0000-000000000001',null);

insert into public.employee_invitations(email,invited_auth_user_id,invited_by,status,expires_at)
values ('employee@example.test','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','pending',now()+interval '7 days');

grant usage on schema public,auth to anon,authenticated;
grant execute on function auth.uid() to authenticated;
grant select on public.employee_records,public.profiles,public.branch_memberships,public.employee_invitations to authenticated;
