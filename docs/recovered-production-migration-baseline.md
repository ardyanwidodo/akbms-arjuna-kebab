# Recovered production migration baseline (reference archive)

> **REFERENCE ARCHIVE — DO NOT APPLY THIS MARKDOWN FILE DIRECTLY.** Recovered read-only from `supabase_migrations.schema_migrations` in the AKBMS production project on 2026-12-14. It preserves the 69 recorded migration versions and their stored SQL statements in chronological order. This archive is not yet a validated replay chain. Review dependencies, extensions, transactional behavior, and data-specific statements before converting it into executable migration files or applying it to any database.

## Recovery metadata

- Recorded migrations: **69**
- First version: `20261211190512` (`secure_trigger_functions`)
- Last version: `20261212175705` (`prevent_duplicate_employee_email_assignment`)
- Source: production migration history table; SQL statements copied without editing.
- Purpose: preserve the historical schema-change source missing from the GitHub `main` branch, and support later reconstruction/testing.

## 20261211190512 — secure_trigger_functions

```sql

REVOKE EXECUTE ON FUNCTION public.akbms_log_product_recipe_change() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_pos_addon_rollup() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_pos_addon_snapshot_cogs() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_pos_rollup() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_pos_snapshot_cogs() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_rollup_daily_sales_cogs() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.akbms_snapshot_item_cogs() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.enforce_attendance_geofence() FROM PUBLIC, anon, authenticated;
```

## 20261211191009 — archive_akbms_test_data_20261212

```sql

create schema if not exists akbms_test_archive;
create table akbms_test_archive.daily_sales_20261212 as table public.daily_sales;
create table akbms_test_archive.daily_sales_items_20261212 as table public.daily_sales_items;
create table akbms_test_archive.daily_material_usage_20261212 as table public.daily_material_usage;
create table akbms_test_archive.daily_recipe_consumption_20261212 as table public.daily_recipe_consumption;
create table akbms_test_archive.pos_transactions_20261212 as table public.pos_transactions;
create table akbms_test_archive.pos_transaction_items_20261212 as table public.pos_transaction_items;
create table akbms_test_archive.pos_transaction_ingredient_usage_20261212 as table public.pos_transaction_ingredient_usage;
create table akbms_test_archive.inventory_movements_20261212 as table public.inventory_movements;
create table akbms_test_archive.warehouse_movements_20261212 as table public.warehouse_movements;
create table akbms_test_archive.stock_transfers_20261212 as table public.stock_transfers;
create table akbms_test_archive.stock_transfer_items_20261212 as table public.stock_transfer_items;
create table akbms_test_archive.branch_inventory_20261212 as table public.branch_inventory;
create table akbms_test_archive.warehouse_inventory_20261212 as table public.warehouse_inventory;
create table akbms_test_archive.cash_sessions_20261212 as table public.cash_sessions;
create table akbms_test_archive.attendance_records_20261212 as table public.attendance_records;
create table akbms_test_archive.operational_expenses_20261212 as table public.operational_expenses;
create table akbms_test_archive.branch_direct_use_receipts_20261212 as table public.branch_direct_use_receipts;
```

## 20261211191615 — business_identity_and_employee_resignation

```sql

create table if not exists public.business_settings (
  id uuid primary key default gen_random_uuid(),
  settings_key text not null unique default 'primary',
  brand_name text not null default 'Arjuna Kebab',
  legal_business_name text,
  legal_entity_type text,
  business_address text,
  business_phone text,
  business_email text,
  logo_url text,
  primary_color text not null default '#176b43',
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint business_settings_singleton_key check (settings_key = 'primary')
);
alter table public.business_settings enable row level security;
grant select, insert, update on public.business_settings to authenticated;
drop policy if exists business_settings_admin_all on public.business_settings;
create policy business_settings_admin_all on public.business_settings
  for all to authenticated
  using (public.is_global_admin())
  with check (public.is_global_admin());

alter table public.employee_records
  add column if not exists resigned_at timestamptz,
  add column if not exists resignation_note text;
alter table public.employee_records
  drop constraint if exists employee_records_employment_status_check;
alter table public.employee_records
  add constraint employee_records_employment_status_check
  check (employment_status in ('active','inactive','resigned'));
create index if not exists employee_records_status_idx
  on public.employee_records(employment_status, resigned_at);
```

## 20261211194405 — secure_global_admin_check_for_edge_functions

```sql

create or replace function public.akbms_is_global_admin(check_user_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = check_user_id
      and bm.branch_id is null
      and bm.role in ('owner','central_admin')
  );
$$;
revoke all on function public.akbms_is_global_admin(uuid) from public, anon, authenticated;
grant execute on function public.akbms_is_global_admin(uuid) to service_role;
```

## 20261211212612 — akbms_role_permissions_phase1

```sql
create or replace function public.is_global_admin()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select exists(select 1 from public.branch_memberships bm
 where bm.user_id=auth.uid() and bm.branch_id is null and bm.role in ('owner','central_admin'));
$$;

create or replace function public.is_owner()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select exists(select 1 from public.branch_memberships bm
 where bm.user_id=auth.uid() and bm.branch_id is null and bm.role='owner');
$$;

create or replace function public.is_global_manager()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select exists(select 1 from public.branch_memberships bm
 where bm.user_id=auth.uid() and bm.branch_id is null and bm.role='branch_manager');
$$;

create or replace function public.can_manage_branch(target_branch uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select public.is_owner() or public.is_global_manager() or exists(
   select 1 from public.branch_memberships bm
   where bm.user_id=auth.uid() and bm.branch_id=target_branch and bm.role='branch_manager'
 );
$$;

create or replace function public.is_branch_member(target_branch uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select public.is_global_admin() or public.is_global_manager() or exists(
   select 1 from public.branch_memberships bm
   where bm.user_id=auth.uid() and bm.branch_id=target_branch
 );
$$;

drop policy if exists operational_expenses_admin_delete on public.operational_expenses;
create policy operational_expenses_owner_manager_delete on public.operational_expenses
for delete to authenticated using (public.can_manage_branch(branch_id));

drop policy if exists operational_expenses_admin_update on public.operational_expenses;
create policy operational_expenses_manager_update on public.operational_expenses
for update to authenticated
using (public.can_manage_branch(branch_id))
with check (public.can_manage_branch(branch_id));

drop policy if exists employee_records_admin_all on public.employee_records;
create policy employee_records_owner_manager_manage on public.employee_records
for all to authenticated
using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());

drop policy if exists membership_owner_write on public.branch_memberships;
create policy membership_owner_write on public.branch_memberships
for all to authenticated using (public.is_owner()) with check (public.is_owner());

drop policy if exists branch_manage on public.branches;
create policy branch_manage on public.branches
for all to authenticated using (public.is_owner()) with check (public.is_owner());

drop policy if exists business_settings_admin_all on public.business_settings;
create policy business_settings_owner_manager_all on public.business_settings
for all to authenticated using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());

drop policy if exists branch_prices_admin_manage on public.branch_product_prices;
create policy branch_prices_owner_manager_manage on public.branch_product_prices
for all to authenticated using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());

drop policy if exists material_benchmarks_admin_manage on public.material_revenue_benchmarks;
create policy material_benchmarks_owner_manager_manage on public.material_revenue_benchmarks
for all to authenticated using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());

drop policy if exists recipes_admin_manage on public.product_recipes;
create policy recipes_owner_manager_manage on public.product_recipes
for all to authenticated using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());

drop policy if exists products_admin_manage on public.products;
create policy products_owner_manager_manage on public.products
for all to authenticated using (public.is_owner() or public.is_global_manager())
with check (public.is_owner() or public.is_global_manager());
```

## 20261211212619 — akbms_admin_read_access_phase2

```sql
drop policy if exists employee_records_read_global on public.employee_records;
create policy employee_records_read_global on public.employee_records
for select to authenticated using (public.is_global_admin() or public.is_global_manager());

drop policy if exists schedule_read on public.employee_schedules;
create policy schedule_read on public.employee_schedules
for select to authenticated using (public.is_global_admin() or public.can_manage_branch(branch_id) or employee_user_id=auth.uid());

drop policy if exists attendance_read on public.attendance_records;
create policy attendance_read on public.attendance_records
for select to authenticated using (public.is_global_admin() or public.can_manage_branch(branch_id) or employee_user_id=auth.uid());

drop policy if exists warehouse_inventory_read_admin on public.warehouse_inventory;
create policy warehouse_inventory_read_admin on public.warehouse_inventory
for select to authenticated using (public.is_global_admin() or public.is_global_manager());

drop policy if exists warehouse_movements_read_admin on public.warehouse_movements;
create policy warehouse_movements_read_admin on public.warehouse_movements
for select to authenticated using (public.is_global_admin() or public.is_global_manager());

drop policy if exists profile_read_self_or_admin on public.profiles;
create policy profile_read_self_or_admin on public.profiles
for select to authenticated using (
 id=auth.uid() or public.is_global_admin() or public.is_global_manager()
 or exists(select 1 from public.branch_memberships mine
 join public.branch_memberships theirs on theirs.branch_id=mine.branch_id
 where mine.user_id=auth.uid() and mine.role='branch_manager' and theirs.user_id=profiles.id)
);
```

## 20261211212624 — akbms_attendance_insert_scope

```sql
drop policy if exists attendance_employee_insert on public.attendance_records;
create policy attendance_employee_insert on public.attendance_records
for insert to authenticated with check (
 employee_user_id=auth.uid()
 and exists(select 1 from public.branch_memberships bm
 where bm.user_id=auth.uid() and bm.branch_id=attendance_records.branch_id
 and bm.role in ('employee','branch_manager'))
);
```

## 20261211212705 — akbms_admin_pos_and_stock_permissions

```sql
create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$
 select public.is_global_admin() or public.can_manage_branch(target_branch)
 or exists(select 1 from public.branch_memberships bm
 where bm.user_id=auth.uid() and bm.branch_id=target_branch and bm.role='employee');
$$;

do $$
declare v_def text;
begin
 v_def:=pg_get_functiondef('public.akbms_create_pos_transaction(uuid,date,text,jsonb,text)'::regprocedure);
 if position('if not public.can_manage_branch(p_branch_id) then' in v_def)=0 then
   raise exception 'Pemeriksaan izin POS tidak ditemukan; perubahan dibatalkan.';
 end if;
 v_def:=replace(v_def,'if not public.can_manage_branch(p_branch_id) then','if not public.can_operate_pos_branch(p_branch_id) then');
 execute v_def;

 v_def:=pg_get_functiondef('public.akbms_adjust_warehouse_stock(uuid,text,numeric,text)'::regprocedure);
 if position('not public.is_global_admin()' in v_def)=0 then
   raise exception 'Pemeriksaan izin penyesuaian stok gudang tidak ditemukan; perubahan dibatalkan.';
 end if;
 v_def:=replace(v_def,'not public.is_global_admin()','not (public.is_owner() or public.is_global_manager())');
 execute v_def;
end $$;

revoke execute on function public.is_global_admin() from anon;
revoke execute on function public.is_owner() from anon;
revoke execute on function public.is_global_manager() from anon;
revoke execute on function public.can_manage_branch(uuid) from anon;
revoke execute on function public.is_branch_member(uuid) from anon;
revoke execute on function public.can_operate_pos_branch(uuid) from anon;
```

## 20261211212739 — akbms_restrict_role_helper_execution

```sql
revoke execute on function public.is_global_admin() from public, anon;
revoke execute on function public.is_owner() from public, anon;
revoke execute on function public.is_global_manager() from public, anon;
revoke execute on function public.can_manage_branch(uuid) from public, anon;
revoke execute on function public.is_branch_member(uuid) from public, anon;
revoke execute on function public.can_operate_pos_branch(uuid) from public, anon;
grant execute on function public.is_global_admin() to authenticated;
grant execute on function public.is_owner() to authenticated;
grant execute on function public.is_global_manager() to authenticated;
grant execute on function public.can_manage_branch(uuid) to authenticated;
grant execute on function public.is_branch_member(uuid) to authenticated;
grant execute on function public.can_operate_pos_branch(uuid) to authenticated;
```

## 20261211213004 — akbms_secure_employee_assignment_phase3

```sql
create or replace function public.akbms_assign_employee(
 p_user_id uuid,p_full_name text,p_phone text,p_branch_id uuid,p_role text
) returns jsonb
language plpgsql security definer
set search_path = public, auth
as $$
declare
 v_owner boolean;
 v_manager boolean;
begin
 if auth.uid() is null then raise exception 'Login diperlukan.'; end if;
 if p_role not in ('employee','branch_manager','central_admin') then
   raise exception 'Peran tidak valid.';
 end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then
   raise exception 'Nama karyawan wajib diisi.';
 end if;
 if not exists(select 1 from auth.users where id=p_user_id) then
   raise exception 'Akun pengguna tidak ditemukan.';
 end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
   raise exception 'Cabang tidak ditemukan atau tidak aktif.';
 end if;
 select exists(select 1 from public.branch_memberships
   where user_id=auth.uid() and branch_id is null and role='owner') into v_owner;
 select exists(select 1 from public.branch_memberships
   where user_id=auth.uid() and branch_id is null and role='branch_manager')
   or exists(select 1 from public.branch_memberships
   where user_id=auth.uid() and branch_id=p_branch_id and role='branch_manager')
   into v_manager;
 if not v_owner and not v_manager then
   raise exception 'Hanya Owner atau Manager yang dapat mengelola penugasan karyawan.';
 end if;
 if p_role in ('branch_manager','central_admin') and not v_owner then
   raise exception 'Hanya Owner yang dapat menetapkan Admin atau Manager.';
 end if;
 if p_role='central_admin' and p_branch_id is not null then
   raise exception 'Admin harus memiliki penugasan global tanpa outlet.';
 end if;
 if p_role='branch_manager' and p_branch_id is null then
   raise exception 'Manager harus ditugaskan ke outlet tertentu.';
 end if;
 insert into public.profiles(id,full_name,phone,is_active)
 values(p_user_id,trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.branch_memberships(user_id,branch_id,role)
 values(p_user_id,p_branch_id,p_role::public.akbms_role)
 on conflict do nothing;
 return jsonb_build_object('success',true,'message','Profil dan penugasan tersimpan.');
end;
$$;
revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public, anon;
grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) to authenticated;
```

## 20261211213138 — akbms_admin_read_only_overview_rpc

```sql
create or replace function public.akbms_admin_read_overview()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
 v_uid uuid := auth.uid();
 v_role text;
 v_result jsonb;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 select role::text into v_role from public.branch_memberships
 where user_id=v_uid and branch_id is null and role in ('owner','central_admin')
 order by case when role='owner' then 0 else 1 end limit 1;
 if v_role is null then raise exception 'Akses hanya untuk Owner atau Admin pusat.'; end if;
 select jsonb_build_object(
  'generated_at',now(),
  'employees',coalesce((select jsonb_agg(x) from (
    select er.id,er.full_name,er.phone,er.email,er.position_name,er.employment_status,
           b.branch_name,b.branch_code,er.auth_user_id
    from public.employee_records er left join public.branches b on b.id=er.branch_id
    order by er.full_name limit 500
  ) x),'[]'::jsonb),
  'schedules',coalesce((select jsonb_agg(x) from (
    select es.id,es.work_date,es.start_time,es.end_time,es.notes,
           coalesce(pr.full_name,er.full_name,'Karyawan') employee_name,
           b.branch_name,b.branch_code
    from public.employee_schedules es
    left join public.profiles pr on pr.id=es.employee_user_id
    left join public.employee_records er on er.auth_user_id=es.employee_user_id
    left join public.branches b on b.id=es.branch_id
    where es.work_date >= current_date - 7 and es.work_date <= current_date + 30
    order by es.work_date, b.branch_name limit 1000
  ) x),'[]'::jsonb),
  'attendance',coalesce((select jsonb_agg(x) from (
    select ar.id,ar.attendance_type,ar.recorded_at,ar.latitude,ar.longitude,
           ar.location_accuracy_m,ar.notes,
           coalesce(pr.full_name,er.full_name,'Karyawan') employee_name,
           b.branch_name,b.branch_code
    from public.attendance_records ar
    left join public.profiles pr on pr.id=ar.employee_user_id
    left join public.employee_records er on er.auth_user_id=ar.employee_user_id
    left join public.branches b on b.id=ar.branch_id
    where ar.recorded_at >= now() - interval '30 days'
    order by ar.recorded_at desc limit 1000
  ) x),'[]'::jsonb),
  'branch_stock',coalesce((select jsonb_agg(x) from (
    select bi.quantity,p.product_name,p.unit,b.branch_name,b.branch_code
    from public.branch_inventory bi join public.products p on p.id=bi.product_id
    join public.branches b on b.id=bi.branch_id
    order by b.branch_name,p.product_name limit 2000
  ) x),'[]'::jsonb),
  'warehouse_stock',coalesce((select jsonb_agg(x) from (
    select wi.quantity,p.product_name,p.unit
    from public.warehouse_inventory wi join public.products p on p.id=wi.product_id
    order by p.product_name limit 1000
  ) x),'[]'::jsonb),
  'transfers',coalesce((select jsonb_agg(x) from (
    select st.id,st.transfer_date,st.status,st.dispatch_notes,st.return_notes,
           b.branch_name,b.branch_code,
           coalesce(sum(sti.quantity_sent),0) total_quantity
    from public.stock_transfers st
    left join public.stock_transfer_items sti on sti.transfer_id=st.id
    left join public.branches b on b.id=st.branch_id
    where st.transfer_date >= current_date - 30
    group by st.id,b.branch_name,b.branch_code
    order by st.transfer_date desc limit 500
  ) x),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;
revoke all on function public.akbms_admin_read_overview() from public, anon;
grant execute on function public.akbms_admin_read_overview() to authenticated;
```

