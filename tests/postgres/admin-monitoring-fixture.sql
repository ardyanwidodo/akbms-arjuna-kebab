-- Minimal disposable PostgreSQL fixture for the operational Admin monitoring RPCs.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
END
$roles$;

CREATE SCHEMA IF NOT EXISTS private;
CREATE OR REPLACE FUNCTION private.akbms_actor_is_active()
RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT coalesce(current_setting('akbms.test_active', true), 'false') = 'true' $$;
CREATE OR REPLACE FUNCTION public.is_operational_admin()
RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT coalesce(current_setting('akbms.test_admin', true), 'false') = 'true' $$;

CREATE TABLE public.branches (
  id uuid PRIMARY KEY, branch_name text NOT NULL, is_active boolean NOT NULL
);
CREATE TABLE public.products (
  id uuid PRIMARY KEY, product_name text NOT NULL, unit text NOT NULL,
  is_active boolean NOT NULL, product_type text NOT NULL,
  inventory_mode text, stock_conversion_factor numeric
);
CREATE TABLE public.branch_inventory (
  branch_id uuid NOT NULL, product_id uuid NOT NULL, quantity numeric
);
CREATE TABLE public.branch_direct_use_receipts (
  id uuid PRIMARY KEY, branch_id uuid NOT NULL, product_id uuid NOT NULL,
  quantity_received numeric NOT NULL, quantity_returned_base numeric NOT NULL DEFAULT 0
);
CREATE TABLE public.branch_direct_use_allocations (
  receipt_id uuid NOT NULL, quantity_base numeric NOT NULL
);
CREATE TABLE public.warehouse_movements (
  product_id uuid NOT NULL, movement_type text NOT NULL, quantity numeric NOT NULL
);
CREATE TABLE public.stock_transfers (
  id uuid PRIMARY KEY, branch_id uuid NOT NULL, transfer_date date NOT NULL,
  status text NOT NULL, issued_at timestamptz, returned_at timestamptz
);
CREATE TABLE public.stock_transfer_items (
  id uuid PRIMARY KEY, transfer_id uuid NOT NULL, quantity_sent numeric NOT NULL
);

INSERT INTO public.branches VALUES
('00000000-0000-0000-0000-000000000001','Outlet Uji',true);
INSERT INTO public.products VALUES
('00000000-0000-0000-0000-000000000011','Lettuce','kg',true,'ingredient','standard',1),
('00000000-0000-0000-0000-000000000012','Saus','kg',true,'ingredient','direct_use',2);
INSERT INTO public.branch_inventory VALUES
('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011',12);
INSERT INTO public.branch_direct_use_receipts VALUES
('00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000012',5,1);
INSERT INTO public.branch_direct_use_allocations VALUES
('00000000-0000-0000-0000-000000000021',2);
INSERT INTO public.warehouse_movements VALUES
('00000000-0000-0000-0000-000000000011','opening',100),
('00000000-0000-0000-0000-000000000011','dispatch_to_branch',20),
('00000000-0000-0000-0000-000000000011','future_unknown_type',2);
INSERT INTO public.stock_transfers VALUES
('00000000-0000-0000-0000-000000000031','00000000-0000-0000-0000-000000000001',current_date,'issued',now(),null);
INSERT INTO public.stock_transfer_items VALUES
('00000000-0000-0000-0000-000000000041','00000000-0000-0000-0000-000000000031',4),
('00000000-0000-0000-0000-000000000042','00000000-0000-0000-0000-000000000031',5);
