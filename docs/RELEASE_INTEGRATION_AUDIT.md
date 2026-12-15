# AKBMS Release Integration Audit

Audit date: 2026-12-15

This is a release-planning document only. No production database, Auth, Storage, Edge Function, or Pages deployment was changed. No PR was merged.

## Current release blockers

### 1. Two migration directories are in use

- The integration/security PR #16 stores migrations under `supabase/migrations/` and adds a Supabase CLI config plus a workflow that parses that directory.
- PRs #18, #23, #25, #26, and #27 store migrations under the repository-root `migrations/` directory.
- Supabase CLI's conventional migration directory is `supabase/migrations/`. The root `migrations/` files will not be included by a normal `supabase db push` unless an explicit copy/configuration step is added.
- The SQL parser workflow introduced by PR #16 watches `supabase/migrations/*.sql`, so it will not validate the root-level migration files from the later PRs.

**Required action:** consolidate every release migration into one canonical `supabase/migrations/` directory, assign unique monotonically ordered timestamps, and update CI to parse and apply the entire ordered chain. Do not run a partial subset manually.

### 2. Operational Admin is implemented twice

- PR #16 already adds enum value `admin`, operational Admin permissions, and final reconciliation of the Admin role in migrations `20261213000300`, `20261213000500`, and `20261213001900`.
- PR #23 independently adds the same enum value and defines overlapping Admin authorization, POS, assignment, branch policy, and operational data permissions.
- `ADD VALUE IF NOT EXISTS` avoids a duplicate-enum error, but it does not make the two permission migrations equivalent. Applying both as written can replace functions/policies with different security behavior.
- PR #16's final reconciliation uses active-profile checks and preserves the advisory-lock/race-recheck protections for assignment. PR #23's separate implementation must not overwrite those stronger guards.

**Required action:** produce one canonical Admin migration set. Reuse PR #23's narrowly scoped data policies/RPCs where appropriate, but preserve PR #16's active-profile authorization, Owner-only global-role assignment, advisory locking, and final helper definitions. Add regression tests for stale memberships, inactive profiles, resigned employee records, and concurrent assignment/offboarding.

### 3. Employee invitation implementations need one canonical flow

- PR #16 introduces `employee_registration_invites` and the `akbms-employee-registration` Edge Function.
- PR #18 introduces token columns and RPCs on `employee_invitations`, plus `akbms-create-employee-link` and `akbms-register-employee-link`.
- PR #24 is based on PR #18 and adds account-linking/assignment Edge Functions and UI. It also calls `akbms_link_employee_account_atomic` and `akbms_apply_employee_assignment`.
- These are separate invite stores and onboarding paths. Deploying both without an explicit compatibility plan creates two sources of truth and complicates revocation, one-use guarantees, duplicate prevention, and support.

**Required action:** select one invitation lifecycle and retain a single source of truth. Preserve the user's requirement for WhatsApp/SMS sharing, no manual email-verification step, one-use expiring tokens, private KTP upload, and Owner-controlled role/outlet assignment. Verify the chosen Edge Functions and SQL RPCs match each other before deployment.

### 4. PR #24's base does not contain its full stated dependency

PR #24 is based on `feat/whatsapp-employee-invite-links` (PR #18), while its own description says it also requires PR #23's database role/RPC/RLS changes. It calls the account-link and assignment RPCs described in its source. Retarget/rebase it only after the canonical invitation and Admin migrations are assembled; do not merge it on the assumption that PR #18 alone supplies all database dependencies.

### 5. Payroll changes in PR #16 and PR #26 must be combined

- PR #16 migration `20261213001100_payroll_effective_rate_history.sql` and PR #26 migration `20261215_03_include_historical_employees_in_payroll.sql` both replace `akbms_generate_payroll` and `akbms_generate_central_payroll`.
- PR #16 supports per-day effective daily rates and applies the weekly incentive rate effective on the week's Sunday. It still builds the roster from current memberships, and its staff-selection query filters to `is_active = true`, which can omit an older rate after a future rate deactivates it.
- PR #26 preserves workers who moved roles/outlets by including historic pay-setting holders with attendance or completed POS activity and selects historical settings without relying on `is_active`. However, it rejects a period containing multiple effective rates rather than splitting daily wages by effective date.
- Applying both migrations in sequence simply makes the later function definitions win; it does not combine their guarantees.