## 20261211213342 — akbms_protect_hpp_column_access_phase4

```sql
create or replace function public.akbms_get_financial_report(
 p_from date,p_to date,p_branch_id uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
 v_uid uuid:=auth.uid();
 v_owner boolean;
 v_global_manager boolean;
 v_branch_manager boolean;
 v_result jsonb;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>366 then
   raise exception 'Periode laporan tidak valid (maksimal 367 hari).';
 end if;
 select exists(select 1 from public.branch_memberships where user_id=v_uid and branch_id is null and role='owner') into v_owner;
 select exists(select 1 from public.branch_memberships where user_id=v_uid and branch_id is null and role='branch_manager') into v_global_manager;
 select exists(select 1 from public.branch_memberships where user_id=v_uid and role='branch_manager' and branch_id=p_branch_id and p_branch_id is not null) into v_branch_manager;
 if not v_owner and not v_global_manager and not v_branch_manager then
   raise exception 'Laporan keuangan hanya dapat diakses Owner dan Manager.';
 end if;
 if p_branch_id is null and not v_owner and not v_global_manager then
   raise exception 'Manager hanya dapat melihat outlet yang ditugaskan.';
 end if;
 select jsonb_build_object(
  'sales_daily',coalesce((select jsonb_agg(to_jsonb(x)) from (
    select * from public.v_akbms_sales_daily_by_source
    where transaction_date between p_from and p_to
      and (p_branch_id is null or branch_id=p_branch_id)
    order by transaction_date desc,branch_name,source_system
  ) x),'[]'::jsonb),
  'payment_summary',coalesce((select jsonb_agg(to_jsonb(x)) from (
    select * from public.v_akbms_payment_summary_by_source
    where transaction_date between p_from and p_to
      and (p_branch_id is null or branch_id=p_branch_id)
    order by transaction_date desc,branch_name,payment_method
  ) x),'[]'::jsonb),
  'pos_details',coalesce((select jsonb_agg(to_jsonb(x)) from (
    select * from public.v_akbms_pos_transaction_detail
    where transaction_date between p_from and p_to
      and status='completed'
      and (p_branch_id is null or branch_id=p_branch_id)
    order by transaction_date desc,transaction_no
  ) x),'[]'::jsonb),
  'menu_profit',coalesce((select jsonb_agg(to_jsonb(x)) from (
    select * from public.v_akbms_gross_profit_by_menu
    where sales_date between p_from and p_to
      and (p_branch_id is null or branch_id=p_branch_id)
    order by sales_date desc,menu_name
  ) x),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;
revoke all on function public.akbms_get_financial_report(date,date,uuid) from public,anon;
grant execute on function public.akbms_get_financial_report(date,date,uuid) to authenticated;

do $$
declare r record; cols text;
begin
 for r in select * from (values
  ('products','cost_price'),
  ('daily_sales','total_cogs'),
  ('daily_sales_items','cogs_total'),
  ('pos_transactions','total_cogs'),
  ('pos_transaction_items','cogs_total'),
  ('pos_transaction_item_addons','cogs_total')
 ) as x(tbl,sensitive_col)
 loop
  execute format('revoke select on table public.%I from authenticated',r.tbl);
  select string_agg(format('%I',column_name),', ' order by ordinal_position)
    into cols
    from information_schema.columns
   where table_schema='public' and table_name=r.tbl and column_name<>r.sensitive_col;
  if cols is not null then
    execute format('grant select (%s) on table public.%I to authenticated',cols,r.tbl);
  end if;
 end loop;
end $$;

revoke select on public.v_akbms_gross_profit_by_menu,
 public.v_akbms_pos_payment_summary,
 public.v_akbms_sales_daily_by_source,
 public.v_akbms_payment_summary_by_source,
 public.v_akbms_pos_transaction_detail
from authenticated,anon;
```

## 20261211213508 — akbms_branch_manager_employee_scope

```sql
drop policy if exists employee_records_owner_manager_manage on public.employee_records;
create policy employee_records_owner_manager_manage on public.employee_records
for all to authenticated
using (public.can_manage_branch(branch_id))
with check (public.can_manage_branch(branch_id));
drop policy if exists employee_records_read_global on public.employee_records;
create policy employee_records_read_global on public.employee_records
for select to authenticated
using (public.is_global_admin() or public.is_global_manager() or public.can_manage_branch(branch_id));
```

## 20261211213532 — akbms_employee_invitation_ktp_onboarding

```sql
create table if not exists public.employee_invitations(
 id uuid primary key default gen_random_uuid(),
 email text not null unique,
 invited_auth_user_id uuid,
 invited_by uuid not null references auth.users(id),
 status text not null default 'pending' check(status in ('pending','accepted','revoked','expired')),
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '7 days'),
 accepted_at timestamptz
);
alter table public.employee_invitations enable row level security;
drop policy if exists employee_invitations_owner_admin_read on public.employee_invitations;
create policy employee_invitations_owner_admin_read on public.employee_invitations
for select to authenticated using (public.is_global_admin());
drop policy if exists employee_invitations_owner_insert on public.employee_invitations;
create policy employee_invitations_owner_insert on public.employee_invitations
for insert to authenticated with check (public.is_owner() and invited_by=auth.uid());
revoke all on public.employee_invitations from anon,authenticated;
grant select on public.employee_invitations to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('employee-ktp','employee-ktp',false,5242880,array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict(id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp','application/pdf'];
drop policy if exists employee_ktp_upload_own on storage.objects;
create policy employee_ktp_upload_own on storage.objects
for insert to authenticated
with check(bucket_id='employee-ktp' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists employee_ktp_owner_read on storage.objects;
create policy employee_ktp_owner_read on storage.objects
for select to authenticated
using(bucket_id='employee-ktp' and public.is_owner());
create or replace function public.akbms_complete_employee_onboarding(
 p_full_name text,p_phone text,p_ktp_path text
) returns jsonb
language plpgsql security definer
set search_path=public,auth
as $$
declare v_uid uuid:=auth.uid(); v_email text; v_inv public.employee_invitations%rowtype; v_employee_id uuid;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 select lower(email) into v_email from auth.users where id=v_uid;
 if v_email is null then raise exception 'Email akun tidak ditemukan.'; end if;
 select * into v_inv from public.employee_invitations
 where lower(email)=v_email and invited_auth_user_id=v_uid and status='pending' and expires_at>now()
 for update;
 if not found then raise exception 'Undangan tidak ditemukan atau sudah kedaluwarsa.'; end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama lengkap wajib diisi.'; end if;
 if nullif(trim(coalesce(p_phone,'')),'') is null then raise exception 'Nomor telepon wajib diisi.'; end if;
 if p_ktp_path is null or split_part(p_ktp_path,'/',1)<>v_uid::text then raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='employee-ktp' and name=p_ktp_path and owner_id=v_uid::text) then
   raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
 end if;
 insert into public.profiles(id,full_name,phone,is_active)
 values(v_uid,trim(p_full_name),trim(p_phone),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.employee_records(full_name,phone,email,employment_status,auth_user_id,created_by,notes)
 values(trim(p_full_name),trim(p_phone),v_email,'active',v_uid,v_uid,'Menunggu penempatan outlet dan penetapan peran oleh Owner.')
 returning id into v_employee_id;
 update public.employee_invitations set status='accepted',accepted_at=now() where id=v_inv.id;
 return jsonb_build_object('success',true,'employee_id',v_employee_id,'message','Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.');
end;
$$;
revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public,anon;
grant execute on function public.akbms_complete_employee_onboarding(text,text,text) to authenticated;
```

## 20261211213604 — akbms_private_employee_document_storage

```sql
create table if not exists public.employee_private_documents(
 id uuid primary key default gen_random_uuid(),
 employee_id uuid not null references public.employee_records(id) on delete cascade,
 document_type text not null check(document_type in ('ktp')),
 storage_path text not null,
 uploaded_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 unique(employee_id,document_type)
);
alter table public.employee_private_documents enable row level security;
drop policy if exists employee_private_documents_owner_read on public.employee_private_documents;
create policy employee_private_documents_owner_read on public.employee_private_documents
for select to authenticated using(public.is_owner());
revoke all on public.employee_private_documents from anon,authenticated;
grant select on public.employee_private_documents to authenticated;
create or replace function public.akbms_complete_employee_onboarding(
 p_full_name text,p_phone text,p_ktp_path text
) returns jsonb
language plpgsql security definer
set search_path=public,auth
as $$
declare v_uid uuid:=auth.uid(); v_email text; v_inv public.employee_invitations%rowtype; v_employee_id uuid;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 select lower(email) into v_email from auth.users where id=v_uid;
 if v_email is null then raise exception 'Email akun tidak ditemukan.'; end if;
 select * into v_inv from public.employee_invitations
 where lower(email)=v_email and invited_auth_user_id=v_uid and status='pending' and expires_at>now()
 for update;
 if not found then raise exception 'Undangan tidak ditemukan atau sudah kedaluwarsa.'; end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama lengkap wajib diisi.'; end if;
 if nullif(trim(coalesce(p_phone,'')),'') is null then raise exception 'Nomor telepon wajib diisi.'; end if;
 if p_ktp_path is null or split_part(p_ktp_path,'/',1)<>v_uid::text then raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='employee-ktp' and name=p_ktp_path and owner_id=v_uid::text) then
   raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
 end if;
 insert into public.profiles(id,full_name,phone,is_active)
 values(v_uid,trim(p_full_name),trim(p_phone),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.employee_records(full_name,phone,email,employment_status,auth_user_id,created_by,notes)
 values(trim(p_full_name),trim(p_phone),v_email,'active',v_uid,v_uid,'Menunggu penempatan outlet dan penetapan peran oleh Owner.')
 returning id into v_employee_id;
 insert into public.employee_private_documents(employee_id,document_type,storage_path,uploaded_by)
 values(v_employee_id,'ktp',p_ktp_path,v_uid);
 update public.employee_invitations set status='accepted',accepted_at=now() where id=v_inv.id;
 return jsonb_build_object('success',true,'employee_id',v_employee_id,'message','Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.');
end;
$$;
revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public,anon;
grant execute on function public.akbms_complete_employee_onboarding(text,text,text) to authenticated;
```

## 20261211213622 — akbms_employee_invitation_self_read

```sql
drop policy if exists employee_invitations_owner_admin_read on public.employee_invitations;
create policy employee_invitations_owner_admin_read on public.employee_invitations
for select to authenticated
using(public.is_global_admin() or invited_auth_user_id=auth.uid());
```

## 20261211213922 — akbms_restrict_admin_role_assignment

```sql
create or replace function public.akbms_assign_employee(p_user_id uuid,p_full_name text,p_phone text,p_branch_id uuid,p_role text)
returns jsonb language plpgsql security definer set search_path=public,auth as $$
declare v_owner boolean; v_manager boolean;
begin
 if auth.uid() is null then raise exception 'Login diperlukan.'; end if;
 if p_role not in ('employee','branch_manager') then raise exception 'Peran tidak valid.'; end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama karyawan wajib diisi.'; end if;
 if not exists(select 1 from auth.users where id=p_user_id) then raise exception 'Akun pengguna tidak ditemukan.'; end if;
 if p_branch_id is null or not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;
 select exists(select 1 from public.branch_memberships where user_id=auth.uid() and branch_id is null and role='owner') into v_owner;
 select exists(select 1 from public.branch_memberships where user_id=auth.uid() and branch_id is null and role='branch_manager')
   or exists(select 1 from public.branch_memberships where user_id=auth.uid() and branch_id=p_branch_id and role='branch_manager') into v_manager;
 if not v_owner and not v_manager then raise exception 'Hanya Owner atau Manager yang dapat mengelola penugasan.'; end if;
 if p_role='branch_manager' and not v_owner then raise exception 'Hanya Owner yang dapat menetapkan Manager.'; end if;
 insert into public.profiles(id,full_name,phone,is_active) values(p_user_id,trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.branch_memberships(user_id,branch_id,role) values(p_user_id,p_branch_id,p_role::public.akbms_role) on conflict do nothing;
 return jsonb_build_object('success',true,'message','Profil dan penugasan tersimpan.');
end $$;
revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public,anon;
grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) to authenticated;
```

## 20261211213958 — akbms_warehouse_adjust_message_scope

```sql
create or replace function public.akbms_adjust_warehouse_stock(p_product_id uuid,p_movement_type text,p_quantity numeric,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_delta numeric(14,3);
begin
 if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
 if not (public.is_owner() or public.is_global_manager()) then raise exception 'Hanya Owner atau Manager Global yang boleh mengubah stok gudang.'; end if;
 if p_movement_type not in ('opening','receipt','adjustment_in','adjustment_out') then raise exception 'Jenis pergerakan gudang tidak valid.'; end if;
 if p_quantity is null or p_quantity<=0 then raise exception 'Jumlah harus lebih besar dari nol.'; end if;
 if not exists(select 1 from public.products where id=p_product_id and is_active=true) then raise exception 'Produk tidak ditemukan atau tidak aktif.'; end if;
 v_delta:=case when p_movement_type='adjustment_out' then -p_quantity else p_quantity end;
 insert into public.warehouse_inventory(product_id,quantity,updated_at) values(p_product_id,v_delta,now())
 on conflict(product_id) do update set quantity=public.warehouse_inventory.quantity+excluded.quantity,updated_at=now();
 if exists(select 1 from public.warehouse_inventory where product_id=p_product_id and quantity<0) then raise exception 'Stok gudang tidak mencukupi.'; end if;
 insert into public.warehouse_movements(product_id,movement_type,quantity,notes,created_by)
 values(p_product_id,p_movement_type,p_quantity,nullif(trim(p_notes),''),auth.uid()) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) from public,anon;
grant execute on function public.akbms_adjust_warehouse_stock(uuid,text,numeric,text) to authenticated;
```

## 20261211214217 — akbms_unique_employee_auth_link

```sql
create unique index if not exists employee_records_auth_user_id_unique on public.employee_records(auth_user_id) where auth_user_id is not null;
```

## 20261211214237 — akbms_server_side_attendance_geofence

```sql
create or replace function public.akbms_record_attendance(
 p_branch_id uuid,p_attendance_type text,p_photo_path text,
 p_latitude double precision,p_longitude double precision,
 p_accuracy double precision default null,p_notes text default null,p_schedule_id uuid default null
) returns uuid
language plpgsql security definer set search_path=public,auth,storage as $$
declare
 v_uid uuid:=auth.uid(); v_branch public.branches%rowtype; v_distance double precision; v_id uuid;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if p_attendance_type not in ('check_in','check_out') then raise exception 'Jenis absensi tidak valid.'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
  raise exception 'Koordinat GPS tidak valid.';
 end if;
 select * into v_branch from public.branches where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;
 if not exists(select 1 from public.branch_memberships bm where bm.user_id=v_uid and bm.branch_id=p_branch_id and bm.role in ('employee','branch_manager')) then
  raise exception 'Akun tidak ditugaskan pada outlet ini.';
 end if;
 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then raise exception 'Foto absensi wajib berasal dari folder akun sendiri.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path and owner_id=v_uid::text) then
  raise exception 'Foto absensi tidak ditemukan.';
 end if;
 if v_branch.geofence_enabled and v_branch.latitude is not null and v_branch.longitude is not null then
  v_distance:=2*6371000*asin(sqrt(
   least(1,
    power(sin(radians(p_latitude-v_branch.latitude)/2),2)+
    cos(radians(v_branch.latitude))*cos(radians(p_latitude))*
    power(sin(radians(p_longitude-v_branch.longitude)/2),2)
   )
  ));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then
   raise exception 'Absensi ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',round(v_distance),coalesce(v_branch.geofence_radius_m,100);
  end if;
 end if;
 if p_schedule_id is not null and not exists(
  select 1 from public.employee_schedules s where s.id=p_schedule_id and s.employee_user_id=v_uid and s.branch_id=p_branch_id and s.work_date=current_date
 ) then raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.'; end if;
 insert into public.attendance_records(branch_id,employee_user_id,schedule_id,attendance_type,photo_path,latitude,longitude,location_accuracy_m,notes)
 values(p_branch_id,v_uid,p_schedule_id,p_attendance_type,p_photo_path,p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),'')) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) from public,anon;
grant execute on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) to authenticated;
drop policy if exists attendance_employee_insert on public.attendance_records;
revoke insert on public.attendance_records from authenticated,anon;
```

## 20261211214257 — akbms_attendance_jakarta_date_alignment

