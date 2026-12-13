-- Align the legacy daily-sales ledger with the current payment policy.
-- NOT VALID preserves any historical ShopeeFood rows while rejecting new writes.
alter table public.daily_sales_items
  add constraint daily_sales_items_no_shopeefood
  check (payment_method is null or payment_method <> 'SHOPEEFOOD')
  not valid;
