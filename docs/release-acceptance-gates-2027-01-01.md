# AKBMS release acceptance gates — 1 January 2027

Status: **release is not yet accepted**. This checklist records evidence required before the release candidate can be declared ready. A passing feature CI workflow is not equivalent to end-to-end acceptance.

## Safety boundary

- Do not merge the release candidate or deploy from this checklist.
- Do not replay migrations against production.
- Use only an isolated, disposable PostgreSQL/Supabase-compatible environment with synthetic data and no production credentials.
- Never use real employee KTP images, attendance photos, or personal information in test fixtures.
- Record the commit SHA, workflow URL, environment version, and test result for each executed gate.
- Mark a gate BLOCKED when its required environment or decision is unavailable; do not mark it PASS based on static inspection.

## Gate 1 — migration chain integrity (release blocker)

Evidence required:
- [ ] Obtain a complete, executable baseline matching the recorded production schema/migration history (69 recorded versions, first `20261211190512`, last `20261212175705`).
- [ ] Reconcile the baseline against the canonical `supabase/migrations/` directory; document missing, duplicate, reordered, or non-replayable statements.
- [ ] Confirm the baseline is not merely the Markdown reference archive. The archive `docs/recovered-production-migration-baseline.md` is explicitly not a validated replay chain.
- [ ] Replay the complete baseline followed by all 38 release-candidate migrations on a fresh disposable PostgreSQL/Supabase-compatible database.
- [ ] Capture the first failing migration, SQLSTATE, and dependency if replay fails; fix forward in a new migration or repair the disposable baseline. Do not rewrite historical migrations silently.
- [ ] Run the replay a second time from a clean disposable database after any fix.
- [ ] Verify resulting schema objects, policies, functions, grants, enum values, and migration history.
- [ ] Attach logs and final schema/migration inventory to the release PR.

Current evidence: 38 release-candidate migration files are present and the migration syntax workflow has passed. Full baseline-to-head replay is **NOT VERIFIED**.

## Gate 2 — role and authorization matrix

Test with separate synthetic accounts and fresh sessions. Verify both allowed and denied operations.

| Role | Positive checks | Negative checks |
|---|---|---|
| Owner | Full management, reports, employee and branch administration, payroll controls | Inactive account is denied |
| Admin Pusat (`central_admin`) | Central read/administration capabilities explicitly granted by policy; central payroll self-read | Owner-only payroll settings and prohibited mutations denied |
| Manager Cabang (`branch_manager`) | Assigned branch operations and branch creation where implemented | Other branch private data and Owner-only controls denied |
| Admin operasional (`admin`) | POS/sales/expense access and permitted ingredient receipt; safe monitoring summaries | Employee management, precise GPS/photos, schedules/attendance edits, stock/distribution mutations and payroll settings denied |
| Kasir (`employee`) | Assigned-branch POS and expenses; own attendance flow | Other branches, employee administration, stock management, distribution, payroll and privileged reports denied |

- [ ] Verify inactive, unassigned, and revoked memberships are denied server-side, not merely hidden in the UI.
- [ ] Verify direct RPC calls and direct table/Storage requests, not just navigation menus.
- [ ] Verify role checks use active membership and branch scope.
- [ ] Verify no user can elevate their own role or branch assignment.

Note: exact role permissions must follow the implemented RLS/RPC contracts; this matrix is an acceptance guide, not permission to broaden access.

## Gate 3 — POS, cash, payment and reports

- [ ] Open session automatically at 03:00 WIB with opening balance zero; verify existing open session is not duplicated.
- [ ] Confirm transaction requires an open session and assigned branch.
- [ ] Test every menu and modifier, including +beef and +cheese, with quantity and price snapshots.
- [ ] Test QRIS, GrabFood and GoFood. New ShopeeFood writes must be rejected while historical records remain readable.
- [ ] Retry an identical idempotency key; verify no duplicate sale or ingredient consumption.
- [ ] Verify transaction totals, payment-method totals, expenses, wages, rent, and profit/loss reconcile from source records.
- [ ] Verify date boundaries use Asia/Jakarta and daily close/reconciliation totals match transaction detail.

## Gate 4 — inventory and distribution

- [ ] Reconcile opening stock + receipts + returns − dispatches − usage ± adjustments to warehouse ledger balance.
- [ ] Reconcile branch opening/receipts − returns − recipe consumption ± authorized adjustments to outlet balance.
- [ ] Verify direct-use FIFO allocation, unit conversion and rounding for each configured ingredient.
- [ ] Verify dispatch and return are atomic and cannot be replayed or edited by unauthorized roles.
- [ ] Test unknown movement types are surfaced for reconciliation rather than silently counted as stock.
- [ ] Confirm warehouse and outlet stock are shown separately and in the agreed UI order.

## Gate 5 — attendance, onboarding and payroll

- [ ] Test Kasir geofence at inside, exactly on, and outside the configured 100m boundary using synthetic branch coordinates.
- [ ] Test location permission denied, inaccurate GPS, photo upload failure, duplicate attendance and inactive account.
- [ ] Verify private attendance/KTP objects are inaccessible to other employees and operational Admin.
- [ ] Complete invitation-token registration through the SMS/WhatsApp link, token expiry/reuse denial, and Owner approval/assignment.
- [ ] Confirm no email verification is required if that remains the configured onboarding decision.
- [ ] Reconcile payroll: daily wage × attendance days + weekly incentive when attendance is 6 times + Rp500 per portion starting at portion 26, counted per day.
- [ ] Test payroll period boundaries, effective wage changes, duplicate runs and correction/audit trail.

## Gate 6 — device acceptance

- [ ] Android Chrome: login, role navigation, POS, camera, GPS, attendance, offline/slow network and session expiry.
- [ ] Desktop Chrome: same role flows, tables, reports, printing/export where implemented.
- [ ] Check responsive layout, keyboard accessibility, loading/error states and Indonesian currency/date formatting.
- [ ] Confirm no secrets or privileged service-role keys are shipped to browser code.

## Evidence summary

| Gate | Required evidence | Current status |
|---|---|---|
| Migration chain | Full clean replay logs and schema diff | BLOCKED — executable 69-migration baseline not yet validated |
| Role authorization | Five synthetic accounts, allow/deny matrix and direct API tests | NOT RUN end-to-end |
| POS/reporting | Reconciled transaction and financial test report | NOT RUN end-to-end |
| Stock/distribution | Ledger reconciliation report | NOT RUN end-to-end |
| Attendance/onboarding/payroll | Synthetic end-to-end test report | NOT RUN end-to-end |
| Android/desktop | Device/browser acceptance report | NOT RUN |

Release decision: **NO-GO until all critical gates are PASS or an explicitly accepted, documented exception is approved by the Owner.**