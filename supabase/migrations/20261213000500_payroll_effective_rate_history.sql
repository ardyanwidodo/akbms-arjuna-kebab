-- Respect historical effective dates when a pay rate changes during a payroll period.
-- Daily wages are selected per Jakarta attendance date. A weekly attendance incentive
-- uses the rate effective on that week's Sunday (the week-close date).
-- Sales bonus remains Rp500 for each portion after the first 25 portions per employee/day.
-- This replaces the generation functions only; existing payroll runs/items are not modified.

create or replace function public.akbms_generate_payroll(
  p_branch_id uuid,
  p_period_start date,
  p_period_end date,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_run_id uuid;
  v_missing integer;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;
  if not public.can_manage_branch(p_branch_id) then
    raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'Periode penggajian tidak valid.';
  end if;
  if not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active = true
  ) then
    raise exception 'Outlet tidak aktif.';
  end if;
  if exists (
    select 1 from public.payroll_runs
    where branch_id = p_branch_id
      and period_start = p_period_start
      and period_end = p_period_end
  ) then
    raise exception 'Penggajian untuk periode ini sudah dibuat.';
  end if;

  select count(*) into v_missing
  from public.branch_memberships bm
  where bm.branch_id = p_branch_id
    and bm.role = 'employee'
    and not exists (
      select 1 from public.employee_pay_settings ps
      where ps.employee_user_id = bm.user_id
        and ps.branch_id = p_branch_id
        and ps.is_active = true
        and ps.effective_from <= p_period_end
    );
  if v_missing > 0 then
    raise exception 'Masih ada % karyawan aktif yang belum memiliki pengaturan gaji yang berlaku pada periode ini. Lengkapi tarif gaji terlebih dahulu.', v_missing;
  end if;

  -- Every attended day in the payroll period must have a rate effective on that date.
  select count(*) into v_missing
  from (
    select a.employee_user_id,
           (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    join public.branch_memberships bm
      on bm.user_id = a.employee_user_id
     and bm.branch_id = p_branch_id
     and bm.role = 'employee'
    where a.branch_id = p_branch_id
      and a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start and p_period_end
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ) attended
  where not exists (
    select 1 from public.employee_pay_settings ps
    where ps.employee_user_id = attended.employee_user_id
      and ps.branch_id = p_branch_id
      and ps.is_active = true
      and ps.effective_from <= attended.work_date
  );
  if v_missing > 0 then
    raise exception 'Ada % hari absensi tanpa tarif gaji yang berlaku pada tanggal tersebut. Periksa tanggal efektif tarif sebelum membuat rekap.', v_missing;
  end if;

  insert into public.payroll_runs(
    branch_id, period_start, period_end, generated_by, notes
  )
  values (
    p_branch_id, p_period_start, p_period_end, v_uid, nullif(trim(p_notes), '')
  )
  returning id into v_run_id;

  insert into public.payroll_items(
    payroll_run_id, branch_id, employee_user_id,
    daily_wage, attendance_days, daily_wage_total,
    qualifying_weeks, weekly_incentive_amount, weekly_incentive_total,
    sales_portions, sales_bonus_portions, sales_bonus_rate,
    sales_bonus_total, gross_pay
  )
  with staff as (
    select
      bm.user_id,
      latest.daily_wage,
      latest.weekly_attendance_incentive
    from public.branch_memberships bm
    join lateral (
      select ps.daily_wage, ps.weekly_attendance_incentive
      from public.employee_pay_settings ps
      where ps.employee_user_id = bm.user_id
        and ps.branch_id = p_branch_id
        and ps.is_active = true
        and ps.effective_from <= p_period_end
      order by ps.effective_from desc
      limit 1
    ) latest on true
    where bm.branch_id = p_branch_id
      and bm.role = 'employee'
  ),
  checkin_days_period as (
    select
      a.employee_user_id,
      (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    join staff s on s.user_id = a.employee_user_id
    where a.branch_id = p_branch_id
      and a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start and p_period_end
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ),
  attendance as (
    select
      d.employee_user_id,
      count(*)::integer as days,
      coalesce(sum(rate.daily_wage), 0) as daily_wage_total
    from checkin_days_period d
    join lateral (
      select ps.daily_wage
      from public.employee_pay_settings ps
      where ps.employee_user_id = d.employee_user_id
        and ps.branch_id = p_branch_id
        and ps.is_active = true
        and ps.effective_from <= d.work_date
      order by ps.effective_from desc
      limit 1
    ) rate on true
    group by d.employee_user_id
  ),
  checkin_days_for_weeks as (
    -- Include the six days before period_start so a week crossing month-end
    -- can qualify when its Sunday falls inside this payroll period.
    select
      a.employee_user_id,
      (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    join staff s on s.user_id = a.employee_user_id
    where a.branch_id = p_branch_id
      and a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start - 6 and p_period_end
      and exists (
        select 1 from public.employee_pay_settings ps
        where ps.employee_user_id = a.employee_user_id
          and ps.branch_id = p_branch_id
          and ps.is_active = true
          and ps.effective_from <= (a.recorded_at at time zone 'Asia/Jakarta')::date
      )
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ),
  week_attendance as (
    select
      d.employee_user_id,
      date_trunc('week', d.work_date::timestamp)::date as week_start,
      count(*)::integer as days
    from checkin_days_for_weeks d
    group by d.employee_user_id,
             date_trunc('week', d.work_date::timestamp)::date
  ),
  qualifying_week_rows as (
    select
      w.employee_user_id,
      w.week_start,
      rate.weekly_attendance_incentive
    from week_attendance w
    join lateral (
      select ps.weekly_attendance_incentive
      from public.employee_pay_settings ps
      where ps.employee_user_id = w.employee_user_id
        and ps.branch_id = p_branch_id
        and ps.is_active = true
        and ps.effective_from <= w.week_start + 6
      order by ps.effective_from desc
      limit 1
    ) rate on true
    where w.days >= 6
      and (w.week_start + 6) between p_period_start and p_period_end
  ),
  weeks as (
    select
      employee_user_id,
      count(*)::integer as qualifying,
      coalesce(sum(weekly_attendance_incentive), 0) as incentive_total
    from qualifying_week_rows
    group by employee_user_id
  ),
  sales_by_day as (
    select
      t.created_by as employee_user_id,
      t.transaction_date,
      sum(i.quantity) as portions
    from public.pos_transactions t
    join public.pos_transaction_items i on i.transaction_id = t.id
    join staff s on s.user_id = t.created_by
    where t.branch_id = p_branch_id
      and t.status = 'completed'
      and t.transaction_date between p_period_start and p_period_end
      and exists (
        select 1 from public.employee_pay_settings ps
        where ps.employee_user_id = t.created_by
          and ps.branch_id = p_branch_id
          and ps.is_active = true
          and ps.effective_from <= t.transaction_date
      )
    group by t.created_by, t.transaction_date
  ),
  sales as (
    select
      employee_user_id,
      sum(portions) as total_portions,
      sum(greatest(portions - 25, 0)) as bonus_portions
    from sales_by_day
    group by employee_user_id
  )
  select
    v_run_id,
    p_branch_id,
    s.user_id,
    s.daily_wage,
    coalesce(a.days, 0),
    coalesce(a.daily_wage_total, 0),
    coalesce(w.qualifying, 0),
    s.weekly_attendance_incentive,
    coalesce(w.incentive_total, 0),
    coalesce(sa.total_portions, 0),
    coalesce(sa.bonus_portions, 0),
    500,
    coalesce(sa.bonus_portions, 0) * 500,
    coalesce(a.daily_wage_total, 0)
      + coalesce(w.incentive_total, 0)
      + coalesce(sa.bonus_portions, 0) * 500
  from staff s
  left join attendance a on a.employee_user_id = s.user_id
  left join weeks w on w.employee_user_id = s.user_id
  left join sales sa on sa.employee_user_id = s.user_id;

  return v_run_id;
end;
$function$;

create or replace function public.akbms_generate_central_payroll(
  p_period_start date,
  p_period_end date,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_run_id uuid;
  v_missing integer;
begin
  if auth.uid() is null or not public.is_owner() then
    raise exception 'Hanya Owner dapat membuat penggajian pusat.';
  end if;
  if p_period_start is null or p_period_end is null
     or p_period_end < p_period_start
     or p_period_end - p_period_start > 93 then
    raise exception 'Periode penggajian tidak valid.';
  end if;
  if exists (
    select 1 from public.central_payroll_runs
    where period_start = p_period_start and period_end = p_period_end
  ) then
    raise exception 'Penggajian pusat untuk periode ini sudah dibuat.';
  end if;

  with central_staff as (
    select distinct bm.user_id
    from public.branch_memberships bm
    where bm.role::text in ('branch_manager', 'central_admin')
  )
  select count(*) into v_missing
  from central_staff s
  where not exists (
    select 1 from public.central_employee_pay_settings ps
    where ps.employee_user_id = s.user_id
      and ps.is_active = true
      and ps.effective_from <= p_period_end
  );
  if v_missing > 0 then
    raise exception 'Masih ada % Manager/Admin Pusat aktif tanpa tarif gaji pusat.', v_missing;
  end if;

  select count(*) into v_missing
  from (
    select
      a.employee_user_id,
      (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    where a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start and p_period_end
      and exists (
        select 1 from public.branch_memberships bm
        where bm.user_id = a.employee_user_id
          and bm.role::text in ('branch_manager', 'central_admin')
      )
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ) attended
  where not exists (
    select 1 from public.central_employee_pay_settings ps
    where ps.employee_user_id = attended.employee_user_id
      and ps.is_active = true
      and ps.effective_from <= attended.work_date
  );
  if v_missing > 0 then
    raise exception 'Ada % hari absensi Manager/Admin Pusat tanpa tarif yang berlaku pada tanggal tersebut. Periksa tanggal efektif sebelum membuat rekap.', v_missing;
  end if;

  insert into public.central_payroll_runs(
    period_start, period_end, generated_by, notes
  )
  values (
    p_period_start, p_period_end, auth.uid(), nullif(trim(p_notes), '')
  )
  returning id into v_run_id;

  insert into public.central_payroll_items(
    payroll_run_id, employee_user_id,
    daily_wage, attendance_days, daily_wage_total,
    qualifying_weeks, weekly_incentive_amount, weekly_incentive_total,
    sales_portions, sales_bonus_portions, sales_bonus_rate,
    sales_bonus_total, gross_pay
  )
  with staff as (
    select
      s.user_id,
      latest.daily_wage,
      latest.weekly_attendance_incentive
    from (
      select distinct bm.user_id
      from public.branch_memberships bm
      where bm.role::text in ('branch_manager', 'central_admin')
    ) s
    join lateral (
      select ps.daily_wage, ps.weekly_attendance_incentive
      from public.central_employee_pay_settings ps
      where ps.employee_user_id = s.user_id
        and ps.is_active = true
        and ps.effective_from <= p_period_end
      order by ps.effective_from desc
      limit 1
    ) latest on true
  ),
  checkin_days_period as (
    select
      a.employee_user_id,
      (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    join staff s on s.user_id = a.employee_user_id
    where a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start and p_period_end
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ),
  attendance as (
    select
      d.employee_user_id,
      count(*)::integer as days,
      coalesce(sum(rate.daily_wage), 0) as daily_wage_total
    from checkin_days_period d
    join lateral (
      select ps.daily_wage
      from public.central_employee_pay_settings ps
      where ps.employee_user_id = d.employee_user_id
        and ps.is_active = true
        and ps.effective_from <= d.work_date
      order by ps.effective_from desc
      limit 1
    ) rate on true
    group by d.employee_user_id
  ),
  checkin_days_for_weeks as (
    select
      a.employee_user_id,
      (a.recorded_at at time zone 'Asia/Jakarta')::date as work_date
    from public.attendance_records a
    join staff s on s.user_id = a.employee_user_id
    where a.attendance_type = 'check_in'
      and (a.recorded_at at time zone 'Asia/Jakarta')::date
          between p_period_start - 6 and p_period_end
      and exists (
        select 1 from public.central_employee_pay_settings ps
        where ps.employee_user_id = a.employee_user_id
          and ps.is_active = true
          and ps.effective_from <= (a.recorded_at at time zone 'Asia/Jakarta')::date
      )
    group by a.employee_user_id,
             (a.recorded_at at time zone 'Asia/Jakarta')::date
  ),
  week_attendance as (
    select
      d.employee_user_id,
      date_trunc('week', d.work_date::timestamp)::date as week_start,
      count(*)::integer as days
    from checkin_days_for_weeks d
    group by d.employee_user_id,
             date_trunc('week', d.work_date::timestamp)::date
  ),
  qualifying_week_rows as (
    select
      w.employee_user_id,
      w.week_start,
      rate.weekly_attendance_incentive
    from week_attendance w
    join lateral (
      select ps.weekly_attendance_incentive
      from public.central_employee_pay_settings ps
      where ps.employee_user_id = w.employee_user_id
        and ps.is_active = true
        and ps.effective_from <= w.week_start + 6
      order by ps.effective_from desc
      limit 1
    ) rate on true
    where w.days >= 6
      and (w.week_start + 6) between p_period_start and p_period_end
  ),
  weeks as (
    select
      employee_user_id,
      count(*)::integer as qualifying,
      coalesce(sum(weekly_attendance_incentive), 0) as incentive_total
    from qualifying_week_rows
    group by employee_user_id
  ),
  sales_by_day as (
    select
      t.created_by as employee_user_id,
      t.transaction_date,
      sum(i.quantity) as portions
    from public.pos_transactions t
    join public.pos_transaction_items i on i.transaction_id = t.id
    join staff s on s.user_id = t.created_by
    where t.status = 'completed'
      and t.transaction_date between p_period_start and p_period_end
      and exists (
        select 1 from public.central_employee_pay_settings ps
        where ps.employee_user_id = t.created_by
          and ps.is_active = true
          and ps.effective_from <= t.transaction_date
      )
    group by t.created_by, t.transaction_date
  ),
  sales as (
    select
      employee_user_id,
      sum(portions) as total_portions,
      sum(greatest(portions - 25, 0)) as bonus_portions
    from sales_by_day
    group by employee_user_id
  )
  select
    v_run_id,
    s.user_id,
    s.daily_wage,
    coalesce(a.days, 0),
    coalesce(a.daily_wage_total, 0),
    coalesce(w.qualifying, 0),
    s.weekly_attendance_incentive,
    coalesce(w.incentive_total, 0),
    coalesce(sa.total_portions, 0),
    coalesce(sa.bonus_portions, 0),
    500,
    coalesce(sa.bonus_portions, 0) * 500,
    coalesce(a.daily_wage_total, 0)
      + coalesce(w.incentive_total, 0)
      + coalesce(sa.bonus_portions, 0) * 500
  from staff s
  left join attendance a on a.employee_user_id = s.user_id
  left join weeks w on w.employee_user_id = s.user_id
  left join sales sa on sa.employee_user_id = s.user_id;

  return v_run_id;
end;
$function$;
