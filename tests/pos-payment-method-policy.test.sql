do $test$
begin
  if (select count(*) from public.pos_transactions where payment_method='ShopeeFood') <> 1 then
    raise exception 'Historical ShopeeFood transaction was not preserved';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid='public.pos_transactions'::regclass
      and conname='pos_transactions_no_shopeefood'
      and convalidated is false
  ) then
    raise exception 'ShopeeFood rejection constraint missing or unexpectedly validated';
  end if;

  begin
    insert into public.pos_transactions(payment_method) values('ShopeeFood');
    raise exception 'EXPECTED_SHOPEEFOOD_DENIAL';
  exception when check_violation then
    null;
  end;

  insert into public.pos_transactions(payment_method)
  values ('Tunai'),('QRIS'),('GrabFood'),('GoFood');

  if (select count(*) from public.pos_transactions) <> 5 then
    raise exception 'Allowed payment methods were not accepted or historical data changed';
  end if;
end;
$test$;

select 'ShopeeFood is rejected for new POS transactions; historical row preserved' as result;
