-- Cash sessions contain operational cash totals and must not be visible to cashiers.
-- Only Owner, Central Admin, operational Admin (read-only), and branch/global
-- Managers may read sessions. The underlying helpers enforce active-profile state.

drop policy if exists cash_session_read on public.cash_sessions;

create policy cash_session_read_authorized_roles
  on public.cash_sessions
  for select
  to authenticated
  using (
    public.is_global_admin()
    or public.is_operational_admin()
    or public.can_manage_branch(branch_id)
  );