```sql
create or replace function public.akbms_record_attendance(
 p_branch_id uuid,p_attendance_type text,p_photo_path text,
 p_latitude double precision,p_longitude double precision,
 p_accuracy double precision default null,p_notes text default null,p_schedule_id uuid default null
) returns uuid language plpgsql security definer set search_path=public,auth,storage as $$
declare v_uid uuid:=auth.uid(); v_branch public.branches%rowtype; v_distance double precision; v_id uuid; v_today date;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 v_today:=(now() at time zone 'Asia/Jakarta')::date;
 if p_attendance_type not in ('check_in','check_out') then raise exception 'Jenis absensi tidak valid.'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'Koordinat GPS tidak valid.'; end if;
 select * into v_branch from public.branches where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;
 if not exists(select 1 from public.branch_memberships bm where bm.user_id=v_uid and bm.branch_id=p_branch_id and bm.role in ('employee','branch_manager')) then raise exception 'Akun tidak ditugaskan pada outlet ini.'; end if;
 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then raise exception 'Foto absensi wajib berasal dari folder akun sendiri.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path and owner_id=v_uid::text) then raise exception 'Foto absensi tidak ditemukan.'; end if;
 if v_branch.geofence_enabled and v_branch.latitude is not null and v_branch.longitude is not null then
  v_distance:=2*6371000*asin(sqrt(least(1,power(sin(radians(p_latitude-v_branch.latitude)/2),2)+cos(radians(v_branch.latitude))*cos(radians(p_latitude))*power(sin(radians(p_longitude-v_branch.longitude)/2),2))));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then raise exception 'Absensi ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',round(v_distance),coalesce(v_branch.geofence_radius_m,100); end if;
 end if;
 if p_schedule_id is not null and not exists(select 1 from public.employee_schedules s where s.id=p_schedule_id and s.employee_user_id=v_uid and s.branch_id=p_branch_id and s.work_date=v_today) then raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.'; end if;
 insert into public.attendance_records(branch_id,employee_user_id,schedule_id,attendance_type,photo_path,latitude,longitude,location_accuracy_m,notes)
 values(p_branch_id,v_uid,p_schedule_id,p_attendance_type,p_photo_path,p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),'')) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) from public,anon;
grant execute on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) to authenticated;
```

## 20261211214307 — akbms_global_manager_attendance_scope

```sql
create or replace function public.akbms_record_attendance(
 p_branch_id uuid,p_attendance_type text,p_photo_path text,
 p_latitude double precision,p_longitude double precision,
 p_accuracy double precision default null,p_notes text default null,p_schedule_id uuid default null
) returns uuid language plpgsql security definer set search_path=public,auth,storage as $$
declare v_uid uuid:=auth.uid(); v_branch public.branches%rowtype; v_distance double precision; v_id uuid; v_today date;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 v_today:=(now() at time zone 'Asia/Jakarta')::date;
 if p_attendance_type not in ('check_in','check_out') then raise exception 'Jenis absensi tidak valid.'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'Koordinat GPS tidak valid.'; end if;
 select * into v_branch from public.branches where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;
 if not exists(select 1 from public.branch_memberships bm where bm.user_id=v_uid and bm.role in ('employee','branch_manager') and (bm.branch_id=p_branch_id or (bm.role='branch_manager' and bm.branch_id is null))) then raise exception 'Akun tidak ditugaskan pada outlet ini.'; end if;
 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then raise exception 'Foto absensi wajib berasal dari folder akun sendiri.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path and owner_id=v_uid::text) then raise exception 'Foto absensi tidak ditemukan.'; end if;
 if v_branch.geofence_enabled and v_branch.latitude is not null and v_branch.longitude is not null then
  v_distance:=2*6371000*asin(sqrt(least(1,power(sin(radians(p_latitude-v_branch.latitude)/2),2)+cos(radians(v_branch.latitude))*cos(radians(p_latitude))*power(sin(radians(p_longitude-v_branch.longitude)/2),2))));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then raise exception 'Absensi ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',round(v_distance),coalesce(v_branch.geofence_radius_m,100); end if;
 end if;
 if p_schedule_id is not null and not exists(select 1 from public.employee_schedules s where s.id=p_schedule_id and s.employee_user_id=v_uid and s.branch_id=p_branch_id and s.work_date=v_today) then raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.'; end if;
 insert into public.attendance_records(branch_id,employee_user_id,schedule_id,attendance_type,photo_path,latitude,longitude,location_accuracy_m,notes)
 values(p_branch_id,v_uid,p_schedule_id,p_attendance_type,p_photo_path,p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),'')) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) from public,anon;
grant execute on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) to authenticated;
```

## 20261211214405 — akbms_profile_write_role_scope

```sql
drop policy if exists profile_update_self_basic on public.profiles;
create policy profile_update_self_or_manager on public.profiles
for update to authenticated
using (
 id=auth.uid()
 or public.is_owner()
 or public.is_global_manager()
 or exists(
  select 1 from public.branch_memberships mine
  join public.branch_memberships theirs on theirs.branch_id=mine.branch_id
  where mine.user_id=auth.uid() and mine.role='branch_manager'
    and theirs.user_id=profiles.id
 )
)
with check (
 id=auth.uid()
 or public.is_owner()
 or public.is_global_manager()
 or exists(
  select 1 from public.branch_memberships mine
  join public.branch_memberships theirs on theirs.branch_id=mine.branch_id
  where mine.user_id=auth.uid() and mine.role='branch_manager'
    and theirs.user_id=profiles.id
 )
);
```

## 20261211220312 — akbms_employee_invitation_service_role_grants

```sql
grant select, insert, update, delete on table public.employee_invitations to service_role;
```

## 20261211220453 — akbms_invite_function_service_role_read_grants

```sql
grant select on table public.employee_records, public.branch_memberships to service_role;
```

## 20261211221701 — akbms_public_employee_self_registration

```sql
create or replace function public.akbms_complete_employee_onboarding(p_full_name text,p_phone text,p_ktp_path text)
returns jsonb
language plpgsql
security definer
set search_path=public,auth
as $function$
declare
 v_uid uuid:=auth.uid();
 v_email text;
 v_employee_id uuid;
 v_inv public.employee_invitations%rowtype;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 select lower(email) into v_email from auth.users
 where id=v_uid and email_confirmed_at is not null;
 if v_email is null then raise exception 'Email belum diverifikasi. Buka tautan konfirmasi yang dikirim Supabase terlebih dahulu.'; end if;
 if exists(select 1 from public.employee_records where auth_user_id=v_uid) then
   raise exception 'Akun ini sudah terdaftar sebagai karyawan. Hubungi Owner jika perlu memperbaiki data.';
 end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama lengkap wajib diisi.'; end if;
 if nullif(trim(coalesce(p_phone,'')),'') is null then raise exception 'Nomor telepon wajib diisi.'; end if;
 if p_ktp_path is null or split_part(p_ktp_path,'/',1)<>v_uid::text then raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='employee-ktp' and name=p_ktp_path and owner_id=v_uid::text) then
   raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
 end if;
 insert into public.profiles(id,full_name,phone,is_active)
 values(v_uid,trim(p_full_name),trim(p_phone),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.employee_records(full_name,phone,email,employment_status,auth_user_id,created_by,notes)
 values(trim(p_full_name),trim(p_phone),v_email,'active',v_uid,v_uid,'Pendaftaran mandiri; menunggu penempatan outlet dan penetapan peran oleh Owner.')
 returning id into v_employee_id;
 insert into public.employee_private_documents(employee_id,document_type,storage_path,uploaded_by)
 values(v_employee_id,'ktp',p_ktp_path,v_uid);
 update public.employee_invitations set status='accepted',accepted_at=now()
 where lower(email)=v_email and invited_auth_user_id=v_uid and status='pending';
 return jsonb_build_object('success',true,'employee_id',v_employee_id,'message','Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.');
end;
$function$;
revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public,anon;
grant execute on function public.akbms_complete_employee_onboarding(text,text,text) to authenticated;
```

## 20261211221901 — akbms_block_existing_members_from_self_registration

```sql
create or replace function public.akbms_complete_employee_onboarding(p_full_name text,p_phone text,p_ktp_path text)
returns jsonb
language plpgsql
security definer
set search_path=public,auth
as $function$
declare
 v_uid uuid:=auth.uid();
 v_email text;
 v_employee_id uuid;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 select lower(email) into v_email from auth.users
 where id=v_uid and email_confirmed_at is not null;
 if v_email is null then raise exception 'Email belum diverifikasi. Buka tautan konfirmasi yang dikirim Supabase terlebih dahulu.'; end if;
 if exists(select 1 from public.employee_records where auth_user_id=v_uid)
    or exists(select 1 from public.branch_memberships where user_id=v_uid) then
   raise exception 'Akun ini sudah memiliki akses AKBMS dan tidak dapat digunakan untuk pendaftaran karyawan baru. Keluar, lalu gunakan email calon karyawan.';
 end if;
 if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama lengkap wajib diisi.'; end if;
 if nullif(trim(coalesce(p_phone,'')),'') is null then raise exception 'Nomor telepon wajib diisi.'; end if;
 if p_ktp_path is null or split_part(p_ktp_path,'/',1)<>v_uid::text then raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='employee-ktp' and name=p_ktp_path and owner_id=v_uid::text) then
   raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
 end if;
 insert into public.profiles(id,full_name,phone,is_active)
 values(v_uid,trim(p_full_name),trim(p_phone),true)
 on conflict(id) do update set full_name=excluded.full_name,phone=excluded.phone,is_active=true;
 insert into public.employee_records(full_name,phone,email,employment_status,auth_user_id,created_by,notes)
 values(trim(p_full_name),trim(p_phone),v_email,'active',v_uid,v_uid,'Pendaftaran mandiri; menunggu penempatan outlet dan penetapan peran oleh Owner.')
 returning id into v_employee_id;
 insert into public.employee_private_documents(employee_id,document_type,storage_path,uploaded_by)
 values(v_employee_id,'ktp',p_ktp_path,v_uid);
 update public.employee_invitations set status='accepted',accepted_at=now()
 where lower(email)=v_email and invited_auth_user_id=v_uid and status='pending';
 return jsonb_build_object('success',true,'employee_id',v_employee_id,'message','Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.');
end;
$function$;
revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public,anon;
grant execute on function public.akbms_complete_employee_onboarding(text,text,text) to authenticated;
```

## 20261211223717 — restore_service_role_assignment_privileges

```sql
GRANT SELECT, INSERT, DELETE ON TABLE public.branch_memberships TO service_role;
GRANT SELECT, UPDATE ON TABLE public.employee_records TO service_role;
```

## 20261211232018 — attendance_geofence_cashier_only_admin_all_branches

```sql
CREATE OR REPLACE FUNCTION public.akbms_record_attendance(
 p_branch_id uuid,
 p_attendance_type text,
 p_photo_path text,
 p_latitude double precision,
 p_longitude double precision,
 p_accuracy double precision DEFAULT NULL,
 p_notes text DEFAULT NULL,
 p_schedule_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','auth','storage'
AS $function$
declare
 v_uid uuid:=auth.uid();
 v_branch public.branches%rowtype;
 v_distance double precision;
 v_id uuid;
 v_today date;
 v_is_cashier boolean;
 v_allowed boolean;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 v_today:=(now() at time zone 'Asia/Jakarta')::date;
 if p_attendance_type not in ('check_in','check_out') then raise exception 'Jenis absensi tidak valid.'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'Koordinat GPS tidak valid.'; end if;
 select * into v_branch from public.branches where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;

 select
   coalesce(bool_or(bm.role='employee' and bm.branch_id=p_branch_id),false),
   coalesce(bool_or(
     (bm.role='employee' and bm.branch_id=p_branch_id)
     or (bm.role='branch_manager' and (bm.branch_id=p_branch_id or bm.branch_id is null))
     or (bm.role='central_admin' and bm.branch_id is null)
   ),false)
 into v_is_cashier,v_allowed
 from public.branch_memberships bm where bm.user_id=v_uid;

 if not v_allowed then raise exception 'Akun tidak memiliki kewenangan absensi pada outlet ini.'; end if;
 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then raise exception 'Foto absensi wajib berasal dari folder akun sendiri.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path and owner_id=v_uid::text) then raise exception 'Foto absensi tidak ditemukan.'; end if;

 -- Geofence 100m applies only to Kasir/Karyawan assigned to this outlet.
 if v_is_cashier and v_branch.geofence_enabled and v_branch.latitude is not null and v_branch.longitude is not null then
  v_distance:=2*6371000*asin(sqrt(least(1,power(sin(radians(p_latitude-v_branch.latitude)/2),2)+cos(radians(v_branch.latitude))*cos(radians(p_latitude))*power(sin(radians(p_longitude-v_branch.longitude)/2),2))));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then
   raise exception 'Absensi Kasir ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',round(v_distance),coalesce(v_branch.geofence_radius_m,100);
  end if;
 end if;

 if p_schedule_id is not null and not exists(select 1 from public.employee_schedules s where s.id=p_schedule_id and s.employee_user_id=v_uid and s.branch_id=p_branch_id and s.work_date=v_today) then
  raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.';
 end if;

 insert into public.attendance_records(branch_id,employee_user_id,schedule_id,attendance_type,photo_path,latitude,longitude,location_accuracy_m,notes)
 values(p_branch_id,v_uid,p_schedule_id,p_attendance_type,p_photo_path,p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),''))
 returning id into v_id;
 return v_id;
end
$function$;

REVOKE ALL ON FUNCTION public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) TO authenticated;
```

## 20261211232946 — akbms_attendance_payroll_foundation

