create or replace function public.test_expect_stock_return_rejected(
  p_transfer_id uuid,
  p_items jsonb,
  p_expected_fragment text
) returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_error text;
begin
  begin
    perform public.akbms_return_stock_to_warehouse(p_transfer_id,p_items,null);
  exception when others then
    v_error := sqlerrm;
  end;

  if v_error is null then
    raise exception 'Expected stock return rejection containing: %',p_expected_fragment;
  end if;
  if position(p_expected_fragment in v_error) = 0 then
    raise exception 'Unexpected stock return error. Expected %, received %',p_expected_fragment,v_error;
  end if;
end;
$function$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;

-- Ordinary warehouse return, all transfer lines included.
select public.akbms_return_stock_to_warehouse(
 'd1000000-0000-0000-0000-000000000001',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":4}]'::jsonb,
 'Sisa stok harian'
);
reset role;

do $test$
begin
  if (select quantity from public.branch_inventory
      where branch_id='a0000000-0000-0000-0000-000000000001'
        and product_id='a1000000-0000-0000-0000-000000000001') <> 46 then
    raise exception 'Standard return did not reduce branch stock by the returned quantity';
  end if;
  if (select quantity from public.warehouse_inventory
      where product_id='a1000000-0000-0000-0000-000000000001') <> 4 then
    raise exception 'Standard return did not increase warehouse stock';
  end if;
  if (select count(*) from public.warehouse_movements
      where transfer_id='d1000000-0000-0000-0000-000000000001'
        and movement_type='return_from_branch') <> 1 then
    raise exception 'Standard return ledger movement was not recorded exactly once';
  end if;
  if (select status from public.stock_transfers
      where id='d1000000-0000-0000-0000-000000000001') <> 'returned' then
    raise exception 'Successful return did not close the transfer';
  end if;
  if (select quantity_returned from public.stock_transfer_items
      where transfer_id='d1000000-0000-0000-0000-000000000001') <> 4 then
    raise exception 'Returned quantity was not saved on transfer line';
  end if;
end;
$test$;

-- The payload must be a non-empty JSON array.
set role authenticated;
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002','{}'::jsonb,'Data pengembalian wajib berupa daftar produk'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002','null'::jsonb,'Data pengembalian wajib berupa daftar produk'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002','[]'::jsonb,'sedikitnya satu produk'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002','[1,2]'::jsonb,'Setiap baris pengembalian'
);

-- Invalid UUID/quantity format and negative values are rejected before any write.
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"bukan-uuid","quantity_returned":1}]'::jsonb,
 'Setiap baris pengembalian'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":"satu"}]'::jsonb,
 'Setiap baris pengembalian'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":-1},{"product_id":"b1000000-0000-0000-0000-000000000002","quantity_returned":0}]'::jsonb,
 'Setiap baris pengembalian'
);

-- Duplicate UUIDs are detected after normalization, including mixed-case UUID text.
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":1},{"product_id":"A1000000-0000-0000-0000-000000000001","quantity_returned":1}]'::jsonb,
 'Produk yang sama tidak boleh muncul lebih dari satu kali'
);

-- Exactly one valid entry for each sent product is mandatory.
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":1}]'::jsonb,
 'harus memuat tepat semua produk'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":1},{"product_id":"c1000000-0000-0000-0000-000000000003","quantity_returned":1}]'::jsonb,
 'produk yang tidak ada pada dokumen pengiriman'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000002',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":11},{"product_id":"b1000000-0000-0000-0000-000000000002","quantity_returned":0}]'::jsonb,
 'melebihi jumlah pengiriman'
);

-- Uppercase UUID text must still match and process the corresponding line correctly.
select public.akbms_return_stock_to_warehouse(
 'd1000000-0000-0000-0000-000000000005',
 '[{"product_id":"B1000000-0000-0000-0000-000000000002","quantity_returned":2}]'::jsonb,
 'Uppercase UUID payload'
);
reset role;

do $test$
begin
  if (select quantity from public.branch_inventory
      where branch_id='a0000000-0000-0000-0000-000000000001'
        and product_id='b1000000-0000-0000-0000-000000000002') <> 38 then
    raise exception 'Uppercase UUID did not match the stock transfer line correctly';
  end if;
  if (select quantity from public.warehouse_inventory
      where product_id='b1000000-0000-0000-0000-000000000002') <> 2 then
    raise exception 'Uppercase UUID return was not credited to warehouse inventory';
  end if;
end;
$test$;

-- Direct-use return can only reclaim unconsumed quantities.
set role authenticated;
select public.akbms_return_stock_to_warehouse(
 'd1000000-0000-0000-0000-000000000003',
 '[{"product_id":"c1000000-0000-0000-0000-000000000003","quantity_returned":1.5}]'::jsonb,
 'Sisa bahan'
);
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000006',
 '[{"product_id":"c1000000-0000-0000-0000-000000000003","quantity_returned":1.6}]'::jsonb,
 'melebihi stok yang belum terpakai'
);
reset role;

do $test$
begin
  if (select quantity_returned_base from public.branch_direct_use_receipts
      where id='f1000000-0000-0000-0000-000000000001') <> 150 then
    raise exception 'Direct-use return did not update returned base quantity';
  end if;
  if (select quantity_returned_base from public.branch_direct_use_receipts
      where id='f1000000-0000-0000-0000-000000000002') <> 0 then
    raise exception 'Rejected direct-use return partially changed receipt quantities';
  end if;
  if (select quantity from public.warehouse_inventory
      where product_id='c1000000-0000-0000-0000-000000000003') <> 1.5 then
    raise exception 'Direct-use return did not credit the warehouse ledger quantity';
  end if;
end;
$test$;

-- A user outside the transfer branch cannot return the transfer.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000004',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":1}]'::jsonb,
 'tidak memiliki hak mengelola stok cabang'
);
reset role;

-- Closed/returned transfer cannot be processed a second time.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
select public.test_expect_stock_return_rejected(
 'd1000000-0000-0000-0000-000000000001',
 '[{"product_id":"a1000000-0000-0000-0000-000000000001","quantity_returned":1}]'::jsonb,
 'sudah ditutup/dikembalikan'
);
reset role;

-- Function must be callable only by authenticated users, not anonymous callers.
do $test$
begin
  if has_function_privilege('anon','public.akbms_return_stock_to_warehouse(uuid,jsonb,text)','EXECUTE') then
    raise exception 'Anonymous execution is unexpectedly granted';
  end if;
  if not has_function_privilege('authenticated','public.akbms_return_stock_to_warehouse(uuid,jsonb,text)','EXECUTE') then
    raise exception 'Authenticated execution grant is missing';
  end if;
end;
$test$;

select 'stock return payload and ledger tests passed' as result;
