-- AKBMS operational Admin (cashier-cover) permissions.
-- Run only after 20261213000300_add_operational_admin_role.sql has committed.
-- This role is global and read-only except POS transactions and warehouse receipts.
-- It is deliberately NOT treated as Owner/Admin Pusat/Manager Global.

create or replace function public.is_operational_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select auth.uid() is not null and exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = auth.uid()
      and bm.branch_id is null
      and bm.role = 'admin'::public.akbms_role
  );
$function$;

revoke all on function public.is_operational_admin() from public, anon;
grant execute on function public.is_operational_admin() to authenticated, service_role;

-- Admin can use POS at any active outlet, but cannot manage the outlet.
create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select auth.uid() is not null
    and target_branch is not null
    and exists (
      select 1 from public.branches b
      where b.id = target_branch and b.is_active = true
    )
    and (
      public.is_global_admin()
      or public.is_global_manager()
      or public.is_operational_admin()
      or public.can_manage_branch(target_branch)
      or exists (
        select 1 from public.branch_memberships bm
        where bm.user_id = auth.uid()
          and bm.branch_id = target_branch
          and bm.role = 'employee'::public.akbms_role
      )
    );
$function$;

revoke all on function public.can_operate_pos_branch(uuid) from public, anon;
grant execute on function public.can_operate_pos_branch(uuid) to authenticated, service_role;

-- Warehouse visibility is read-only for operational Admin. Only receipt is writable.
create or replace function public.akbms_adjust_warehouse_stock(
  p_product_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_id uuid;
  v_current numeric(14,3);
  v_is_admin boolean := public.is_operational_admin();
  v_can_manage boolean := public.is_owner() or public.is_global_manager();
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  if not v_can_manage and not v_is_admin then
    raise exception 'Akun ini tidak memiliki hak mencatat stok gudang.';
  end if;

  if p_movement_type is null then
    raise exception 'Jenis pergerakan gudang wajib dipilih.';
  end if;

  if v_is_admin and p_movement_type <> 'receipt' then
    raise exception 'Admin hanya boleh mencatat barang masuk dari pemasok.';
  end if;

  if p_movement_type not in ('opening','receipt','adjustment_in','adjustment_out') then
    raise exception 'Jenis pergerakan gudang tidak valid.';
  end if;
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Jumlah harus lebih besar dari nol.';
  end if;
  if not exists (
    select 1 from public.products
    where id = p_product_id and is_active = true
      and (not v_is_admin or product_type = 'ingredient')
  ) then
    raise exception 'Produk bahan baku tidak ditemukan atau tidak aktif.';
  end if;

  select coalesce(quantity,0) into v_current
  from public.warehouse_inventory
  where product_id = p_product_id
  for update;
  if not found then v_current := 0; end if;

  if p_movement_type = 'opening' then
    if v_current <> 0 or exists (
      select 1 from public.warehouse_movements
      where product_id = p_product_id and movement_type = 'opening'
    ) then
      raise exception 'Stok awal produk ini sudah pernah dicatat atau stoknya sudah ada. Gunakan Barang masuk dari pemasok atau Penyesuaian tambah.';
    end if;
  end if;

  insert into public.warehouse_inventory(product_id,quantity,updated_at)
  values (
    p_product_id,
    case when p_movement_type = 'adjustment_out' then -p_quantity else p_quantity end,
    now()
  )
  on conflict(product_id) do update
    set quantity = public.warehouse_inventory.quantity + excluded.quantity,
        updated_at = now();

  if exists (
    select 1 from public.warehouse_inventory
    where product_id = p_product_id and quantity < 0
  ) then
    raise exception 'Stok gudang tidak mencukupi.';
  end if;

  insert into public.warehouse_movements(
    product_id,movement_type,quantity,notes,created_by
  )
  values (
    p_product_id,p_movement_type,p_quantity,nullif(trim(p_notes),''),auth.uid()
  )
  returning id into v_id;

  return v_id;
end;
$function$;

revoke all on function public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) from public, anon;
grant execute on function public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) to authenticated;