```sql

create table if not exists public.employee_pay_settings (
 id uuid primary key default gen_random_uuid(),
 employee_user_id uuid not null references public.profiles(id) on delete restrict,
 branch_id uuid not null references public.branches(id) on delete restrict,
 daily_wage numeric(14,2) not null check (daily_wage >= 0),
 weekly_attendance_incentive numeric(14,2) not null default 0 check (weekly_attendance_incentive >= 0),
 effective_from date not null default current_date,
 is_active boolean not null default true,
 created_by uuid not null default auth.uid(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(employee_user_id,branch_id,effective_from)
);
create index if not exists employee_pay_settings_lookup_idx on public.employee_pay_settings(employee_user_id,branch_id,effective_from desc) where is_active;

create table if not exists public.payroll_runs (
 id uuid primary key default gen_random_uuid(),
 branch_id uuid not null references public.branches(id) on delete restrict,
 period_start date not null,
 period_end date not null,
 status text not null default 'draft' check(status in ('draft','approved','paid')),
 generated_by uuid not null default auth.uid(),
 generated_at timestamptz not null default now(),
 approved_by uuid references public.profiles(id),
 approved_at timestamptz,
 paid_by uuid references public.profiles(id),
 paid_at timestamptz,
 payment_reference text,
 notes text,
 check(period_end >= period_start),
 unique(branch_id,period_start,period_end)
);
create table if not exists public.payroll_items (
 id uuid primary key default gen_random_uuid(),
 payroll_run_id uuid not null references public.payroll_runs(id) on delete cascade,
 branch_id uuid not null references public.branches(id) on delete restrict,
 employee_user_id uuid not null references public.profiles(id) on delete restrict,
 daily_wage numeric(14,2) not null,
 attendance_days integer not null default 0,
 daily_wage_total numeric(14,2) not null default 0,
 qualifying_weeks integer not null default 0,
 weekly_incentive_amount numeric(14,2) not null default 0,
 weekly_incentive_total numeric(14,2) not null default 0,
 sales_portions numeric(14,3) not null default 0,
 sales_bonus_portions numeric(14,3) not null default 0,
 sales_bonus_rate numeric(14,2) not null default 500,
 sales_bonus_total numeric(14,2) not null default 0,
 gross_pay numeric(14,2) not null default 0,
 created_at timestamptz not null default now(),
 unique(payroll_run_id,employee_user_id)
);
create index if not exists payroll_items_employee_idx on public.payroll_items(employee_user_id,created_at desc);

alter table public.employee_pay_settings enable row level security;
alter table public.payroll_runs enable row level security;
alter table public.payroll_items enable row level security;

drop policy if exists employee_pay_settings_select_scope on public.employee_pay_settings;
create policy employee_pay_settings_select_scope on public.employee_pay_settings for select to authenticated
using (public.is_owner() or public.can_manage_branch(branch_id));
drop policy if exists payroll_runs_select_scope on public.payroll_runs;
create policy payroll_runs_select_scope on public.payroll_runs for select to authenticated
using (public.is_owner() or public.can_manage_branch(branch_id));
drop policy if exists payroll_items_select_scope on public.payroll_items;
create policy payroll_items_select_scope on public.payroll_items for select to authenticated
using (
 employee_user_id=auth.uid()
 or public.is_owner()
 or public.can_manage_branch(branch_id)
);

revoke all on public.employee_pay_settings,public.payroll_runs,public.payroll_items from anon,authenticated;
grant select on public.employee_pay_settings,public.payroll_runs,public.payroll_items to authenticated;

create or replace function public.akbms_generate_payroll(p_branch_id uuid,p_period_start date,p_period_end date,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare
 v_uid uuid:=auth.uid();
 v_run_id uuid;
 v_missing integer;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if not public.can_manage_branch(p_branch_id) then raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Periode penggajian tidak valid.'; end if;
 if not exists(select 1 from public.branches where id=p_branch_id and is_active) then raise exception 'Outlet tidak aktif.'; end if;
 if exists(select 1 from public.payroll_runs where branch_id=p_branch_id and period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian untuk periode ini sudah dibuat.'; end if;
 select count(*) into v_missing
 from public.branch_memberships bm
 join public.employee_records er on er.auth_user_id=bm.user_id and er.branch_id=p_branch_id and er.employment_status='active'
 where bm.branch_id=p_branch_id and bm.role='employee'
 and not exists(select 1 from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_end);
 if v_missing>0 then raise exception 'Masih ada % karyawan aktif yang belum memiliki pengaturan gaji harian. Lengkapi tarif gaji terlebih dahulu.',v_missing; end if;

 insert into public.payroll_runs(branch_id,period_start,period_end,generated_by,notes)
 values(p_branch_id,p_period_start,p_period_end,v_uid,nullif(trim(p_notes),'')) returning id into v_run_id;

 insert into public.payroll_items(
 payroll_run_id,branch_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,
 qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,
 sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay
 )
 with staff as (
  select bm.user_id,
   (select ps.daily_wage from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_end order by ps.effective_from desc limit 1) daily_wage,
   (select ps.weekly_attendance_incentive from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_end order by ps.effective_from desc limit 1) weekly_amount
  from public.branch_memberships bm
  join public.employee_records er on er.auth_user_id=bm.user_id and er.branch_id=p_branch_id and er.employment_status='active'
  where bm.branch_id=p_branch_id and bm.role='employee'
 ),
 attendance as (
  select employee_user_id,count(distinct (recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from public.attendance_records
  where branch_id=p_branch_id and attendance_type='check_in'
    and (recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
  group by employee_user_id
 ),
 weeks as (
  select a.employee_user_id,count(*)::integer qualifying
  from (
   select employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records
   where branch_id=p_branch_id and attendance_type='check_in'
   group by employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date
  ) a
  where a.days>=6 and (a.week_start+6) between p_period_start and p_period_end
  group by a.employee_user_id
 ),
 sales_by_day as (
  select t.created_by employee_user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t join public.pos_transaction_items i on i.transaction_id=t.id
  where t.branch_id=p_branch_id and t.status='completed' and t.transaction_date between p_period_start and p_period_end
  group by t.created_by,t.transaction_date
 ),
 sales as (
  select employee_user_id,sum(portions) total_portions,
   sum(greatest(portions-25,0)) bonus_portions
  from sales_by_day group by employee_user_id
 )
 select v_run_id,p_branch_id,s.user_id,s.daily_wage,
  coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
  coalesce(w.qualifying,0),s.weekly_amount,coalesce(w.qualifying,0)*s.weekly_amount,
  coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,
  coalesce(sa.bonus_portions,0)*500,
  coalesce(a.days,0)*s.daily_wage+coalesce(w.qualifying,0)*s.weekly_amount+coalesce(sa.bonus_portions,0)*500
 from staff s left join attendance a on a.employee_user_id=s.user_id
 left join weeks w on w.employee_user_id=s.user_id
 left join sales sa on sa.employee_user_id=s.user_id;
 return v_run_id;
end $$;

create or replace function public.akbms_set_employee_pay(p_employee_user_id uuid,p_branch_id uuid,p_daily_wage numeric,p_weekly_incentive numeric,p_effective_from date default current_date)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner yang dapat mengatur tarif gaji.'; end if;
 if p_daily_wage<0 or p_weekly_incentive<0 then raise exception 'Nilai gaji dan insentif tidak boleh negatif.'; end if;
 if not exists(select 1 from public.branch_memberships where user_id=p_employee_user_id and branch_id=p_branch_id and role='employee') then raise exception 'Karyawan tidak terdaftar pada outlet ini.'; end if;
 insert into public.employee_pay_settings(employee_user_id,branch_id,daily_wage,weekly_attendance_incentive,effective_from,created_by)
 values(p_employee_user_id,p_branch_id,p_daily_wage,p_weekly_incentive,coalesce(p_effective_from,current_date),auth.uid())
 on conflict(employee_user_id,branch_id,effective_from) do update set daily_wage=excluded.daily_wage,weekly_attendance_incentive=excluded.weekly_attendance_incentive,is_active=true,updated_at=now()
 returning id into v_id;
 return v_id;
end $$;

create or replace function public.akbms_set_payroll_status(p_payroll_run_id uuid,p_new_status text,p_payment_reference text default null)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_run public.payroll_runs%rowtype;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner yang dapat menyetujui atau menandai pembayaran gaji.'; end if;
 select * into v_run from public.payroll_runs where id=p_payroll_run_id for update;
 if not found then raise exception 'Data penggajian tidak ditemukan.'; end if;
 if p_new_status='approved' and v_run.status='draft' then
  update public.payroll_runs set status='approved',approved_by=auth.uid(),approved_at=now() where id=p_payroll_run_id;
 elsif p_new_status='paid' and v_run.status='approved' then
  update public.payroll_runs set status='paid',paid_by=auth.uid(),paid_at=now(),payment_reference=nullif(trim(p_payment_reference),'') where id=p_payroll_run_id;
 else raise exception 'Perubahan status tidak diizinkan. Draft harus disetujui sebelum dibayar.'; end if;
end $$;

revoke all on function public.akbms_generate_payroll(uuid,date,date,text) from public,anon;
revoke all on function public.akbms_set_employee_pay(uuid,uuid,numeric,numeric,date) from public,anon;
revoke all on function public.akbms_set_payroll_status(uuid,text,text) from public,anon;
grant execute on function public.akbms_generate_payroll(uuid,date,date,text) to authenticated;
grant execute on function public.akbms_set_employee_pay(uuid,uuid,numeric,numeric,date) to authenticated;
grant execute on function public.akbms_set_payroll_status(uuid,text,text) to authenticated;
```

## 20261211233035 — akbms_employee_own_payroll_slips

```sql
drop policy if exists payroll_runs_select_scope on public.payroll_runs;
create policy payroll_runs_select_scope on public.payroll_runs for select to authenticated
using (
 public.is_owner()
 or public.can_manage_branch(branch_id)
 or exists(select 1 from public.payroll_items pi where pi.payroll_run_id=payroll_runs.id and pi.employee_user_id=auth.uid())
);
```

## 20261211233101 — akbms_payroll_use_branch_memberships

```sql
create or replace function public.akbms_generate_payroll(p_branch_id uuid,p_period_start date,p_period_end date,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_run_id uuid; v_missing integer;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if not public.can_manage_branch(p_branch_id) then raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Periode penggajian tidak valid.'; end if;
 if not exists(select 1 from public.branches where id=p_branch_id and is_active) then raise exception 'Outlet tidak aktif.'; end if;
 if exists(select 1 from public.payroll_runs where branch_id=p_branch_id and period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian untuk periode ini sudah dibuat.'; end if;
 select count(*) into v_missing
 from public.branch_memberships bm
 where bm.branch_id=p_branch_id and bm.role='employee'
 and not exists(select 1 from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_start);
 if v_missing>0 then raise exception 'Masih ada % karyawan aktif yang belum memiliki pengaturan gaji harian. Lengkapi tarif gaji terlebih dahulu.',v_missing; end if;

 insert into public.payroll_runs(branch_id,period_start,period_end,generated_by,notes)
 values(p_branch_id,p_period_start,p_period_end,v_uid,nullif(trim(p_notes),'')) returning id into v_run_id;

 insert into public.payroll_items(payroll_run_id,branch_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay)
 with staff as (
  select bm.user_id,
   (select ps.daily_wage from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_start order by ps.effective_from desc limit 1) daily_wage,
   (select ps.weekly_attendance_incentive from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_start order by ps.effective_from desc limit 1) weekly_amount
  from public.branch_memberships bm where bm.branch_id=p_branch_id and bm.role='employee'
 ),
 attendance as (
  select employee_user_id,count(distinct (recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from public.attendance_records where branch_id=p_branch_id and attendance_type='check_in'
   and (recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end group by employee_user_id
 ),
 weeks as (
  select x.employee_user_id,count(*)::integer qualifying from (
   select employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records where branch_id=p_branch_id and attendance_type='check_in'
   group by employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date
  ) x where x.days>=6 and (x.week_start+6) between p_period_start and p_period_end group by x.employee_user_id
 ),
 sales_by_day as (
  select t.created_by employee_user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t join public.pos_transaction_items i on i.transaction_id=t.id
  where t.branch_id=p_branch_id and t.status='completed' and t.transaction_date between p_period_start and p_period_end
  group by t.created_by,t.transaction_date
 ),
 sales as (
  select employee_user_id,sum(portions) total_portions,sum(greatest(portions-25,0)) bonus_portions
  from sales_by_day group by employee_user_id
 )
 select v_run_id,p_branch_id,s.user_id,s.daily_wage,coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
  coalesce(w.qualifying,0),s.weekly_amount,coalesce(w.qualifying,0)*s.weekly_amount,
  coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,coalesce(sa.bonus_portions,0)*500,
  coalesce(a.days,0)*s.daily_wage+coalesce(w.qualifying,0)*s.weekly_amount+coalesce(sa.bonus_portions,0)*500
 from staff s left join attendance a on a.employee_user_id=s.user_id
 left join weeks w on w.employee_user_id=s.user_id left join sales sa on sa.employee_user_id=s.user_id;
 return v_run_id;
end $$;
revoke all on function public.akbms_generate_payroll(uuid,date,date,text) from public,anon;
grant execute on function public.akbms_generate_payroll(uuid,date,date,text) to authenticated;
```

## 20261211235325 — akbms_single_checkin_per_day

```sql
create unique index if not exists attendance_one_checkin_per_employee_day
on public.attendance_records(employee_user_id, ((recorded_at at time zone 'Asia/Jakarta')::date))
where attendance_type='check_in';

create or replace function public.akbms_record_attendance(p_branch_id uuid,p_attendance_type text,p_photo_path text,p_latitude double precision,p_longitude double precision,p_accuracy double precision default null,p_notes text default null,p_schedule_id uuid default null)
returns uuid language plpgsql security definer set search_path=public,auth,storage
as $function$
declare
 v_uid uuid:=auth.uid();
 v_branch public.branches%rowtype;
 v_distance double precision;
 v_id uuid;
 v_today date;
 v_is_cashier boolean;
 v_allowed boolean;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 v_today:=(now() at time zone 'Asia/Jakarta')::date;
 if p_attendance_type<>'check_in' then raise exception 'AKBMS hanya menggunakan satu kali absensi masuk per hari. Absensi pulang tidak diperlukan.'; end if;
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'Koordinat GPS tidak valid.'; end if;
 select * into v_branch from public.branches where id=p_branch_id and is_active=true;
 if not found then raise exception 'Outlet tidak ditemukan atau tidak aktif.'; end if;
 select coalesce(bool_or(bm.role='employee' and bm.branch_id=p_branch_id),false),
        coalesce(bool_or((bm.role='employee' and bm.branch_id=p_branch_id) or (bm.role='branch_manager' and (bm.branch_id=p_branch_id or bm.branch_id is null)) or (bm.role='central_admin' and bm.branch_id is null)),false)
 into v_is_cashier,v_allowed from public.branch_memberships bm where bm.user_id=v_uid;
 if not v_allowed then raise exception 'Akun tidak memiliki kewenangan absensi pada outlet ini.'; end if;
 if p_photo_path is null or split_part(p_photo_path,'/',1)<>v_uid::text then raise exception 'Foto absensi wajib berasal dari folder akun sendiri.'; end if;
 if not exists(select 1 from storage.objects where bucket_id='attendance-photos' and name=p_photo_path and owner_id=v_uid::text) then raise exception 'Foto absensi tidak ditemukan.'; end if;
 if v_is_cashier and v_branch.geofence_enabled and v_branch.latitude is not null and v_branch.longitude is not null then
  v_distance:=2*6371000*asin(sqrt(least(1,power(sin(radians(p_latitude-v_branch.latitude)/2),2)+cos(radians(v_branch.latitude))*cos(radians(p_latitude))*power(sin(radians(p_longitude-v_branch.longitude)/2),2))));
  if v_distance>coalesce(v_branch.geofence_radius_m,100) then raise exception 'Absensi Kasir ditolak. Jarak dari outlet sekitar % meter, melebihi radius % meter.',round(v_distance),coalesce(v_branch.geofence_radius_m,100); end if;
 end if;
 if p_schedule_id is not null and not exists(select 1 from public.employee_schedules s where s.id=p_schedule_id and s.employee_user_id=v_uid and s.branch_id=p_branch_id and s.work_date=v_today) then raise exception 'Jadwal absensi tidak sesuai dengan akun, outlet, atau tanggal hari ini.'; end if;
 if exists(select 1 from public.attendance_records a where a.employee_user_id=v_uid and a.attendance_type='check_in' and (a.recorded_at at time zone 'Asia/Jakarta')::date=v_today) then raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.'; end if;
 insert into public.attendance_records(branch_id,employee_user_id,schedule_id,attendance_type,photo_path,latitude,longitude,location_accuracy_m,notes)
 values(p_branch_id,v_uid,p_schedule_id,'check_in',p_photo_path,p_latitude,p_longitude,p_accuracy,nullif(trim(p_notes),'')) returning id into v_id;
 return v_id;
exception when unique_violation then
 raise exception 'Absensi masuk hari ini sudah tercatat. Satu kali absensi masuk per hari.';
end
$function$;
revoke all on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) from public,anon;
grant execute on function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid) to authenticated;
```

## 20261211235826 — manager_can_create_outlets

```sql
create or replace function public.akbms_create_branch(
  p_branch_code text,
  p_branch_name text,
  p_address text default null,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_geofence_radius_m integer default 100,
  p_geofence_enabled boolean default true,
  p_is_active boolean default true
) returns public.branches
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_branch public.branches;
  v_is_owner boolean;
  v_is_manager boolean;
begin
  if v_uid is null then raise exception 'Sesi login tidak valid.'; end if;
  select exists(select 1 from public.branch_memberships where user_id=v_uid and role='owner' and branch_id is null) into v_is_owner;
  select exists(select 1 from public.branch_memberships where user_id=v_uid and role='branch_manager') into v_is_manager;
  if not v_is_owner and not v_is_manager then raise exception 'Hanya Owner atau Manager yang dapat menambahkan outlet.'; end if;
  if nullif(trim(p_branch_code),'') is null or nullif(trim(p_branch_name),'') is null then raise exception 'Kode dan nama outlet wajib diisi.'; end if;
  if p_latitude is null or p_longitude is null or p_latitude < -90 or p_latitude > 90 or p_longitude < -180 or p_longitude > 180 then raise exception 'Koordinat GPS outlet tidak valid.'; end if;
  if p_geofence_radius_m < 10 or p_geofence_radius_m > 1000 then raise exception 'Radius absensi harus 10 sampai 1.000 meter.'; end if;
  insert into public.branches(branch_code,branch_name,address,latitude,longitude,geofence_radius_m,geofence_enabled,is_active)
  values(upper(trim(p_branch_code)),trim(p_branch_name),nullif(trim(p_address),''),p_latitude,p_longitude,p_geofence_radius_m,p_geofence_enabled,p_is_active)
  returning * into v_branch;
  if not v_is_owner then
    insert into public.branch_memberships(user_id,branch_id,role)
    values(v_uid,v_branch.id,'branch_manager');
  end if;
  return v_branch;
end;
$$;
revoke all on function public.akbms_create_branch(text,text,text,double precision,double precision,integer,boolean,boolean) from public, anon;
grant execute on function public.akbms_create_branch(text,text,text,double precision,double precision,integer,boolean,boolean) to authenticated;
```

## 20261212000328 — fix_payroll_effective_date_within_month

```sql
create or replace function public.akbms_generate_payroll(p_branch_id uuid,p_period_start date,p_period_end date,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_uid uuid:=auth.uid(); v_run_id uuid; v_missing integer;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if not public.can_manage_branch(p_branch_id) then raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Periode penggajian tidak valid.'; end if;
 if not exists(select 1 from public.branches where id=p_branch_id and is_active) then raise exception 'Outlet tidak aktif.'; end if;
 if exists(select 1 from public.payroll_runs where branch_id=p_branch_id and period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian untuk periode ini sudah dibuat.'; end if;
 select count(*) into v_missing from public.branch_memberships bm
 where bm.branch_id=p_branch_id and bm.role='employee'
 and not exists(select 1 from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_end);
 if v_missing>0 then raise exception 'Masih ada % karyawan aktif yang belum memiliki pengaturan gaji yang berlaku pada periode ini. Lengkapi tarif gaji terlebih dahulu.',v_missing; end if;
 insert into public.payroll_runs(branch_id,period_start,period_end,generated_by,notes) values(p_branch_id,p_period_start,p_period_end,v_uid,nullif(trim(p_notes),'')) returning id into v_run_id;
 insert into public.payroll_items(payroll_run_id,branch_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay)
 with staff as (
  select bm.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from public.branch_memberships bm
  join lateral (select x.daily_wage,x.weekly_attendance_incentive,x.effective_from from public.employee_pay_settings x where x.employee_user_id=bm.user_id and x.branch_id=p_branch_id and x.is_active and x.effective_from<=p_period_end order by x.effective_from desc limit 1) ps on true
  where bm.branch_id=p_branch_id and bm.role='employee'
 ), attendance as (
  select s.user_id employee_user_id,count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from staff s left join public.attendance_records a on a.employee_user_id=s.user_id and a.branch_id=p_branch_id and a.attendance_type='check_in'
   and (a.recorded_at at time zone 'Asia/Jakarta')::date between greatest(p_period_start,s.effective_from) and p_period_end
  group by s.user_id
 ), weeks as (
  select s.user_id employee_user_id,count(*)::integer qualifying
  from staff s join (
   select employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date week_start,count(distinct (recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records where branch_id=p_branch_id and attendance_type='check_in'
    and (recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
   group by employee_user_id,date_trunc('week',recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id
  where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end and (w.week_start+6)>=s.effective_from
  group by s.user_id
 ), sales_by_day as (
  select t.created_by employee_user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t join public.pos_transaction_items i on i.transaction_id=t.id
  where t.branch_id=p_branch_id and t.status='completed' and t.transaction_date between p_period_start and p_period_end
  group by t.created_by,t.transaction_date
 ), sales as (
  select employee_user_id,sum(portions) total_portions,sum(greatest(portions-25,0)) bonus_portions from sales_by_day group by employee_user_id
 )
 select v_run_id,p_branch_id,s.user_id,s.daily_wage,coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
  coalesce(w.qualifying,0),s.weekly_attendance_incentive,coalesce(w.qualifying,0)*s.weekly_attendance_incentive,
  coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,coalesce(sa.bonus_portions,0)*500,
  coalesce(a.days,0)*s.daily_wage+coalesce(w.qualifying,0)*s.weekly_attendance_incentive+coalesce(sa.bonus_portions,0)*500
 from staff s left join attendance a on a.employee_user_id=s.user_id left join weeks w on w.employee_user_id=s.user_id left join sales sa on sa.employee_user_id=s.user_id;
 return v_run_id;
end $$;
revoke all on function public.akbms_generate_payroll(uuid,date,date,text) from public,anon;
grant execute on function public.akbms_generate_payroll(uuid,date,date,text) to authenticated;
```

