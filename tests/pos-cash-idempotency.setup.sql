create role anon nologin;
create role authenticated nologin;

create schema auth;
create schema extensions;
create extension pgcrypto with schema extensions;

create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create table public.branches (
  id uuid primary key,
  is_active boolean not null default true
);

create table public.cash_sessions (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  status text not null
);

create table public.pos_transactions (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  transaction_date date not null,
  payment_method text not null,
  created_by uuid not null,
  notes text
);

create table public.products (
  id uuid primary key,
  product_name text not null,
  is_active boolean not null default true,
  product_type text not null,
  sale_price numeric(14,2),
  unit text,
  inventory_mode text,
  cost_price numeric(14,2)
);

create table public.branch_product_prices (
  product_id uuid not null references public.products(id),
  branch_id uuid not null references public.branches(id),
  sale_price numeric(14,2),
  is_active boolean not null default true
);

create table public.product_recipes (
  menu_product_id uuid not null references public.products(id),
  ingredient_product_id uuid not null references public.products(id),
  quantity_per_sale numeric(14,3) not null,
  quantity_unit text
);

create table public.branch_inventory (
  branch_id uuid not null references public.branches(id),
  product_id uuid not null references public.products(id),
  quantity numeric(14,3) not null,
  updated_at timestamptz not null default now(),
  primary key (branch_id, product_id)
);

create table public.pos_transaction_items (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.pos_transactions(id),
  menu_product_id uuid not null references public.products(id),
  quantity numeric(14,3) not null,
  unit_price numeric(14,2) not null,
  line_total numeric(14,2) not null
);

create table public.pos_transaction_ingredient_usage (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null,
  branch_id uuid not null,
  menu_product_id uuid not null,
  ingredient_product_id uuid not null,
  quantity_used numeric(14,3) not null,
  quantity_unit text
);

create table public.inventory_movements (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null,
  product_id uuid not null,
  movement_type text not null,
  quantity numeric(14,3) not null,
  notes text,
  created_by uuid not null
);

create table public.pos_addon_ingredients (
  addon_product_id uuid,
  ingredient_product_id uuid,
  quantity_per_addon numeric(14,3),
  quantity_unit text
);

create table public.pos_transaction_item_addons (
  id uuid primary key default gen_random_uuid(),
  transaction_item_id uuid,
  addon_product_id uuid,
  ingredient_product_id uuid,
  quantity numeric(14,3),
  quantity_unit text,
  unit_price numeric(14,2),
  line_total numeric(14,2)
);

create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select target_branch = '10000000-0000-0000-0000-000000000001'::uuid
     and auth.uid() in (
       '00000000-0000-0000-0000-000000000001'::uuid,
       '00000000-0000-0000-0000-000000000002'::uuid
     );
$function$;

insert into public.branches(id,is_active)
values ('10000000-0000-0000-0000-000000000001',true);

-- Simulate the scheduled 03:00 WIB opener as a privileged database job.
insert into public.cash_sessions(branch_id,status)
values ('10000000-0000-0000-0000-000000000001','open');

insert into public.products(id,product_name,is_active,product_type,sale_price,unit,inventory_mode,cost_price) values
  ('20000000-0000-0000-0000-000000000001','Menu Test',true,'menu',20000,'Pcs','tracked',10000),
  ('20000000-0000-0000-0000-000000000002','Ingredient Test',true,'ingredient',null,'Pcs','tracked',5000);

insert into public.product_recipes(menu_product_id,ingredient_product_id,quantity_per_sale,quantity_unit)
values (
  '20000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000002',
  2,
  'Pcs'
);

insert into public.branch_inventory(branch_id,product_id,quantity)
values (
  '10000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000002',
  1
);

grant usage on schema public, auth, extensions to authenticated;
grant all privileges on all tables in schema public to authenticated;
grant execute on function auth.uid() to authenticated;