-- Treat the operational Admin as a global read-only branch member.
-- This also unlocks the existing direct-use stock summary RPC and SELECT policies.


-- Admin needs read-only direct-use stock summary without broadening
-- is_branch_member(), which is also used by expense INSERT policies.
create or replace function public.akbms_get_branch_direct_use_stock(p_branch_id uuid)
returns table(product_id uuid, quantity_available numeric)
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if not (
    public.is_operational_admin()
    or public.is_branch_member(p_branch_id)
    or public.can_manage_branch(p_branch_id)
  ) then
    raise exception 'Anda tidak memiliki akses ke stok outlet ini.';
  end if;

  return query
  select p.id,
    coalesce(sum(greatest(
      0,
      round(r.quantity_received * p.stock_conversion_factor,3)
      - r.quantity_returned_base
      - coalesce(u.used_base,0)
    )),0) / nullif(p.stock_conversion_factor,0) as quantity_available
  from public.products p
  left join public.branch_direct_use_receipts r
    on r.product_id=p.id and r.branch_id=p_branch_id
  left join lateral (
    select sum(a.quantity_base) as used_base
    from public.branch_direct_use_allocations a
    where a.receipt_id=r.id
  ) u on true
  where p.inventory_mode='direct_use'
  group by p.id,p.stock_conversion_factor;
end;
$function$;

-- Admin may inspect cash reconciliation totals but cannot open, close, or hand over cash.
create or replace function public.akbms_get_cash_reconciliation(p_session_id uuid)
returns table (
  opening_cash numeric,
  cash_sales numeric,
  approved_cash_expenses numeric,
  expected_cash numeric
)
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_session public.cash_sessions%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  select * into v_session
  from public.cash_sessions
  where id = p_session_id;

  if not found then
    raise exception 'Sesi kas tidak ditemukan.';
  end if;

  if not (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(v_session.branch_id)
  ) then
    raise exception 'Anda tidak memiliki akses rekonsiliasi kas sesi ini.';
  end if;

  return query
  with sales as (
    select coalesce(sum(t.total_amount),0) amount
    from public.pos_transactions t
    where t.branch_id = v_session.branch_id
      and t.payment_method = 'Tunai'
      and t.status = 'completed'
      and t.created_at >= v_session.opened_at
      and t.created_at <= coalesce(v_session.closed_at,now())
  ),
  expenses as (
    select coalesce(sum(e.amount),0) amount
    from public.operational_expenses e
    where e.branch_id = v_session.branch_id
      and e.payment_method = 'Tunai'
      and e.status = 'approved'
      and e.approved_at >= v_session.opened_at
      and e.approved_at <= coalesce(v_session.closed_at,now())
  )
  select v_session.opening_cash,sales.amount,expenses.amount,
         v_session.opening_cash + sales.amount - expenses.amount
  from sales,expenses;
end;
$function$;

