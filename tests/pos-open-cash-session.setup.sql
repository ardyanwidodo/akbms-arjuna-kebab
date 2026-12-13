create schema private;
create table public.cash_sessions(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null,
  status text not null
);
create table public.pos_transactions(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null,
  transaction_date date not null,
  payment_method text not null
);
