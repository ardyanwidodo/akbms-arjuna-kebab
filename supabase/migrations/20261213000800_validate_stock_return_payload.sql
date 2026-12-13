-- Harden warehouse-to-branch return payload validation.
-- A return must contain exactly one valid line for every product in the issued transfer.
-- Reject duplicate, unknown, missing, malformed, negative, and over-returned quantities.
-- Existing stock/ledger rows are changed only when an authorized user submits a return.

create or replace function public.akbms_return_stock_to_warehouse(
  p_transfer_id uuid,
  p_items jsonb,
  p_notes text default null
) returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_transfer public.stock_transfers%rowtype;
  v_line record;
  v_item jsonb;
  v_return numeric(14,3);
  v_branch_stock numeric(14,3);
  v_factor numeric(14,3);
  v_return_base numeric(14,3);
  v_remaining_base numeric(14,3);
  v_available_base numeric(14,3);
  v_receipt record;
  v_take numeric(14,3);
  v_line_count bigint;
  v_payload_count bigint;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  select * into v_transfer
  from public.stock_transfers
  where id = p_transfer_id
  for update;

  if not found then
    raise exception 'Dokumen pengiriman tidak ditemukan.';
  end if;
  if not public.can_manage_branch(v_transfer.branch_id) then
    raise exception 'Anda tidak memiliki hak mengelola stok cabang ini.';
  end if;
  if v_transfer.status <> 'issued' then
    raise exception 'Pengiriman ini sudah ditutup/dikembalikan.';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Data pengembalian wajib berupa daftar produk yang tidak kosong.';
  end if;

  -- Validate the entire payload before applying any stock movement.
  if exists (
    select 1
    from jsonb_array_elements(p_items) e(value)
    where jsonb_typeof(e.value) <> 'object'
       or coalesce(e.value->>'product_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(e.value->>'quantity_returned','') !~ '^[0-9]+([.][0-9]{1,3})?$'
  ) then
    raise exception 'Setiap baris pengembalian harus memiliki ID produk dan jumlah numerik yang valid (maksimal 3 angka desimal).';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) e(value)
    group by e.value->>'product_id'
    having count(*) > 1
  ) then
    raise exception 'Produk yang sama tidak boleh muncul lebih dari satu kali dalam daftar pengembalian.';
  end if;

  select count(*) into v_line_count
  from public.stock_transfer_items
  where transfer_id = p_transfer_id;

  select count(*) into v_payload_count
  from jsonb_array_elements(p_items);

  if v_line_count = 0 or v_payload_count <> v_line_count then
    raise exception 'Daftar pengembalian harus memuat tepat semua produk pada dokumen pengiriman.';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) e(value)
    where not exists (
      select 1
      from public.stock_transfer_items sti
      where sti.transfer_id = p_transfer_id
        and sti.product_id = (e.value->>'product_id')::uuid
    )
  ) then
    raise exception 'Daftar pengembalian memuat produk yang tidak ada pada dokumen pengiriman.';
  end if;

  for v_line in
    select sti.*, p.inventory_mode, p.stock_conversion_factor
    from public.stock_transfer_items sti
    join public.products p on p.id = sti.product_id
    where sti.transfer_id = p_transfer_id
    order by sti.product_id
    for update of sti
  loop
    select value into v_item
    from jsonb_array_elements(p_items)
    where value->>'product_id' = v_line.product_id::text;

    v_return := (v_item->>'quantity_returned')::numeric;
    if v_return < 0 then
      raise exception 'Jumlah pengembalian tidak boleh negatif.';
    end if;
    if v_return > v_line.quantity_sent then
      raise exception 'Jumlah pengembalian melebihi jumlah pengiriman untuk produk %.',v_line.product_id;
    end if;

    if v_line.inventory_mode = 'direct_use' then
      v_factor := v_line.stock_conversion_factor;
      if v_factor is null or v_factor <= 0 then
        raise exception 'Faktor konversi stok tidak valid untuk produk %.', v_line.product_id;
      end if;

      v_return_base := round(v_return * v_factor,3);
      v_remaining_base := v_return_base;

      -- Return from the newest receipt first. Earlier FIFO consumption
      -- allocations remain attached to their original receipt records.
      for v_receipt in
        select r.id, r.quantity_received, r.quantity_returned_base,
               coalesce((select sum(a.quantity_base)
                         from public.branch_direct_use_allocations a
                         where a.receipt_id = r.id),0) as used_base
        from public.branch_direct_use_receipts r
        where r.transfer_id = p_transfer_id
          and r.branch_id = v_transfer.branch_id
          and r.product_id = v_line.product_id
        order by r.received_at desc, r.id desc
        for update
      loop
        v_available_base := greatest(
          0,
          round(v_receipt.quantity_received * v_factor,3)
          - v_receipt.quantity_returned_base
          - v_receipt.used_base
        );
        if v_available_base > 0 and v_remaining_base > 0 then
          v_take := least(v_remaining_base,v_available_base);
          update public.branch_direct_use_receipts
          set quantity_returned_base = quantity_returned_base + v_take
          where id = v_receipt.id;
          v_remaining_base := v_remaining_base - v_take;
        end if;
        exit when v_remaining_base <= 0;
      end loop;

      if v_remaining_base > 0 then
        raise exception 'Pengembalian bahan melebihi stok yang belum terpakai. Produk %.',v_line.product_id;
      end if;
    else
      select quantity into v_branch_stock
      from public.branch_inventory
      where branch_id = v_transfer.branch_id
        and product_id = v_line.product_id
      for update;

      if coalesce(v_branch_stock,0) < v_return then
        raise exception 'Stok outlet tidak cukup untuk pengembalian produk %.',v_line.product_id;
      end if;

      if v_return > 0 then
        update public.branch_inventory
        set quantity = quantity - v_return, updated_at = now()
        where branch_id = v_transfer.branch_id and product_id = v_line.product_id;
      end if;
    end if;

    if v_return > 0 then
      insert into public.warehouse_inventory(product_id,quantity,updated_at)
      values(v_line.product_id,v_return,now())
      on conflict(product_id) do update
      set quantity = public.warehouse_inventory.quantity + excluded.quantity,
          updated_at = now();

      insert into public.warehouse_movements(
        product_id,movement_type,quantity,branch_id,transfer_id,notes,created_by
      )
      values(
        v_line.product_id,'return_from_branch',v_return,v_transfer.branch_id,
        p_transfer_id,nullif(trim(p_notes),''),auth.uid()
      );
    end if;

    update public.stock_transfer_items
    set quantity_returned = v_return
    where id = v_line.id;
  end loop;

  update public.stock_transfers
  set status = 'returned',
      returned_by = auth.uid(),
      returned_at = now(),
      return_notes = nullif(trim(p_notes),'')
  where id = p_transfer_id;
