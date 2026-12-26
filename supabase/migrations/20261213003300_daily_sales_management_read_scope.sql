-- Daily sales reports are management screens, not part of cashier POS access.
-- Keep global management and operational Admin read-only access, and scope
-- Branch Managers to their assigned outlet. Cashiers/employees are excluded.

drop policy if exists daily_sales_read_member on public.daily_sales;
drop policy if exists daily_sales_read_authorized_roles on public.daily_sales;
create policy daily_sales_read_authorized_roles
  on public.daily_sales for select to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );

drop policy if exists daily_sales_items_read_member on public.daily_sales_items;
drop policy if exists daily_sales_items_read_authorized_roles on public.daily_sales_items;
create policy daily_sales_items_read_authorized_roles
  on public.daily_sales_items for select to authenticated
  using (
    exists (
      select 1
      from public.daily_sales s
      where s.id = daily_sales_items.daily_sale_id
        and (
          public.is_global_admin()
          or public.is_operational_admin()
          or public.can_manage_branch(s.branch_id)
        )
    )
  );
