create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create table auth.users(id uuid primary key, email text);

create or replace function auth.uid()
returns uuid language sql stable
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
 full_name text,
 phone text,
 email text,
 position_name text,
 employment_status text not null,
 branch_id uuid,
 auth_user_id uuid references auth.users(id)
);

create table public.branches(
 id uuid primary key,
 branch_name text not null,
 branch_code text
);

create table public.branch_memberships(
 id uuid primary key,
 user_id uuid not null references public.profiles(id),
 branch_id uuid,
 role public.akbms_role not null
);

create table public.employee_schedules(
 id uuid primary key,
 work_date date,
 start_time time,
 end_time time,
 notes text,
 employee_user_id uuid,
 branch_id uuid
);

create table public.attendance_records(
 id uuid primary key,
 attendance_type text,
 recorded_at timestamptz,
 latitude double precision,
 longitude double precision,
 location_accuracy_m double precision,
 notes text,
 employee_user_id uuid,
 branch_id uuid
);

create table public.products(id uuid primary key, product_name text, unit text);
create table public.branch_inventory(quantity numeric, product_id uuid, branch_id uuid);
create table public.warehouse_inventory(quantity numeric, product_id uuid);
create table public.stock_transfers(
 id uuid primary key,
 transfer_date date,
 status text,
 dispatch_notes text,
 return_notes text,
 branch_id uuid
);
create table public.stock_transfer_items(transfer_id uuid, quantity_sent numeric);

create view public.v_akbms_sales_daily_by_source as
 select null::date transaction_date, null::uuid branch_id,
        null::text branch_name, null::text source_system
 where false;
create view public.v_akbms_payment_summary_by_source as
 select null::date transaction_date, null::uuid branch_id,
        null::text branch_name, null::text payment_method
 where false;
create view public.v_akbms_pos_transaction_detail as
 select null::date transaction_date, null::uuid branch_id,
        null::text status, null::text transaction_no
 where false;
create view public.v_akbms_gross_profit_by_menu as
 select null::date sales_date, null::uuid branch_id, null::text menu_name
 where false;

insert into auth.users(id,email) values
 ('00000000-0000-0000-0000-000000000001','owner@example.test'),
 ('00000000-0000-0000-0000-000000000002','admin@example.test'),
 ('00000000-0000-0000-0000-000000000003','global-manager@example.test'),
 ('00000000-0000-0000-0000-000000000004','branch-manager@example.test'),
 ('00000000-0000-0000-0000-000000000005','inactive-manager@example.test'),
 ('00000000-0000-0000-0000-000000000006','resigned-manager@example.test'),
 ('00000000-0000-0000-0000-000000000007','employee@example.test');

insert into public.profiles(id,full_name,is_active) values
 ('00000000-0000-0000-0000-000000000001','Owner',true),
 ('00000000-0000-0000-0000-000000000002','Admin Pusat',true),
 ('00000000-0000-0000-0000-000000000003','Global Manager',true),
 ('00000000-0000-0000-0000-000000000004','Branch Manager',true),
 ('00000000-0000-0000-0000-000000000005','Inactive Manager',false),
 ('00000000-0000-0000-0000-000000000006','Resigned Manager',true),
 ('00000000-0000-0000-0000-000000000007','Employee',true);

insert into public.employee_records(id,auth_user_id,employment_status) values
 ('30000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000006','resigned');

insert into public.branches(id,branch_name,branch_code) values
 ('10000000-0000-0000-0000-000000000001','Outlet A','AK01'),
 ('10000000-0000-0000-0000-000000000002','Outlet B','AK02');

insert into public.branch_memberships(id,user_id,branch_id,role) values
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001',null,'owner'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',null,'central_admin'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003',null,'branch_manager'),
 ('20000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005',null,'branch_manager'),
 ('20000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000006','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('20000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007','10000000-0000-0000-0000-000000000001','employee');

grant usage on schema public,auth to anon,authenticated;
grant execute on function auth.uid() to authenticated;
