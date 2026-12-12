select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;

-- Prepare an already committed request with its canonical fingerprint.
do $test$
declare
  v_items jsonb := '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb;
  v_hash text;
  v_existing uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_result uuid;
begin
  v_hash := encode(extensions.digest(convert_to(jsonb_build_object(
    'branch_id','10000000-0000-0000-0000-000000000001'::uuid,
    'transaction_date','2099-01-01'::date,
    'payment_method','Tunai',
    'items',v_items,
    'notes',''
  )::text,'UTF8'),'sha256'),'hex');

  insert into public.pos_transactions(
    id,branch_id,transaction_date,payment_method,created_by,notes,
    idempotency_key,idempotency_payload_hash
  ) values (
    v_existing,'10000000-0000-0000-0000-000000000001','2099-01-01',
    'Tunai','00000000-0000-0000-0000-000000000001',null,
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',v_hash
  );

  v_result := public.akbms_create_pos_transaction(
    '10000000-0000-0000-0000-000000000001','2099-01-01','Tunai',
    v_items,null,'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
  );
  if v_result <> v_existing then raise exception 'Exact retry did not return original transaction'; end if;
end;
$test$;

-- Same key with a different cart must be rejected.
do $test$
begin
  begin
    perform public.akbms_create_pos_transaction(
      '10000000-0000-0000-0000-000000000001','2099-01-01','Tunai',
      '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":2,"addons":[]}]'::jsonb,
      null,'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    );
    raise exception 'EXPECTED_PAYLOAD_MISMATCH';
  exception when others then
    if sqlerrm = 'EXPECTED_PAYLOAD_MISMATCH' then raise; end if;
  end;
end;
$test$;

-- The same key cannot be replayed by another cashier.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $test$
begin
  begin
    perform public.akbms_create_pos_transaction(
      '10000000-0000-0000-0000-000000000001','2099-01-01','Tunai',
      '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
      null,'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
    );
    raise exception 'EXPECTED_USER_MISMATCH';
  exception when others then
    if sqlerrm = 'EXPECTED_USER_MISMATCH' then raise; end if;
  end;
end;
$test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

-- Cash sales without an open cash session fail before inserting any transaction.
do $test$
begin
  begin
    perform public.akbms_create_pos_transaction(
      '10000000-0000-0000-0000-000000000001','2099-01-02','Tunai',
      '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
      null,'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
    );
    raise exception 'EXPECTED_NO_CASH_SESSION';
  exception when others then
    if sqlerrm = 'EXPECTED_NO_CASH_SESSION' then raise; end if;
  end;
  if exists(select 1 from public.pos_transactions where idempotency_key='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') then
    raise exception 'Cash sale without session inserted a transaction';
  end if;
end;
$test$;

insert into public.cash_sessions(branch_id,status)
values ('10000000-0000-0000-0000-000000000001','open');

-- Insufficient stock rolls back the transaction and every related row.
do $test$
begin
  begin
    perform public.akbms_create_pos_transaction(
      '10000000-0000-0000-0000-000000000001','2099-01-03','Tunai',
      '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
      null,'cccccccc-cccc-cccc-cccc-cccccccccccc'
    );
    raise exception 'EXPECTED_STOCK_SHORTAGE';
  exception when others then
    if sqlerrm = 'EXPECTED_STOCK_SHORTAGE' then raise; end if;
  end;
  if exists(select 1 from public.pos_transactions where idempotency_key='cccccccc-cccc-cccc-cccc-cccccccccccc') then
    raise exception 'Failed sale transaction was not rolled back';
  end if;
  if (select quantity from public.branch_inventory where product_id='20000000-0000-0000-0000-000000000002') <> 1 then
    raise exception 'Stock changed after failed transaction';
  end if;
end;
$test$;

-- Retry after correcting stock: transaction and stock movement happen once.
update public.branch_inventory
set quantity=5
where product_id='20000000-0000-0000-0000-000000000002';

do $test$
declare
  v_first uuid;
  v_retry uuid;
begin
  v_first := public.akbms_create_pos_transaction(
    '10000000-0000-0000-0000-000000000001','2099-01-03','Tunai',
    '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
    null,'cccccccc-cccc-cccc-cccc-cccccccccccc'
  );
  v_retry := public.akbms_create_pos_transaction(
    '10000000-0000-0000-0000-000000000001','2099-01-03','Tunai',
    '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
    null,'cccccccc-cccc-cccc-cccc-cccccccccccc'
  );
  if v_first <> v_retry then raise exception 'Retry returned a different transaction ID'; end if;
  if (select count(*) from public.pos_transactions where idempotency_key='cccccccc-cccc-cccc-cccc-cccccccccccc') <> 1 then
    raise exception 'Duplicate transaction was created';
  end if;
  if (select count(*) from public.pos_transaction_items where transaction_id=v_first) <> 1 then
    raise exception 'Duplicate transaction item was created';
  end if;
  if (select quantity from public.branch_inventory where product_id='20000000-0000-0000-0000-000000000002') <> 3 then
    raise exception 'Stock was not consumed exactly once';
  end if;
  if (select count(*) from public.inventory_movements where notes like '%'||v_first::text||'%') <> 1 then
    raise exception 'Inventory movement was not recorded exactly once';
  end if;
end;
$test$;

-- Non-cash sales remain available without an open cash session.
update public.cash_sessions set status='closed';
select public.akbms_create_pos_transaction(
  '10000000-0000-0000-0000-000000000001','2099-01-04','QRIS',
  '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"addons":[]}]'::jsonb,
  null,'dddddddd-dddd-dddd-dddd-dddddddddddd'
);


-- Cash sessions are created by the 03:00 WIB database job, not by direct clients.
do $test$
begin
  if has_table_privilege('authenticated','public.cash_sessions','INSERT')
     or has_column_privilege('authenticated','public.cash_sessions','status','INSERT') then
    raise exception 'Authenticated clients must not insert cash sessions directly';
  end if;
end;
$test$;

reset role;
select 'pos-cash-idempotency tests passed' as result;
