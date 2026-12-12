-- POS transaction safeguards: require an open cash session for cash sales,
-- serialize POS cash writes against cash closing, and make client retries idempotent.

alter table public.pos_transactions
  add column if not exists idempotency_key uuid,
  add column if not exists idempotency_payload_hash text;

alter table public.pos_transactions
  drop constraint if exists pos_transactions_idempotency_payload_hash_format;

alter table public.pos_transactions
  add constraint pos_transactions_idempotency_payload_hash_format
  check (idempotency_payload_hash is null or idempotency_payload_hash ~ '^[0-9a-f]{64} if not exists pos_transactions_idempotency_key_uidx
  on public.pos_transactions(idempotency_key)
  where idempotency_key is not null;

-- Disable the old client signature so all new transactions supply an idempotency key.
create or replace function public.akbms_create_pos_transaction(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  raise exception 'Versi kasir sudah diperbarui. Muat ulang halaman kasir sebelum membuat transaksi.';
end;
$function$;

revoke all on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text) from public, anon, authenticated;

create or replace function public.akbms_create_pos_transaction(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text,
  p_idempotency_key uuid
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tx uuid;
  v_existing_tx uuid;
  v_existing_branch uuid;
  v_existing_creator uuid;
  v_existing_payload_hash text;
  v_payload_hash text;
  v_cash_session_id uuid;
  v_item jsonb;
  v_addon jsonb;
  v_menu_id uuid;
  v_item_id uuid;
  v_qty numeric(14,3);
  v_price numeric(14,2);
  v_line_total numeric(14,2);
  v_ing record;
  v_addon_rec record;
  v_addon_qty numeric(14,3);
  v_addon_price numeric(14,2);
  v_addon_line_total numeric(14,2);
  v_need numeric(14,3);
  v_available numeric(14,3);
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  if not public.can_operate_pos_branch(p_branch_id) then
    raise exception 'Akun ini tidak memiliki hak mencatat transaksi outlet.';
  end if;

  if p_idempotency_key is null then
    raise exception 'Kunci transaksi tidak tersedia. Muat ulang halaman kasir.';
  end if;

  -- Hash the canonical request payload so a key cannot be reused for a
  -- different cart, payment method, date, branch, or note.
  v_payload_hash := encode(
    extensions.digest(
      convert_to(
        jsonb_build_object(
          'branch_id', p_branch_id,
          'transaction_date', p_transaction_date,
          'payment_method', p_payment_method,
          'items', p_items,
          'notes', coalesce(nullif(trim(p_notes), ''), '')
        )::text,
        'UTF8'
      ),
      'sha256'
    ),
    'hex'
  );

  -- Return a previously committed transaction only for the exact same request.
  select id,branch_id,created_by,idempotency_payload_hash
    into v_existing_tx,v_existing_branch,v_existing_creator,v_existing_payload_hash
  from public.pos_transactions
  where idempotency_key=p_idempotency_key;

  if found then
    if v_existing_branch<>p_branch_id or v_existing_creator<>auth.uid() then
      raise exception 'Kunci transaksi sudah digunakan untuk transaksi lain.';
    end if;
    if v_existing_payload_hash is distinct from v_payload_hash then
      raise exception 'Kunci transaksi sudah digunakan untuk isi transaksi yang berbeda.';
    end if;
    return v_existing_tx;
  end if;

  if not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
    raise exception 'Outlet tidak aktif atau tidak ditemukan.';
  end if;

  if p_transaction_date is null then
    raise exception 'Tanggal transaksi wajib diisi.';
  end if;

  if p_payment_method is null or p_payment_method not in ('Tunai','QRIS','ShopeeFood','GrabFood','GoFood') then
    raise exception 'Metode pembayaran tidak valid.';
  end if;

  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then
    raise exception 'Masukkan minimal satu menu.';
  end if;

  -- The cash close function locks this same row. Whichever operation obtains
  -- the lock first completes first; a sale cannot slip into a closed session.
  if p_payment_method='Tunai' then
    select id into v_cash_session_id
    from public.cash_sessions
    where branch_id=p_branch_id and status='open'
    for update;

    if not found then
      raise exception 'Belum ada sesi kas terbuka untuk outlet ini. Buka sesi kas sebelum mencatat pembayaran tunai.';
    end if;
  end if;

  insert into public.pos_transactions
    (branch_id,transaction_date,payment_method,created_by,notes,idempotency_key,idempotency_payload_hash)
  values
    (p_branch_id,p_transaction_date,p_payment_method,auth.uid(),
     nullif(trim(p_notes),''),p_idempotency_key,v_payload_hash)
  on conflict (idempotency_key) where idempotency_key is not null
  do nothing
  returning id into v_tx;

  -- Handles two concurrent requests that carry the same idempotency key.
  if v_tx is null then
    select id,branch_id,created_by,idempotency_payload_hash
      into v_existing_tx,v_existing_branch,v_existing_creator,v_existing_payload_hash
    from public.pos_transactions
    where idempotency_key=p_idempotency_key;

    if not found or v_existing_branch<>p_branch_id or v_existing_creator<>auth.uid() then
      raise exception 'Transaksi dengan kunci ini sudah diproses oleh permintaan lain.';
    end if;
    if v_existing_payload_hash is distinct from v_payload_hash then
      raise exception 'Kunci transaksi sudah digunakan untuk isi transaksi yang berbeda.';
    end if;
    return v_existing_tx;
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_menu_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::numeric;

    if v_qty is null or v_qty<=0 or v_qty<>trunc(v_qty) then
      raise exception 'Jumlah menu harus bilangan bulat lebih besar dari nol.';
    end if;

    if not exists (
      select 1 from public.products
      where id=v_menu_id and is_active=true and product_type='menu'
    ) then
      raise exception 'Menu tidak ditemukan atau tidak aktif.';
    end if;

    select coalesce(bp.sale_price,p.sale_price)
      into v_price
    from public.products p
    left join public.branch_product_prices bp
      on bp.product_id=p.id
     and bp.branch_id=p_branch_id
     and bp.is_active=true
    where p.id=v_menu_id;

    v_line_total := round(v_qty*v_price,2);

    insert into public.pos_transaction_items
      (transaction_id,menu_product_id,quantity,unit_price,line_total)
    values
      (v_tx,v_menu_id,v_qty,v_price,v_line_total)
    returning id into v_item_id;

    -- Pemakaian resep menu utama.
    for v_ing in
      select r.ingredient_product_id,r.quantity_per_sale,
             coalesce(r.quantity_unit,p.unit) as quantity_unit,
             p.product_name,p.inventory_mode
      from public.product_recipes r
      join public.products p on p.id=r.ingredient_product_id
      where r.menu_product_id=v_menu_id
    loop
      v_need := v_ing.quantity_per_sale*v_qty;

      if v_ing.inventory_mode='direct_use' then
        insert into public.pos_transaction_ingredient_usage
          (transaction_id,branch_id,menu_product_id,
           ingredient_product_id,quantity_used,quantity_unit)
        values
          (v_tx,p_branch_id,v_menu_id,v_ing.ingredient_product_id,
           v_need,v_ing.quantity_unit);
      else
        select quantity into v_available
        from public.branch_inventory
        where branch_id=p_branch_id
          and product_id=v_ing.ingredient_product_id
        for update;

        if coalesce(v_available,0)<v_need then
          raise exception
            'Stok outlet tidak cukup untuk bahan % (tersedia %, dibutuhkan %).',
            v_ing.product_name,coalesce(v_available,0),v_need;
        end if;

        update public.branch_inventory
        set quantity=quantity-v_need,updated_at=now()
        where branch_id=p_branch_id
          and product_id=v_ing.ingredient_product_id;

        insert into public.inventory_movements
          (branch_id,product_id,movement_type,quantity,notes,created_by)
        values
          (p_branch_id,v_ing.ingredient_product_id,'adjustment_out',v_need,
           'Pemakaian resep POS transaksi '||v_tx::text,auth.uid());
      end if;
    end loop;

    -- Add-on bersifat opsional. Jika tidak dikirim, transaksi menu tetap seperti sebelumnya.
    if v_item ? 'addons' then
      if jsonb_typeof(v_item->'addons')<>'array' then
        raise exception 'Format addons harus berupa array.';
      end if;

      for v_addon in
        select value from jsonb_array_elements(v_item->'addons')
      loop
        select m.addon_product_id,m.ingredient_product_id,
               m.quantity_per_addon,m.quantity_unit,
               a.product_name,a.sale_price,
               i.product_name as ingredient_name,
               i.cost_price
          into v_addon_rec
        from public.pos_addon_ingredients m
        join public.products a on a.id=m.addon_product_id
        join public.products i on i.id=m.ingredient_product_id
        where m.addon_product_id=(v_addon->>'product_id')::uuid
          and a.is_active=true;

        if not found then
          raise exception 'Topping tidak ditemukan atau belum memiliki relasi bahan baku.';
        end if;

        if v_addon_rec.product_name is null then
          raise exception 'Data topping tidak valid.';
        end if;

        if coalesce((v_addon->>'quantity')::numeric,1)<=0 then
          raise exception 'Jumlah topping harus lebih besar dari nol.';
        end if;

        v_addon_qty :=
          v_qty * coalesce((v_addon->>'quantity')::numeric,1)
          * v_addon_rec.quantity_per_addon;

        select coalesce(bp.sale_price,a.sale_price)
          into v_addon_price
        from public.products a
        left join public.branch_product_prices bp
          on bp.product_id=a.id
         and bp.branch_id=p_branch_id
         and bp.is_active=true
        where a.id=v_addon_rec.addon_product_id;

        v_addon_line_total := round(
          v_qty * coalesce((v_addon->>'quantity')::numeric,1)
          * v_addon_price,2
        );

        -- Add-on Patties/Keju adalah stok terukur (Pcs), bukan direct-use.
        select quantity into v_available
        from public.branch_inventory
        where branch_id=p_branch_id
          and product_id=v_addon_rec.ingredient_product_id
        for update;

        if coalesce(v_available,0)<v_addon_qty then
          raise exception
            'Stok bahan topping % tidak cukup (tersedia %, dibutuhkan %).',
            v_addon_rec.ingredient_name,coalesce(v_available,0),v_addon_qty;
        end if;

        update public.branch_inventory
        set quantity=quantity-v_addon_qty,updated_at=now()
        where branch_id=p_branch_id
          and product_id=v_addon_rec.ingredient_product_id;

        insert into public.inventory_movements
          (branch_id,product_id,movement_type,quantity,notes,created_by)
        values
          (p_branch_id,v_addon_rec.ingredient_product_id,'adjustment_out',
           v_addon_qty,
           'Pemakaian topping '||v_addon_rec.product_name||
           ' POS transaksi '||v_tx::text,auth.uid());

        insert into public.pos_transaction_item_addons
          (transaction_item_id,addon_product_id,ingredient_product_id,
           quantity,quantity_unit,unit_price,line_total)
        values
          (v_item_id,v_addon_rec.addon_product_id,
           v_addon_rec.ingredient_product_id,v_addon_qty,
           v_addon_rec.quantity_unit,v_addon_price,v_addon_line_total);
      end loop;
    end if;
  end loop;

  return v_tx;
end;
$function$;

revoke all on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text,uuid) from public, anon;
grant execute on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text,uuid) to authenticated;
);