## 20261212000629 — fix_payroll_weekly_incentive_effective_date

```sql
CREATE OR REPLACE FUNCTION public.akbms_generate_payroll(
 p_branch_id uuid, p_period_start date, p_period_end date, p_notes text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_run_id uuid; v_missing integer;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if not public.can_manage_branch(p_branch_id) then raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Periode penggajian tidak valid.'; end if;
 if not exists(select 1 from public.branches where id=p_branch_id and is_active) then raise exception 'Outlet tidak aktif.'; end if;
 if exists(select 1 from public.payroll_runs where branch_id=p_branch_id and period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian untuk periode ini sudah dibuat.'; end if;
 select count(*) into v_missing from public.branch_memberships bm
 where bm.branch_id=p_branch_id and bm.role='employee'
 and not exists(select 1 from public.employee_pay_settings ps where ps.employee_user_id=bm.user_id and ps.branch_id=p_branch_id and ps.is_active and ps.effective_from<=p_period_end);
 if v_missing>0 then raise exception 'Masih ada % karyawan aktif yang belum memiliki pengaturan gaji yang berlaku pada periode ini. Lengkapi tarif gaji terlebih dahulu.',v_missing; end if;
 insert into public.payroll_runs(branch_id,period_start,period_end,generated_by,notes)
 values(p_branch_id,p_period_start,p_period_end,v_uid,nullif(trim(p_notes),''))
 returning id into v_run_id;
 insert into public.payroll_items(
  payroll_run_id,branch_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,
  qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,
  sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay
 )
 with staff as (
  select bm.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from public.branch_memberships bm
  join lateral (
   select x.daily_wage,x.weekly_attendance_incentive,x.effective_from
   from public.employee_pay_settings x
   where x.employee_user_id=bm.user_id and x.branch_id=p_branch_id
    and x.is_active and x.effective_from<=p_period_end
   order by x.effective_from desc limit 1
  ) ps on true
  where bm.branch_id=p_branch_id and bm.role='employee'
 ), attendance as (
  select s.user_id employee_user_id,
   count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from staff s left join public.attendance_records a
   on a.employee_user_id=s.user_id and a.branch_id=p_branch_id and a.attendance_type='check_in'
   and (a.recorded_at at time zone 'Asia/Jakarta')::date between greatest(p_period_start,s.effective_from) and p_period_end
  group by s.user_id
 ), weeks as (
  -- Hitung satu minggu kalender penuh; abaikan absensi sebelum tanggal efektif.
  -- Minggu dibayarkan pada bulan yang memuat hari Minggunya.
  select s.user_id employee_user_id,count(*)::integer qualifying
  from staff s join (
   select a.employee_user_id,
    date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records a
   join staff st on st.user_id=a.employee_user_id
   where a.branch_id=p_branch_id and a.attendance_type='check_in'
    and (a.recorded_at at time zone 'Asia/Jakarta')::date between st.effective_from and p_period_end
   group by a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id
  where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end
  group by s.user_id
 ), sales_by_day as (
  select t.created_by employee_user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t
  join public.pos_transaction_items i on i.transaction_id=t.id
  join staff s on s.user_id=t.created_by
  where t.branch_id=p_branch_id and t.status='completed'
   and t.transaction_date between greatest(p_period_start,s.effective_from) and p_period_end
  group by t.created_by,t.transaction_date
 ), sales as (
  select employee_user_id,sum(portions) total_portions,
   sum(greatest(portions-25,0)) bonus_portions
  from sales_by_day group by employee_user_id
 )
 select v_run_id,p_branch_id,s.user_id,s.daily_wage,
  coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
  coalesce(w.qualifying,0),s.weekly_attendance_incentive,
  coalesce(w.qualifying,0)*s.weekly_attendance_incentive,
  coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,
  coalesce(sa.bonus_portions,0)*500,
  coalesce(a.days,0)*s.daily_wage
   +coalesce(w.qualifying,0)*s.weekly_attendance_incentive
   +coalesce(sa.bonus_portions,0)*500
 from staff s
 left join attendance a on a.employee_user_id=s.user_id
 left join weeks w on w.employee_user_id=s.user_id
 left join sales sa on sa.employee_user_id=s.user_id;
 return v_run_id;
end
$function$;
REVOKE ALL ON FUNCTION public.akbms_generate_payroll(uuid,date,date,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.akbms_generate_payroll(uuid,date,date,text) TO authenticated;
```

## 20261212071015 — akbms_pos_whole_portion_constraints

```sql
ALTER TABLE public.pos_transaction_items
  ADD CONSTRAINT pos_transaction_items_quantity_whole_portions
  CHECK (quantity > 0 AND quantity = trunc(quantity));

ALTER TABLE public.pos_transactions
  ADD CONSTRAINT pos_transactions_total_quantity_whole_portions
  CHECK (total_quantity >= 0 AND total_quantity = trunc(total_quantity));
```

## 20261212071155 — akbms_cash_and_inventory_integrity_guards

```sql
CREATE UNIQUE INDEX cash_sessions_one_open_per_branch
  ON public.cash_sessions (branch_id)
  WHERE status = 'open';

ALTER TABLE public.warehouse_inventory
  ADD CONSTRAINT warehouse_inventory_nonnegative
  CHECK (quantity >= 0);

ALTER TABLE public.branch_inventory
  ADD CONSTRAINT branch_inventory_nonnegative
  CHECK (quantity >= 0);

ALTER TABLE public.cash_sessions
  ADD CONSTRAINT cash_sessions_nonnegative_amounts
  CHECK (
    opening_cash >= 0
    AND (expected_cash IS NULL OR expected_cash >= 0)
    AND (counted_cash IS NULL OR counted_cash >= 0)
  );
```

## 20261212072042 — akbms_direct_use_stock_ledger_foundation

```sql

alter table public.branch_direct_use_receipts
  add column if not exists quantity_returned_base numeric(14,3) not null default 0,
  add column if not exists base_unit text;

alter table public.pos_transaction_ingredient_usage
  add column if not exists receipt_id uuid
    references public.branch_direct_use_receipts(id) on delete restrict;

alter table public.branch_direct_use_receipts
  add constraint branch_direct_use_receipts_nonnegative
  check (quantity_received > 0 and quantity_returned_base >= 0);

create index if not exists branch_direct_use_receipts_fifo_idx
  on public.branch_direct_use_receipts(branch_id, product_id, received_at, id);

create index if not exists pos_ingredient_usage_receipt_idx
  on public.pos_transaction_ingredient_usage(receipt_id)
  where receipt_id is not null;

comment on column public.branch_direct_use_receipts.quantity_returned_base is
  'Jumlah bahan direct-use yang dikembalikan ke gudang, dalam satuan dasar produk.';
comment on column public.branch_direct_use_receipts.base_unit is
  'Satuan dasar untuk saldo direct-use; kuantitas pemakaian POS dicatat dalam satuan resep.';
comment on column public.pos_transaction_ingredient_usage.receipt_id is
  'Referensi batch penerimaan yang dikonsumsi; satu pemakaian dapat dipecah ke beberapa batch FIFO.';
```

## 20261212072140 — akbms_direct_use_fifo_consumption

```sql

create table if not exists public.branch_direct_use_allocations (
  id uuid primary key default gen_random_uuid(),
  usage_id uuid not null references public.pos_transaction_ingredient_usage(id) on delete restrict,
  receipt_id uuid not null references public.branch_direct_use_receipts(id) on delete restrict,
  quantity_base numeric(14,3) not null check (quantity_base > 0),
  created_at timestamptz not null default now()
);

create index if not exists branch_direct_use_allocations_receipt_idx
  on public.branch_direct_use_allocations(receipt_id);

create or replace function public.akbms_allocate_direct_use_fifo()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_factor numeric(14,3);
  v_need numeric(14,3);
  v_take numeric(14,3);
  v_available numeric(14,3);
  v_receipt record;
begin
  select stock_conversion_factor
    into v_factor
  from public.products
  where id = new.ingredient_product_id
    and inventory_mode = 'direct_use'
  for share;

  if not found then
    raise exception 'Bahan direct-use tidak ditemukan.';
  end if;
  if v_factor is null or v_factor <= 0 then
    raise exception 'Faktor konversi stok bahan tidak valid.';
  end if;

  v_need := round(new.quantity_used * v_factor, 3);
  if v_need <= 0 then
    raise exception 'Jumlah pemakaian bahan tidak valid.';
  end if;

  for v_receipt in
    select r.id, r.quantity_received, r.quantity_returned_base
    from public.branch_direct_use_receipts r
    where r.branch_id = new.branch_id
      and r.product_id = new.ingredient_product_id
    order by r.received_at, r.id
    for update
  loop
    select coalesce(sum(a.quantity_base),0)
      into v_available
    from public.branch_direct_use_allocations a
    where a.receipt_id = v_receipt.id;

    v_available := greatest(
      0,
      round(v_receipt.quantity_received * v_factor,3)
      - v_receipt.quantity_returned_base
      - v_available
    );

    if v_available > 0 then
      v_take := least(v_need, v_available);
      insert into public.branch_direct_use_allocations(usage_id,receipt_id,quantity_base)
      values(new.id,v_receipt.id,v_take);
      v_need := v_need - v_take;
    end if;

    exit when v_need <= 0;
  end loop;

  if v_need > 0 then
    raise exception 'Stok bahan % tidak mencukupi. Kekurangan % % (satuan dasar).',
      new.ingredient_product_id, v_need, 'base';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_akbms_allocate_direct_use_fifo
  on public.pos_transaction_ingredient_usage;

create trigger trg_akbms_allocate_direct_use_fifo
after insert on public.pos_transaction_ingredient_usage
for each row execute function public.akbms_allocate_direct_use_fifo();

revoke all on public.branch_direct_use_allocations from anon, authenticated;
```

## 20261212072150 — akbms_direct_use_return_reconciliation

```sql

create or replace function public.akbms_return_stock_to_warehouse(
  p_transfer_id uuid,
  p_items jsonb,
  p_notes text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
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
  if jsonb_typeof(p_items) <> 'array' then
    raise exception 'Data pengembalian tidak valid.';
  end if;

  for v_line in
    select sti.*, p.inventory_mode, p.stock_conversion_factor
    from public.stock_transfer_items sti
    join public.products p on p.id = sti.product_id
    where sti.transfer_id = p_transfer_id
    for update of sti
  loop
    select value into v_item
    from jsonb_array_elements(p_items)
    where value->>'product_id' = v_line.product_id::text
    limit 1;

    v_return := coalesce((v_item->>'quantity_returned')::numeric,0);
    if v_return < 0 then
      raise exception 'Jumlah pengembalian tidak valid.';
    end if;

    if v_line.inventory_mode = 'direct_use' then
      v_factor := v_line.stock_conversion_factor;
      if v_factor is null or v_factor <= 0 then
        raise exception 'Faktor konversi stok tidak valid untuk produk %.', v_line.product_id;
      end if;
      if v_return > v_line.quantity_sent then
        raise exception 'Jumlah pengembalian melebihi jumlah pengiriman.';
      end if;

      v_return_base := round(v_return * v_factor,3);
      v_remaining_base := v_return_base;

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
      if v_return > v_line.quantity_sent then
        raise exception 'Jumlah pengembalian tidak valid.';
      end if;

      select quantity into v_branch_stock
      from public.branch_inventory
      where branch_id = v_transfer.branch_id
        and product_id = v_line.product_id
      for update;

      if coalesce(v_branch_stock,0) < v_return then
        raise exception 'Stok outlet tidak cukup untuk pengembalian.';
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
$$;
```

## 20261212072312 — akbms_direct_use_stock_summary_rpc

```sql

create or replace function public.akbms_get_branch_direct_use_stock(p_branch_id uuid)
returns table(product_id uuid, quantity_available numeric)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if not (public.is_branch_member(p_branch_id) or public.can_manage_branch(p_branch_id)) then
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
$$;
revoke all on function public.akbms_get_branch_direct_use_stock(uuid) from public, anon;
grant execute on function public.akbms_get_branch_direct_use_stock(uuid) to authenticated;
```

## 20261212073653 — akbms_cash_reconciliation_rpc

```sql

create or replace function public.akbms_get_cash_reconciliation(p_session_id uuid)
returns table(
  opening_cash numeric,
  cash_sales numeric,
  approved_cash_expenses numeric,
  expected_cash numeric
)
language plpgsql
security definer
set search_path=public
as $$
declare v_session public.cash_sessions%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  select * into v_session from public.cash_sessions where id=p_session_id;
  if not found then raise exception 'Sesi kas tidak ditemukan.'; end if;
  if not (public.is_branch_member(v_session.branch_id) or public.can_manage_branch(v_session.branch_id)) then
    raise exception 'Anda tidak memiliki akses ke sesi kas ini.';
  end if;
  return query
  with sales as (
    select coalesce(sum(t.total_amount),0) amount
    from public.pos_transactions t
    where t.branch_id=v_session.branch_id
      and t.payment_method='Tunai'
      and t.status='completed'
      and t.created_at>=v_session.opened_at
      and t.created_at<=coalesce(v_session.closed_at,now())
  ), expenses as (
    select coalesce(sum(e.amount),0) amount
    from public.operational_expenses e
    where e.branch_id=v_session.branch_id
      and e.payment_method='Tunai'
      and e.status='approved'
      and e.approved_at>=v_session.opened_at
      and e.approved_at<=coalesce(v_session.closed_at,now())
  )
  select v_session.opening_cash,sales.amount,expenses.amount,
    v_session.opening_cash+sales.amount-expenses.amount
  from sales,expenses;
end;
$$;

create or replace function public.akbms_finish_cash_session(
  p_session_id uuid,
  p_counted_cash numeric,
  p_notes text default null,
  p_status text default 'closed'
)
returns table(expected_cash numeric, counted_cash numeric, variance numeric)
language plpgsql
security definer
set search_path=public
as $$
declare
  v_session public.cash_sessions%rowtype;
  v_sales numeric(14,2);
  v_expenses numeric(14,2);
  v_expected numeric(14,2);
  v_now timestamptz:=now();
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_counted_cash is null or p_counted_cash<0 then raise exception 'Uang fisik harus nol atau lebih.'; end if;
  if p_status not in ('closed','handed_over') then raise exception 'Status penutupan tidak valid.'; end if;

  select * into v_session from public.cash_sessions where id=p_session_id for update;
  if not found then raise exception 'Sesi kas tidak ditemukan.'; end if;
  if not public.can_manage_branch(v_session.branch_id) then raise exception 'Anda tidak memiliki hak mengelola kas cabang ini.'; end if;
  if v_session.status<>'open' then raise exception 'Sesi kas sudah ditutup atau diserahterimakan.'; end if;

  select coalesce(sum(t.total_amount),0) into v_sales
  from public.pos_transactions t
  where t.branch_id=v_session.branch_id and t.payment_method='Tunai'
    and t.status='completed' and t.created_at>=v_session.opened_at and t.created_at<=v_now;

  select coalesce(sum(e.amount),0) into v_expenses
  from public.operational_expenses e
  where e.branch_id=v_session.branch_id and e.payment_method='Tunai'
    and e.status='approved' and e.approved_at>=v_session.opened_at and e.approved_at<=v_now;

  v_expected:=v_session.opening_cash+v_sales-v_expenses;
  if v_expected<0 then raise exception 'Perhitungan kas seharusnya negatif. Periksa transaksi dan pengeluaran.'; end if;

  update public.cash_sessions
  set closed_by=auth.uid(),closed_at=v_now,expected_cash=v_expected,
      counted_cash=p_counted_cash,variance=p_counted_cash-v_expected,
      handover_notes=nullif(trim(p_notes),''),status=p_status
  where id=p_session_id;

  return query select v_expected,p_counted_cash,p_counted_cash-v_expected;
end;
$$;

revoke all on function public.akbms_get_cash_reconciliation(uuid) from public,anon;
grant execute on function public.akbms_get_cash_reconciliation(uuid) to authenticated;
revoke all on function public.akbms_finish_cash_session(uuid,numeric,text,text) from public,anon;
grant execute on function public.akbms_finish_cash_session(uuid,numeric,text,text) to authenticated;
```

## 20261212074424 — akbms_daily_cash_auto_open_0300_wib

