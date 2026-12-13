-- Seed warehouse stock rows with and without ledger movements.
update public.warehouse_inventory
set quantity=7
where product_id='70000000-0000-0000-0000-000000000001';

insert into public.warehouse_inventory(product_id,quantity)
values ('70000000-0000-0000-0000-000000000002',12);

insert into public.warehouse_movements(
 id,product_id,movement_type,quantity,created_by
) values (
 '88000000-0000-0000-0000-000000000001',
 '70000000-0000-0000-0000-000000000002',
 'receipt',12,
 '00000000-0000-0000-0000-000000000001'
);
