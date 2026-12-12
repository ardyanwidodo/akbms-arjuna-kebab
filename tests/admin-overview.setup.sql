create role anon nologin;
create role authenticated nologin;

create schema auth;
create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create type public.akbms_role as enum ('owner','central_admin','branch_manager','employee');

create table public.branches (
  id uuid primary key,
  branch_name text not null,
  branch_code text not null
);
create table public.profiles (
  id uuid primary key,
  full_name text not null
);
create table public.branch_memberships (
  user_id uuid not null,
  branch_id uuid,
  role public.akbms_role not null
);
create table public.employee_records (
  id uuid primary key,
  full_name text not null,
  phone text,
  email text,
  position_name text,
  employment_status text,
  branch_id uuid,
  auth_user_id uuid
);
create table public.employee_schedules (
  id uuid primary key,
  work_date date,
  start_time time,
  end_time time,
  notes text,
  employee_user_id uuid,
  branch_id uuid
);
create table public.attendance_records (
  id uuid primary key,
  attendance_type text,
  recorded_at timestamptz,
  location_accuracy_m double precision,
  latitude double precision,
  longitude double precision,
  notes text,
  employee_user_id uuid,
  branch_id uuid
);
create table public.products (
  id uuid primary key,
  product_name text,
  unit text
);
create table public.branch_inventory (
  branch_id uuid,
  product_id uuid,
  quantity numeric
);
create table public.warehouse_inventory (
  product_id uuid,
  quantity numeric
);
create table public.stock_transfers (
  id uuid primary key,
  transfer_date date,
  status text,
  dispatch_notes text,
  return_notes text,
  branch_id uuid
);
create table public.stock_transfer_items (
  transfer_id uuid,
  quantity_sent numeric
);

grant usage on schema public, auth to authenticated;
grant all privileges on all tables in schema public to authenticated;
grant execute on function auth.uid() to authenticated;

insert into public.profiles(id,full_name) values
 ('00000000-0000-0000-0000-000000000001','Owner'),
 ('00000000-0000-0000-0000-000000000002','Admin Pusat'),
 ('00000000-0000-0000-0000-000000000003','Manager Cabang'),
 ('00000000-0000-0000-0000-000000000004','Karyawan');

insert into public.branches(id,branch_name,branch_code)
values ('10000000-0000-0000-0000-000000000001','Outlet Test','AK-001');

insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001',null,'owner'),
 ('00000000-0000-0000-0000-000000000002',null,'central_admin'),
 ('00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','employee');

insert into public.employee_records(id,full_name,phone,email,position_name,employment_status,branch_id,auth_user_id)
values ('20000000-0000-0000-0000-000000000001','Karyawan Test','081234567890','staff@example.test','Crew','active',
        '10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004');

insert into public.employee_schedules(id,work_date,start_time,end_time,notes,employee_user_id,branch_id)
values ('30000000-0000-0000-0000-000000000001',current_date,'09:00','17:00','Shift pagi',
        '00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001');

insert into public.attendance_records(id,attendance_type,recorded_at,location_accuracy_m,latitude,longitude,notes,employee_user_id,branch_id)
values ('40000000-0000-0000-0000-000000000001','check_in',now(),8.5,-6.2,106.8,'Tepat waktu',
        '00000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001');

insert into public.products(id,product_name,unit)
values ('50000000-0000-0000-0000-000000000001','Daging Kebab','Kg');

insert into public.branch_inventory(branch_id,product_id,quantity)
values ('10000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001',12);

insert into public.warehouse_inventory(product_id,quantity)
values ('50000000-0000-0000-0000-000000000001',120);

insert into public.stock_transfers(id,transfer_date,status,dispatch_notes,return_notes,branch_id)
values ('60000000-0000-0000-0000-000000000001',current_date,'sent','Dikirim','Catatan retur internal',
        '10000000-0000-0000-0000-000000000001');

insert into public.stock_transfer_items(transfer_id,quantity_sent)
values ('60000000-0000-0000-0000-000000000001',5);