```sql

create extension if not exists pg_cron with schema pg_catalog;

alter table public.cash_sessions
  add column if not exists opening_source text not null default 'manual',
  add column if not exists opening_business_date date,
  add column if not exists opened_automatically boolean not null default false;

alter table public.cash_sessions
  add constraint cash_sessions_opening_source_check
  check (opening_source in ('manual','automatic'));

create unique index if not exists cash_sessions_auto_branch_day_uidx
  on public.cash_sessions(branch_id,opening_business_date)
  where opening_source='automatic' and opening_business_date is not null;

create or replace function public.akbms_auto_open_daily_cash_sessions()
returns integer
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_owner uuid;
  v_branch record;
  v_count integer:=0;
  v_day date;
begin
  -- Jadwal pg_cron berjalan UTC; 20:00 UTC adalah 03:00 WIB hari berikutnya.
  v_day := (now() at time zone 'Asia/Jakarta')::date;

  select user_id into v_owner
  from public.branch_memberships
  where role='owner' and branch_id is null
  order by user_id
  limit 1;

  if v_owner is null then
    raise exception 'Akun Owner tidak ditemukan; sesi kas otomatis tidak dibuat.';
  end if;

  for v_branch in
    select id from public.branches where is_active=true
  loop
    -- Jangan pernah menutup atau mengganti sesi yang masih terbuka.
    if not exists (
      select 1 from public.cash_sessions
      where branch_id=v_branch.id and status='open'
    ) then
      insert into public.cash_sessions(
        branch_id,opened_by,opening_cash,status,
        opening_source,opening_business_date,opened_automatically,
        handover_notes
      )
      values(
        v_branch.id,v_owner,0,'open',
        'automatic',v_day,true,
        'Dibuka otomatis oleh sistem pada pukul 03.00 WIB. Saldo awal Rp0.'
      )
      on conflict (branch_id,opening_business_date)
        where opening_source='automatic' and opening_business_date is not null
      do nothing;

      if found then v_count:=v_count+1; end if;
    end if;
  end loop;

  return v_count;
end;
$$;

revoke all on function public.akbms_auto_open_daily_cash_sessions() from public,anon,authenticated;

select cron.unschedule(jobid)
from cron.job
where jobname='akbms-auto-open-cash-0300-wib';

select cron.schedule(
  'akbms-auto-open-cash-0300-wib',
  '0 20 * * *',
  $$select public.akbms_auto_open_daily_cash_sessions();$$
);
```

## 20261212074757 — akbms_expense_approval_guardrails

```sql

create or replace function public.akbms_review_operational_expense(
  p_expense_id uuid,
  p_decision text,
  p_rejection_reason text default null
)
returns void
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare v_expense public.operational_expenses%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'Keputusan harus approved atau rejected.';
  end if;
  if p_decision='rejected' and nullif(trim(p_rejection_reason),'') is null then
    raise exception 'Alasan penolakan wajib diisi.';
  end if;

  select * into v_expense
  from public.operational_expenses
  where id=p_expense_id
  for update;

  if not found then raise exception 'Pengeluaran tidak ditemukan.'; end if;
  if not public.can_manage_branch(v_expense.branch_id) then
    raise exception 'Anda tidak memiliki hak meninjau pengeluaran outlet ini.';
  end if;
  if v_expense.status<>'pending' then
    raise exception 'Pengeluaran ini sudah ditinjau dan tidak dapat diproses ulang.';
  end if;

  update public.operational_expenses
  set status=p_decision,
      approved_by=auth.uid(),
      approved_at=now(),
      rejection_reason=case when p_decision='rejected' then trim(p_rejection_reason) else null end,
      updated_at=now()
  where id=p_expense_id;
end;
$$;

revoke all on function public.akbms_review_operational_expense(uuid,text,text) from public,anon;
grant execute on function public.akbms_review_operational_expense(uuid,text,text) to authenticated;

drop policy if exists operational_expenses_manager_update on public.operational_expenses;
```

## 20261212082241 — akbms_owner_dashboard_metrics

```sql

create or replace function public.akbms_owner_dashboard(p_from date,p_to date)
returns table(
 branch_id uuid,
 branch_name text,
 branch_code text,
 sales_amount numeric,
 sales_transactions bigint,
 approved_expenses numeric,
 pending_expenses bigint,
 open_cash boolean,
 opening_cash numeric,
 cash_expected numeric,
 cash_counted numeric,
 cash_variance numeric,
 pending_stock_transfers bigint,
 branch_stock_items bigint
)
language plpgsql
security definer
set search_path=public,pg_temp
as $$
begin
 if auth.uid() is null or not public.is_owner() then
   raise exception 'Dashboard ini hanya dapat diakses Owner.';
 end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>92 then
   raise exception 'Rentang tanggal tidak valid (maksimal 93 hari).';
 end if;
 return query
 with sales as (
   select t.branch_id,sum(t.total_amount)::numeric as amount,count(*)::bigint as tx
   from public.pos_transactions t
   where t.status='completed' and t.transaction_date between p_from and p_to
   group by t.branch_id
 ), expenses as (
   select e.branch_id,
     coalesce(sum(e.amount) filter(where e.status='approved'),0)::numeric as approved_amount,
     count(*) filter(where e.status='pending')::bigint as pending_count
   from public.operational_expenses e
   where e.expense_date between p_from and p_to
   group by e.branch_id
 ), cash as (
   select distinct on (cs.branch_id) cs.branch_id,
     (cs.status='open') as is_open,cs.opening_cash,cs.expected_cash,cs.counted_cash,cs.variance
   from public.cash_sessions cs
   order by cs.branch_id,cs.opened_at desc
 ), transfers as (
   select st.branch_id,count(*)::bigint as pending_count
   from public.stock_transfers st
   where st.status='issued'
   group by st.branch_id
 ), stock as (
   select bi.branch_id,count(*)::bigint as item_count
   from public.branch_inventory bi
   where bi.quantity>0
   group by bi.branch_id
 )
 select b.id,b.branch_name,b.branch_code,
   coalesce(s.amount,0),coalesce(s.tx,0),
   coalesce(e.approved_amount,0),coalesce(e.pending_count,0),
   coalesce(c.is_open,false),coalesce(c.opening_cash,0),
   c.expected_cash,c.counted_cash,c.variance,
   coalesce(t.pending_count,0),coalesce(st.item_count,0)
 from public.branches b
 left join sales s on s.branch_id=b.id
 left join expenses e on e.branch_id=b.id
 left join cash c on c.branch_id=b.id
 left join transfers t on t.branch_id=b.id
 left join stock st on st.branch_id=b.id
 where b.is_active=true
 order by b.branch_name;
end;
$$;
revoke all on function public.akbms_owner_dashboard(date,date) from public,anon;
grant execute on function public.akbms_owner_dashboard(date,date) to authenticated;
```

## 20261212100911 — akbms_owner_workforce_monitoring

```sql

create or replace function public.akbms_owner_workforce_dashboard(p_work_date date)
returns table(
 branch_id uuid,
 branch_name text,
 branch_code text,
 active_staff bigint,
 scheduled_staff bigint,
 attendance_checkins bigint,
 attendance_checkouts bigint,
 attendance_missing bigint
)
language plpgsql
security definer
set search_path=public,pg_temp
as $$
begin
 if auth.uid() is null or not public.is_owner() then
   raise exception 'Dashboard tenaga kerja hanya dapat diakses Owner.';
 end if;
 if p_work_date is null or p_work_date < current_date - 366 or p_work_date > current_date + 31 then
   raise exception 'Tanggal pemantauan tidak valid.';
 end if;
 return query
 with staff as (
   select er.branch_id,count(*)::bigint as staff_count
   from public.employee_records er
   where er.employment_status='active' and er.branch_id is not null
   group by er.branch_id
 ), schedules as (
   select es.branch_id,count(distinct es.employee_user_id)::bigint as scheduled_count
   from public.employee_schedules es
   where es.work_date=p_work_date
   group by es.branch_id
 ), attendance as (
   select ar.branch_id,
     count(*) filter(where ar.attendance_type in ('check_in','checkin','masuk'))::bigint as checkins,
     count(*) filter(where ar.attendance_type in ('check_out','checkout','pulang'))::bigint as checkouts,
     count(distinct ar.employee_user_id) filter(where ar.attendance_type in ('check_in','checkin','masuk'))::bigint as checked_in_staff
   from public.attendance_records ar
   where (ar.recorded_at at time zone 'Asia/Jakarta')::date=p_work_date
   group by ar.branch_id
 )
 select b.id,b.branch_name,b.branch_code,
   coalesce(st.staff_count,0),
   coalesce(sc.scheduled_count,0),
   coalesce(a.checkins,0),
   coalesce(a.checkouts,0),
   greatest(coalesce(sc.scheduled_count,0)-coalesce(a.checked_in_staff,0),0)
 from public.branches b
 left join staff st on st.branch_id=b.id
 left join schedules sc on sc.branch_id=b.id
 left join attendance a on a.branch_id=b.id
 where b.is_active=true
 order by b.branch_name;
end;
$$;
revoke all on function public.akbms_owner_workforce_dashboard(date) from public,anon;
grant execute on function public.akbms_owner_workforce_dashboard(date) to authenticated;
```

## 20261212104430 — akbms_central_payroll_for_managers_admins

```sql

create table if not exists public.central_employee_pay_settings (
 id uuid primary key default gen_random_uuid(),
 employee_user_id uuid not null references public.profiles(id) on delete restrict,
 daily_wage numeric not null check(daily_wage>=0),
 weekly_attendance_incentive numeric not null default 0 check(weekly_attendance_incentive>=0),
 effective_from date not null,
 is_active boolean not null default true,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(employee_user_id,effective_from)
);
create index if not exists central_employee_pay_settings_lookup on public.central_employee_pay_settings(employee_user_id,is_active,effective_from desc);
create table if not exists public.central_payroll_runs (
 id uuid primary key default gen_random_uuid(),
 period_start date not null,
 period_end date not null,
 status text not null default 'draft' check(status in ('draft','approved','paid')),
 generated_by uuid not null references public.profiles(id),
 generated_at timestamptz not null default now(),
 approved_by uuid references public.profiles(id),
 approved_at timestamptz,
 paid_by uuid references public.profiles(id),
 paid_at timestamptz,
 payment_reference text,
 notes text,
 check(period_end>=period_start),
 unique(period_start,period_end)
);
create table if not exists public.central_payroll_items (
 id uuid primary key default gen_random_uuid(),
 payroll_run_id uuid not null references public.central_payroll_runs(id) on delete cascade,
 employee_user_id uuid not null references public.profiles(id) on delete restrict,
 daily_wage numeric not null,
 attendance_days integer not null default 0,
 daily_wage_total numeric not null default 0,
 qualifying_weeks integer not null default 0,
 weekly_incentive_amount numeric not null default 0,
 weekly_incentive_total numeric not null default 0,
 sales_portions numeric not null default 0,
 sales_bonus_portions numeric not null default 0,
 sales_bonus_rate numeric not null default 500,
 sales_bonus_total numeric not null default 0,
 gross_pay numeric not null default 0,
 created_at timestamptz not null default now(),
 unique(payroll_run_id,employee_user_id)
);
alter table public.central_employee_pay_settings enable row level security;
alter table public.central_payroll_runs enable row level security;
alter table public.central_payroll_items enable row level security;
revoke all on public.central_employee_pay_settings,public.central_payroll_runs,public.central_payroll_items from anon,authenticated;
grant select on public.central_employee_pay_settings,public.central_payroll_runs,public.central_payroll_items to authenticated;

create or replace function public.akbms_set_central_employee_pay(
 p_employee_user_id uuid,p_daily_wage numeric,p_weekly_incentive numeric,p_effective_from date
) returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid; v_role text;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner dapat mengatur gaji pusat.'; end if;
 if p_employee_user_id is null or p_daily_wage<0 or p_weekly_incentive<0 or p_effective_from is null then raise exception 'Data tarif tidak valid.'; end if;
 select bm.role into v_role from public.branch_memberships bm where bm.user_id=p_employee_user_id and bm.role in ('branch_manager','admin_pusat') order by (bm.branch_id is null) desc limit 1;
 if v_role is null then raise exception 'Pengguna bukan Manager atau Admin Pusat aktif.'; end if;
 update public.central_employee_pay_settings set is_active=false,updated_at=now()
 where employee_user_id=p_employee_user_id and is_active and effective_from<=p_effective_from;
 insert into public.central_employee_pay_settings(employee_user_id,daily_wage,weekly_attendance_incentive,effective_from,is_active,created_by)
 values(p_employee_user_id,p_daily_wage,p_weekly_incentive,p_effective_from,true,auth.uid())
 on conflict(employee_user_id,effective_from) do update set daily_wage=excluded.daily_wage,weekly_attendance_incentive=excluded.weekly_attendance_incentive,is_active=true,created_by=auth.uid(),updated_at=now()
 returning id into v_id;
 return v_id;
end $$;

create or replace function public.akbms_generate_central_payroll(p_period_start date,p_period_end date,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_run uuid; v_missing integer;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner dapat membuat penggajian pusat.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end-p_period_start>93 then raise exception 'Periode penggajian tidak valid.'; end if;
 if exists(select 1 from public.central_payroll_runs where period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian pusat untuk periode ini sudah dibuat.'; end if;
 with central_staff as (
  select distinct bm.user_id from public.branch_memberships bm where bm.role in ('branch_manager','admin_pusat')
 ), missing as (
  select s.user_id from central_staff s
  where not exists(select 1 from public.central_employee_pay_settings ps where ps.employee_user_id=s.user_id and ps.is_active and ps.effective_from<=p_period_end)
 ) select count(*) into v_missing from missing;
 if v_missing>0 then raise exception 'Masih ada % Manager/Admin Pusat aktif tanpa tarif gaji pusat.',v_missing; end if;
 insert into public.central_payroll_runs(period_start,period_end,generated_by,notes)
 values(p_period_start,p_period_end,auth.uid(),nullif(trim(p_notes),'')) returning id into v_run;
 insert into public.central_payroll_items(payroll_run_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay)
 with staff as (
  select s.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from (select distinct user_id from public.branch_memberships where role in ('branch_manager','admin_pusat')) s
  join lateral(select x.daily_wage,x.weekly_attendance_incentive,x.effective_from from public.central_employee_pay_settings x where x.employee_user_id=s.user_id and x.is_active and x.effective_from<=p_period_end order by x.effective_from desc limit 1) ps on true
 ), attendance as (
  select s.user_id,count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from staff s left join public.attendance_records a on a.employee_user_id=s.user_id and a.attendance_type='check_in'
   and (a.recorded_at at time zone 'Asia/Jakarta')::date between greatest(p_period_start,s.effective_from) and p_period_end
  group by s.user_id
 ), weeks as (
  select s.user_id,count(*)::integer qualifying from staff s join (
   select a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records a join staff st on st.user_id=a.employee_user_id
   where a.attendance_type='check_in' and (a.recorded_at at time zone 'Asia/Jakarta')::date between st.effective_from and p_period_end
   group by a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end group by s.user_id
 ), sales_by_day as (
  select t.created_by user_id,t.transaction_date,sum(i.quantity) portions from public.pos_transactions t
  join public.pos_transaction_items i on i.transaction_id=t.id join staff s on s.user_id=t.created_by
  where t.status='completed' and t.transaction_date between greatest(p_period_start,s.effective_from) and p_period_end
  group by t.created_by,t.transaction_date
 ), sales as (
  select user_id,sum(portions) total_portions,sum(greatest(portions-25,0)) bonus_portions from sales_by_day group by user_id
 )
 select v_run,s.user_id,s.daily_wage,coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
 coalesce(w.qualifying,0),s.weekly_attendance_incentive,coalesce(w.qualifying,0)*s.weekly_attendance_incentive,
 coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,coalesce(sa.bonus_portions,0)*500,
 coalesce(a.days,0)*s.daily_wage+coalesce(w.qualifying,0)*s.weekly_attendance_incentive+coalesce(sa.bonus_portions,0)*500
 from staff s left join attendance a on a.user_id=s.user_id left join weeks w on w.user_id=s.user_id left join sales sa on sa.user_id=s.user_id;
 return v_run;
end $$;

create or replace function public.akbms_set_central_payroll_status(p_payroll_run_id uuid,p_new_status text,p_payment_reference text default null)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare v_run public.central_payroll_runs%rowtype;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner dapat menyetujui atau menandai pembayaran gaji pusat.'; end if;
 select * into v_run from public.central_payroll_runs where id=p_payroll_run_id for update;
 if not found then raise exception 'Data penggajian pusat tidak ditemukan.'; end if;
 if p_new_status='approved' and v_run.status='draft' then update public.central_payroll_runs set status='approved',approved_by=auth.uid(),approved_at=now() where id=p_payroll_run_id;
 elsif p_new_status='paid' and v_run.status='approved' then update public.central_payroll_runs set status='paid',paid_by=auth.uid(),paid_at=now(),payment_reference=nullif(trim(p_payment_reference),'') where id=p_payroll_run_id;
 else raise exception 'Perubahan status tidak diizinkan.'; end if;
end $$;
revoke all on function public.akbms_set_central_employee_pay(uuid,numeric,numeric,date) from public,anon;
revoke all on function public.akbms_generate_central_payroll(date,date,text) from public,anon;
revoke all on function public.akbms_set_central_payroll_status(uuid,text,text) from public,anon;
grant execute on function public.akbms_set_central_employee_pay(uuid,numeric,numeric,date) to authenticated;
grant execute on function public.akbms_generate_central_payroll(date,date,text) to authenticated;
grant execute on function public.akbms_set_central_payroll_status(uuid,text,text) to authenticated;
```

