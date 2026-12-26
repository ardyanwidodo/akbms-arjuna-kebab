-- Canonical employee onboarding is the tokenized employee_invitations flow.
-- Keep the legacy invite table for audit/rollback compatibility, but make it
-- inaccessible and disable its separate onboarding RPC so only one lifecycle
-- can create employee records.

begin;

revoke all on public.employee_registration_invites
  from public, anon, authenticated, service_role;

revoke all on function public.akbms_complete_employee_invited_onboarding(text,text,text,text)
  from public, anon, authenticated, service_role;

commit;
