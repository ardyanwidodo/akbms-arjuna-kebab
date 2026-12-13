-- Extend the active-Admin integration fixture with the tables referenced by
-- 20261213000500_operational_admin_permissions.sql. This is a disposable test DB.
create schema storage;

create table public.employee_schedules (
 id uuid primary key, employee_user_id uuid not null, branch_id uuid not null,
 work_date date, start_time time, end_time time, notes text
);
create table public.attendance_records (
 id uuid primary key, employee_user_id uuid not null, branch_id uuid not null,
 attendance_type text, recorded_at timestamptz, latitude double precision,
 longitude double precision, location_accuracy_m double precision, notes text, photo_path text
);
create table public.employee_pay_settings (
 id uuid primary key, employee_user_id uuid, branch_id uuid, is_active boolean,
 effective_from date, daily_wage numeric, weekly_attendance_incentive numeric
);
create table public.payroll_runs (
 id uuid primary key, branch_id uuid, period_start date, period_end date
);
create table public.payroll_items (
 id uuid primary key, payroll_run_id uuid, branch_id uuid, employee_user_id uuid
);
create table public.branch_inventory (
 branch_id uuid not null, product_id uuid not null, quantity numeric not null,
 updated_at timestamptz not null default now(), primary key(branch_id,product_id)
);
create table public.inventory_movements (
 id uuid primary key, branch_id uuid, product_id uuid, movement_type text,
 quantity numeric, notes text, created_by uuid, created_at timestamptz default now()
);
create table public.daily_material_usage (
 id uuid primary key, branch_id uuid, product_id uuid, quantity numeric
);
create table public.daily_recipe_consumption (
 id uuid primary key, branch_id uuid, product_id uuid, quantity numeric
);
create table public.products (
 id uuid primary key, product_name text not null, product_type text not null,
 is_active boolean not null default true, inventory_mode text not null default 'standard',
 stock_conversion_factor numeric not null default 1, unit text
);
create table public.branch_direct_use_receipts (
 id uuid primary key, branch_id uuid, product_id uuid, transfer_id uuid,
 quantity_received numeric, quantity_returned_base numeric default 0, received_at timestamptz
);
create table public.branch_direct_use_allocations (
 id uuid primary key, usage_id uuid, receipt_id uuid, quantity_base numeric, created_at timestamptz
);
create table public.stock_transfers (
 id uuid primary key, branch_id uuid, transfer_date date, status text,
 issued_at timestamptz, returned_at timestamptz, dispatch_notes text, return_notes text,
 returned_by uuid
);
create table public.stock_transfer_items (
 id uuid primary key, transfer_id uuid, product_id uuid, quantity_sent numeric,
 quantity_returned numeric
);
create table public.warehouse_inventory (
 product_id uuid primary key, quantity numeric not null, updated_at timestamptz default now()
);
create table public.warehouse_movements (
 id uuid primary key default gen_random_uuid(), product_id uuid, movement_type text,
 quantity numeric, branch_id uuid, transfer_id uuid, notes text, created_by uuid,
 created_at timestamptz default now()
);
create table public.pos_transactions (
 id uuid primary key, branch_id uuid, transaction_no text, transaction_date date,
 payment_method text, total_quantity numeric, total_amount numeric, status text,
 notes text, created_by uuid, created_at timestamptz default now(),
 voided_by uuid, voided_at timestamptz
);
create table public.pos_transaction_items (
 id uuid primary key, transaction_id uuid, menu_product_id uuid, quantity numeric,
 unit_price numeric, line_total numeric
);
create table public.pos_transaction_item_addons (
 id uuid primary key, transaction_item_id uuid, addon_product_id uuid,
 ingredient_product_id uuid, quantity numeric, quantity_unit text, unit_price numeric,
 line_total numeric, created_at timestamptz default now()
);
create table public.pos_transaction_ingredient_usage (
 id uuid primary key, transaction_id uuid, branch_id uuid, product_id uuid, quantity numeric
);
create table public.branch_product_prices (
 id uuid primary key, branch_id uuid, product_id uuid, price numeric
);
create table public.daily_sales (
 id uuid primary key, branch_id uuid, sales_date date, status text,
 total_quantity numeric, total_revenue numeric, submitted_by uuid,
 submitted_at timestamptz, notes text
);
create table public.daily_sales_items (
 id uuid primary key, daily_sale_id uuid, menu_product_id uuid,
 quantity numeric, unit_price numeric, line_total numeric, payment_method text
);
create table public.operational_expenses (
 id uuid primary key, branch_id uuid, expense_date date, category text,
 description text, amount numeric, payment_method text, notes text,
 status text, created_by uuid, approved_at timestamptz,
 approved_by uuid, rejection_reason text, updated_at timestamptz default now()
);
create table public.cash_sessions (
 id uuid primary key, branch_id uuid, opened_at timestamptz, opening_cash numeric,
 closed_at timestamptz, status text, opened_by uuid, closed_by uuid,
 expected_cash numeric, counted_cash numeric, variance numeric, handover_notes text,
 opening_source text, opening_business_date date, opened_automatically boolean
);
create table storage.objects (
 id uuid primary key default gen_random_uuid(), bucket_id text not null,
 name text not null, owner_id text
);