-- Owner alone may assign the global operational Admin role.
-- Preserve the Owner-only first assignment rule introduced by the invite flow.
create or replace function public.akbms_apply_employee_assignment(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_branch_id uuid,
  p_role text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_employee public.employee_records%rowtype;
  v_is_owner boolean;
  v_is_global_manager boolean;
  v_is_branch_manager boolean;
  v_has_membership boolean;
  v_has_protected_role boolean;
begin
  if p_actor_user_id is null or p_employee_id is null then
    raise exception 'Akun pemohon dan karyawan wajib diisi.';
  end if;
  if p_role not in ('employee','branch_manager','central_admin','admin') then
    raise exception 'Peran tidak valid.';
  end if;
  if p_role = 'employee' and p_branch_id is null then
    raise exception 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  end if;
  if p_role in ('central_admin','admin') and p_branch_id is not null then
    raise exception 'Admin Pusat dan Admin operasional harus memiliki akses global tanpa outlet.';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches where id = p_branch_id and is_active = true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'owner' and branch_id is null
  ) into v_is_owner;
  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager' and branch_id is null
  ) into v_is_global_manager;
  select exists (
    select 1 from public.branch_memberships
    where user_id = p_actor_user_id and role = 'branch_manager' and branch_id = p_branch_id
  ) into v_is_branch_manager;

  if not v_is_owner and not v_is_global_manager and not v_is_branch_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  end if;
  if p_role in ('branch_manager','central_admin','admin') and not v_is_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager, Admin Pusat, atau Admin operasional.';
  end if;

  select * into v_employee
  from public.employee_records
  where id = p_employee_id
  for update;
  if not found then raise exception 'Data karyawan tidak ditemukan.'; end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Penugasan hanya dapat diubah untuk karyawan aktif.';
  end if;
  if v_employee.auth_user_id is null then
    raise exception 'Akun karyawan belum terhubung.';
  end if;

  -- A branch manager may only change an employee who is already assigned
  -- to that same branch. Global managers and Owner retain their broader scope.
  if not v_is_owner and not v_is_global_manager and not exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = v_employee.auth_user_id
      and bm.branch_id = p_branch_id
      and bm.role = 'employee'
  ) then
    raise exception 'Manager Cabang hanya dapat mengelola karyawan pada outletnya sendiri.';
  end if;
  if exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id and role = 'owner'
  ) then
    raise exception 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  end if;

  select exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id
  ) into v_has_membership;
  select exists (
    select 1 from public.branch_memberships
    where user_id = v_employee.auth_user_id
      and role in ('owner','central_admin','admin','branch_manager')
  ) into v_has_protected_role;

  if v_has_protected_role and not v_is_owner then
    raise exception 'Hanya Owner yang dapat mengubah akun Owner, Manager, Admin Pusat, atau Admin Operasional.';
  end if;

  if not v_has_membership and not v_is_owner then
    raise exception 'Pendaftaran baru hanya dapat disetujui dan diberi penugasan pertama oleh Owner.';
  end if;

  delete from public.branch_memberships
  where user_id = v_employee.auth_user_id
    and role in ('employee','branch_manager','central_admin','admin');

  insert into public.branch_memberships(user_id,branch_id,role)
  values (v_employee.auth_user_id,p_branch_id,p_role::public.akbms_role);

  update public.employee_records
  set branch_id = p_branch_id, updated_at = now()
  where id = p_employee_id;

  return jsonb_build_object('success',true,'branch_id',p_branch_id,'role',p_role);
end;
$function$;

revoke all on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) to service_role;

-- Grant only the columns required by operational screens.
-- RLS still restricts rows; column grants additionally keep HPP/COGS fields
-- out of direct authenticated reads. Owner financial reports use the existing
-- Owner-authorized financial RPC rather than exposing raw COGS columns.
grant select (
  id, usage_id, receipt_id, quantity_base, created_at
) on public.branch_direct_use_allocations to authenticated;

grant select (
  id, branch_id, sales_date, status, total_quantity, total_revenue,
  submitted_by, submitted_at, notes
) on public.daily_sales to authenticated;

grant select (
  id, daily_sale_id, menu_product_id, quantity, unit_price, line_total,
  payment_method
) on public.daily_sales_items to authenticated;

grant select (
  id, transaction_item_id, addon_product_id, ingredient_product_id,
  quantity, quantity_unit, unit_price, line_total, created_at
) on public.pos_transaction_item_addons to authenticated;

grant select (
  id, transaction_id, menu_product_id, quantity, unit_price, line_total
) on public.pos_transaction_items to authenticated;

grant select (
  id, branch_id, transaction_no, transaction_date, payment_method,
  total_quantity, total_amount, status, notes, created_by, created_at,
  voided_by, voided_at
) on public.pos_transactions to authenticated;