**Required action:** create one combined payroll implementation that:
1. includes current staff and people with historical outlet/central pay settings plus attendance or completed POS activity in the selected period;
2. uses effective-date history even when an older setting is now marked inactive, and snapshots the correct daily wage for each Jakarta attendance date;
3. calculates weekly incentives using the effective rate at the week-close Sunday;
4. retains the Rp500 bonus for each portion above 25 per person per day;
5. fails closed when an attended day has no effective rate;
6. does not silently attribute transactions to a different employee; and
7. preserves the Owner-only approval/payment state machine.

Keep generated payroll item amounts as immutable snapshots for normal authenticated users. Any correction process should be explicit, audited, and Owner-controlled.

### 6. POS bonus attribution needs a business-rule decision

Production `pos_transactions` has `created_by` but no separate cashier/served-by employee field. The current payroll functions group sales portions by `created_by`. Therefore, when an operational Admin covers a cashier shift and enters POS transactions using the Admin account, the bonus follows the Admin account (if that account has an applicable pay setting), not automatically the scheduled cashier.

The production POS table currently contains zero transactions, so no existing production bonus is affected. Before changing the data model, confirm the intended recipient:
- the person logged in and actually operating POS; or
- the cashier assigned to the shift/outlet, even when an Admin covers the POS.

If the second rule is intended, add a server-validated shift/employee attribution field; never trust a freely supplied client user ID.


### 7. Attendance/geofence migrations also replace the same authorization RPC

- PR #16 migration `20261213000600_active_attendance_authorization.sql` adds the required `private.akbms_actor_is_active()` check to `akbms_record_attendance`.
- PR #16 migration `20261213001300_enforce_cashier_geofence.sql` preserves that active-account check and requires the cashier geofence to be enabled, coordinates to exist, and radius to equal exactly 100m.
- PR #25 migration `20261215_02_enforce_cashier_attendance_geofence.sql` replaces the same `akbms_record_attendance` function and adds/updates `enforce_attendance_geofence()` with GPS accuracy validation. However, its replacement RPC does not call `private.akbms_actor_is_active()`, and it does not enforce that the configured radius is exactly 100m.
- If PR #25 is applied after PR #16 as written, the later function body can remove the active-profile gate introduced by PR #16. This is an authorization regression, not merely a duplicate migration.

**Required action:** create one final attendance migration that combines the active-profile/employment-status check, active outlet and own-photo validation, exact 100m cashier geofence, GPS accuracy and distance checks, schedule/date validation, one-check-in-per-WIB-day protection, and the trigger defense-in-depth. Verify the existing trigger is retained and its function search path remains hardened. Add tests for inactive profiles and resigned employees as well as geofence-positive/negative cases.

## Recommended integration order

1. Use PR #16 as the security foundation, but keep it Draft while reconciling its onboarding and Admin implementations with later PRs.
2. Select and consolidate the invitation flow from PR #18 with the active-profile and assignment protections from PR #16.
3. Reconcile PR #23's narrow Admin policies/RPCs into the single canonical Admin implementation; preserve the hardened helpers from PR #16.
4. Rebase/reconcile PR #24 onto the branch containing both the chosen invitation flow and canonical Admin backend.
5. Consolidate PR #25 attendance/geofence changes into the canonical migration directory.
6. Combine PR #16's per-effective-date payroll logic with PR #26's historical roster logic; resolve POS bonus recipient rule before finalizing attribution.
7. Add PR #27's self-only central payroll read policy/UI after the central payroll schema and functions are settled.
8. Run the complete migration chain and role-based SQL tests in a disposable PostgreSQL/Supabase-compatible environment, followed by browser/end-to-end tests.
9. Only after all tests pass, request explicit release authorization before production migrations, Edge Function deployment, or GitHub Pages deployment.

## Current verification facts

- PRs #16, #18, #23, #24, #25, #26, and #27 were open and Draft at the time of this audit; none was merged.
- PR #25–#27 have static JavaScript checks recorded in their PR descriptions, but their migrations have not been run against a non-production Supabase database.
- Production payroll runs/items and central payroll runs/items were zero at the last read-only audit.
- Production POS transactions were zero at this audit.
- No Supabase Development Branch was created because its recurring cost was previously declined.

## Do not do

- Do not merge these PRs in their current independent form.
- Do not apply root-level `migrations/` files by an ad hoc partial process.
- Do not deploy the invitation Edge Functions from both competing flows.
- Do not let PR #23 overwrite PR #16's final active-profile/assignment guards.
- Do not deploy or run production payroll migrations until the complete migration chain and QA pass.
- Do not change historical attendance, schedules, cash sessions, payroll, or POS data as part of this integration.
