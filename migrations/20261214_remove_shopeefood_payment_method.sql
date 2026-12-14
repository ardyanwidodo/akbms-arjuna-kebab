-- AKBMS migration: remove ShopeeFood as an accepted payment method.
-- Apply only after reviewing this migration in the development branch.
-- Existing historical ShopeeFood rows are intentionally preserved; this migration
-- prevents new POS transactions and daily-sales rows from using that method.

begin;

alter table public.pos_transactions
  drop constraint if exists pos_transactions_payment_method_check;

alter table public.pos_transactions
  add constraint pos_transactions_payment_method_check
  check (payment_method = any (array['Tunai','QRIS','GrabFood','GoFood']::text[]));

alter table public.daily_sales_items
  drop constraint if exists daily_sales_items_payment_method_check;

alter table public.daily_sales_items
  add constraint daily_sales_items_payment_method_check
  check (
    payment_method is null
    or payment_method = any (array['TUNAI','QRIS','GRABFOOD','GOFOOD']::text[])
  );

-- Keep the server-side RPC in sync with the table constraints.
do $migration$
declare
  v_definition text;
begin
  select pg_get_functiondef(
    'public.akbms_create_pos_transaction(uuid,date,text,jsonb,text)'::regprocedure
  ) into v_definition;

  if position('ShopeeFood' in v_definition) = 0 then
    raise exception 'Expected ShopeeFood allow-list entry was not found; aborting migration.';
  end if;

  v_definition := replace(v_definition, ',''ShopeeFood''', '');
  if position('ShopeeFood' in v_definition) > 0 then
    raise exception 'ShopeeFood remains in POS function after replacement; aborting migration.';
  end if;

  execute v_definition;
end
$migration$;

-- Keep the daily-sales RPC allow-list in sync with its table constraint.
do $migration$
declare
  v_definition text;
begin
  select pg_get_functiondef(
    'public.akbms_submit_daily_sales(uuid,date,jsonb,jsonb,text)'::regprocedure
  ) into v_definition;

  if position('SHOPEEFOOD' in v_definition) = 0 then
    raise exception 'Expected SHOPEEFOOD allow-list entry was not found in daily-sales RPC; aborting migration.';
  end if;

  v_definition := replace(v_definition, ',''SHOPEEFOOD''', '');
  if position('SHOPEEFOOD' in v_definition) > 0 then
    raise exception 'SHOPEEFOOD remains in daily-sales RPC after replacement; aborting migration.';
  end if;

  execute v_definition;
end
$migration$;

commit;
