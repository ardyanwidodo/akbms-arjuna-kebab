-- Stop accepting ShopeeFood for new POS transactions while preserving
-- any historical rows that may exist in another deployment.
-- NOT VALID preserves legacy data but enforces the predicate on new writes.

alter table public.pos_transactions
  add constraint pos_transactions_no_shopeefood
  check (payment_method <> 'ShopeeFood')
  not valid;
