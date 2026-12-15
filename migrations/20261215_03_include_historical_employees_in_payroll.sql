-- Preserve historical payroll eligibility when an employee is reassigned after working in a branch.
-- Current branch_memberships is not a historical record: assignment changes replace the old row.
-- Include current employees plus users with attendance or completed POS sales in the target branch/period.
begin;

create or replace function public.akbms_generate_payroll(
 p_branch_id uuid,
 p_period_start date,
 p_period_end date,
 p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
 v_uid uuid:=auth.uid();
 v_run_id uuid;
 v_missing integer;
begin
 if v_uid is null then raise exception 'Login diperlukan.'; end if;
 if not public.can_manage_branch(p_branch_id) then
  raise exception 'Tidak memiliki hak mengelola penggajian outlet ini.';
 end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then
  raise exception 'Periode penggajian tidak valid.';
 end if;
 if not exists(select 1 from public.branches where id=p_branch_id and is_active) then
  raise exception 'Outlet tidak aktif.';
 end if;
 if exists(
  select 1 from public.payroll_runs
  where branch_id=p_branch_id and period_start=p_period_start and period_end=p_period_end
 ) then
  raise exception 'Penggajian untuk periode ini sudah dibuat.';
 end if;

 if exists(
  select 1
  from public.employee_pay_settings newer
  where newer.branch_id=p_branch_id
    and newer.is_active
    and newer.effective_from>p_period_start
    and newer.effective_from<=p_period_end
    and exists(
      select 1 from public.employee_pay_settings older
      where older.employee_user_id=newer.employee_user_id
        and older.branch_id=p_branch_id
        and older.effective_from<=p_period_start
    )
    and (
      exists(select 1 from public.branch_memberships bm
        where bm.user_id=newer.employee_user_id
          and bm.branch_id=p_branch_id and bm.role::text='employee')
      or exists(select 1 from public.attendance_records a
        where a.employee_user_id=newer.employee_user_id
          and a.branch_id=p_branch_id and a.attendance_type='check_in'
          and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end)
      or exists(select 1 from public.pos_transactions t
        where t.created_by=newer.employee_user_id
          and t.branch_id=p_branch_id and t.status='completed'
          and t.transaction_date between p_period_start and p_period_end)
    )
 ) then
  raise exception 'Tarif gaji berubah di tengah periode. Untuk mencegah salah hitung, tetapkan tarif baru mulai hari pertama periode penggajian berikutnya atau pisahkan periode penggajian.';
 end if;

 -- Do not rely only on today's membership: employees may already have moved branches.
 with eligible_users as (
  select bm.user_id
  from public.branch_memberships bm
  where bm.branch_id=p_branch_id and bm.role::text='employee'
  union
  select ps.employee_user_id
  from public.employee_pay_settings ps
  where ps.branch_id=p_branch_id
    and ps.is_active
    and ps.effective_from<=p_period_end
    and (
     exists(
      select 1 from public.attendance_records a
      where a.employee_user_id=ps.employee_user_id
        and a.branch_id=p_branch_id
        and a.attendance_type='check_in'
        and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
     )
     or exists(
      select 1 from public.pos_transactions t
      where t.created_by=ps.employee_user_id
        and t.branch_id=p_branch_id
        and t.status='completed'
        and t.transaction_date between p_period_start and p_period_end
     )
    )
 )
 select count(*) into v_missing
 from eligible_users u
 where not exists(
  select 1 from public.employee_pay_settings ps
  where ps.employee_user_id=u.user_id
    and ps.branch_id=p_branch_id
    and ps.is_active
    and ps.effective_from<=p_period_end
 );

 if v_missing>0 then
  raise exception 'Masih ada % karyawan yang bekerja pada periode ini tanpa pengaturan gaji yang berlaku. Lengkapi tarif gaji terlebih dahulu.',v_missing;
 end if;

 insert into public.payroll_runs(branch_id,period_start,period_end,generated_by,notes)
 values(p_branch_id,p_period_start,p_period_end,v_uid,nullif(trim(p_notes),''))
 returning id into v_run_id;

 insert into public.payroll_items(
  payroll_run_id,branch_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,
  qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,sales_portions,
  sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay
 )
 with eligible_users as (
  select bm.user_id
  from public.branch_memberships bm
  where bm.branch_id=p_branch_id and bm.role::text='employee'
  union
  select ps.employee_user_id
  from public.employee_pay_settings ps
  where ps.branch_id=p_branch_id
    and ps.is_active
    and ps.effective_from<=p_period_end
    and (
     exists(
      select 1 from public.attendance_records a
      where a.employee_user_id=ps.employee_user_id
        and a.branch_id=p_branch_id
        and a.attendance_type='check_in'
        and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
     )
     or exists(
      select 1 from public.pos_transactions t
      where t.created_by=ps.employee_user_id
        and t.branch_id=p_branch_id
        and t.status='completed'
        and t.transaction_date between p_period_start and p_period_end
     )
    )
 ),
 staff as (
  select u.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from eligible_users u
  join lateral(
   select x.daily_wage,x.weekly_attendance_incentive,x.effective_from
   from public.employee_pay_settings x
   where x.employee_user_id=u.user_id
     and x.branch_id=p_branch_id
     and x.is_active
     and x.effective_from<=p_period_end
   order by x.effective_from desc
   limit 1
  ) ps on true
 ),
 attendance as (
  select s.user_id employee_user_id,
   count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from staff s
  left join public.attendance_records a
   on a.employee_user_id=s.user_id
   and a.branch_id=p_branch_id
   and a.attendance_type='check_in'
   and (a.recorded_at at time zone 'Asia/Jakarta')::date
       between greatest(p_period_start,s.effective_from) and p_period_end
  group by s.user_id
 ),
 weeks as (
  -- Hitung minggu kalender Senin-Minggu; minggu dibayarkan pada periode yang memuat hari Minggunya.
  select s.user_id employee_user_id,count(*)::integer qualifying
  from staff s
  join(
   select a.employee_user_id,
    date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records a
   join staff st on st.user_id=a.employee_user_id
   where a.branch_id=p_branch_id
     and a.attendance_type='check_in'
     and (a.recorded_at at time zone 'Asia/Jakarta')::date between st.effective_from and p_period_end
   group by a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id
  where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end
  group by s.user_id
 ),
 sales_by_day as (
  select t.created_by employee_user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t
  join public.pos_transaction_items i on i.transaction_id=t.id
  join staff s on s.user_id=t.created_by
  where t.branch_id=p_branch_id
    and t.status='completed'
    and t.transaction_date between greatest(p_period_start,s.effective_from) and p_period_end
  group by t.created_by,t.transaction_date
 ),
 sales as (
  select employee_user_id,
   sum(portions) total_portions,
   sum(greatest(portions-25,0)) bonus_portions
  from sales_by_day
  group by employee_user_id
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

-- Apply the same historical roster rule to Manager/Admin Pusat payroll.
create or replace function public.akbms_generate_central_payroll(
 p_period_start date,
 p_period_end date,
 p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
 v_run uuid;
 v_missing integer;
begin
 if auth.uid() is null or not public.is_owner() then
  raise exception 'Hanya Owner dapat membuat penggajian pusat.';
 end if;
 if p_period_start is null or p_period_end is null
    or p_period_end<p_period_start or p_period_end-p_period_start>93 then
  raise exception 'Periode penggajian tidak valid.';
 end if;
 if exists(
  select 1 from public.central_payroll_runs
  where period_start=p_period_start and period_end=p_period_end
 ) then
  raise exception 'Penggajian pusat untuk periode ini sudah dibuat.';
 end if;

 if exists(
  select 1
  from public.central_employee_pay_settings newer
  where newer.is_active
    and newer.effective_from>p_period_start
    and newer.effective_from<=p_period_end
    and exists(
      select 1 from public.central_employee_pay_settings older
      where older.employee_user_id=newer.employee_user_id
        and older.effective_from<=p_period_start
    )
    and (
      exists(select 1 from public.branch_memberships bm
        where bm.user_id=newer.employee_user_id
          and bm.role::text in ('branch_manager','central_admin'))
      or exists(select 1 from public.attendance_records a
        where a.employee_user_id=newer.employee_user_id
          and a.attendance_type='check_in'
          and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end)
      or exists(select 1 from public.pos_transactions t
        where t.created_by=newer.employee_user_id
          and t.status='completed'
          and t.transaction_date between p_period_start and p_period_end)
    )
 ) then
  raise exception 'Tarif gaji pusat berubah di tengah periode. Untuk mencegah salah hitung, tetapkan tarif baru mulai hari pertama periode penggajian berikutnya atau pisahkan periode penggajian.';
 end if;

 with eligible_users as (
  select bm.user_id
  from public.branch_memberships bm
  where bm.role::text in ('branch_manager','central_admin')
  union
  select ps.employee_user_id
  from public.central_employee_pay_settings ps
  where ps.is_active and ps.effective_from<=p_period_end
    and (
     exists(
      select 1 from public.attendance_records a
      where a.employee_user_id=ps.employee_user_id
        and a.attendance_type='check_in'
        and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
     )
     or exists(
      select 1 from public.pos_transactions t
      where t.created_by=ps.employee_user_id
        and t.status='completed'
        and t.transaction_date between p_period_start and p_period_end
     )
    )
 )
 select count(*) into v_missing
 from eligible_users u
 where not exists(
  select 1 from public.central_employee_pay_settings ps
  where ps.employee_user_id=u.user_id
    and ps.is_active
    and ps.effective_from<=p_period_end
 );

 if v_missing>0 then
  raise exception 'Masih ada % Manager/Admin Pusat yang bekerja pada periode ini tanpa tarif gaji pusat yang berlaku.',v_missing;
 end if;

 insert into public.central_payroll_runs(period_start,period_end,generated_by,notes)
 values(p_period_start,p_period_end,auth.uid(),nullif(trim(p_notes),''))
 returning id into v_run;

 insert into public.central_payroll_items(
  payroll_run_id,employee_user_id,daily_wage,attendance_days,daily_wage_total,
  qualifying_weeks,weekly_incentive_amount,weekly_incentive_total,
  sales_portions,sales_bonus_portions,sales_bonus_rate,sales_bonus_total,gross_pay
 )
 with eligible_users as (
  select bm.user_id
  from public.branch_memberships bm
  where bm.role::text in ('branch_manager','central_admin')
  union
  select ps.employee_user_id
  from public.central_employee_pay_settings ps
  where ps.is_active and ps.effective_from<=p_period_end
    and (
     exists(
      select 1 from public.attendance_records a
      where a.employee_user_id=ps.employee_user_id
        and a.attendance_type='check_in'
        and (a.recorded_at at time zone 'Asia/Jakarta')::date between p_period_start and p_period_end
     )
     or exists(
      select 1 from public.pos_transactions t
      where t.created_by=ps.employee_user_id
        and t.status='completed'
        and t.transaction_date between p_period_start and p_period_end
     )
    )
 ),
 staff as (
  select u.user_id,ps.daily_wage,ps.weekly_attendance_incentive,ps.effective_from
  from eligible_users u
  join lateral(
   select x.daily_wage,x.weekly_attendance_incentive,x.effective_from
   from public.central_employee_pay_settings x
   where x.employee_user_id=u.user_id
     and x.is_active
     and x.effective_from<=p_period_end
   order by x.effective_from desc
   limit 1
  ) ps on true
 ),
 attendance as (
  select s.user_id,count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date)::integer days
  from staff s
  left join public.attendance_records a
   on a.employee_user_id=s.user_id
   and a.attendance_type='check_in'
   and (a.recorded_at at time zone 'Asia/Jakarta')::date
       between greatest(p_period_start,s.effective_from) and p_period_end
  group by s.user_id
 ),
 weeks as (
  select s.user_id,count(*)::integer qualifying
  from staff s
  join(
   select a.employee_user_id,
    date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date week_start,
    count(distinct (a.recorded_at at time zone 'Asia/Jakarta')::date) days
   from public.attendance_records a
   join staff st on st.user_id=a.employee_user_id
   where a.attendance_type='check_in'
     and (a.recorded_at at time zone 'Asia/Jakarta')::date between st.effective_from and p_period_end
   group by a.employee_user_id,date_trunc('week',a.recorded_at at time zone 'Asia/Jakarta')::date
  ) w on w.employee_user_id=s.user_id
  where w.days>=6 and (w.week_start+6) between p_period_start and p_period_end
  group by s.user_id
 ),
 sales_by_day as (
  select t.created_by user_id,t.transaction_date,sum(i.quantity) portions
  from public.pos_transactions t
  join public.pos_transaction_items i on i.transaction_id=t.id
  join staff s on s.user_id=t.created_by
  where t.status='completed'
    and t.transaction_date between greatest(p_period_start,s.effective_from) and p_period_end
  group by t.created_by,t.transaction_date
 ),
 sales as (
  select user_id,sum(portions) total_portions,
   sum(greatest(portions-25,0)) bonus_portions
  from sales_by_day group by user_id
 )
 select v_run,s.user_id,s.daily_wage,
  coalesce(a.days,0),coalesce(a.days,0)*s.daily_wage,
  coalesce(w.qualifying,0),s.weekly_attendance_incentive,
  coalesce(w.qualifying,0)*s.weekly_attendance_incentive,
  coalesce(sa.total_portions,0),coalesce(sa.bonus_portions,0),500,
  coalesce(sa.bonus_portions,0)*500,
  coalesce(a.days,0)*s.daily_wage
   +coalesce(w.qualifying,0)*s.weekly_attendance_incentive
   +coalesce(sa.bonus_portions,0)*500
 from staff s
 left join attendance a on a.user_id=s.user_id
 left join weeks w on w.user_id=s.user_id
 left join sales sa on sa.user_id=s.user_id;

 return v_run;
end
$function$;

commit;