-- Every policy-bearing table has RLS enabled so the test exercises policies,
-- rather than merely checking that policy definitions exist.
alter table public.branches enable row level security;
alter table public.branch_memberships enable row level security;
alter table public.profiles enable row level security;
alter table public.employee_records enable row level security;
alter table public.employee_schedules enable row level security;
alter table public.attendance_records enable row level security;
alter table public.employee_pay_settings enable row level security;
alter table public.payroll_items enable row level security;
alter table public.payroll_runs enable row level security;
alter table public.branch_inventory enable row level security;
alter table public.inventory_movements enable row level security;
alter table public.daily_material_usage enable row level security;
alter table public.daily_recipe_consumption enable row level security;
alter table public.branch_direct_use_receipts enable row level security;
alter table public.branch_direct_use_allocations enable row level security;
alter table public.stock_transfers enable row level security;
alter table public.stock_transfer_items enable row level security;
alter table public.warehouse_inventory enable row level security;
alter table public.warehouse_movements enable row level security;
alter table public.pos_transactions enable row level security;
alter table public.pos_transaction_items enable row level security;
alter table public.pos_transaction_item_addons enable row level security;
alter table public.pos_transaction_ingredient_usage enable row level security;
alter table public.branch_product_prices enable row level security;
alter table public.daily_sales enable row level security;
alter table public.daily_sales_items enable row level security;
alter table public.operational_expenses enable row level security;
alter table public.cash_sessions enable row level security;
alter table storage.objects enable row level security;

-- Minimal legacy helper stubs let this fixture model pre-existing RLS policies.
-- Migrations 004/005/019 replace them with active-profile-aware implementations.
create or replace function public.is_global_admin()
returns boolean language sql stable as $function$
 select exists (
  select 1 from public.branch_memberships bm
  where bm.user_id=auth.uid() and bm.branch_id is null
    and bm.role in ('owner','central_admin')
 );
$function$;

create or replace function public.is_global_manager()
returns boolean language sql stable as $function$
 select exists (
  select 1 from public.branch_memberships bm
  where bm.user_id=auth.uid() and bm.branch_id is null
    and bm.role='branch_manager'
 );
$function$;

create or replace function public.is_branch_member(target_branch uuid)
returns boolean language sql stable as $function$
 select public.is_global_admin() or public.is_global_manager()
   or exists (
    select 1 from public.branch_memberships bm
    where bm.user_id=auth.uid() and bm.branch_id=target_branch
   );
$function$;

-- Preserve the existing production cashier read scope for POS and outlet expenses.
create policy pos_transactions_read_member
  on public.pos_transactions for select to authenticated
  using (public.is_branch_member(branch_id));

create policy pos_items_read_member
  on public.pos_transaction_items for select to authenticated
  using (exists (
    select 1 from public.pos_transactions t
    where t.id=pos_transaction_items.transaction_id
      and public.is_branch_member(t.branch_id)
  ));

create policy pos_item_addons_read_member
  on public.pos_transaction_item_addons for select to authenticated
  using (exists (
    select 1
    from public.pos_transaction_items i
    join public.pos_transactions t on t.id=i.transaction_id
    where i.id=pos_transaction_item_addons.transaction_item_id
      and public.is_branch_member(t.branch_id)
  ));

create policy operational_expenses_read_access
  on public.operational_expenses for select to authenticated
  using (
    (branch_id is null and public.is_global_admin())
    or (branch_id is not null and public.is_branch_member(branch_id))
  );

-- Recreate the production legacy policy so migration 025 proves it is removed.
-- The real active-account-aware helper replaces this disposable stub in migration 004.
create or replace function public.is_branch_member(target_branch uuid)
returns boolean
language sql
stable
as $function$
  select true;
$function$;

create policy cash_session_read
  on public.cash_sessions
  for select
  to authenticated
  using (public.is_branch_member(branch_id));

grant usage on schema public, storage to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant select on storage.objects to authenticated;

-- Add visible operational rows for the global Admin's read-only screens.
insert into public.products(id,product_name,product_type,is_active,inventory_mode,stock_conversion_factor,unit) values
 ('70000000-0000-0000-0000-000000000001','Daging uji','ingredient',true,'standard',1,'kg'),
 ('70000000-0000-0000-0000-000000000002','Menu uji','menu',true,'standard',1,'pcs');
