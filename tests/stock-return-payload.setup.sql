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

create or replace function public.can_manage_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() = '00000000-0000-0000-0000-000000000001'::uuid
     and target_branch = 'a0000000-0000-0000-0000-000000000001'::uuid;
$function$;

create table public.stock_transfers (
  id uuid primary key,
  branch_id uuid not null,
  status text not null,
  returned_by uuid,
  returned_at timestamptz,
  return_notes text
);

create table public.products (
  id uuid primary key,
  inventory_mode text not null check (inventory_mode in ('standard','direct_use')),
  stock_conversion_factor numeric(14,3)
);

create table public.stock_transfer_items (
  id uuid primary key,
  transfer_id uuid not null references public.stock_transfers(id),
  product_id uuid not null references public.products(id),
  quantity_sent numeric(14,3) not null,
  quantity_returned numeric(14,3)
);

create table public.branch_inventory (
  branch_id uuid not null,
  product_id uuid not null references public.products(id),
  quantity numeric(14,3) not null,
  updated_at timestamptz not null default now(),
  primary key (branch_id, product_id)
);

create table public.branch_direct_use_receipts (
  id uuid primary key,
  transfer_id uuid not null references public.stock_transfers(id),
  branch_id uuid not null,
  product_id uuid not null references public.products(id),
  quantity_received numeric(14,3) not null,
  quantity_returned_base numeric(14,3) not null default 0,
  received_at timestamptz not null default now()
);

create table public.branch_direct_use_allocations (
  id uuid primary key,
  receipt_id uuid not null references public.branch_direct_use_receipts(id),
  quantity_base numeric(14,3) not null
);

create table public.warehouse_inventory (
  product_id uuid primary key references public.products(id),
  quantity numeric(14,3) not null,
  updated_at timestamptz not null default now()
);

create table public.warehouse_movements (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id),
  movement_type text not null,
  quantity numeric(14,3) not null,
  branch_id uuid,
  transfer_id uuid,
  notes text,
  created_by uuid not null,
  created_at timestamptz not null default now()
);

insert into public.products(id,inventory_mode,stock_conversion_factor) values
 ('a1000000-0000-0000-0000-000000000001','standard',null),
 ('b1000000-0000-0000-0000-000000000002','standard',null),
 ('c1000000-0000-0000-0000-000000000003','direct_use',100);

insert into public.stock_transfers(id,branch_id,status) values
 ('d1000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','issued'),
 ('d1000000-0000-0000-0000-000000000002','a0000000-0000-0000-0000-000000000001','issued'),
 ('d1000000-0000-0000-0000-000000000003','a0000000-0000-0000-0000-000000000001','issued'),
 ('d1000000-0000-0000-0000-000000000004','b0000000-0000-0000-0000-000000000002','issued'),
 ('d1000000-0000-0000-0000-000000000005','a0000000-0000-0000-0000-000000000001','issued'),
 ('d1000000-0000-0000-0000-000000000006','a0000000-0000-0000-0000-000000000001','issued');

insert into public.stock_transfer_items(id,transfer_id,product_id,quantity_sent) values
 ('e1000000-0000-0000-0000-000000000001','d1000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001',10),
 ('e1000000-0000-0000-0000-000000000002','d1000000-0000-0000-0000-000000000002','a1000000-0000-0000-0000-000000000001',10),
 ('e1000000-0000-0000-0000-000000000003','d1000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-000000000002',10),
 ('e1000000-0000-0000-0000-000000000004','d1000000-0000-0000-0000-000000000003','c1000000-0000-0000-0000-000000000003',2),
 ('e1000000-0000-0000-0000-000000000005','d1000000-0000-0000-0000-000000000004','a1000000-0000-0000-0000-000000000001',5),
 ('e1000000-0000-0000-0000-000000000006','d1000000-0000-0000-0000-000000000005','b1000000-0000-0000-0000-000000000002',5),
 ('e1000000-0000-0000-0000-000000000007','d1000000-0000-0000-0000-000000000006','c1000000-0000-0000-0000-000000000003',2);

insert into public.branch_inventory(branch_id,product_id,quantity) values
 ('a0000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-000000000001',50),
 ('a0000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-000000000002',40),
 ('b0000000-0000-0000-0000-000000000002','a1000000-0000-0000-0000-000000000001',10);

insert into public.branch_direct_use_receipts(
 id,transfer_id,branch_id,product_id,quantity_received,quantity_returned_base
) values
 ('f1000000-0000-0000-0000-000000000001','d1000000-0000-0000-0000-000000000003','a0000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000003',2,0),
 ('f1000000-0000-0000-0000-000000000002','d1000000-0000-0000-0000-000000000006','a0000000-0000-0000-0000-000000000001','c1000000-0000-0000-0000-000000000003',2,0);

insert into public.branch_direct_use_allocations(id,receipt_id,quantity_base) values
 ('01000000-0000-0000-0000-000000000001','f1000000-0000-0000-0000-000000000001',50),
 ('01000000-0000-0000-0000-000000000002','f1000000-0000-0000-0000-000000000002',50);

insert into public.warehouse_inventory(product_id,quantity) values
 ('a1000000-0000-0000-0000-000000000001',0),
 ('b1000000-0000-0000-0000-000000000002',0),
 ('c1000000-0000-0000-0000-000000000003',0);

grant usage on schema public, auth to anon, authenticated;
grant execute on function auth.uid() to authenticated;
grant execute on function public.can_manage_branch(uuid) to authenticated;