end;
$function$;

revoke all on function public.akbms_return_stock_to_warehouse(uuid,jsonb,text) from public, anon;
grant execute on function public.akbms_return_stock_to_warehouse(uuid,jsonb,text) to authenticated;

  ) then
    raise exception 'Setiap baris pengembalian harus memiliki ID produk dan jumlah numerik yang valid (maksimal 3 angka desimal).';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) e(value)
    group by e.value->>'product_id'
    having count(*) > 1
  ) then
    raise exception 'Produk yang sama tidak boleh muncul lebih dari satu kali dalam daftar pengembalian.';
  end if;

  select count(*) into v_line_count
  from public.stock_transfer_items
  where transfer_id = p_transfer_id;

  select count(*) into v_payload_count
  from jsonb_array_elements(p_items);

  if v_line_count = 0 or v_payload_count <> v_line_count then
    raise exception 'Daftar pengembalian harus memuat tepat semua produk pada dokumen pengiriman.';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) e(value)
    where not exists (
      select 1
      from public.stock_transfer_items sti
      where sti.transfer_id = p_transfer_id
        and sti.product_id = (e.value->>'product_id')::uuid
    )
  ) then
    raise exception 'Daftar pengembalian memuat produk yang tidak ada pada dokumen pengiriman.';
  end if;

  for v_line in
    select sti.*, p.inventory_mode, p.stock_conversion_factor
    from public.stock_transfer_items sti
    join public.products p on p.id = sti.product_id
    where sti.transfer_id = p_transfer_id
    order by sti.product_id
    for update of sti
  loop
    select value into v_item
    from jsonb_array_elements(p_items)
    where value->>'product_id' = v_line.product_id::text;

    v_return := (v_item->>'quantity_returned')::numeric;
    if v_return < 0 then
      raise exception 'Jumlah pengembalian tidak boleh negatif.';
    end if;
    if v_return > v_line.quantity_sent then
      raise exception 'Jumlah pengembalian melebihi jumlah pengiriman untuk produk %.',v_line.product_id;
    end if;

    if v_line.inventory_mode = 'direct_use' then
      v_factor := v_line.stock_conversion_factor;
      if v_factor is null or v_factor <= 0 then
        raise exception 'Faktor konversi stok tidak valid untuk produk %.', v_line.product_id;
      end if;

      v_return_base := round(v_return * v_factor,3);
      v_remaining_base := v_return_base;

      -- Return from the newest receipt first. Earlier FIFO consumption
      -- allocations remain attached to their original receipt records.
      for v_receipt in
        select r.id, r.quantity_received, r.quantity_returned_base,
               coalesce((select sum(a.quantity_base)
                         from public.branch_direct_use_allocations a
                         where a.receipt_id = r.id),0) as used_base
        from public.branch_direct_use_receipts r
        where r.transfer_id = p_transfer_id
          and r.branch_id = v_transfer.branch_id
          and r.product_id = v_line.product_id
        order by r.received_at desc, r.id desc
        for update
      loop
        v_available_base := greatest(
          0,
          round(v_receipt.quantity_received * v_factor,3)
          - v_receipt.quantity_returned_base
          - v_receipt.used_base
        );
        if v_available_base > 0 and v_remaining_base > 0 then
          v_take := least(v_remaining_base,v_available_base);
          update public.branch_direct_use_receipts
          set quantity_returned_base = quantity_returned_base + v_take
          where id = v_receipt.id;
          v_remaining_base := v_remaining_base - v_take;
        end if;
        exit when v_remaining_base <= 0;
      end loop;

      if v_remaining_base > 0 then
        raise exception 'Pengembalian bahan melebihi stok yang belum terpakai. Produk %.',v_line.product_id;
      end if;
    else
      select quantity into v_branch_stock
      from public.branch_inventory
      where branch_id = v_transfer.branch_id
        and product_id = v_line.product_id
      for update;

      if coalesce(v_branch_stock,0) < v_return then
        raise exception 'Stok outlet tidak cukup untuk pengembalian produk %.',v_line.product_id;
      end if;

      if v_return > 0 then
        update public.branch_inventory
        set quantity = quantity - v_return, updated_at = now()
        where branch_id = v_transfer.branch_id and product_id = v_line.product_id;
      end if;
    end if;

    if v_return > 0 then
      insert into public.warehouse_inventory(product_id,quantity,updated_at)
      values(v_line.product_id,v_return,now())
      on conflict(product_id) do update
      set quantity = public.warehouse_inventory.quantity + excluded.quantity,
          updated_at = now();

      insert into public.warehouse_movements(
        product_id,movement_type,quantity,branch_id,transfer_id,notes,created_by
      )
      values(
        v_line.product_id,'return_from_branch',v_return,v_transfer.branch_id,
        p_transfer_id,nullif(trim(p_notes),''),auth.uid()
      );
    end if;

    update public.stock_transfer_items
    set quantity_returned = v_return
    where id = v_line.id;
  end loop;

  update public.stock_transfers
  set status = 'returned',
      returned_by = auth.uid(),
      returned_at = now(),
      return_notes = nullif(trim(p_notes),'')
  where id = p_transfer_id;
end;
$function$;

revoke all on function public.akbms_return_stock_to_warehouse(uuid,jsonb,text) from public, anon;
grant execute on function public.akbms_return_stock_to_warehouse(uuid,jsonb,text) to authenticated;
