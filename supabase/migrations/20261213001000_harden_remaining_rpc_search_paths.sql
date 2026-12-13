-- Harden remaining authenticated SECURITY DEFINER RPCs against temporary-schema shadowing.
-- Their bodies already schema-qualify application tables/functions; placing pg_temp last
-- makes that protection explicit without changing authorization or business logic.
-- The legacy onboarding RPC is also revoked by the invite-only migration, but is included
-- here so its fixed search path is safe even before/independent of that revocation.

alter function public.akbms_admin_read_overview()
  set search_path = public, pg_temp;

alter function public.akbms_complete_employee_onboarding(text, text, text)
  set search_path = public, auth, pg_temp;

alter function public.akbms_create_pos_transaction(uuid, date, text, jsonb, text)
  set search_path = public, pg_temp;

alter function public.akbms_finish_cash_session(uuid, numeric, text, text)
  set search_path = public, pg_temp;

alter function public.akbms_get_financial_report(date, date, uuid)
  set search_path = public, pg_temp;

alter function public.akbms_submit_daily_sales(uuid, date, jsonb, jsonb, text)
  set search_path = public, pg_temp;

alter function public.akbms_issue_stock_to_branch(uuid, jsonb, text)
  set search_path = public, pg_temp;

alter function public.akbms_return_stock_to_warehouse(uuid, jsonb, text)
  set search_path = public, pg_temp;
