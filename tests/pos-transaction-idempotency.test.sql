do $test$
begin
  if has_function_privilege('authenticated','public.akbms_create_pos_transaction(uuid,date,text,jsonb,text)','EXECUTE') then
    raise exception 'Legacy non-idempotent POS RPC remains executable by authenticated';
  end if;
  if not has_function_privilege('authenticated','public.akbms_create_pos_transaction_idempotent(uuid,date,text,jsonb,text,uuid)','EXECUTE') then
    raise exception 'Idempotent POS RPC is not executable by authenticated';
  end if;
  if has_table_privilege('authenticated','public.pos_transaction_requests','SELECT')
     or has_table_privilege('authenticated','public.pos_transaction_requests','INSERT') then
    raise exception 'Request ledger is directly accessible to authenticated';
  end if;
end;
$test$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
declare
  v_first uuid;
  v_retry uuid;
  v_second uuid;
  v_payload jsonb := '[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":2,"addons":[]}]'::jsonb;
begin
  v_first := public.akbms_create_pos_transaction_idempotent(
    '10000000-0000-0000-0000-000000000001',current_date,'QRIS',v_payload,'uji idempotensi',
    '30000000-0000-0000-0000-000000000001'
  );

  v_retry := public.akbms_create_pos_transaction_idempotent(
    '10000000-0000-0000-0000-000000000001',current_date,'QRIS',v_payload,'uji idempotensi',
    '30000000-0000-0000-0000-000000000001'
  );

  if v_first is distinct from v_retry then
    raise exception 'Retry did not return the original transaction id';
  end if;

  if (select count(*) from public.pos_transactions) <> 1 then
    raise exception 'Retry created a duplicate POS transaction';
  end if;

  begin
    perform public.akbms_create_pos_transaction_idempotent(
      '10000000-0000-0000-0000-000000000001',current_date,'QRIS',
      '[{"product_id":"20000000-0000-0000-0000-000000000002","quantity":1,"addons":[]}]'::jsonb,
      'payload berbeda','30000000-0000-0000-0000-000000000001'
    );
    raise exception 'EXPECTED_IDEMPOTENCY_PAYLOAD_MISMATCH';
  exception when others then
    if sqlerrm='EXPECTED_IDEMPOTENCY_PAYLOAD_MISMATCH' then raise; end if;
    if sqlerrm not like 'Kunci permintaan sudah digunakan%' then raise; end if;
  end;

  v_second := public.akbms_create_pos_transaction_idempotent(
    '10000000-0000-0000-0000-000000000001',current_date,'QRIS',v_payload,'pesanan baru',
    '30000000-0000-0000-0000-000000000002'
  );

  if v_second = v_first or (select count(*) from public.pos_transactions) <> 2 then
    raise exception 'A new request key did not create a distinct transaction';
  end if;
end;
$test$;
reset role;

-- Inactive actors and users outside the branch scope are rejected.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_create_pos_transaction_idempotent(
      '10000000-0000-0000-0000-000000000001',current_date,'Tunai','[]'::jsonb,null,
      '30000000-0000-0000-0000-000000000003'
    );
    raise exception 'EXPECTED_INACTIVE_ACTOR_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_INACTIVE_ACTOR_DENIAL' then raise; end if;
    if sqlerrm not like 'Akun ini tidak memiliki hak mencatat transaksi outlet%' then raise; end if;
  end;
end;
$test$;
reset role;

select 'POS idempotency tests passed' as result;