-- Return one signed warehouse-ledger total per ingredient for the audit screen.
-- Aggregate in PostgreSQL so the browser does not download the complete movement history.
create or replace function public.akbms_get_warehouse_ledger_balances()
returns table (
  product_id uuid,
  ledger_quantity numeric,
  unknown_movement_count bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if not (
    public.is_owner()
    or public.is_global_manager()
    or public.is_operational_admin()
  ) then
    raise exception 'Anda tidak memiliki akses audit stok gudang.';
  end if;

  return query
  select
    wm.product_id,
    coalesce(sum(case
      when wm.movement_type in ('opening','receipt','adjustment_in','return_from_branch')
        then wm.quantity
      when wm.movement_type in ('adjustment_out','dispatch_to_branch')
        then -wm.quantity
      else 0
    end),0)::numeric as ledger_quantity,
    count(*) filter (
      where wm.movement_type not in (
        'opening','receipt','adjustment_in','adjustment_out',
        'dispatch_to_branch','return_from_branch'
      )
    ) as unknown_movement_count
  from public.warehouse_movements wm
  group by wm.product_id;
end;
$function$;

revoke all on function public.akbms_get_warehouse_ledger_balances() from public, anon;
grant execute on function public.akbms_get_warehouse_ledger_balances() to authenticated;

-- Read-only global visibility for Admin across the operational records requested.
create policy operational_admin_branches_read
  on public.branches for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_memberships_read
  on public.branch_memberships for select to authenticated
  using (
    public.is_operational_admin()
    and (user_id = auth.uid() or exists (
      select 1 from public.employee_records er
      where er.auth_user_id = branch_memberships.user_id
    ))
  );
create policy operational_admin_profiles_read
  on public.profiles for select to authenticated
  using (
    public.is_operational_admin()
    and (id = auth.uid() or exists (
      select 1 from public.employee_records er
      where er.auth_user_id = profiles.id
    ))
  );
create policy operational_admin_employee_records_read
  on public.employee_records for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_schedules_read
  on public.employee_schedules for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_attendance_read
  on public.attendance_records for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_employee_pay_settings_read
  on public.employee_pay_settings for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_payroll_items_read
  on public.payroll_items for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_payroll_runs_read
  on public.payroll_runs for select to authenticated
  using (public.is_operational_admin());

create policy operational_admin_branch_inventory_read
  on public.branch_inventory for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_inventory_movements_read
  on public.inventory_movements for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_daily_material_usage_read
  on public.daily_material_usage for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_recipe_consumption_read
  on public.daily_recipe_consumption for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_direct_use_receipts_read
  on public.branch_direct_use_receipts for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_direct_use_allocations_read
  on public.branch_direct_use_allocations for select to authenticated
  using (public.is_operational_admin());

create policy operational_admin_stock_transfers_read
  on public.stock_transfers for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_stock_transfer_items_read
  on public.stock_transfer_items for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_warehouse_inventory_read
  on public.warehouse_inventory for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_warehouse_movements_read
  on public.warehouse_movements for select to authenticated
  using (public.is_operational_admin());

create policy operational_admin_pos_transactions_read
  on public.pos_transactions for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_pos_items_read
  on public.pos_transaction_items for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_pos_addons_read
  on public.pos_transaction_item_addons for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_pos_ingredient_usage_read
  on public.pos_transaction_ingredient_usage for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_branch_prices_read
  on public.branch_product_prices for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_daily_sales_read
  on public.daily_sales for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_daily_sales_items_read
  on public.daily_sales_items for select to authenticated
  using (public.is_operational_admin());

create policy operational_admin_expenses_read
  on public.operational_expenses for select to authenticated
  using (public.is_operational_admin());
create policy operational_admin_cash_sessions_read
  on public.cash_sessions for select to authenticated
  using (public.is_operational_admin());

-- Admin may view attendance photos for the attendance records they can read.
-- KTP files remain Owner-only through the separate employee_ktp_owner_read policy.
create policy operational_admin_attendance_photo_read
  on storage.objects for select to authenticated
  using (
    bucket_id = 'attendance-photos'
    and public.is_operational_admin()
    and exists (
      select 1 from public.attendance_records ar
      where ar.photo_path = objects.name
    )
  );

-- Deliberately no Admin write policies for employees, schedules, attendance,
-- payroll, outlet data, expenses, cash sessions, stock dispatch/returns,
-- inventory adjustments, or settings. The warehouse RPC is the only exception
-- and restricts this role to movement_type='receipt'.
