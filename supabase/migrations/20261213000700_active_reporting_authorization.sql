-- Direct-authorizing reporting RPCs must fail closed for inactive actors.
-- Depends on private.akbms_actor_is_active() from migration 00500.

create or replace function public.akbms_admin_read_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau status kepegawaian tidak berlaku. Hubungi Owner.';
  end if;

  select bm.role::text into v_role
  from public.branch_memberships bm
  where bm.user_id = v_uid
    and bm.branch_id is null
    and bm.role in ('owner', 'central_admin')
  order by case when bm.role = 'owner' then 0 else 1 end
  limit 1;

  if v_role is null then
    raise exception 'Akses hanya untuk Owner atau Admin pusat.';
  end if;

  select jsonb_build_object(
    'generated_at', now(),
    'employees', coalesce((
      select jsonb_agg(x) from (
        select er.id, er.full_name, er.phone, er.email, er.position_name,
               er.employment_status, b.branch_name, b.branch_code, er.auth_user_id
        from public.employee_records er
        left join public.branches b on b.id = er.branch_id
        order by er.full_name
        limit 500
      ) x
    ), '[]'::jsonb),
    'schedules', coalesce((
      select jsonb_agg(x) from (
        select es.id, es.work_date, es.start_time, es.end_time, es.notes,
               coalesce(pr.full_name, er.full_name, 'Karyawan') employee_name,
               b.branch_name, b.branch_code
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
      select jsonb_agg(x) from (
        select ar.id, ar.attendance_type, ar.recorded_at,
               ar.latitude, ar.longitude, ar.location_accuracy_m, ar.notes,
               coalesce(pr.full_name, er.full_name, 'Karyawan') employee_name,
               b.branch_name, b.branch_code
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
      select jsonb_agg(x) from (
        select bi.quantity, p.product_name, p.unit, b.branch_name, b.branch_code
        from public.branch_inventory bi
        join public.products p on p.id = bi.product_id
        join public.branches b on b.id = bi.branch_id
        order by b.branch_name, p.product_name
        limit 2000
      ) x
    ), '[]'::jsonb),
    'warehouse_stock', coalesce((
      select jsonb_agg(x) from (
        select wi.quantity, p.product_name, p.unit
        from public.warehouse_inventory wi
        join public.products p on p.id = wi.product_id
        order by p.product_name
        limit 1000
      ) x
    ), '[]'::jsonb),
    'transfers', coalesce((
      select jsonb_agg(x) from (
        select st.id, st.transfer_date, st.status, st.dispatch_notes, st.return_notes,
               b.branch_name, b.branch_code,
               coalesce(sum(sti.quantity_sent), 0) total_quantity
        from public.stock_transfers st
        left join public.stock_transfer_items sti on sti.transfer_id = st.id
        left join public.branches b on b.id = st.branch_id
        where st.transfer_date >= current_date - 30
        group by st.id, b.branch_name, b.branch_code
        order by st.transfer_date desc
        limit 500
      ) x
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$function$;

revoke all on function public.akbms_admin_read_overview() from public, anon;
grant execute on function public.akbms_admin_read_overview() to authenticated;


create or replace function public.akbms_get_financial_report(
  p_from date,
  p_to date,
  p_branch_id uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_owner boolean;
  v_global_manager boolean;
  v_branch_manager boolean;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau status kepegawaian tidak berlaku. Hubungi Owner.';
  end if;

  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then
    raise exception 'Periode laporan tidak valid (maksimal 367 hari).';
  end if;

  select exists(
    select 1 from public.branch_memberships
    where user_id = v_uid and branch_id is null and role = 'owner'
  ) into v_owner;

  select exists(
    select 1 from public.branch_memberships
    where user_id = v_uid and branch_id is null and role = 'branch_manager'
  ) into v_global_manager;

  select exists(
    select 1 from public.branch_memberships
    where user_id = v_uid and role = 'branch_manager'
      and branch_id = p_branch_id and p_branch_id is not null
  ) into v_branch_manager;

  if not v_owner and not v_global_manager and not v_branch_manager then
    raise exception 'Laporan keuangan hanya dapat diakses Owner dan Manager.';
  end if;

  if p_branch_id is null and not v_owner and not v_global_manager then
    raise exception 'Manager hanya dapat melihat outlet yang ditugaskan.';
  end if;

  select jsonb_build_object(
    'sales_daily', coalesce((
      select jsonb_agg(to_jsonb(x)) from (
        select * from public.v_akbms_sales_daily_by_source
        where transaction_date between p_from and p_to
          and (p_branch_id is null or branch_id = p_branch_id)
        order by transaction_date desc, branch_name, source_system
      ) x
    ), '[]'::jsonb),
    'payment_summary', coalesce((
      select jsonb_agg(to_jsonb(x)) from (
        select * from public.v_akbms_payment_summary_by_source
        where transaction_date between p_from and p_to
          and (p_branch_id is null or branch_id = p_branch_id)
        order by transaction_date desc, branch_name, payment_method
      ) x
    ), '[]'::jsonb),
    'pos_details', coalesce((
      select jsonb_agg(to_jsonb(x)) from (
        select * from public.v_akbms_pos_transaction_detail
        where transaction_date between p_from and p_to
          and status = 'completed'
          and (p_branch_id is null or branch_id = p_branch_id)
        order by transaction_date desc, transaction_no
      ) x
    ), '[]'::jsonb),
    'menu_profit', coalesce((
      select jsonb_agg(to_jsonb(x)) from (
        select * from public.v_akbms_gross_profit_by_menu
        where sales_date between p_from and p_to
          and (p_branch_id is null or branch_id = p_branch_id)
        order by sales_date desc, menu_name
      ) x
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$function$;

revoke all on function public.akbms_get_financial_report(date, date, uuid)
  from public, anon;
grant execute on function public.akbms_get_financial_report(date, date, uuid)
  to authenticated;
