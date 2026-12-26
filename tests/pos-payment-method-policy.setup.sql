create table public.pos_transactions(
  id bigint generated always as identity primary key,
  payment_method text not null,
  constraint pos_transactions_payment_method_check
    check (payment_method in ('Tunai','QRIS','ShopeeFood','GrabFood','GoFood'))
);

-- A historical ShopeeFood row must remain readable after the migration.
insert into public.pos_transactions(payment_method) values('ShopeeFood');
