# Active-profile guards for reporting RPCs

## Scope

Migration 20261213000700 replaces two SECURITY DEFINER RPCs that make authorization decisions directly from branch_memberships:

- public.akbms_admin_read_overview()
- public.akbms_get_financial_report(date, date, uuid)

Both now call private.akbms_actor_is_active() immediately after validating auth.uid(). This denies accounts whose profile is inactive and accounts linked to a non-active employee record, even if old branch-membership rows remain.

## Preserved permissions

- Owner and Admin Pusat retain access to the six-section Admin overview.
- Global Manager and branch Manager retain their existing financial-report scopes.
- Admin Pusat does not gain financial-report access.
- Employees remain denied from both reporting RPCs.
- Date-range validation, branch scoping, report contents, and ordering are preserved.

## Function hardening

- Both functions remain SECURITY DEFINER because their existing report access patterns rely on privileged reads.
- Both use an empty search_path and fully qualified references.
- EXECUTE remains authenticated-only; anon and PUBLIC are explicitly revoked.
- No report rows, employee records, memberships, or financial data are modified.

## Tests

Disposable PostgreSQL 16 workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions

Tests apply the shared active-profile helper first, then the reporting migration. They cover Owner, Admin Pusat, global Manager, branch Manager, employee, inactive manager with stale membership, and resigned manager with stale membership. The six-section overview response contract is asserted.

## Dependency and release gates

- Draft only; depends on PR #6's migration 00500.
- Full Supabase staging must validate all actual report views, RLS, role grants, and data scope.
- The admin overview currently returns employee identifiers and attendance GPS coordinates to Owner/Admin Pusat. This migration does not change that data-minimization policy; the separate PR #4 addresses overview data minimization.
- Direct RPCs beyond these two and self-scoped RLS/Storage branches remain to be reviewed.