create unique index if not exists pos_transactions_idempotency_key_uidx
  on public.pos_transactions(idempotency_key)
  where idempotency_key is not null;

-- Disable the old client signature so all new transactions supply an idempotency key.
create or replace function public.akbms_create_pos_transaction(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  raise exception 'Versi kasir sudah diperbarui. Muat ulang halaman kasir sebelum membuat transaksi.';
end;
$function$;

revoke all on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text) from public, anon, authenticated;

create or replace function public.akbms_create_pos_transaction(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text,
  p_idempotency_key uuid
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_tx uuid;
  v_existing_tx uuid;
  v_existing_branch uuid;
  v_existing_creator uuid;
  v_cash_session_id uuid;
  v_item jsonb;
  v_addon jsonb;
  v_menu_id uuid;
  v_item_id uuid;
  v_qty numeric(14,3);
  v_price numeric(14,2);
  v_line_total numeric(14,2);
  v_ing record;
  v_addon_rec record;
  v_addon_qty numeric(14,3);
  v_addon_price numeric(14,2);
  v_addon_line_total numeric(14,2);
  v_need numeric(14,3);
  v_available numeric(14,3);
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  if not public.can_operate_pos_branch(p_branch_id) then
    raise exception 'Akun ini tidak memiliki hak mencatat transaksi outlet.';
  end if;

  if p_idempotency_key is null then
    raise exception 'Kunci transaksi tidak tersedia. Muat ulang halaman kasir.';
  end if;

  -- Return a previously committed transaction for a retry of the same request.
  select id,branch_id,created_by
    into v_existing_tx,v_existing_branch,v_existing_creator
  from public.pos_transactions
  where idempotency_key=p_idempotency_key;

  if found then
    if v_existing_branch<>p_branch_id or v_existing_creator<>auth.uid() then
      raise exception 'Kunci transaksi sudah digunakan untuk transaksi lain.';
    end if;
    return v_existing_tx;
  end if;

  if not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
    raise exception 'Outlet tidak aktif atau tidak ditemukan.';
  end if;

  if p_transaction_date is null then
    raise exception 'Tanggal transaksi wajib diisi.';
  end if;

  if p_payment_method is null or p_payment_method not in ('Tunai','QRIS','ShopeeFood','GrabFood','GoFood') then
    raise exception 'Metode pembayaran tidak valid.';
  end if;

  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then
    raise exception 'Masukkan minimal satu menu.';
  end if;

  -- The cash close function locks this same row. Whichever operation obtains
  -- the lock first completes first; a sale cannot slip into a closed session.
  if p_payment_method='Tunai' then
    select id into v_cash_session_id
    from public.cash_sessions
    where branch_id=p_branch_id and status='open'
    for update;

    if not found then
      raise exception 'Belum ada sesi kas terbuka untuk outlet ini. Buka sesi kas sebelum mencatat pembayaran tunai.';
    end if;
  end if;

  insert into public.pos_transactions
    (branch_id,transaction_date,payment_method,created_by,notes,idempotency_key)
  values
    (p_branch_id,p_transaction_date,p_payment_method,auth.uid(),
     nullif(trim(p_notes),''),p_idempotency_key)
  on conflict (idempotency_key) where idempotency_key is not null
  do nothing
  returning id into v_tx;

  -- Handles two concurrent requests that carry the same idempotency key.
  if v_tx is null then
    select id,branch_id,created_by
      into v_existing_tx,v_existing_branch,v_existing_creator
    from public.pos_transactions
    where idempotency_key=p_idempotency_key;

    if not found or v_existing_branch<>p_branch_id or v_existing_creator<>auth.uid() then
      raise exception 'Transaksi dengan kunci ini sudah diproses oleh permintaan lain.';
    end if;
    return v_existing_tx;
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_menu_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::numeric;

    if v_qty is null or v_qty<=0 or v_qty<>trunc(v_qty) then
      raise exception 'Jumlah menu harus bilangan bulat lebih besar dari nol.';
    end if;

    if not exists (
      select 1 from public.products
      where id=v_menu_id and is_active=true and product_type='menu'
    ) then
      raise exception 'Menu tidak ditemukan atau tidak aktif.';
    end if;

    select coalesce(bp.sale_price,p.sale_price)
      into v_price
    from public.products p
    left join public.branch_product_prices bp
      on bp.product_id=p.id
     and bp.branch_id=p_branch_id
     and bp.is_active=true
    where p.id=v_menu_id;

    v_line_total := round(v_qty*v_price,2);

    insert into public.pos_transaction_items
      (transaction_id,menu_product_id,quantity,unit_price,line_total)
    values
      (v_tx,v_menu_id,v_qty,v_price,v_line_total)
    returning id into v_item_id;

    -- Pemakaian resep menu utama.
    for v_ing in
      select r.ingredient_product_id,r.quantity_per_sale,
             coalesce(r.quantity_unit,p.unit) as quantity_unit,
             p.product_name,p.inventory_mode
      from public.product_recipes r
      join public.products p on p.id=r.ingredient_product_id
      where r.menu_product_id=v_menu_id
    loop
      v_need := v_ing.quantity_per_sale*v_qty;

      if v_ing.inventory_mode='direct_use' then
        insert into public.pos_transaction_ingredient_usage
          (transaction_id,branch_id,menu_product_id,
           ingredient_product_id,quantity_used,quantity_unit)
        values
          (v_tx,p_branch_id,v_menu_id,v_ing.ingredient_product_id,
           v_need,v_ing.quantity_unit);
      else
        select quantity into v_available
        from public.branch_inventory
        where branch_id=p_branch_id
          and product_id=v_ing.ingredient_product_id
        for update;

        if coalesce(v_available,0)<v_need then
          raise exception
            'Stok outlet tidak cukup untuk bahan % (tersedia %, dibutuhkan %).',
            v_ing.product_name,coalesce(v_available,0),v_need;
        end if;

        update public.branch_inventory
        set quantity=quantity-v_need,updated_at=now()
        where branch_id=p_branch_id
          and product_id=v_ing.ingredient_product_id;

        insert into public.inventory_movements
          (branch_id,product_id,movement_type,quantity,notes,created_by)
        values
          (p_branch_id,v_ing.ingredient_product_id,'adjustment_out',v_need,
           'Pemakaian resep POS transaksi '||v_tx::text,auth.uid());
      end if;
    end loop;

    -- Add-on bersifat opsional. Jika tidak dikirim, transaksi menu tetap seperti sebelumnya.
    if v_item ? 'addons' then
      if jsonb_typeof(v_item->'addons')<>'array' then
        raise exception 'Format addons harus berupa array.';
      end if;

      for v_addon in
        select value from jsonb_array_elements(v_item->'addons')
      loop
        select m.addon_product_id,m.ingredient_product_id,
               m.quantity_per_addon,m.quantity_unit,
               a.product_name,a.sale_price,
               i.product_name as ingredient_name,
               i.cost_price
          into v_addon_rec
        from public.pos_addon_ingredients m
        join public.products a on a.id=m.addon_product_id
        join public.products i on i.id=m.ingredient_product_id
        where m.addon_product_id=(v_addon->>'product_id')::uuid
          and a.is_active=true;

        if not found then
          raise exception 'Topping tidak ditemukan atau belum memiliki relasi bahan baku.';
        end if;

        if v_addon_rec.product_name is null then
          raise exception 'Data topping tidak valid.';
        end if;

        if coalesce((v_addon->>'quantity')::numeric,1)<=0 then
          raise exception 'Jumlah topping harus lebih besar dari nol.';
        end if;

        v_addon_qty :=
          v_qty * coalesce((v_addon->>'quantity')::numeric,1)
          * v_addon_rec.quantity_per_addon;

        select coalesce(bp.sale_price,a.sale_price)
          into v_addon_price
        from public.products a
        left join public.branch_product_prices bp
          on bp.product_id=a.id
         and bp.branch_id=p_branch_id
         and bp.is_active=true
        where a.id=v_addon_rec.addon_product_id;

        v_addon_line_total := round(
          v_qty * coalesce((v_addon->>'quantity')::numeric,1)
          * v_addon_price,2
        );

        -- Add-on Patties/Keju adalah stok terukur (Pcs), bukan direct-use.
        select quantity into v_available
        from public.branch_inventory
        where branch_id=p_branch_id
          and product_id=v_addon_rec.ingredient_product_id
        for update;

        if coalesce(v_available,0)<v_addon_qty then
          raise exception
            'Stok bahan topping % tidak cukup (tersedia %, dibutuhkan %).',
            v_addon_rec.ingredient_name,coalesce(v_available,0),v_addon_qty;
        end if;

        update public.branch_inventory
        set quantity=quantity-v_addon_qty,updated_at=now()
        where branch_id=p_branch_id
          and product_id=v_addon_rec.ingredient_product_id;

        insert into public.inventory_movements
          (branch_id,product_id,movement_type,quantity,notes,created_by)
        values
          (p_branch_id,v_addon_rec.ingredient_product_id,'adjustment_out',
           v_addon_qty,
           'Pemakaian topping '||v_addon_rec.product_name||
           ' POS transaksi '||v_tx::text,auth.uid());

        insert into public.pos_transaction_item_addons
          (transaction_item_id,addon_product_id,ingredient_product_id,
           quantity,quantity_unit,unit_price,line_total)
        values
          (v_item_id,v_addon_rec.addon_product_id,
           v_addon_rec.ingredient_product_id,v_addon_qty,
           v_addon_rec.quantity_unit,v_addon_price,v_addon_line_total);
      end loop;
    end if;
  end loop;

  return v_tx;
end;
$function$;

revoke all on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text,uuid) from public, anon;
grant execute on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text,uuid) to authenticated;
