-- Disposable fixture extension for stock-ledger read authorization tests.
-- Core roles and operational tables are created by the two preceding setup files.

insert into public.branch_inventory(branch_id,product_id,quantity)
values ('10000000-0000-0000-0000-000000000002',
        '70000000-0000-0000-0000-000000000001',12);

insert into public.inventory_movements(id,branch_id,product_id,movement_type,quantity,created_by)
values ('76100000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',
        '70000000-0000-0000-0000-000000000001','receipt',12,
        '00000000-0000-0000-0000-000000000001');

insert into public.daily_material_usage(id,branch_id,product_id,quantity)
values ('77100000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',
        '70000000-0000-0000-0000-000000000001',2);

insert into public.daily_recipe_consumption(id,branch_id,product_id,quantity)
values ('78100000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',
        '70000000-0000-0000-0000-000000000001',2);

insert into public.branch_direct_use_receipts(
 id,branch_id,product_id,quantity_received,quantity_returned_base,received_at
) values (
 '79100000-0000-0000-0000-000000000001',
 '10000000-0000-0000-0000-000000000002',
 '70000000-0000-0000-0000-000000000001',2,0,now()
);

insert into public.branch_direct_use_allocations(id,usage_id,receipt_id,quantity_base,created_at)
values ('7a100000-0000-0000-0000-000000000001',
        '7b000000-0000-0000-0000-000000000001',
        '79100000-0000-0000-0000-000000000001',0.5,now());

insert into public.stock_transfers(id,branch_id,transfer_date,status,issued_at)
values ('7c100000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',current_date,'issued',now());

insert into public.stock_transfer_items(id,transfer_id,product_id,quantity_sent)
values ('7d100000-0000-0000-0000-000000000001',
        '7c100000-0000-0000-0000-000000000001',
        '70000000-0000-0000-0000-000000000001',2);

insert into public.pos_transaction_ingredient_usage(id,transaction_id,branch_id,product_id,quantity)
values ('82100000-0000-0000-0000-000000000001',
        '7f000000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',
        '70000000-0000-0000-0000-000000000001',0.2);