insert into public.warehouse_inventory(product_id,quantity) values
 ('70000000-0000-0000-0000-000000000001',2);
insert into public.branch_inventory(branch_id,product_id,quantity) values
 ('10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',8);
insert into public.employee_schedules(id,employee_user_id,branch_id,work_date) values
 ('71000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001',current_date);
insert into public.attendance_records(id,employee_user_id,branch_id,attendance_type,recorded_at) values
 ('72000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001','check_in',now());
insert into public.employee_pay_settings(id,employee_user_id,branch_id,is_active,effective_from,daily_wage,weekly_attendance_incentive) values
 ('73000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001',true,current_date,100000,50000);
insert into public.payroll_runs(id,branch_id,period_start,period_end) values
 ('74000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',current_date,current_date);
insert into public.payroll_items(id,payroll_run_id,branch_id,employee_user_id) values
 ('75000000-0000-0000-0000-000000000001','74000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005');
insert into public.inventory_movements(id,branch_id,product_id,movement_type,quantity,created_by) values
 ('76000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001','receipt',8,'00000000-0000-0000-0000-000000000001');
insert into public.daily_material_usage(id,branch_id,product_id,quantity) values
 ('77000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',1);
insert into public.daily_recipe_consumption(id,branch_id,product_id,quantity) values
 ('78000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',1);
insert into public.branch_direct_use_receipts(id,branch_id,product_id,quantity_received,quantity_returned_base,received_at) values
 ('79000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',1,0,now());
insert into public.branch_direct_use_allocations(id,usage_id,receipt_id,quantity_base,created_at) values
 ('7a000000-0000-0000-0000-000000000001','7b000000-0000-0000-0000-000000000001','79000000-0000-0000-0000-000000000001',0.25,now());
insert into public.stock_transfers(id,branch_id,transfer_date,status,issued_at) values
 ('7c000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',current_date,'issued',now());
insert into public.stock_transfer_items(id,transfer_id,product_id,quantity_sent) values
 ('7d000000-0000-0000-0000-000000000001','7c000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',1);
insert into public.warehouse_movements(id,product_id,movement_type,quantity,created_by) values
 ('7e000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001','receipt',2,'00000000-0000-0000-0000-000000000001');
insert into public.pos_transactions(id,branch_id,transaction_no,transaction_date,payment_method,total_quantity,total_amount,status,created_by,created_at) values
 ('7f000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','TEST-001',current_date,'Tunai',2,100000,'completed','00000000-0000-0000-0000-000000000005',now());
insert into public.pos_transaction_items(id,transaction_id,menu_product_id,quantity,unit_price,line_total) values
 ('80000000-0000-0000-0000-000000000001','7f000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000002',2,50000,100000);
insert into public.pos_transaction_item_addons(id,transaction_item_id,addon_product_id,ingredient_product_id,quantity,quantity_unit,unit_price,line_total) values
 ('81000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000002','70000000-0000-0000-0000-000000000001',1,'pcs',0,0);
insert into public.pos_transaction_ingredient_usage(id,transaction_id,branch_id,product_id,quantity) values
 ('82000000-0000-0000-0000-000000000001','7f000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',0.1);
insert into public.branch_product_prices(id,branch_id,product_id,price) values
 ('83000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000002',50000);
insert into public.daily_sales(id,branch_id,sales_date,status,total_quantity,total_revenue,submitted_by,submitted_at) values
 ('84000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',current_date,'submitted',2,100000,'00000000-0000-0000-0000-000000000005',now());
insert into public.daily_sales_items(id,daily_sale_id,menu_product_id,quantity,unit_price,line_total,payment_method) values
 ('85000000-0000-0000-0000-000000000001','84000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000002',2,50000,100000,'Tunai');
insert into public.operational_expenses(id,branch_id,expense_date,category,description,amount,payment_method,status,created_by,approved_at) values
 ('86000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',current_date,'Operasional','Tes biaya',10000,'Tunai','approved','00000000-0000-0000-0000-000000000003',now());
insert into public.cash_sessions(id,branch_id,opened_at,opening_cash,closed_at,status,opened_by) values
 ('87000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',now()-interval '1 hour',0,null,'open','00000000-0000-0000-0000-000000000001');

-- Pending expense for testing that Admin may read but cannot review.
insert into public.operational_expenses(
 id,branch_id,expense_date,category,description,amount,payment_method,status,created_by
) values (
 '86000000-0000-0000-0000-000000000002',
 '10000000-0000-0000-0000-000000000001',current_date,'Operasional','Tes biaya pending',15000,'Tunai','pending',
 '00000000-0000-0000-0000-000000000003'
);
