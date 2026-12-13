create table public.daily_sales_items (
  id bigint generated always as identity primary key,
  payment_method text,
  constraint daily_sales_items_payment_method_check
    check (payment_method is null or payment_method in ('TUNAI','QRIS','SHOPEEFOOD','GRABFOOD','GOFOOD'))
);
insert into public.daily_sales_items(payment_method) values ('SHOPEEFOOD');
