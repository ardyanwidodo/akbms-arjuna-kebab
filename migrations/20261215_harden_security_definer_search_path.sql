-- Pin temporary schema lookup behind trusted schemas for exposed SECURITY DEFINER RPCs.
-- This changes function configuration only; function bodies, permissions, and business logic are unchanged.
-- akbms_complete_employee_onboarding is hardened in the separate employee-invitation PR.

begin;

alter function public.akbms_admin_read_overview()
  set search_path = public, pg_temp;

alter function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text)
  set search_path = public, pg_temp;

alter function public.akbms_finish_cash_session(uuid,numeric,text,text)
  set search_path = public, pg_temp;

alter function public.akbms_get_branch_direct_use_stock(uuid)
  set search_path = public, pg_temp;

alter function public.akbms_get_cash_reconciliation(uuid)
  set search_path = public, pg_temp;

alter function public.akbms_get_financial_report(date,date,uuid)
  set search_path = public, pg_temp;

alter function public.akbms_issue_stock_to_branch(uuid,jsonb,text)
  set search_path = public, pg_temp;

alter function public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid)
  set search_path = public, auth, storage, pg_temp;

alter function public.akbms_return_stock_to_warehouse(uuid,jsonb,text)
  set search_path = public, pg_temp;

alter function public.akbms_submit_daily_sales(uuid,date,jsonb,jsonb,text)
  set search_path = public, pg_temp;

commit;