## 20261212104513 — akbms_central_payroll_owner_read_policies

```sql

drop policy if exists central_employee_pay_settings_owner_read on public.central_employee_pay_settings;
create policy central_employee_pay_settings_owner_read on public.central_employee_pay_settings for select to authenticated using (public.is_owner());
drop policy if exists central_payroll_runs_owner_read on public.central_payroll_runs;
create policy central_payroll_runs_owner_read on public.central_payroll_runs for select to authenticated using (public.is_owner());
drop policy if exists central_payroll_items_owner_read on public.central_payroll_items;
create policy central_payroll_items_owner_read on public.central_payroll_items for select to authenticated using (public.is_owner());
```

## 20261212105022 — akbms_central_payroll_use_canonical_role_enum

```sql

create or replace function public.akbms_set_central_employee_pay(
 p_employee_user_id uuid,p_daily_wage numeric,p_weekly_incentive numeric,p_effective_from date
) returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid; v_role text;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner dapat mengatur gaji pusat.'; end if;
 if p_employee_user_id is null or p_daily_wage<0 or p_weekly_incentive<0 or p_effective_from is null then raise exception 'Data tarif tidak valid.'; end if;
 select bm.role::text into v_role from public.branch_memberships bm where bm.user_id=p_employee_user_id and bm.role::text in ('branch_manager','central_admin') order by (bm.branch_id is null) desc limit 1;
 if v_role is null then raise exception 'Pengguna bukan Manager atau Admin Pusat aktif.'; end if;
 update public.central_employee_pay_settings set is_active=false,updated_at=now()
 where employee_user_id=p_employee_user_id and is_active and effective_from<=p_effective_from;
 insert into public.central_employee_pay_settings(employee_user_id,daily_wage,weekly_attendance_incentive,effective_from,is_active,created_by)
 values(p_employee_user_id,p_daily_wage,p_weekly_incentive,p_effective_from,true,auth.uid())
 on conflict(employee_user_id,effective_from) do update set daily_wage=excluded.daily_wage,weekly_attendance_incentive=excluded.weekly_attendance_incentive,is_active=true,created_by=auth.uid(),updated_at=now()
 returning id into v_id;
 return v_id;
end $$;

create or replace function public.akbms_generate_central_payroll(p_period_start date,p_period_end date,p_notes text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_run uuid; v_missing integer;
begin
 if auth.uid() is null or not public.is_owner() then raise exception 'Hanya Owner dapat membuat penggajian pusat.'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end-p_period_start>93 then raise exception 'Periode penggajian tidak valid.'; end if;
 if exists(select 1 from public.central_payroll_runs where period_start=p_period_start and period_end=p_period_end) then raise exception 'Penggajian pusat untuk periode ini sudah dibuat.'; end if;
 with central_staff as (select distinct bm.user_id from public.branch_memberships bm where bm.role::text in ('branch_manager','central_admin')),
 missing as (select s.user_id from central_staff s where not exists(select 1 from public.central_employee_pay_settings ps where ps.employee_user_id=s.user_id and ps.is_active and ps.effective_from<=p_period_end))
 select count(*) into v_missing from missing;
 if v_missing>0 then raise exception 'Masih ada % Manager/Admin Pusat aktif tanpa tarif gaji pusat.',v_missing; end if;
 insert into public.central_payroll_runs(period_start,period_end,generated_by,notes) values(p_period_start,p_period_end,auth.uid(),nullif(trim(p_notes),'')) returning id into v_run;
 insert into public.central_payroll_items(payroll_run_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay)
 with staff as (
  select s.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from (select distinct user_id from public.branch_memberships where role::text in ('branch_manager','central_admin')) s
  join lateral(select x.daily_wage,x.weekly_attendance_incentive,x.effective_from from public.central_employee_pay_settings x where x.employee_user_id=s.user_id and x.is_active and x.effective_from<=p_period_end order by x.effective_from desc limit 1) ps on true
 ), attendance as (
  select s.user_id,count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days from staff s
  left join public.attendance_records a on a.employee_user_id=s.user_id and a.attendance_type='check_in' and (a.recorded_at at time zone 'Asia/Jakarta')::date between greatest(p_period_start,s.effective_from) and p_period_end group by s.user_id
 ), weeks as (
  select s.user_id,count(*)::integer qualifying from staff s join (
   select a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date week_start,count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records a join staff st on st.user_id=a.employee_user_id
   where a.attendance_type='check_in' and (a.recorded_at at time zone 'Asia/Jakarta')::date between st.effective_from and p_period_end
   group by a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end group by s.user_id
 ), sales_by_day as (
  select t.created_by user_id,t.transaction_date,sum(i.quantity) portions from public.pos_transactions t join public.pos_transaction_items i on i.transaction_id=t.id join staff s on s.user_id=t.created_by
  where t.status='completed' and t.transaction_date between greatest(p_period_start,s.effective_from) and p_period_end group by t.created_by,t.transaction_date
 ), sales as (select user_id,sum(portions) total_portions,sum(greatest(portions-25,0)) bonus_portions from sales_by_day group by user_id)
 select v_run,s.user_id,s.daily_wage,coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,coalesce(w.qualifying,0),s.weekly_attendance_incentive,coalesce(w.qualifying,0)*s.weekly_attendance_incentive,coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,coalesce(sa.bonus_portions,0)*500,coalesce(a.days,0)*s.daily_wage+coalesce(w.qualifying,0)*s.weekly_attendance_incentive+coalesce(sa.bonus_portions,0)*500
 from staff s left join attendance a on a.user_id=s.user_id left join weeks w on w.user_id=s.user_id left join sales sa on sa.user_id=s.user_id;
 return v_run;
end $$;
```

## 20261212132022 — fix_direct_use_recipe_quantity_base_units

```sql

create or replace function public.akbms_allocate_direct_use_fifo()
returns trigger
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_factor numeric(14,3);
  v_need numeric(14,3);
  v_take numeric(14,3);
  v_available numeric(14,3);
  v_receipt record;
begin
  select stock_conversion_factor
    into v_factor
  from public.products
  where id = new.ingredient_product_id
    and inventory_mode = 'direct_use'
  for share;

  if not found then
    raise exception 'Bahan direct-use tidak ditemukan.';
  end if;
  if v_factor is null or v_factor <= 0 then
    raise exception 'Faktor konversi stok bahan tidak valid.';
  end if;
  if new.quantity_used is null or new.quantity_used <= 0 then
    raise exception 'Jumlah pemakaian bahan tidak valid.';
  end if;

  -- quantity_used and quantity_unit are already expressed in the recipe's
  -- base unit (e.g. Gram). The factor converts stock receipt units
  -- (e.g. Tiang) into that base unit; do not multiply recipe usage again.
  v_need := round(new.quantity_used, 3);

  for v_receipt in
    select r.id, r.quantity_received, r.quantity_returned_base
    from public.branch_direct_use_receipts r
    where r.branch_id = new.branch_id
      and r.product_id = new.ingredient_product_id
    order by r.received_at, r.id
    for update
  loop
    select coalesce(sum(a.quantity_base),0)
      into v_available
    from public.branch_direct_use_allocations a
    where a.receipt_id = v_receipt.id;

    v_available := greatest(
      0,
      round(v_receipt.quantity_received * v_factor,3)
      - v_receipt.quantity_returned_base
      - v_available
    );

    if v_available > 0 then
      v_take := least(v_need, v_available);
      insert into public.branch_direct_use_allocations(usage_id,receipt_id,quantity_base)
      values(new.id,v_receipt.id,v_take);
      v_need := v_need - v_take;
    end if;

    exit when v_need <= 0;
  end loop;

  if v_need > 0 then
    raise exception 'Stok bahan % tidak mencukupi. Kekurangan % satuan dasar.', 
      new.ingredient_product_id, v_need;
  end if;

  return new;
end;
$function$;
```

## 20261212132410 — guard_duplicate_warehouse_opening_stock

```sql

create or replace function public.akbms_adjust_warehouse_stock(
 p_product_id uuid,p_movement_type text,p_quantity numeric,p_notes text default null
) returns uuid
language plpgsql security definer set search_path=public,pg_temp as $function$
declare v_id uuid; v_current numeric(14,3);
begin
 if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
 if not (public.is_owner() or public.is_global_manager()) then raise exception 'Hanya Owner atau Manager Global yang boleh mengubah stok gudang.'; end if;
 if p_movement_type not in ('opening','receipt','adjustment_in','adjustment_out') then raise exception 'Jenis pergerakan gudang tidak valid.'; end if;
 if p_quantity is null or p_quantity<=0 then raise exception 'Jumlah harus lebih besar dari nol.'; end if;
 if not exists(select 1 from public.products where id=p_product_id and is_active=true) then raise exception 'Produk tidak ditemukan atau tidak aktif.'; end if;

 select coalesce(quantity,0) into v_current
 from public.warehouse_inventory where product_id=p_product_id for update;
 if not found then v_current:=0; end if;

 if p_movement_type='opening' then
   if v_current<>0 or exists(select 1 from public.warehouse_movements where product_id=p_product_id and movement_type='opening') then
     raise exception 'Stok awal produk ini sudah pernah dicatat atau stoknya sudah ada. Gunakan Barang masuk dari pemasok atau Penyesuaian tambah.';
   end if;
 end if;

 insert into public.warehouse_inventory(product_id,quantity,updated_at)
 values(p_product_id,case when p_movement_type='adjustment_out' then -p_quantity else p_quantity end,now())
 on conflict(product_id) do update
 set quantity=public.warehouse_inventory.quantity+excluded.quantity,updated_at=now();

 if exists(select 1 from public.warehouse_inventory where product_id=p_product_id and quantity<0) then
   raise exception 'Stok gudang tidak mencukupi.';
 end if;

 insert into public.warehouse_movements(product_id,movement_type,quantity,notes,created_by)
 values(p_product_id,p_movement_type,p_quantity,nullif(trim(p_notes),''),auth.uid())
 returning id into v_id;
 return v_id;
end;
$function$;
```

## 20261212144037 — enforce_zero_cash_opening_and_no_session_deletes

```sql

alter table public.cash_sessions
  add constraint cash_sessions_opening_cash_zero
  check (opening_cash = 0);

drop policy if exists cash_session_manager_write on public.cash_sessions;

create policy cash_session_manager_insert
on public.cash_sessions
for insert
to authenticated
with check (public.can_manage_branch(branch_id) and opening_cash = 0);
```

## 20261212152824 — guard_employee_record_sensitive_fields

```sql
create or replace function public.akbms_guard_employee_record_sensitive_fields()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  -- Direct PostgREST writes by authenticated users must use the controlled
  -- onboarding, assignment, and archive workflows for identity/security fields.
  -- SECURITY DEFINER database workflows run as postgres; Edge Functions use service_role.
  if current_user not in ('postgres', 'service_role') then
    if tg_op = 'INSERT' then
      if new.auth_user_id is not null
         or new.employment_status = 'resigned'
         or new.resigned_at is not null
         or new.resignation_note is not null then
        raise exception 'Data akun dan status resign hanya dapat diubah melalui proses resmi Owner.';
      end if;
    elsif tg_op = 'UPDATE' then
      if new.auth_user_id is distinct from old.auth_user_id then
        raise exception 'Pengaitan akun hanya dapat dilakukan melalui proses resmi Owner.';
      end if;
      if new.resigned_at is distinct from old.resigned_at
         or new.resignation_note is distinct from old.resignation_note
         or (new.employment_status is distinct from old.employment_status
             and (new.employment_status = 'resigned' or old.employment_status = 'resigned')) then
        raise exception 'Status resign hanya dapat diproses melalui arsip karyawan oleh Owner/Manager berwenang.';
      end if;
      if old.auth_user_id is not null and new.branch_id is distinct from old.branch_id then
        raise exception 'Outlet akun aktif harus diubah melalui menu Simpan Penugasan.';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_akbms_guard_employee_record_sensitive_fields on public.employee_records;
create trigger trg_akbms_guard_employee_record_sensitive_fields
before insert or update on public.employee_records
for each row execute function public.akbms_guard_employee_record_sensitive_fields();
```

## 20261212152856 — atomic_employee_assignment_rpc

```sql
create or replace function public.akbms_apply_employee_assignment(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_branch_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_employee public.employee_records%rowtype;
  v_is_owner boolean;
  v_is_global_manager boolean;
  v_is_branch_manager boolean;
begin
  if p_actor_user_id is null or p_employee_id is null then
    raise exception 'Akun pemohon dan karyawan wajib diisi.';
  end if;
  if p_role not in ('employee','branch_manager','central_admin') then
    raise exception 'Peran tidak valid.';
  end if;
  if p_role = 'employee' and p_branch_id is null then
    raise exception 'Kasir/Karyawan wajib ditempatkan pada satu outlet.';
  end if;
  if p_role = 'central_admin' and p_branch_id is not null then
    raise exception 'Admin Pusat harus memiliki akses global tanpa outlet.';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches where id=p_branch_id and is_active=true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='owner' and branch_id is null)
    into v_is_owner;
  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='branch_manager' and branch_id is null)
    into v_is_global_manager;
  select exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='branch_manager' and branch_id=p_branch_id)
    into v_is_branch_manager;

  if not v_is_owner and not v_is_global_manager and not v_is_branch_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengubah penugasan.';
  end if;
  if p_role in ('branch_manager','central_admin') and not v_is_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager atau Admin Pusat.';
  end if;

  select * into v_employee
  from public.employee_records
  where id=p_employee_id
  for update;
  if not found then raise exception 'Data karyawan tidak ditemukan.'; end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Penugasan hanya dapat diubah untuk karyawan aktif.';
  end if;
  if v_employee.auth_user_id is null then
    raise exception 'Akun karyawan belum terhubung.';
  end if;
  if exists(select 1 from public.branch_memberships
    where user_id=v_employee.auth_user_id and role='owner') then
    raise exception 'Akun Owner tidak dapat diubah melalui penugasan karyawan.';
  end if;

  delete from public.branch_memberships
  where user_id=v_employee.auth_user_id
    and role in ('employee','branch_manager','central_admin');

  insert into public.branch_memberships(user_id,branch_id,role)
  values(v_employee.auth_user_id,p_branch_id,p_role::public.akbms_role);

  update public.employee_records
  set branch_id=p_branch_id, updated_at=now()
  where id=p_employee_id;

  return jsonb_build_object('success',true,'branch_id',p_branch_id,'role',p_role);
end;
$$;

revoke all on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.akbms_apply_employee_assignment(uuid,uuid,uuid,text) to service_role;
```

## 20261212152922 — atomic_employee_account_link

```sql
create or replace function public.akbms_link_employee_account_atomic(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_auth_user_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_employee public.employee_records%rowtype;
  v_email text;
begin
  if p_actor_user_id is null or p_employee_id is null or p_auth_user_id is null then
    raise exception 'Owner, data karyawan, dan akun login wajib diisi.';
  end if;
  if not exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='owner' and branch_id is null) then
    raise exception 'Hanya Owner yang dapat menghubungkan akun karyawan.';
  end if;
  if p_role not in ('employee','branch_manager') then
    raise exception 'Peran pengaitan akun tidak valid. Admin Pusat ditetapkan melalui alur penugasan Owner.';
  end if;

  select lower(email) into v_email
  from auth.users
  where id=p_auth_user_id and email_confirmed_at is not null;
  if v_email is null then raise exception 'Akun belum memiliki email terverifikasi.'; end if;

  select * into v_employee
  from public.employee_records
  where id=p_employee_id
  for update;
  if not found then raise exception 'Karyawan tidak ditemukan.'; end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Hanya karyawan aktif yang dapat dihubungkan.';
  end if;
  if v_employee.branch_id is null then
    raise exception 'Tentukan outlet penempatan karyawan terlebih dahulu.';
  end if;
  if v_employee.auth_user_id is not null then
    raise exception 'Karyawan sudah terhubung dengan akun login.';
  end if;
  if exists(select 1 from public.employee_records where auth_user_id=p_auth_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan lain.';
  end if;
  if exists(select 1 from public.branch_memberships where user_id=p_auth_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses.';
  end if;
  if not exists(select 1 from public.branches where id=v_employee.branch_id and is_active=true) then
    raise exception 'Outlet karyawan tidak ditemukan atau tidak aktif.';
  end if;

  insert into public.profiles(id,full_name)
  values(p_auth_user_id,v_employee.full_name)
  on conflict(id) do update set full_name=excluded.full_name;

  insert into public.branch_memberships(user_id,branch_id,role)
  values(p_auth_user_id,v_employee.branch_id,p_role::public.akbms_role);

  update public.employee_records
  set auth_user_id=p_auth_user_id,email=v_email,updated_at=now()
  where id=p_employee_id;

  return jsonb_build_object('success',true,'email',v_email,'role',p_role,'branch_id',v_employee.branch_id);
end;
$$;

revoke all on function public.akbms_link_employee_account_atomic(uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.akbms_link_employee_account_atomic(uuid,uuid,uuid,text) to service_role;
```

## 20261212152943 — atomic_employee_account_link_with_branch

