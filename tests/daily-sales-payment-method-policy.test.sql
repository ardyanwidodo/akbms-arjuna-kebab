do $test$
begin
  if (select count(*) from public.daily_sales_items where payment_method='SHOPEEFOOD') <> 1 then
    raise exception 'Historical ShopeeFood daily-sales row was not preserved';
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.daily_sales_items'::regclass
      and conname='daily_sales_items_no_shopeefood'
      and convalidated is false
  ) then
    raise exception 'Daily-sales ShopeeFood rejection constraint missing or unexpectedly validated';
  end if;
  begin
    insert into public.daily_sales_items(payment_method) values ('SHOPEEFOOD');
    raise exception 'EXPECTED_SHOPEEFOOD_DENIAL';
  exception when check_violation then
    null;
  end;
  insert into public.daily_sales_items(payment_method) values ('TUNAI'),('QRIS'),('GRABFOOD'),('GOFOOD'),(null);
  if (select count(*) from public.daily_sales_items) <> 6 then
    raise exception 'Allowed daily-sales payment methods were not accepted or historical data changed';
  end if;
end;
$test$;
select 'Daily-sales rejects new ShopeeFood while preserving historical rows' as result;
