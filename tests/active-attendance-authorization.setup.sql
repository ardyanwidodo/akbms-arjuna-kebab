create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create schema storage;

create table auth.users(id uuid primary key, email text);

create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create type public.akbms_role as enum ('owner','central_admin','branch_manager','employee');

create table public.profiles(
  id uuid primary key references auth.users(id),
  full_name text not null,
  is_active boolean not null default true
);

create table public.employee_records(
  id uuid primary key,
  auth_user_id uuid references auth.users(id),
  employment_status text not null
);

create table public.branches(
  id uuid primary key,
  branch_name text not null,
  is_active boolean not null default true,
  latitude double precision,
  longitude double precision,
  geofence_enabled boolean not null default false,
  geofence_radius_m integer
);

create table public.branch_memberships(
  id uuid primary key,
  user_id uuid not null references public.profiles(id),
  branch_id uuid references public.branches(id),
  role public.akbms_role not null
);

create table public.employee_schedules(
  id uuid primary key,
  employee_user_id uuid not null,
  branch_id uuid not null,
  work_date date not null
);

create table public.attendance_records(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null,
  employee_user_id uuid not null,
  schedule_id uuid,
  attendance_type text not null,
  photo_path text not null,
  latitude double precision not null,
  longitude double precision not null,
  location_accuracy_m double precision,
  notes text,
  recorded_at timestamptz not null default now()
);

create schema if not exists storage;
create table storage.objects(
  id uuid primary key default gen_random_uuid(),
  bucket_id text not null,
  name text not null,
  owner_id text
);

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','cashier@example.test'),
 ('00000000-0000-0000-0000-000000000002','inactive@example.test'),
 ('00000000-0000-0000-0000-000000000003','resigned@example.test'),
 ('00000000-0000-0000-0000-000000000004','manager@example.test'),
 ('00000000-0000-0000-0000-000000000005','central@example.test');

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Cashier',true),
 ('00000000-0000-0000-0000-000000000002','Inactive',false),
 ('00000000-0000-0000-0000-000000000003','Resigned',true),
 ('00000000-0000-0000-0000-000000000004','Manager',true),
 ('00000000-0000-0000-0000-000000000005','Central Admin',true);

insert into public.employee_records(id,auth_user_id,employment_status) values
 ('30000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','resigned');

insert into public.branches(
 id,branch_name,is_active,latitude,longitude,geofence_enabled,geofence_radius_m
) values (
 '10000000-0000-0000-0000-000000000001','Outlet Test',true,-6.2,106.9,true,100
);

insert into public.branch_memberships(id,user_id,branch_id,role) values
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005',null,'central_admin');

insert into storage.objects(bucket_id,name,owner_id) values
 ('attendance-photos','00000000-0000-0000-0000-000000000001/checkin.jpg','00000000-0000-0000-0000-000000000001'),
 ('attendance-photos','00000000-0000-0000-0000-000000000002/checkin.jpg','00000000-0000-0000-0000-000000000002'),
 ('attendance-photos','00000000-0000-0000-0000-000000000003/checkin.jpg','00000000-0000-0000-0000-000000000003'),
 ('attendance-photos','00000000-0000-0000-0000-000000000004/checkin.jpg','00000000-0000-0000-0000-000000000004'),
 ('attendance-photos','00000000-0000-0000-0000-000000000005/checkin.jpg','00000000-0000-0000-0000-000000000005');

grant usage on schema public,auth,storage to anon,authenticated;
grant execute on function auth.uid() to authenticated;
