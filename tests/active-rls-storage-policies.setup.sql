create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create schema storage;
create table auth.users(id uuid primary key, email text);

create or replace function auth.uid()
returns uuid language sql stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create or replace function storage.foldername(p_name text)
returns text[] language sql immutable
as $function$
  select (string_to_array(p_name, '/'))[1:array_length(string_to_array(p_name, '/'),1)-1];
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
 branch_code text
);

create table public.branch_memberships(
 id uuid primary key,
 user_id uuid not null references public.profiles(id),
 branch_id uuid references public.branches(id),
 role public.akbms_role not null
);

create table public.employee_schedules(
 id uuid primary key,
 work_date date not null,
 start_time time,
 end_time time,
 notes text,
 employee_user_id uuid not null,
 branch_id uuid not null
);

create table public.attendance_records(
 id uuid primary key,
 attendance_type text,
 recorded_at timestamptz,
 latitude double precision,
 longitude double precision,
 location_accuracy_m double precision,
 notes text,
 employee_user_id uuid not null,
 branch_id uuid not null,
 photo_path text
);

create table public.material_revenue_benchmarks(id uuid primary key, label text);
create table public.pos_addon_ingredients(id uuid primary key, label text);
create table public.product_recipes(id uuid primary key, label text);
create table public.products(id uuid primary key, label text);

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
 ('00000000-0000-0000-0000-000000000005','owner@example.test'),
 ('00000000-0000-0000-0000-000000000006','unassigned@example.test');

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Cashier',true),
 ('00000000-0000-0000-0000-000000000002','Inactive',false),
 ('00000000-0000-0000-0000-000000000003','Resigned',true),
 ('00000000-0000-0000-0000-000000000004','Manager',true),
 ('00000000-0000-0000-0000-000000000005','Owner',true),
 ('00000000-0000-0000-0000-000000000006','Unassigned',true);

insert into public.employee_records(id,auth_user_id,employment_status) values
 ('30000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','resigned');

insert into public.branches(id,branch_name,branch_code) values
 ('10000000-0000-0000-0000-000000000001','Outlet A','AK01'),
 ('10000000-0000-0000-0000-000000000002','Outlet B','AK02');

insert into public.branch_memberships(id,user_id,branch_id,role) values
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','employee'),
 ('20000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005',null,'owner');

insert into public.employee_schedules(id,work_date,employee_user_id,branch_id) values
 ('40000000-0000-0000-0000-000000000001',current_date,'00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001'),
 ('40000000-0000-0000-0000-000000000002',current_date,'00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001'),
 ('40000000-0000-0000-0000-000000000003',current_date,'00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001');

insert into public.attendance_records(id,attendance_type,recorded_at,employee_user_id,branch_id,photo_path) values
 ('50000000-0000-0000-0000-000000000001','check_in',now(),'00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001/a.jpg'),
 ('50000000-0000-0000-0000-000000000002','check_in',now(),'00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002/a.jpg'),
 ('50000000-0000-0000-0000-000000000003','check_in',now(),'00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003/a.jpg');

insert into public.material_revenue_benchmarks values ('60000000-0000-0000-0000-000000000001','benchmark');
insert into public.pos_addon_ingredients values ('60000000-0000-0000-0000-000000000002','addon');
insert into public.product_recipes values ('60000000-0000-0000-0000-000000000003','recipe');
insert into public.products values ('60000000-0000-0000-0000-000000000004','product');

insert into storage.objects(bucket_id,name,owner_id) values
 ('attendance-photos','00000000-0000-0000-0000-000000000001/a.jpg','00000000-0000-0000-0000-000000000001'),
 ('attendance-photos','00000000-0000-0000-0000-000000000002/a.jpg','00000000-0000-0000-0000-000000000002'),
 ('attendance-photos','00000000-0000-0000-0000-000000000003/a.jpg','00000000-0000-0000-0000-000000000003');

alter table public.profiles enable row level security;
alter table public.branch_memberships enable row level security;
alter table public.employee_schedules enable row level security;
alter table public.attendance_records enable row level security;
alter table public.material_revenue_benchmarks enable row level security;
alter table public.pos_addon_ingredients enable row level security;
alter table public.product_recipes enable row level security;
alter table public.products enable row level security;
alter table storage.objects enable row level security;

create policy attendance_read on public.attendance_records
 for select to authenticated using (true);
create policy membership_read on public.branch_memberships
 for select to authenticated using (true);
create policy schedule_read on public.employee_schedules
 for select to authenticated using (true);
create policy profile_read_self_or_admin on public.profiles
 for select to authenticated using (true);

create policy material_benchmarks_read_authenticated
 on public.material_revenue_benchmarks for select to authenticated using (true);
create policy pos_addon_ingredients_read_authenticated
 on public.pos_addon_ingredients for select to authenticated using (true);
create policy recipes_read_authenticated
 on public.product_recipes for select to authenticated using (true);
create policy products_read_authenticated
 on public.products for select to authenticated using (true);

create policy attendance_photo_insert_own on storage.objects
 for insert to authenticated with check (
   bucket_id='attendance-photos'
   and (storage.foldername(name))[1]=auth.uid()::text
 );
create policy attendance_photo_read_own_or_manager on storage.objects
 for select to authenticated using (
   bucket_id='attendance-photos'
   and ((storage.foldername(name))[1]=auth.uid()::text)
 );

grant usage on schema public,auth,storage to anon,authenticated;
grant execute on function auth.uid() to authenticated;
grant execute on function storage.foldername(text) to authenticated;
grant select on public.profiles,public.branch_memberships,public.employee_schedules,
 public.attendance_records,public.material_revenue_benchmarks,
 public.pos_addon_ingredients,public.product_recipes,public.products to authenticated;
grant select,insert on storage.objects to authenticated;
