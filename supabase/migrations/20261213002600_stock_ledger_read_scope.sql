-- Cashiers may operate POS and submit outlet expenses, but they must not
-- read inventory, material-consumption, or stock-distribution ledgers directly.
-- Owner/Central Admin, operational Admin (read-only), and branch managers retain
-- their intended stock visibility, with branch managers restricted by branch.

drop policy if exists branch_inventory_read_member on public.branch_inventory;
create policy branch_inventory_read_authorized_stock_roles
  on public.branch_inventory for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists inventory_movements_read_member on public.inventory_movements;
create policy inventory_movements_read_authorized_stock_roles
  on public.inventory_movements for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists daily_material_usage_read_member on public.daily_material_usage;
create policy daily_material_usage_read_authorized_stock_roles
  on public.daily_material_usage for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists recipe_consumption_read_scope on public.daily_recipe_consumption;
create policy recipe_consumption_read_authorized_stock_roles
  on public.daily_recipe_consumption for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists direct_use_receipts_read_scope on public.branch_direct_use_receipts;
create policy direct_use_receipts_read_authorized_stock_roles
  on public.branch_direct_use_receipts for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists branch_direct_use_allocations_read_scope on public.branch_direct_use_allocations;
create policy branch_direct_use_allocations_read_authorized_stock_roles
  on public.branch_direct_use_allocations for select to authenticated
  using (
    exists (
      select 1
      from public.pos_transaction_ingredient_usage u
      where u.id = branch_direct_use_allocations.usage_id
        and (
          public.is_global_admin()
          or public.is_operational_admin()
          or public.can_manage_branch(u.branch_id)
        )
    )
    or exists (
      select 1
      from public.branch_direct_use_receipts r
      where r.id = branch_direct_use_allocations.receipt_id
        and (
          public.is_global_admin()
          or public.is_operational_admin()
          or public.can_manage_branch(r.branch_id)
        )
    )
  );

drop policy if exists pos_ingredient_usage_read_member on public.pos_transaction_ingredient_usage;
create policy pos_ingredient_usage_read_authorized_stock_roles
  on public.pos_transaction_ingredient_usage for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists stock_transfers_read_scope on public.stock_transfers;
create policy stock_transfers_read_authorized_stock_roles
  on public.stock_transfers for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists stock_transfer_items_read_scope on public.stock_transfer_items;
create policy stock_transfer_items_read_authorized_stock_roles
  on public.stock_transfer_items for select to authenticated
  using (
    exists (
      select 1
      from public.stock_transfers t
      where t.id = stock_transfer_items.transfer_id
        and (
          public.is_global_admin()
          or public.is_operational_admin()
          or public.can_manage_branch(t.branch_id)
        )
    )
  );
