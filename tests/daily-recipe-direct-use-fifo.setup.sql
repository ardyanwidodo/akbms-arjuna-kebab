create role anon nologin;
create role authenticated nologin;

create table public.products (
  id uuid primary key,
  inventory_mode text not null check (inventory_mode in ('standard','direct_use')),
  stock_conversion_factor numeric(14,3)
);

create table public.pos_transaction_ingredient_usage (
  id uuid primary key
);

create table public.daily_recipe_consumption (
  id uuid primary key,
  branch_id uuid not null,
  ingredient_product_id uuid not null references public.products(id),
  quantity_used numeric(14,3) not null check (quantity_used > 0),
  quantity_unit text
);

create table public.branch_direct_use_receipts (
  id uuid primary key,
  branch_id uuid not null,
  product_id uuid not null references public.products(id),
  quantity_received numeric(14,3) not null,
  quantity_returned_base numeric(14,3) not null default 0,
  received_at timestamptz not null default now()
);

create table public.branch_direct_use_allocations (
  id uuid primary key default gen_random_uuid(),
  usage_id uuid not null references public.pos_transaction_ingredient_usage(id) on delete restrict,
  receipt_id uuid not null references public.branch_direct_use_receipts(id) on delete restrict,
  quantity_base numeric(14,3) not null check (quantity_base > 0)
);

insert into public.products(id,inventory_mode,stock_conversion_factor) values
 ('10000000-0000-0000-0000-000000000001','direct_use',100),
 ('10000000-0000-0000-0000-000000000002','standard',null);

insert into public.branch_direct_use_receipts(
 id,branch_id,product_id,quantity_received,quantity_returned_base,received_at
) values
 ('20000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',1,0,'2026-12-01 08:00:00+07'),
 ('20000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',1,0,'2026-12-02 08:00:00+07');

-- A POS sale has already consumed 30 base units from the oldest receipt.
insert into public.pos_transaction_ingredient_usage(id) values
 ('40000000-0000-0000-0000-000000000001');

insert into public.branch_direct_use_allocations(usage_id,receipt_id,quantity_base) values
 ('40000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001',30);
