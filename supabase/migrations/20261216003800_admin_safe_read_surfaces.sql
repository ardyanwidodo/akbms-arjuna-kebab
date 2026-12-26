-- Reconcile the operational Admin's read-only surfaces.
-- Keep global operational visibility through safe RPCs only; do not expose
-- raw employee PII, exact attendance GPS/photo paths, payroll settings, or cash drawers.

begin;

-- Remove the broad direct-table policies introduced in the first Admin draft.
drop policy if exists operational_admin_branches_read on public.branches;
drop policy if exists operational_admin_profiles_read on public.profiles;
drop policy if exists operational_admin_employee_records_read on public.employee_records;
drop policy if exists operational_admin_schedules_read on public.employee_schedules;
drop policy if exists operational_admin_attendance_read on public.attendance_records;
drop policy if exists operational_admin_employee_pay_settings_read on public.employee_pay_settings;
drop policy if exists operational_admin_payroll_items_read on public.payroll_items;
drop policy if exists operational_admin_payroll_runs_read on public.payroll_runs;
drop policy if exists operational_admin_cash_sessions_read on public.cash_sessions;
drop policy if exists operational_admin_attendance_photo_read on storage.objects;

-- A legacy/extra branch membership must not reopen direct branch reads for Admin.
-- Owner/Admin Pusat, global Manager, and members of their own branch retain access.
drop policy if exists branch_read on public.branches;
create policy branch_read
on public.branches for select to authenticated
using (
  public.is_global_admin()
  or (
    not public.is_operational_admin()
    and public.is_branch_member(id)
  )
);

-- Safe branch directory: no latitude, longitude, or geofence configuration.
create or replace function public.akbms_admin_read_branches()
returns table(
  id uuid,
  branch_code text,
  branch_name text,
  address text,
  is_active boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;

  return query
  select b.id, b.branch_code, b.branch_name, b.address, b.is_active
  from public.branches b
  order by b.branch_name;
end;
$function$;

-- POS outlet picker is restricted to active outlets and server-side POS access.
create or replace function public.akbms_list_pos_branches()
returns table(id uuid, branch_name text, branch_code text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau tidak memiliki status karyawan aktif.';
  end if;

  return query
  select b.id, b.branch_name, b.branch_code
  from public.branches b
  where public.can_operate_pos_branch(b.id)
  order by b.branch_name;
end;
$function$;

-- Employee directory excludes phone, email, KTP, private notes, and auth IDs.
create or replace function public.akbms_admin_read_employee_directory()
returns table(
  employee_id uuid,
  full_name text,
  position_name text,
  branch_id uuid,
  branch_name text,
  employment_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;

  return query
  select er.id, er.full_name, er.position_name, er.branch_id,
         b.branch_name, er.employment_status
  from public.employee_records er
  left join public.branches b on b.id = er.branch_id
  order by er.full_name;
end;
$function$;

-- Schedule feed excludes free-text notes that could contain private details.
create or replace function public.akbms_admin_read_schedules(
  p_from date default ((now() at time zone 'Asia/Jakarta')::date - 7),
  p_to date default ((now() at time zone 'Asia/Jakarta')::date + 30)
)
returns table(
  schedule_id uuid,
  employee_name text,
  branch_id uuid,
  branch_name text,
  work_date date,
  start_time time,
  end_time time
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 90 then
    raise exception 'Rentang jadwal maksimal 91 hari.';
  end if;

  return query
  select es.id, coalesce(pr.full_name, er.full_name, 'Karyawan'),
         es.branch_id, b.branch_name, es.work_date, es.start_time, es.end_time
  from public.employee_schedules es
  left join public.profiles pr on pr.id = es.employee_user_id
  left join public.employee_records er on er.auth_user_id = es.employee_user_id
  left join public.branches b on b.id = es.branch_id
  where es.work_date between p_from and p_to
  order by es.work_date, es.start_time, b.branch_name;
end;
$function$;

-- Attendance feed intentionally excludes exact coordinates, photo paths, and notes.
create or replace function public.akbms_admin_read_attendance(
  p_from date default ((now() at time zone 'Asia/Jakarta')::date - 30),
  p_to date default (now() at time zone 'Asia/Jakarta')::date
)
returns table(
  attendance_id uuid,
  employee_name text,
  branch_id uuid,
  branch_name text,
  attendance_type text,
  recorded_at timestamptz,
  location_accuracy_m double precision
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 90 then
    raise exception 'Rentang absensi maksimal 91 hari.';
  end if;

  return query
  select ar.id, coalesce(pr.full_name, er.full_name, 'Karyawan'),
         ar.branch_id, b.branch_name, ar.attendance_type,
         ar.recorded_at, ar.location_accuracy_m
  from public.attendance_records ar
  left join public.profiles pr on pr.id = ar.employee_user_id
  left join public.employee_records er on er.auth_user_id = ar.employee_user_id
  left join public.branches b on b.id = ar.branch_id
  where ar.recorded_at >= (p_from::timestamp at time zone 'Asia/Jakarta')
    and ar.recorded_at < ((p_to + 1)::timestamp at time zone 'Asia/Jakarta')
  order by ar.recorded_at desc;
end;
$function$;

-- Direct-use stock summary is aggregated server-side; raw receipt/allocation rows
-- remain behind their existing read policies.
create or replace function public.akbms_admin_read_direct_use_stock()
returns table(
  branch_id uuid,
  branch_name text,
  product_id uuid,
  product_name text,
  unit text,
  quantity_available numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not private.akbms_actor_is_active() or not public.is_operational_admin() then
    raise exception 'Akses hanya untuk Admin operasional aktif.';
  end if;

  return query
  select b.id, b.branch_name, p.id, p.product_name, p.unit,
         coalesce(sum(greatest(
           0,
           round(r.quantity_received * p.stock_conversion_factor, 3)
             - r.quantity_returned_base
             - coalesce(u.used_base, 0)
         )), 0) / nullif(p.stock_conversion_factor, 0) as quantity_available
  from public.branches b
  cross join public.products p
  left join public.branch_direct_use_receipts r
    on r.branch_id = b.id and r.product_id = p.id
  left join lateral (
    select sum(a.quantity_base) as used_base
    from public.branch_direct_use_allocations a
    where a.receipt_id = r.id
  ) u on true
  where p.inventory_mode = 'direct_use'
    and p.is_active is true
  group by b.id, b.branch_name, p.id, p.product_name, p.unit, p.stock_conversion_factor
  order by b.branch_name, p.product_name;
end;
$function$;

revoke all on function public.akbms_admin_read_branches() from public, anon;
revoke all on function public.akbms_list_pos_branches() from public, anon;
revoke all on function public.akbms_admin_read_employee_directory() from public, anon;
revoke all on function public.akbms_admin_read_schedules(date,date) from public, anon;
revoke all on function public.akbms_admin_read_attendance(date,date) from public, anon;
revoke all on function public.akbms_admin_read_direct_use_stock() from public, anon;

grant execute on function public.akbms_admin_read_branches() to authenticated;
grant execute on function public.akbms_list_pos_branches() to authenticated;
grant execute on function public.akbms_admin_read_employee_directory() to authenticated;
grant execute on function public.akbms_admin_read_schedules(date,date) to authenticated;
grant execute on function public.akbms_admin_read_attendance(date,date) to authenticated;
grant execute on function public.akbms_admin_read_direct_use_stock() to authenticated;

commit;
