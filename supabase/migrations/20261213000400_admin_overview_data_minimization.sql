-- Minimize sensitive identifiers in the read-only central admin overview.
-- The monitoring UI does not consume row IDs, auth user IDs, or precise GPS coordinates.

create or replace function public.akbms_admin_read_overview()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  select role::text
  into v_role
  from public.branch_memberships
  where user_id = v_uid
    and branch_id is null
    and role in ('owner', 'central_admin')
  order by case when role = 'owner' then 0 else 1 end
  limit 1;

  if v_role is null then
    raise exception 'Akses hanya untuk Owner atau Admin pusat.';
  end if;

  select jsonb_build_object(
    'generated_at', now(),
    'employees', coalesce((
      select jsonb_agg(x)
      from (
        select
          er.full_name,
          er.phone,
          er.email,
          er.position_name,
          er.employment_status,
          b.branch_name,
          b.branch_code
        from public.employee_records er
        left join public.branches b on b.id = er.branch_id
        order by er.full_name
        limit 500
      ) x
    ), '[]'::jsonb),
    'schedules', coalesce((
      select jsonb_agg(x)
      from (
        select
          es.work_date,
          es.start_time,
          es.end_time,
          es.notes,
          coalesce(pr.full_name, er.full_name, 'Karyawan') as employee_name,
          b.branch_name,
          b.branch_code
        from public.employee_schedules es
        left join public.profiles pr on pr.id = es.employee_user_id
        left join public.employee_records er on er.auth_user_id = es.employee_user_id
        left join public.branches b on b.id = es.branch_id
        where es.work_date >= current_date - 7
          and es.work_date <= current_date + 30
        order by es.work_date, b.branch_name
        limit 1000
      ) x
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(x)
      from (
        select
          ar.attendance_type,
          ar.recorded_at,
          ar.location_accuracy_m,
          ar.notes,
          coalesce(pr.full_name, er.full_name, 'Karyawan') as employee_name,
          b.branch_name,
          b.branch_code
        from public.attendance_records ar
        left join public.profiles pr on pr.id = ar.employee_user_id
        left join public.employee_records er on er.auth_user_id = ar.employee_user_id
        left join public.branches b on b.id = ar.branch_id
        where ar.recorded_at >= now() - interval '30 days'
        order by ar.recorded_at desc
        limit 1000
      ) x
    ), '[]'::jsonb),
    'branch_stock', coalesce((
      select jsonb_agg(x)
      from (
        select
          bi.quantity,
          p.product_name,
          p.unit,
          b.branch_name,
          b.branch_code
        from public.branch_inventory bi
        join public.products p on p.id = bi.product_id
        join public.branches b on b.id = bi.branch_id
        order by b.branch_name, p.product_name
        limit 2000
      ) x
    ), '[]'::jsonb),
    'warehouse_stock', coalesce((
      select jsonb_agg(x)
      from (
        select wi.quantity, p.product_name, p.unit
        from public.warehouse_inventory wi
        join public.products p on p.id = wi.product_id
        order by p.product_name
        limit 1000
      ) x
    ), '[]'::jsonb),
    'transfers', coalesce((
      select jsonb_agg(x)
      from (
        select
          st.transfer_date,
          st.status,
          st.dispatch_notes,
          st.return_notes,
          b.branch_name,
          b.branch_code,
          coalesce(sum(sti.quantity_sent), 0) as total_quantity
        from public.stock_transfers st
        left join public.stock_transfer_items sti on sti.transfer_id = st.id
        left join public.branches b on b.id = st.branch_id
        where st.transfer_date >= current_date - 30
        group by st.id, b.branch_name, b.branch_code
        order by st.transfer_date desc
        limit 500
      ) x
    ), '[]'::jsonb)
  )
  into v_result;

  return v_result;
end;
$function$;

revoke all on function public.akbms_admin_read_overview() from public, anon;
grant execute on function public.akbms_admin_read_overview() to authenticated;