```sql
drop function if exists public.akbms_link_employee_account_atomic(uuid,uuid,uuid,text);
create or replace function public.akbms_link_employee_account_atomic(
  p_actor_user_id uuid,
  p_employee_id uuid,
  p_auth_user_id uuid,
  p_branch_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_employee public.employee_records%rowtype;
  v_email text;
begin
  if p_actor_user_id is null or p_employee_id is null or p_auth_user_id is null or p_branch_id is null then
    raise exception 'Owner, data karyawan, akun login, dan outlet wajib diisi.';
  end if;
  if not exists(select 1 from public.branch_memberships
    where user_id=p_actor_user_id and role='owner' and branch_id is null) then
    raise exception 'Hanya Owner yang dapat menghubungkan akun karyawan.';
  end if;
  if p_role not in ('employee','branch_manager') then
    raise exception 'Peran pengaitan akun tidak valid. Admin Pusat ditetapkan melalui alur penugasan Owner.';
  end if;
  if not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select lower(email) into v_email
  from auth.users
  where id=p_auth_user_id and email_confirmed_at is not null;
  if v_email is null then raise exception 'Akun belum memiliki email terverifikasi.'; end if;

  select * into v_employee
  from public.employee_records
  where id=p_employee_id
  for update;
  if not found then raise exception 'Karyawan tidak ditemukan.'; end if;
  if v_employee.employment_status <> 'active' then
    raise exception 'Hanya karyawan aktif yang dapat dihubungkan.';
  end if;
  if v_employee.auth_user_id is not null then
    raise exception 'Karyawan sudah terhubung dengan akun login.';
  end if;
  if exists(select 1 from public.employee_records where auth_user_id=p_auth_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan lain.';
  end if;
  if exists(select 1 from public.branch_memberships where user_id=p_auth_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses.';
  end if;

  insert into public.profiles(id,full_name)
  values(p_auth_user_id,v_employee.full_name)
  on conflict(id) do update set full_name=excluded.full_name;

  insert into public.branch_memberships(user_id,branch_id,role)
  values(p_auth_user_id,p_branch_id,p_role::public.akbms_role);

  update public.employee_records
  set auth_user_id=p_auth_user_id, email=v_email, branch_id=p_branch_id, updated_at=now()
  where id=p_employee_id;

  return jsonb_build_object('success',true,'email',v_email,'role',p_role,'branch_id',p_branch_id);
end;
$$;
revoke all on function public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text) to service_role;
```

## 20261212153124 — restrict_branch_creation_to_global_managers

```sql
create or replace function public.akbms_create_branch(
  p_branch_code text,
  p_branch_name text,
  p_address text default null,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_geofence_radius_m integer default 100,
  p_geofence_enabled boolean default true,
  p_is_active boolean default true
)
returns public.branches
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_branch public.branches;
  v_is_owner boolean;
begin
  if v_uid is null then raise exception 'Sesi login tidak valid.'; end if;
  v_is_owner := public.is_owner();
  if not (v_is_owner or public.is_global_manager()) then
    raise exception 'Hanya Owner atau Manager Global yang dapat menambahkan outlet.';
  end if;
  if nullif(trim(p_branch_code),'') is null or nullif(trim(p_branch_name),'') is null then
    raise exception 'Kode dan nama outlet wajib diisi.';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude < -90 or p_latitude > 90
     or p_longitude < -180 or p_longitude > 180 then
    raise exception 'Koordinat GPS outlet tidak valid.';
  end if;
  if p_geofence_radius_m is null or p_geofence_radius_m < 10 or p_geofence_radius_m > 1000 then
    raise exception 'Radius absensi harus 10 sampai 1.000 meter.';
  end if;

  insert into public.branches(
    branch_code,branch_name,address,latitude,longitude,
    geofence_radius_m,geofence_enabled,is_active
  )
  values(
    upper(trim(p_branch_code)),trim(p_branch_name),nullif(trim(p_address),''),
    p_latitude,p_longitude,p_geofence_radius_m,p_geofence_enabled,p_is_active
  )
  returning * into v_branch;

  if not v_is_owner then
    insert into public.branch_memberships(user_id,branch_id,role)
    values(v_uid,v_branch.id,'branch_manager');
  end if;
  return v_branch;
end;
$$;
```

## 20261212153438 — revoke_truncate_on_pos_and_stock_ledger

```sql

revoke truncate on table
  public.pos_transactions,
  public.pos_transaction_items,
  public.pos_transaction_item_addons,
  public.pos_transaction_ingredient_usage,
  public.stock_transfers,
  public.stock_transfer_items
from anon, authenticated;
```

## 20261212153535 — disable_legacy_employee_assignment_rpc

```sql
revoke execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public, anon, authenticated;
```

## 20261212153551 — restrict_cash_reconciliation_to_management_roles

```sql

create or replace function public.akbms_get_cash_reconciliation(p_session_id uuid)
returns table(opening_cash numeric, cash_sales numeric, approved_cash_expenses numeric, expected_cash numeric)
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_session public.cash_sessions%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;

  select * into v_session
  from public.cash_sessions
  where id=p_session_id;

  if not found then
    raise exception 'Sesi kas tidak ditemukan.';
  end if;

  if not (public.is_global_admin() or public.can_manage_branch(v_session.branch_id)) then
    raise exception 'Anda tidak memiliki akses rekonsiliasi kas sesi ini.';
  end if;

  return query
  with sales as (
    select coalesce(sum(t.total_amount),0) amount
    from public.pos_transactions t
    where t.branch_id=v_session.branch_id
      and t.payment_method='Tunai'
      and t.status='completed'
      and t.created_at>=v_session.opened_at
      and t.created_at<=coalesce(v_session.closed_at,now())
  ),
  expenses as (
    select coalesce(sum(e.amount),0) amount
    from public.operational_expenses e
    where e.branch_id=v_session.branch_id
      and e.payment_method='Tunai'
      and e.status='approved'
      and e.approved_at>=v_session.opened_at
      and e.approved_at<=coalesce(v_session.closed_at,now())
  )
  select v_session.opening_cash,sales.amount,expenses.amount,
         v_session.opening_cash+sales.amount-expenses.amount
  from sales,expenses;
end;
$function$;
```

## 20261212153624 — revoke_client_truncate_and_cash_mutation

```sql

do $$
declare r record;
begin
  for r in
    select schemaname, tablename
    from pg_tables
    where schemaname='public'
  loop
    execute format('revoke truncate on table %I.%I from anon, authenticated',r.schemaname,r.tablename);
  end loop;
end $$;

revoke update, delete, truncate on table public.cash_sessions from anon, authenticated;
```

## 20261212153716 — guard_duplicate_employee_schedules

```sql

create or replace function public.akbms_guard_duplicate_employee_schedule()
returns trigger
language plpgsql
set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op='UPDATE'
     and new.employee_user_id is not distinct from old.employee_user_id
     and new.branch_id is not distinct from old.branch_id
     and new.work_date is not distinct from old.work_date then
    return new;
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(
      new.employee_user_id::text || ':' || new.branch_id::text || ':' || new.work_date::text,
      0
    )
  );

  if exists (
    select 1
    from public.employee_schedules s
    where s.employee_user_id=new.employee_user_id
      and s.branch_id=new.branch_id
      and s.work_date=new.work_date
      and (tg_op='INSERT' or s.id<>new.id)
  ) then
    raise exception 'Karyawan sudah memiliki jadwal pada tanggal tersebut di outlet ini. Ubah atau hapus jadwal yang lama terlebih dahulu.';
  end if;

  return new;
end;
$function$;

revoke all on function public.akbms_guard_duplicate_employee_schedule() from public, anon, authenticated;

drop trigger if exists trg_akbms_guard_duplicate_employee_schedule on public.employee_schedules;
create trigger trg_akbms_guard_duplicate_employee_schedule
before insert or update of employee_user_id, branch_id, work_date
on public.employee_schedules
for each row execute function public.akbms_guard_duplicate_employee_schedule();
```

## 20261212154039 — protect_operational_expense_audit_trail

```sql

drop policy if exists operational_expenses_owner_manager_delete on public.operational_expenses;
revoke update, delete, truncate on table public.operational_expenses from anon, authenticated;
```

## 20261212170215 — align_attendance_geofence_role_exemptions

```sql

create or replace function public.enforce_attendance_geofence()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_lat double precision;
  v_lon double precision;
  v_radius integer;
  v_enabled boolean;
  v_distance double precision;
  v_accuracy double precision;
begin
  -- Owner, Admin Pusat, and Manager are not subject to cashier geofencing.
  if exists (
    select 1
    from public.branch_memberships bm
    where bm.user_id = new.employee_user_id
      and bm.role in ('owner'::public.akbms_role,
                      'central_admin'::public.akbms_role,
                      'branch_manager'::public.akbms_role)
  ) then
    return new;
  end if;

  select latitude, longitude, geofence_radius_m, geofence_enabled
    into v_lat, v_lon, v_radius, v_enabled
  from public.branches
  where id = new.branch_id;

  if not found then
    raise exception 'Cabang absensi tidak ditemukan.';
  end if;

  if coalesce(v_enabled, false) = false then
    return new;
  end if;

  if v_lat is null or v_lon is null then
    raise exception 'Geofencing cabang aktif tetapi koordinat cabang belum diatur.';
  end if;

  v_accuracy := coalesce(new.location_accuracy_m, 999999);
  if v_accuracy < 0 or v_accuracy > v_radius then
    raise exception 'Absensi ditolak: akurasi GPS tidak memenuhi batas cabang.';
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'Absensi ditolak: koordinat GPS wajib tersedia untuk cabang ini.';
  end if;

  v_distance := 6371000 * 2 * asin(sqrt(
    power(sin(radians(new.latitude - v_lat) / 2), 2) +
    cos(radians(v_lat)) * cos(radians(new.latitude)) *
    power(sin(radians(new.longitude - v_lon) / 2), 2)
  ));

  if v_distance > v_radius then
    raise exception 'Absensi ditolak: Anda berada sekitar % m dari titik cabang, di luar radius % m.',
      round(v_distance)::integer, v_radius;
  end if;

  return new;
end;
$function$;
```

## 20261212175208 — secure_branch_direct_use_allocations_rls

```sql

alter table public.branch_direct_use_allocations enable row level security;

create policy branch_direct_use_allocations_read_scope
on public.branch_direct_use_allocations
for select
to authenticated
using (
  exists (
    select 1
    from public.pos_transaction_ingredient_usage u
    where u.id = branch_direct_use_allocations.usage_id
      and public.is_branch_member(u.branch_id)
  )
  or exists (
    select 1
    from public.branch_direct_use_receipts r
    where r.id = branch_direct_use_allocations.receipt_id
      and (public.is_global_admin() or public.is_branch_member(r.branch_id))
  )
);
```

## 20261212175508 — secure_legacy_employee_assignment_rpc

```sql

create or replace function public.akbms_assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_phone text,
  p_branch_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_owner boolean;
  v_manager boolean;
begin
  if auth.uid() is null then
    raise exception 'Login diperlukan.';
  end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Pilih akun karyawan yang berbeda dari akun Anda.';
  end if;
  if p_role not in ('employee','branch_manager') then
    raise exception 'Peran tidak valid.';
  end if;
  if nullif(trim(coalesce(p_full_name,'')),'') is null then
    raise exception 'Nama karyawan wajib diisi.';
  end if;
  if not exists(select 1 from auth.users where id=p_user_id) then
    raise exception 'Akun pengguna tidak ditemukan.';
  end if;
  if p_branch_id is null or not exists(
    select 1 from public.branches where id=p_branch_id and is_active=true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select exists(
    select 1 from public.branch_memberships
    where user_id=auth.uid() and branch_id is null and role='owner'
  ) into v_owner;

  select
    exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id is null and role='branch_manager')
    or exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id=p_branch_id and role='branch_manager')
  into v_manager;

  if not v_owner and not v_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengelola penugasan.';
  end if;
  if p_role='branch_manager' and not v_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager.';
  end if;

  if exists(select 1 from public.branch_memberships where user_id=p_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses. Gunakan menu ubah penugasan.';
  end if;
  if exists(select 1 from public.employee_records where auth_user_id=p_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan.';
  end if;

  insert into public.profiles(id,full_name,phone,is_active)
  values(p_user_id,trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),true)
  on conflict(id) do update
    set full_name=excluded.full_name,
        phone=excluded.phone,
        is_active=true;

  insert into public.branch_memberships(user_id,branch_id,role)
  values(p_user_id,p_branch_id,p_role::public.akbms_role);

  return jsonb_build_object(
    'success',true,
    'message','Profil dan penugasan tersimpan.'
  );
end
$function$;

revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public, anon;
grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) to authenticated;
```

## 20261212175531 — unify_employee_assignment_records

```sql

create or replace function public.akbms_assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_phone text,
  p_branch_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_owner boolean;
  v_manager boolean;
  v_email text;
begin
  if auth.uid() is null then raise exception 'Login diperlukan.'; end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Pilih akun karyawan yang berbeda dari akun Anda.';
  end if;
  if p_role not in ('employee','branch_manager') then raise exception 'Peran tidak valid.'; end if;
  if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama karyawan wajib diisi.'; end if;
  if p_branch_id is null or not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select lower(email) into v_email from auth.users
  where id=p_user_id and email_confirmed_at is not null;
  if v_email is null then raise exception 'Akun pengguna tidak ditemukan atau email belum diverifikasi.'; end if;

  select exists(select 1 from public.branch_memberships
    where user_id=auth.uid() and branch_id is null and role='owner') into v_owner;
  select
    exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id is null and role='branch_manager')
    or exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id=p_branch_id and role='branch_manager')
  into v_manager;

  if not v_owner and not v_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengelola penugasan.';
  end if;
  if p_role='branch_manager' and not v_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager.';
  end if;
  if exists(select 1 from public.branch_memberships where user_id=p_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses. Gunakan menu ubah penugasan.';
  end if;
  if exists(select 1 from public.employee_records where auth_user_id=p_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan.';
  end if;

  insert into public.profiles(id,full_name,phone,is_active)
  values(p_user_id,trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),true)
  on conflict(id) do update
    set full_name=excluded.full_name,phone=excluded.phone,is_active=true;

  insert into public.employee_records(
    full_name,phone,email,branch_id,employment_status,auth_user_id,created_by
  ) values(
    trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),v_email,
    p_branch_id,'active',p_user_id,auth.uid()
  );

  insert into public.branch_memberships(user_id,branch_id,role)
  values(p_user_id,p_branch_id,p_role::public.akbms_role);

  return jsonb_build_object('success',true,'message','Profil, data karyawan, dan penugasan tersimpan.');
end
$function$;

revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public, anon;
grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) to authenticated;
```

## 20261212175705 — prevent_duplicate_employee_email_assignment

```sql

create or replace function public.akbms_assign_employee(
  p_user_id uuid,
  p_full_name text,
  p_phone text,
  p_branch_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_owner boolean;
  v_manager boolean;
  v_email text;
begin
  if auth.uid() is null then raise exception 'Login diperlukan.'; end if;
  if p_user_id is null or p_user_id = auth.uid() then
    raise exception 'Pilih akun karyawan yang berbeda dari akun Anda.';
  end if;
  if p_role not in ('employee','branch_manager') then raise exception 'Peran tidak valid.'; end if;
  if nullif(trim(coalesce(p_full_name,'')),'') is null then raise exception 'Nama karyawan wajib diisi.'; end if;
  if p_branch_id is null or not exists(select 1 from public.branches where id=p_branch_id and is_active=true) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  select lower(email) into v_email from auth.users
  where id=p_user_id and email_confirmed_at is not null;
  if v_email is null then raise exception 'Akun pengguna tidak ditemukan atau email belum diverifikasi.'; end if;

  select exists(select 1 from public.branch_memberships
    where user_id=auth.uid() and branch_id is null and role='owner') into v_owner;
  select
    exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id is null and role='branch_manager')
    or exists(select 1 from public.branch_memberships
      where user_id=auth.uid() and branch_id=p_branch_id and role='branch_manager')
  into v_manager;

  if not v_owner and not v_manager then
    raise exception 'Hanya Owner atau Manager pada outlet terkait yang dapat mengelola penugasan.';
  end if;
  if p_role='branch_manager' and not v_owner then
    raise exception 'Hanya Owner yang dapat menetapkan Manager.';
  end if;
  if exists(select 1 from public.branch_memberships where user_id=p_user_id) then
    raise exception 'Akun ini sudah memiliki penugasan akses. Gunakan menu ubah penugasan.';
  end if;
  if exists(select 1 from public.employee_records where auth_user_id=p_user_id) then
    raise exception 'Akun ini sudah terhubung dengan data karyawan.';
  end if;
  if exists(select 1 from public.employee_records where lower(email)=v_email) then
    raise exception 'Data karyawan dengan email ini sudah ada. Gunakan Data Master untuk menghubungkan akun ke data karyawan tersebut.';
  end if;

  insert into public.profiles(id,full_name,phone,is_active)
  values(p_user_id,trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),true)
  on conflict(id) do update
    set full_name=excluded.full_name,phone=excluded.phone,is_active=true;

  insert into public.employee_records(
    full_name,phone,email,branch_id,employment_status,auth_user_id,created_by
  ) values(
    trim(p_full_name),nullif(trim(coalesce(p_phone,'')),''),v_email,
    p_branch_id,'active',p_user_id,auth.uid()
  );

  insert into public.branch_memberships(user_id,branch_id,role)
  values(p_user_id,p_branch_id,p_role::public.akbms_role);

  return jsonb_build_object('success',true,'message','Profil, data karyawan, dan penugasan tersimpan.');
end
$function$;

revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text) from public, anon;
grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text) to authenticated;
```

