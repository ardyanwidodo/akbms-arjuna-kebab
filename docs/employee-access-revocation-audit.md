# Employee account deactivation and access-revocation audit

**Status:** design/audit only. No production schema, rows, Auth users, sessions, or deployed functions were changed.

## Executive finding

The production database currently has no observed inactive linked employee with a branch membership. The audit snapshot returned 3 employee records, all with `employment_status = 'active'`; 2 records are linked to Auth users. It also returned zero:
- inactive employee records whose linked user still has a branch membership;
- inactive profiles whose user still has a branch membership;
- active employee records linked to inactive profiles.

This is a small current dataset, not proof that every authorization path is safe.

## Authorization model observed

- `branch_memberships` is the effective role/branch authorization source for the inspected helper functions.
- `is_owner()`, `is_global_manager()`, `is_global_admin()`, `can_manage_branch()`, `can_operate_pos_branch()`, and `is_branch_member()` inspect memberships; they do not independently require `profiles.is_active = true` or `employee_records.employment_status = 'active'`.
- `akbms_record_attendance()` authorizes from membership rows and currently does not check the linked employee record/profile status. Its attendance trigger also uses membership role to exempt Owner/Admin/Manager from geofencing.
- `can_operate_pos_branch()` grants POS operation to global Admin, branch managers, or branch employees solely through membership helpers; `akbms_create_pos_transaction()` relies on that helper.
- `is_owner()`, `is_global_manager()`, `is_global_admin()`, `can_manage_branch()`, and `is_branch_member()` are SECURITY DEFINER helpers that read membership rows and do not check `profiles.is_active`.
- `akbms_generate_payroll()` builds the staff set from branch membership rows. Existing payroll item/run read policies also allow employees to read their own historical payroll rows directly; this historical self-read should be an explicit policy decision after deactivation rather than accidentally left open.
- `akbms_apply_employee_assignment()` and `akbms_link_employee_account_atomic()` accept actor UUID parameters and are granted to `service_role` (not `authenticated`). The inspected Edge Function paths verify the caller JWT and derive that UUID from `auth.getUser()`; preserve this boundary and never grant these RPCs to authenticated clients.
- `akbms_is_global_admin(check_user_id)` is also service-role-only, but it checks only the supplied user's global membership and not `profiles.is_active`. Its current invitation Edge Function calls it after verifying the caller JWT. Any future deactivation-aware version should make the helper reject inactive profiles as well.
- The live membership audit found zero users with memberships but no profile row, and zero users with memberships whose profile is inactive. This supports adding a fail-closed active-profile predicate to the role helpers, but the implementation still needs regression coverage for all roles and administrative flows.
- `akbms_assign_employee()` and the legacy `akbms_complete_employee_onboarding()` use `auth.uid()` internally and are granted to `authenticated`; they must be included in regression tests when adding active-account gates or changing onboarding/assignment behavior.
- The membership table's authenticated write policy is Owner-only. The membership read policy is self, global admin, or branch manager for the branch.
- Employee record management/read policies rely on the same role helpers.
- Several operational RLS policies grant direct self-access independent of membership: `attendance_records` SELECT by `employee_user_id = auth.uid()`, `employee_schedules` SELECT by `employee_user_id = auth.uid()`, `payroll_items` SELECT by `employee_user_id = auth.uid()`, `payroll_runs` through the user's payroll item, `profiles` SELECT for self, and `employee_invitations` SELECT for the invited Auth user. These paths need an active-account predicate too; deleting memberships alone is not sufficient to close every self-scoped read.
- Storage policies also allow an authenticated user to read and upload their own `attendance-photos` and upload to their own `employee-ktp` folder without checking `profiles.is_active`. The attendance photo policy additionally permits manager/global-admin reads. These must be reviewed so an old JWT cannot continue self-scoped storage access after deactivation.
- The `profiles` table has no authenticated UPDATE table grant in the inspected ACL (`authenticated=rxtm`), so the profile self-update RLS policy alone does not grant a user the ability to change `is_active` through PostgREST.
- The employee-record trigger prevents ordinary authenticated writes to sensitive identity/resignation fields. The project has an active `akbms-archive-employee` Edge Function (version 3); it is not a SQL RPC, so its implementation must be included in the security review.
- The assignment helper `akbms_apply_employee_assignment` is executable by `service_role`, not by `authenticated`; its caller must be authenticated and authorized in the Edge Function before invoking it.

## Existing archive Edge Function: critical gap

The deployed `akbms-archive-employee` version 3 was inspected read-only. It verifies the caller JWT and allows Owner, global Manager, or the employee's branch Manager to archive a record. It then applies a long Auth ban (`876000h`) and separately updates `employee_records` to `resigned`. Its target check does not explicitly reject a target whose `branch_memberships` include the global `owner` role, so the replacement must reject protected targets before any Auth action.

The deployed `akbms-invite-employee` version 5 was also inspected. It still uses Supabase `inviteUserByEmail` for new accounts and `resetPasswordForEmail` for existing unassigned accounts. The no-email-verification invitation flow requested by the Owner exists in the draft PR #1 implementation, but is not yet deployed to this production project. Do not represent the new flow as live until that PR has passed full staging tests and an explicitly approved deployment.

The function currently does **not**:
- delete the target user's `branch_memberships`;
- set the linked `profiles.is_active = false`;
- perform the Auth ban and database status/membership changes in one transaction;
- explicitly reject a target account that itself has an Owner membership.

Consequences and risks:
- Because role helpers and RLS policies rely on `branch_memberships`, a previously issued JWT may still satisfy database authorization after the Auth ban. The ban prevents future sign-in/token refresh but is not a substitute for removing database memberships.
- If the Auth ban succeeds and the employee-record update fails, the account may be banned while its employee status remains active.
- The function's current caller-role policy is broader than an Owner-only offboarding policy; the final rule must be an explicit product decision and must never allow a manager to disable an Owner.
- The deployed function is active in production; it has not been changed during this audit.

The existing function therefore cannot be treated as complete database access revocation. Until a tested replacement is deployed, do not rely on its success response alone as proof that every database permission has been revoked.

## Design decision

A status flag by itself is not a revocation mechanism. The database-level revocation boundary must combine removal of the target user's `branch_memberships`, status changes, and active-account guards on self-scoped RLS/storage policies. Removing memberships alone is insufficient because several policies grant direct self-access.

The future workflow should be one Owner-authorized, server-side operation, combined with active-account RLS/storage guards and active-profile checks in service-role helper RPCs, that:
1. Derives the actor from a verified JWT in the Edge Function; never trusts a caller-supplied actor UUID.
2. Locks the employee record and linked profile row to prevent concurrent reassignment/deactivation.
3. Refuses to deactivate the Owner account, a global Owner membership, or an employee record that is not linked to the requested Auth user.
4. For an ordinary employee or branch manager, atomically removes all role memberships for that Auth user, sets `profiles.is_active = false`, and sets the employee status to the explicitly selected `inactive` or `resigned` state. A resignation must set `resigned_at` and a bounded optional note.
5. Preserves historical attendance, POS, payroll, schedules, and audit records. It must not delete Auth users, employee records, financial history, or historical branch assignments.
6. Cancels any still-pending invitations for the same employee/contact where safe and prevents a deactivated account from being re-linked without an explicit Owner reactivation flow.
7. Writes an immutable audit event with actor, target employee/user, previous and new status, timestamp, reason, and affected memberships.
8. Handles future schedules explicitly: preserve history and cancel only future unworked schedules, with a test proving no past schedule/attendance is deleted.
9. Uses a separate reactivation operation. Reactivation must require an explicit branch and role, verify the employee record is eligible, set profile active, and restore exactly the approved membership—not silently restore old access.

The Edge Function should also revoke/ban active Auth sessions as an additional layer. The currently deployed function already applies a long Auth ban, but the database membership removal and status update must become atomic and the ban should happen only after the database transaction succeeds (or use a carefully tested compensating workflow). Database authorization must remain safe even if an old JWT is still presented: removed membership rows must cause role helpers and RLS policies to deny access immediately.

## Required follow-up audit before implementation

- Inventory every public SECURITY DEFINER function and every Edge Function that reads or writes `branch_memberships`, `profiles`, or `employee_records`.
- Inspect all RLS policies on operational tables, including attendance, schedules, POS, cash, stock, transfers, expenses, payroll, and reports.
- Verify that no privileged RPC trusts a caller-supplied actor ID without an independently verified server-side identity check.
- Check storage policies for attendance photos and employee KTP documents after membership removal; historical private documents must remain private and accessible only to authorized reviewers.
- Review branch-manager and central-admin semantics separately. This design must not remove global Manager/Admin access by accident.
- Build disposable PostgreSQL integration tests and Supabase staging tests before proposing a migration.

## Acceptance tests for the eventual implementation

- Owner can deactivate an ordinary employee and a branch manager; non-Owner cannot. Manager cannot deactivate Owner, Admin Pusat, or a global role.
- A forged actor UUID passed to any actor-parameter SECURITY DEFINER RPC is rejected at the API boundary; only the verified service-role Edge Function path may invoke the RPC.
- Owner cannot deactivate their own account or remove the final Owner membership.
- A deactivated user with a previously issued JWT cannot use `is_owner()`, `is_global_admin()`, `is_global_manager()`, `can_manage_branch()`, `is_branch_member()`, or `can_operate_pos_branch()` to retain privileges.
- A deactivated user with a previously issued JWT cannot read protected branch data or self-scoped attendance/schedules/profile/invitation data, upload/read private storage objects, create POS transactions, record attendance, manage schedules, or participate in new payroll runs.
- Historical payroll visibility follows an explicit retention policy: either deny it to deactivated users or provide a narrowly scoped former-employee statement route; do not accidentally preserve broad branch or profile access.
- All branch memberships are removed atomically with status changes; injected failures roll back the entire operation.
- Historical sales, cash, stock, attendance, schedules, payroll, and private documents remain intact.
- Future schedule cancellation is bounded and auditable.
- Reactivation restores only the explicitly selected branch and role.
- Duplicate requests are idempotent and concurrent requests cannot leave a half-deactivated account.

## Deployment state cross-check

The five currently listed production Edge Functions are active: `akbms-update-employee-assignment` v7, `akbms-invite-employee` v5, `akbms-archive-employee` v3, `akbms-list-available-accounts` v2, and `akbms-link-employee-account` v7. The audit did not deploy or update any of them. Their active status means existing production behavior remains in effect; draft PR code is not live code.

## Production safety

This document records read-only findings from the live Supabase project. No migration has been applied, no production data has been modified, and no live user has been deactivated. Keep implementation in a draft PR until the full function/policy inventory and staging tests pass.


## Second-pass production policy and function inventory (read-only)

A second read-only query of `pg_policies` returned **52 policies across 39 public tables**, plus **4 policies on `storage.objects`**. The policy definitions show the following direct identity-based paths that need explicit active-account guards in the final design:

- `attendance_records`: self SELECT via `employee_user_id = auth.uid()` (alongside manager/admin access).
- `branch_memberships`: self SELECT via `user_id = auth.uid()`.
- `employee_invitations`: invited-user SELECT via `invited_auth_user_id = auth.uid()`; Owner INSERT binds `invited_by = auth.uid()`.
- `employee_schedules`: self SELECT via `employee_user_id = auth.uid()`.
- `operational_expenses`: INSERT binds `created_by = auth.uid()` and requires branch membership/global-admin scope.
- `payroll_items`: self SELECT via `employee_user_id = auth.uid()`.
- `payroll_runs`: self SELECT indirectly through a payroll item owned by `auth.uid()`.
- `profiles`: self SELECT and self UPDATE are explicitly allowed by `id = auth.uid()`; manager/global role branches are separate.

The four Storage policies are:
- `attendance_photo_insert_own`: INSERT to the user's own `attendance-photos/<uid>/...` folder.
- `attendance_photo_read_own_or_manager`: SELECT for own attendance photo folder, global admins, or managers of the attendance record's branch.
- `employee_ktp_upload_own`: INSERT to the user's own `employee-ktp/<uid>/...` folder.
- `employee_ktp_owner_read`: SELECT by Owner.

The three self-folder rules (attendance photo insert/read and KTP upload) do not themselves check `profiles.is_active`. The manager/admin read branches must remain available to active authorized reviewers, while deactivated users must not retain the self branch. The Owner-only KTP read rule must remain Owner-only and require an active Owner account.

A catalog query found **43 public SECURITY DEFINER functions**. This is a function inventory, not a completed body-by-body authorization review. Relevant high-priority routines confirmed in this pass:
- Role predicates `is_owner()`, `is_global_admin()`, `is_global_manager()`, `is_branch_member()`, `can_manage_branch()`, and `can_operate_pos_branch()` are SECURITY DEFINER and their current definitions authorize from membership rows without checking `profiles.is_active`.
- `akbms_record_attendance(...)` is executable by `authenticated`; its body checks membership/role and the user's photo ownership but does not check `profiles.is_active` or `employee_records.employment_status`.
- `akbms_generate_payroll(...)` is executable by `authenticated`; it checks branch-management authority and builds the staff CTE from `branch_memberships` where role is `employee`, without filtering profile active status or employment status. A former employee whose membership is correctly removed should be excluded, but the function also needs active-profile guards on the actor and staff set.
- `akbms_apply_employee_assignment(...)`, `akbms_link_employee_account_atomic(...)`, and `akbms_is_global_admin(uuid)` are service-role-only in the current ACL; preserve that boundary. The first two accept actor UUID parameters and must only be reached through Edge Functions that derive the actor from a verified JWT.
- Other SECURITY DEFINER functions are granted to `authenticated` or have trigger/cron-only postgres ACLs. Each authenticated-executable function still requires a targeted authorization regression test; the catalog list alone does not establish that every function body is safe.

### Required policy implementation rule

Do not blindly add a broad `auth.uid()` predicate to every policy: several policies intentionally allow active managers/global admins to review branch records, and some tables contain public-to-authenticated reference data. Instead:
1. Introduce one fail-closed active-account predicate for the current user, based on the authoritative `profiles.is_active` row.
2. Apply it to every authenticated operational policy path, including both self and manager/admin branches, while preserving the existing branch/role predicate.
3. For writes, check active status in both `USING` and `WITH CHECK` where applicable, and in the body of SECURITY DEFINER RPCs (RLS is bypassed there).
4. Keep former-employee historical payroll access as a separate, explicit read-only decision rather than leaving the general self-access predicate as an accidental exception.
5. Ensure active-profile validation is applied to service-role helper functions that accept a target user UUID, not just the current user's RLS policies.

This pass did not apply SQL, alter a policy/function, deploy an Edge Function, or change production data. The full 43-function body review and staging tests remain prerequisites to implementation.


## Targeted SECURITY DEFINER body review: additional findings

A targeted body review of high-impact authenticated RPCs found several details that must shape the implementation and tests:

- `akbms_admin_read_overview()` checks for an Owner or Admin Pusat membership directly. It does not check `profiles.is_active`. Removing the target's global membership blocks this path, but an explicit active-profile guard is still required as defense in depth.
- `akbms_get_financial_report(...)` computes Owner/global Manager/branch Manager booleans directly from `branch_memberships`, without checking the actor's profile active status. Add an active-actor check before reading report views; do not rely on Auth ban.
- `akbms_assign_employee(...)` verifies the actor's Owner/Manager memberships directly. It then upserts the target profile with `is_active = true`. It also rejects targets that already have memberships or an `employee_records.auth_user_id` link. The upsert is therefore a possible reactivation path for an inactive/orphan profile that has no current employee link. The future implementation must reject an existing inactive profile in ordinary assignment and require the dedicated Owner reactivation flow.
- `akbms_complete_employee_onboarding(...)` is a SECURITY DEFINER self-onboarding function that sets the caller's profile active. It blocks accounts that already have an employee link or membership, but the new invitation-only onboarding path must replace/revoke the legacy self-onboarding endpoint as planned in PR #1. Its legacy path must not be allowed to reactivate a previously offboarded account.
- `akbms_create_pos_transaction(...)` checks `can_operate_pos_branch(p_branch_id)`; therefore a fail-closed active-profile check in the role helper is necessary, and the RPC should also explicitly reject inactive actors as defense in depth.
- `akbms_finish_cash_session(...)` and `akbms_get_cash_reconciliation(...)` check branch-management/global-admin helper predicates. They inherit the same need for active-profile-aware helpers.
- `akbms_adjust_warehouse_stock(...)` checks Owner/global Manager helper predicates; it also inherits the active-profile requirement.
- `akbms_record_attendance(...)` directly queries membership rows for the caller and must explicitly reject inactive profiles before accepting attendance.
- `akbms_generate_payroll(...)` must check the actor is active and filter its staff set by active profile and active employment status. Removing memberships is necessary but should not be the only safeguard.

### Additional acceptance tests

- An inactive profile cannot be silently set active by `akbms_assign_employee`; it must go through the dedicated Owner reactivation operation.
- A former employee cannot use legacy self-onboarding to restore their own profile or create a new employee record.
- An inactive Owner/Admin/Manager with a still-valid JWT is rejected by the admin overview and financial report RPCs even if a stale membership row is deliberately present in the test fixture.
- An inactive employee cannot submit attendance or participate in payroll even if a stale membership row is deliberately present in the test fixture.
- An inactive actor cannot create POS transactions, close cash sessions, read cash reconciliation, or adjust warehouse stock.
- Active Owner/Admin/Manager behavior remains unchanged for legitimate users.

This is a targeted review of selected high-impact functions, not yet a complete semantic review of all 29 SECURITY DEFINER functions currently executable by `authenticated`. Remaining bodies still require individual review before the final migration is drafted.


### Authenticated SECURITY DEFINER coverage count

A catalog-wide query counted **29 public SECURITY DEFINER functions executable by `authenticated`**. Of these, only 3 function bodies contain a direct reference to `profiles`, 4 contain a direct reference to `employee_records`, and 14 contain the text token `is_active`. These are lexical inventory counts only: the `is_active` token may refer to a branch/product rather than a profile, and absence of a direct `profiles` reference may be safe only when a called authorization helper enforces active status. Since the current role helpers do not check profile active status, the 29-function set must be tested as a whole after the helper is hardened. Do not treat these counts as proof of vulnerability or safety.


### Direct-membership authorization routines identified

Within the 29 authenticated-executable SECURITY DEFINER functions, these routines read `branch_memberships` directly rather than relying solely on the common role helper: `akbms_admin_read_overview`, `akbms_assign_employee`, `akbms_complete_employee_onboarding`, `akbms_create_branch`, `akbms_generate_central_payroll`, `akbms_generate_payroll`, `akbms_get_financial_report`, `akbms_record_attendance`, `akbms_set_central_employee_pay`, and `akbms_set_employee_pay`. Their actor checks must each be reviewed for active-profile enforcement; changing the common role helpers alone will not protect these direct membership queries. Other authenticated routines generally call one or more of the common role helpers, but still require regression tests because they run as SECURITY DEFINER.


## Third-pass review: remaining authenticated SECURITY DEFINER routines

The remaining authenticated-executable functions were inspected in a second SQL batch. Findings relevant to offboarding:

### Routines inheriting role-helper checks

- `akbms_get_branch_direct_use_stock` checks `is_branch_member` or `can_manage_branch`; it becomes fail-closed only after those helpers enforce an active profile.
- `akbms_issue_stock_to_branch`, `akbms_return_stock_to_warehouse`, `akbms_review_operational_expense`, and `akbms_submit_daily_sales` rely on `can_manage_branch`. They require regression tests with inactive Owner/global Manager/branch Manager and a stale membership fixture.
- `akbms_owner_dashboard`, `akbms_owner_workforce_dashboard`, `akbms_set_central_payroll_status`, `akbms_set_employee_pay`, and `akbms_set_payroll_status` rely on `is_owner`; inactive Owner must be denied even if a stale Owner membership exists.
- `akbms_get_cash_reconciliation` checks `is_global_admin` or `can_manage_branch`; both paths must reject inactive profiles.
- `akbms_set_central_employee_pay` uses `is_owner` for actor authorization and then selects a target from memberships. Target selection should also require an active profile and active employment where applicable.
- `can_manage_branch`, `can_operate_pos_branch`, `is_branch_member`, `is_global_admin`, `is_global_manager`, and `is_owner` are the common role-helper boundary. They must return false for null UID, missing profile, or `profiles.is_active=false`.

### Direct-membership and data-scope gaps

- `akbms_set_employee_pay` authorizes the target through a direct `branch_memberships` existence check. It must require target profile active and `employee_records.employment_status='active'`, not just a membership.
- `akbms_set_central_employee_pay` similarly selects Manager/Admin targets from membership rows; require active profile and active employment record before changing pay.
- `akbms_generate_payroll` uses membership rows for its employee set. In addition to active actor enforcement, the staff set must join active profiles and active employee records.
- `akbms_owner_workforce_dashboard` filters `employee_records.employment_status='active'` for its staff count, but does not join `profiles.is_active`; schedules and attendance counts are not filtered to active employee identities. Decide whether the dashboard should count historical attendance/schedule activity (likely yes for audit) while the active-staff metric excludes inactive profiles.
- `akbms_admin_read_overview` includes employee rows regardless of status as a management overview; this may be intentional. Its actor still needs an active-profile guard. Do not hide historical/resigned staff from Owner/Admin oversight unless the product explicitly requires it.
- `akbms_get_financial_report` direct role booleans remain a separate active-actor gap described above.
- `akbms_assign_employee` can upsert a target profile to active. Add an explicit rejection when an existing profile is inactive; reactivation must use the dedicated Owner operation.
- `akbms_complete_employee_onboarding` can create/activate the caller profile. Ensure PR #1's invitation-only onboarding replaces this legacy routine and prevents offboarded Auth users from onboarding again.

### Important nuance

A raw search for `is_active` in a function body is not proof of an active-user check: many routines use it for branches or products. Conversely, functions that call a role helper may be protected after the helper is fixed even if their own body never mentions `profiles`. Final tests must exercise behavior with real JWT role claims and deliberately stale membership rows, not rely on source-text pattern checks.

### Updated test matrix additions

- Every one of the 29 authenticated-executable SECURITY DEFINER routines is invoked by an inactive actor with a stale role/membership fixture where applicable; every call must reject or return no privileged data.
- Target pay-setting RPCs reject inactive target profiles and non-active employee records.
- Payroll generation excludes inactive profiles and non-active employment records but preserves previously generated payroll/history.
- Owner workforce dashboard's active-staff count excludes inactive profiles; historical attendance/schedule reporting behavior is documented and tested.
- Owner/Admin overview may still display former employees for audit/administration, but an inactive Owner/Admin caller is denied.
- No normal employee assignment/onboarding RPC may reactivate an offboarded profile.

This third pass completes source inspection of the remaining authenticated-executable SECURITY DEFINER function bodies at a targeted level. It does not replace executable integration tests, full RLS/Storage role tests, or review of every non-SECURITY-DEFINER RPC and Edge Function.


## Fourth-pass RLS and Storage policy review

The full 52-policy listing was reviewed. Most operational data policies route through the common role helpers and will be protected if those helpers fail closed on active profiles. The remaining direct paths and authenticated reference-data exceptions are explicitly called out below.

### Direct identity-based RLS paths requiring explicit active-account condition

- `attendance_records.attendance_read`: self SELECT branch uses `employee_user_id = auth.uid()`; preserve manager/admin visibility but require the caller's profile active for every branch.
- `branch_memberships.membership_read`: self SELECT branch uses `user_id = auth.uid()`; add active-account gating. Owner/admin/manager access remains role-helper gated.
- `employee_invitations.employee_invitations_owner_admin_read`: invited-user branch uses `invited_auth_user_id = auth.uid()`; decide whether a deactivated invitee should retain invitation metadata (recommended: deny after deactivation, preserve the invitation record for Owner/Admin).
- `employee_schedules.schedule_read`: self SELECT branch uses `employee_user_id = auth.uid()`; require active caller for self access while preserving authorized manager/admin review.
- `payroll_items.payroll_items_select_scope`: self SELECT branch uses `employee_user_id = auth.uid()`. Historical payroll should remain in the database; self-service read after offboarding is a policy decision. Recommended default: former employee loses application access, Owner/Admin retain historical oversight.
- `payroll_runs.payroll_runs_select_scope`: indirect self branch through `payroll_items.employee_user_id = auth.uid()`; apply the same explicit former-employee decision.
- `profiles.profile_read_self_or_admin`: self SELECT branch uses `id = auth.uid()`; block inactive self access while preserving active Owner/Admin/manager review.
- `profiles.profile_update_self_or_manager`: self UPDATE branch uses `id = auth.uid()`; the current catalog audit found no authenticated table UPDATE privilege for `profiles`, but the policy should still be made active-account aware if the privilege is ever granted. Do not grant that privilege as part of offboarding.
- `operational_expenses.operational_expenses_employee_insert`: actor is bound to `created_by = auth.uid()` and branch membership/global-admin scope; helper changes should reject inactive callers. The write policy should also include an explicit active-account condition for defense in depth.

### Authenticated reference-data policies with `USING (true)`

These three policies intentionally expose reference/catalog data to any authenticated role today:
- `material_revenue_benchmarks.material_benchmarks_read_authenticated`
- `product_recipes.recipes_read_authenticated`
- `products.products_read_authenticated`
- `pos_addon_ingredients.pos_addon_ingredients_read_authenticated`

There are four, not three, such policies. Decide explicitly whether a deactivated user should still read reference data. Recommended default for consistent account revocation: require active authenticated profile on all four. This changes no data visibility for active users.

### Other policies

- The remaining branch-scoped read/write policies call `is_branch_member`, `is_global_admin`, `is_global_manager`, `is_owner`, or `can_manage_branch`; make those helpers active-profile-aware and regression-test each policy's legitimate role behavior.
- `employee_records` read/manage policies use global or branch helper functions; after deactivation the target's memberships are removed, and the caller must be active.
- `employee_schedules.schedule_manager_write` checks manager helper plus target membership. Keep the target membership requirement; additionally require target profile and employee record active before scheduling future shifts.
- `branch_memberships.membership_owner_write` uses `is_owner()`; it will reject inactive actors after helper hardening. Add explicit protection against removing or downgrading the last active Owner in the dedicated offboarding RPC, not by relying on the general policy.

### Storage policy requirements

The full `storage.objects` policy listing confirms:
- Attendance photo INSERT is authorized only by matching the first folder segment to `auth.uid()`; add active-profile check.
- Attendance photo SELECT allows own folder, global admin, or branch manager of the related attendance row. Add active-profile gating to the caller while preserving active reviewer access.
- KTP INSERT allows the caller's own folder; add active-profile check so an offboarded account cannot continue uploading private identity documents.
- KTP SELECT uses `is_owner()`; it will be active-profile-aware after helper hardening. Keep KTP private and Owner-only.

Do not delete KTP or attendance objects during offboarding. Preserve them for records/audit; only remove the former employee's ability to access their own storage path.

### Historical payroll policy decision

The current self policies permit a former employee to read historical payroll indefinitely if their Auth session remains valid. The recommended product/security default is to revoke former employee self-access after offboarding, while preserving all payroll rows and allowing active Owner/Admin and authorized managers to view historical payroll for legitimate administration. If the business requires former staff to access payslips after leaving, implement a separate narrow, time-bounded or document-only channel; do not leave broad table self-SELECT as an accidental exception.

### Acceptance tests added

- A deactivated user with a still-valid JWT cannot SELECT their own attendance, schedule, profile, membership, invitation, payroll item/run, or upload/read their own attendance/KTP folder.
- An active Owner/Admin/authorized branch manager retains the intended management view of historical records and private attendance evidence.
- A deactivated Owner cannot use Storage KTP read or any Owner-only policy even if a stale Owner membership is present.
- Deactivated users cannot read the four authenticated reference-data tables if the active-account default is adopted; active users retain access.
- Former employee payroll data remains present and visible to active authorized management; no row deletion or cascading cleanup occurs.


## Fifth-pass schema, trigger, and retention review

### Profile deletion is prohibited for offboarding

The current foreign-key catalog shows:
- `branch_memberships.user_id -> profiles.id` uses `ON DELETE CASCADE`.
- `attendance_records.employee_user_id -> profiles.id` uses `ON DELETE CASCADE`.
- `employee_schedules.employee_user_id -> profiles.id` uses `ON DELETE CASCADE`.
- `payroll_items.employee_user_id -> profiles.id` uses `ON DELETE RESTRICT`.
- `employee_records.auth_user_id -> auth.users.id` uses `ON DELETE SET NULL`.

Therefore, deleting a `profiles` row would erase membership, attendance, and schedule history, while likely failing if payroll items exist. Offboarding must **retain the profile row** and set `profiles.is_active=false`. Remove only branch membership rows as part of the atomic database operation. Do not delete the Auth user as a data-cleanup shortcut; ban/revoke sessions after the database gate is committed.

### Employee record trigger boundary

The existing `akbms_guard_employee_record_sensitive_fields()` trigger blocks direct authenticated writes to linked Auth identity, resignation fields, and sensitive status transitions. Controlled database workflows run as postgres and Edge Functions use service role. The new offboarding RPC must be a tightly scoped SECURITY DEFINER function with a fixed search_path and explicit authorization; do not weaken or disable this trigger. The existing trigger does not itself establish Owner-only authorization for a new SECURITY DEFINER workflow.

### No existing audit-log table found

A read-only schema search found no existing public audit/access-log/activity table. The offboarding feature therefore needs a dedicated append-only audit table. Proposed minimum fields:
- generated UUID primary key and server timestamp;
- actor Auth user UUID (Owner performing the action);
- target employee record UUID and target Auth user UUID;
- action enum/text limited to `offboard` and `reactivate`;
- reason (bounded length; avoid storing sensitive personal/medical details);
- branch/role snapshot as JSONB for traceability;
- operation/request correlation UUID for idempotency and support investigations.

Only the controlled server-side RPC should INSERT audit events. No authenticated UPDATE/DELETE privileges or policies should be granted. Active Owner may read audit events through a dedicated, scoped RPC; do not expose the full audit table to all employees. Consider retention and backup requirements before production rollout.

### Safe atomic offboarding transaction design

1. Verify `auth.uid()` exists and the actor has an active profile and active Owner membership. Do not accept an arbitrary actor UUID from a client.
2. Lock the target employee row and profile row (`FOR UPDATE`) to serialize concurrent offboarding/reactivation.
3. Resolve the target Auth user from `employee_records.auth_user_id`; reject unlinked records unless a separate record-only termination workflow is designed.
4. Reject any target that holds an Owner membership. Also reject removal of the final active Owner. Use a transaction-scoped advisory lock around the Owner-count/last-Owner check so two concurrent Owner offboarding operations cannot both pass.
5. Update the employee record to `resigned` (or another explicitly selected terminal status), set `resigned_at`, bounded `resignation_note`, and `updated_at`.
6. Set `profiles.is_active=false`.
7. Remove all `branch_memberships` for the target user.
8. Revoke pending invitations bound to that Auth user, without deleting invitation history. Preserve employee record, profile, schedules, attendance, KTP, payroll, POS attribution, cash/stock history.
9. Insert the immutable audit row in the same transaction.
10. Commit. Only after successful commit, ban/revoke the Auth session through the verified Edge Function. If Auth ban fails, the database active-profile checks must already deny all application access; return a clear partial-success state and allow a safe retry of the ban step.

### Reactivation must be a distinct operation

- Owner-only server-side workflow; actor and target rows locked.
- Require an explicit branch and role, validate branch active, validate employee record and identity.
- Reactivate profile, employee status, and only the explicitly selected membership in one transaction; write an audit event.
- Do not restore all old memberships automatically.
- Only after the DB transaction commits should Auth ban be lifted or the user be allowed to establish a new session.
- Normal `akbms_assign_employee` and onboarding must reject inactive profiles instead of silently setting them active.

### New schema acceptance tests

- Deleting a profile is never part of offboarding and would be detected as destructive by tests.
- Offboarding retains profile, employee record, historical schedules, attendance, payroll items/runs, POS, cash, stock, and private storage objects.
- Only memberships are removed; historical role/branch snapshot is recorded in audit log.
- Concurrent attempts to offboard the last two Owners cannot leave the system with zero active Owners.
- Target Owner, last active Owner, missing profile, unlinked employee, and invalid status all fail closed.
- Database commit succeeds before Auth ban is attempted; retrying Auth ban is idempotent and does not duplicate offboarding audit events.
- Audit events cannot be updated or deleted by authenticated users or service-facing app clients.


## Sixth-pass live Edge Function and Data Master review

This pass inspected the currently deployed Edge Function source (read-only), the current default-branch Data Master page, the invitation registration page, the atomic assignment RPC definitions, and a fresh aggregate production snapshot. No production writes or deployments were performed.

### Deployed archive function: unsafe two-step offboarding

The active `akbms-archive-employee` v3 implementation currently:
- Verifies the caller's Auth JWT with `auth.getUser()`.
- Determines Owner, global Manager, and branch Manager from `branch_memberships` only; it does not require `profiles.is_active=true`.
- Allows a branch Manager of the employee record's current `branch_id` to archive the employee, in addition to Owner/global Manager. This conflicts with the recommended Owner-only offboarding policy and needs a deliberate business decision before replacement.
- Bans the Auth user first using a long `ban_duration`, then updates `employee_records` in a separate PostgREST request.
- Does not set `profiles.is_active=false`, remove any `branch_memberships`, revoke pending invitations, or create an audit event.
- Can therefore leave a banned user with database memberships and active profile state; if the status update fails after the Auth ban, the two systems diverge. A banned user may also have a still-valid JWT until token/session enforcement and database policy gates independently deny access.

The replacement must be a verified Edge Function calling a single Owner-authorized SECURITY DEFINER transaction for database offboarding, then performing Auth ban/session revocation only after the transaction commits. It must return a distinct partial-success result if the DB transaction committed but Auth ban failed, and allow safe retry without repeating the database transition.

### Current Data Master UI and registration route

- The default-branch `AKBMS_Data_Master.html` contains no reference to `akbms-archive-employee` and no archive/offboard action. The deployed archive Edge Function appears disconnected from this current page.
- The default-branch edit form still allows the employment-status control to be displayed for linked accounts and submits a direct PostgREST update to `employee_records`. The sensitive-field trigger is expected to block protected linked-account status changes; the UI should not present an action that is guaranteed to fail.
- The draft PR #3 version of Data Master already improves this: linked-account email/status/branch controls are read-only/disabled and employee master changes go through `akbms_update_employee_master`. This change is not live until the PR is reviewed, merged, and safely deployed.
- The default-branch `AKBMS_Daftar_Karyawan.html` still implements public self-signup, asks the employee to confirm email, and calls legacy `akbms_complete_employee_onboarding`. This does not match the Owner's latest preference of no email verification. PR #1's invitation-bound flow is still draft; deployed `akbms-invite-employee` v5 remains the old email invitation/reset flow. Do not claim the new flow is live.
- The current assignment and link Edge Functions verify the caller JWT and derive actor UUID from `auth.getUser()`, then call service-role-only RPCs. Preserve this boundary: never grant those actor-UUID SECURITY DEFINER RPCs to `authenticated` or trust a client-supplied actor ID.

### Assignment/onboarding RPC findings

Read-only inspection of current function definitions found:
- `akbms_apply_employee_assignment` checks actor role membership but does not check actor profile active state. It rejects non-active employee records and Owner targets, but should also require the target's linked profile to exist and be active. It is service-role-only and its Edge Function caller supplies the authenticated actor ID.
- `akbms_link_employee_account_atomic` checks Owner membership but not actor profile active state. It upserts a target profile's name without explicitly requiring that any pre-existing profile be active; it should fail closed for inactive profiles rather than silently treating account linking as reactivation.
- `akbms_assign_employee` checks actor role membership without an active-profile check and uses `INSERT ... ON CONFLICT ... SET is_active=true`. That is an implicit profile reactivation path. Keep this legacy RPC unavailable to ordinary flows or harden it to reject inactive profiles; only the dedicated Owner reactivation transaction may reactivate.
- `akbms_complete_employee_onboarding` checks for an existing employee record or membership before creating/upserting the profile. It should explicitly reject `profiles.is_active=false` and should be superseded by PR #1's invitation-bound one-time onboarding flow. Never let a former employee self-onboard to reactivate.
- `akbms_is_global_admin(check_user_id)` still tests only global Owner/Admin membership and must also require an active profile. Keep it service-role-only if it is used as an internal Edge Function authorization helper.
- Edge Functions `akbms-update-employee-assignment` v7 and `akbms-link-employee-account` v7 are active and retain JWT verification. Their caller identity derivation is sound, but active-profile checks belong in the RPC and relevant authorization helpers as defense in depth.

### Live production aggregate snapshot

The latest read-only aggregate query returned:
- Exactly **1 global Owner membership**, and that Owner profile is active.
- **0 inactive profiles**, **0 inactive employee records**, and **0 resigned employee records**.
- **0 inactive profiles with branch memberships** and **0 active employee records linked to inactive profiles**.
- **1 active employee record not yet linked to an Auth account**.

This means there is currently only one Owner account in the database. The offboarding workflow must categorically refuse to offboard that Owner; a last-Owner check is still required for future multi-Owner operation and concurrency. Do not test offboarding against the live Owner account.

### Updated release blockers

Before enabling offboarding in production:
1. Build and test the atomic Owner-only offboarding/reactivation RPCs in an isolated Supabase staging project.
2. Add active-profile checks to all common role helpers, direct-membership SECDEF functions, invitation/assignment/onboarding functions, direct identity RLS paths, and Storage policies as scoped in earlier passes.
3. Resolve the role policy explicitly: recommended initial policy is Owner-only offboarding; branch managers may request/flag a resignation but cannot revoke account access themselves.
4. Replace the legacy archive Edge Function with the verified transaction-first workflow and remove/disable the old path only in a controlled deployment.
5. Add an explicit Owner-facing archive/reactivation UI with confirmation, reason, target identity, and clear partial-success/retry handling. Do not expose reactivation as a normal assignment edit.
6. Merge/deploy PR #3 before relying on its linked-account edit protections; merge/deploy PR #1 only after the full invitation-bound no-email-verification flow passes staging end-to-end tests.
7. Preserve all historical records and private objects. Do not delete profiles, Auth users, attendance, schedules, payroll, POS, cash, stock, or KTP evidence.



## Seventh-pass session revocation and Supabase Security Advisor review

This pass checked current Supabase session documentation, the project's live Security Advisor output, and the live RLS definitions for the critical identity tables. It was read-only.

### Auth session revocation is not the same as immediate JWT invalidation

Supabase documents that:
- A session has an access-token JWT and a refresh token.
- The JWT contains a `session_id` claim corresponding to `auth.sessions.id`.
- Access tokens are short-lived but remain self-contained JWTs; removing/revoking a refresh session does not automatically make every already-issued JWT disappear from every verifier.
- For stronger guarantees after sign-out/revocation, sensitive operations can validate that the JWT's `session_id` still exists in `auth.sessions`.

Therefore the offboarding sequence must not promise instant global JWT invalidation merely because the Auth user is banned or refresh sessions are revoked. The database-side active-profile and membership gates are the primary immediate authorization barrier. For high-risk operations (POS writes, attendance writes, payroll, stock adjustments, assignment, invitation administration, and private document access), consider a shared `akbms_session_is_active()` check that validates both the active profile and the JWT session row. Test this with actual signed JWTs, including expired/missing session rows, before adopting it broadly.

The product should keep access-token expiry within the supported secure range and avoid extremely short values that cause refresh/network instability. Supabase's current session guide describes 1 hour as the usual default and advises against values below 5 minutes for most apps. Do not change production Auth settings as part of this audit.

### Live Security Advisor finding

The live Supabase Security Advisor reports **29 authenticated-executable SECURITY DEFINER functions** as a warning. The warning is a useful inventory signal, not proof that all 29 functions are exploitable or that all should be revoked: many are intentional application RPC endpoints. The correct remediation is function-by-function:
- Keep intentionally callable application RPCs only when they authenticate the actor internally, fail closed for inactive profiles, validate branch/role/target scope, and have a deliberate EXECUTE grant.
- Keep internal actor-ID RPCs service-role-only and reachable only through Edge Functions that validate the bearer token with `auth.getUser()` and derive the actor ID server-side.
- Revoke EXECUTE from `PUBLIC`/anon for every function that is not intended as an API endpoint; explicitly grant only the intended role.
- Ensure every SECURITY DEFINER function uses a fixed safe `search_path`, and do not assume RLS applies inside it.
- Re-run Security Advisor after changes and review each remaining warning against an explicit allowlist and test.

The warning inventory includes business RPCs such as POS, cash, payroll, attendance, reporting, employee assignment/onboarding, and stock operations. Do not bulk-revoke all 29: doing so could break core operations. Instead add a version-controlled RPC authorization inventory listing function signature, intended caller roles, active-profile enforcement, branch scope, and grant target.

### Critical live RLS definitions reconfirmed

The live policy definitions still include direct self-identity branches:
- Attendance SELECT permits `employee_user_id = auth.uid()`.
- Membership SELECT permits `user_id = auth.uid()`.
- Invitation SELECT permits `invited_auth_user_id = auth.uid()`.
- Schedule SELECT permits `employee_user_id = auth.uid()`.
- Payroll item SELECT permits `employee_user_id = auth.uid()`.
- Payroll run SELECT permits access through an owned payroll item.
- Profile SELECT permits `id = auth.uid()`.
These must be made active-profile-aware, with an explicit decision that offboarded users lose broad self-service access while active authorized management retains historical oversight. The current policies do not yet express that distinction directly.

### Additional acceptance criteria

- An offboarded user's still-unexpired JWT is denied by database profile/membership gates immediately after the offboarding transaction commits.
- High-risk RPCs additionally reject a missing/revoked `session_id` when strict session validation is enabled.
- Auth ban/session revocation happens only after DB commit; retrying the Auth step is idempotent.
- A failure in Auth revocation does not restore or retain application privileges because the database profile/membership gates already deny access.
- All 29 Security Advisor findings are individually classified as intentional application RPC or internal function; no blind mass-revoke.
- RLS self-read policies and Storage own-folder policies reject inactive profiles, while authorized active management retains historical access.
- Security Advisor is re-run after the eventual staging migration and the resulting remaining warnings are documented.

Supabase documentation reviewed: https://supabase.com/docs/guides/auth/sessions and https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable.


## Eighth-pass live authorization-helper and Storage policy verification

A fresh read-only query fetched the exact live definitions and grants for the six shared role helpers, plus all four Storage object policies.

### Shared role helpers

The following six helpers are `SECURITY DEFINER`, executable by `authenticated`, and not executable by `anon` in the current production grant state:
- `is_owner()`
- `is_global_admin()`
- `is_global_manager()`
- `can_manage_branch(target_branch)`
- `is_branch_member(target_branch)`
- `can_operate_pos_branch(target_branch)`

All six currently derive authorization from `branch_memberships` and none checks that the caller has an existing `profiles` row with `is_active=true`. The first three are direct membership checks; the remaining helpers delegate to those or query membership directly. This is the highest-leverage remediation point because many RLS policies and business RPCs depend on these helpers.

Recommended implementation contract for every helper:
- Return `false` when `auth.uid()` is null.
- Return `false` when no matching profile exists or `profiles.is_active IS NOT TRUE`.
- Only then evaluate the existing role/membership rules.
- Preserve the current role semantics for active users, including global Owner/Admin/Manager and branch-level Manager/Employee scope.
- Keep fixed `search_path`; preserve `anon` denial and explicit intended `authenticated` grants.
- Add direct-function tests for null UID, missing profile, inactive profile with stale membership, active profile with valid role, and active profile with unrelated role.

Important: these helpers being SECURITY DEFINER and executable by authenticated is intentional for RLS and RPC authorization. Do not blindly revoke them; harden their implementation and keep their grants deliberate.

### Storage policies: exact live state

The four live Storage policies remain:
- `attendance_photo_insert_own`: permits own attendance folder upload solely by matching the first folder segment to `auth.uid()`; it has no active-profile check.
- `attendance_photo_read_own_or_manager`: permits own folder, global Admin, or manager of the attendance branch; the own-folder branch has no active-profile check.
- `employee_ktp_upload_own`: permits upload to own KTP folder solely by matching the first folder segment to `auth.uid()`; it has no active-profile check.
- `employee_ktp_owner_read`: relies on `is_owner()`; it becomes active-profile-aware when `is_owner()` is hardened.

Update own-folder insert/read predicates to require the caller's active profile. Preserve reviewer access for active Owner/Admin/authorized branch managers through the hardened helpers. Keep both buckets private and retain all stored objects through offboarding.

### Implementation caution

Changing shared helpers affects a wide policy/RPC surface. Build a regression suite before rollout that tests all four roles (Owner, Admin Pusat, Manager Cabang, Employee), inactive and missing profiles, stale memberships, null auth UID, cross-branch access, Storage own-folder operations, and management access to historical data. Do not use production data or the only live Owner account as a destructive test fixture.


## Ninth-pass authorization matrix and regression-test plan

This section converts the audit findings into an explicit testable contract. It is still documentation only; it does not change production SQL, policies, Edge Functions, users, sessions, or data.

### Active-account gate: single invariant

For every application authorization decision, the effective actor must satisfy all of the following before role/branch checks are evaluated:

1. `auth.uid()` is non-null.
2. A `profiles` row exists for that exact Auth UUID.
3. `profiles.is_active IS TRUE`.
4. For employee-only workflows, the linked `employee_records` row is active and belongs to that Auth UUID.
5. For high-risk writes where strict session validation is enabled, the JWT `session_id` must still identify an active row in `auth.sessions`.

A missing profile is not an implicit active account. NULL must fail closed. The profile gate must not itself grant a role; it only permits evaluation of the existing role/branch rules.

### Role and branch authorization regression matrix

The following is the minimum compatibility contract to test before changing the six shared helpers. It describes the existing product intent, not a proposal to expand any role's privileges.

| Actor | Own profile and permitted self-service | Branch-scoped management | Global/central access |
|---|---|---|---|
| Owner | Own account only; all owner workflows remain available while active | All branches | Full control |
| Admin Pusat | Own account only | Only explicitly granted central operational actions; no employee placement/schedule/attendance/stock/distribution management unless a separately authorized workflow says so | Global monitoring/read access; retain current overview/report scope |
| Manager Cabang | Own account only | Managed branch(es) only; may manage branch operations and add outlets only through the existing authorized flow | No automatic global access |
| Karyawan/Kasir | Own account, own attendance/schedule/payroll views while active, and POS at assigned placement under current POS/geofence rules | No branch administration | No global access |

Important preservation rules:
- An active Admin Pusat must not lose the existing global monitoring/report access merely because its operational write permissions are narrower.
- A Manager Cabang must not gain access to another branch by passing a different branch UUID.
- An employee must not gain branch-wide read access from having one membership.
- Inactive or missing-profile actors must fail every row above, even if stale `branch_memberships` rows or an unexpired JWT remain.
- A helper returning true for an active actor is not sufficient proof that a particular RPC is safe; each RPC must still validate its own action, target, and branch scope.

### Six shared helper test matrix

Run each test directly against each helper with isolated fixtures. For helpers accepting a branch argument, repeat the relevant cases with the actor's assigned branch, a different branch, an inactive branch, and a nonexistent branch.

| Fixture | `is_owner` | `is_global_admin` | `is_global_manager` | `can_manage_branch` | `is_branch_member` | `can_operate_pos_branch` |
|---|---:|---:|---:|---:|---:|---:|
| NULL Auth UID | false | false | false | false | false | false |
| Auth UID, no profile | false | false | false | false | false | false |
| Inactive profile + stale Owner membership | false | false | false | false | false | false |
| Inactive profile + stale branch employee membership | false | false | false | false | false | false |
| Active Owner | true | preserve current Owner semantics | preserve current Owner semantics | true for active branches | true under current global semantics | true |
| Active Admin Pusat | false | true | false | preserve current existing semantics (expected no branch management unless current helper grants it) | preserve current global-admin read semantics | true only where current POS helper grants central admin |
| Active global Manager | false | false | true | true for active branches under current semantics | preserve current global-manager semantics | true for manageable branches |
| Active branch Manager, assigned branch | false | false | false | true | true | true |
| Active branch Manager, unrelated branch | false | false | false | false | false unless another explicit membership | false |
| Active employee, assigned branch | false | false | false | false | true | true |
| Active employee, unrelated branch | false | false | false | false | false | false |

Before implementation, compare every expected cell marked "preserve current semantics" to the exact live function body and current product role rules. If they differ, record the discrepancy and obtain a product decision rather than silently changing role behavior. Test both positive and negative results, and verify EXECUTE grants remain authenticated-only where intended, with anon denied.

### RPC authorization inventory format

For all 43 public SECURITY DEFINER functions, create a version-controlled inventory with one row per exact function signature and these columns:

- Exact schema-qualified signature and return type.
- SECURITY DEFINER / SECURITY INVOKER and fixed `search_path` status.
- Intended caller: anon, authenticated Owner, Admin Pusat, Manager Cabang, employee, service_role, trigger/cron only.
- Whether the function reads or writes operational, financial, identity, or private-document data.
- Actor identity source (`auth.uid()`, verified Edge Function-derived actor, service_role system context, or none).
- Active-profile check: actor and, where applicable, target/staff set.
- Branch/target validation and cross-branch negative test.
- EXECUTE grants to PUBLIC, anon, authenticated, service_role.
- RLS bypass implications and explicit internal authorization checks.
- Test identifier and pass/fail status.

Classification rules:
- An application RPC callable by authenticated must derive the actor from `auth.uid()`, check active profile, validate role/branch/target, and have an explicit intended grant.
- A service-role-only RPC with an actor UUID parameter must remain unavailable to authenticated/anon and only be invoked by an Edge Function that verifies the bearer JWT and derives the actor UUID server-side.
- Trigger/cron-only functions must not accidentally become callable API endpoints.
- Remove PUBLIC/anon EXECUTE only where not required; do not mass-revoke the 29 advisor-flagged functions.
- Every SECURITY DEFINER function must have a fixed safe search path and schema-qualified object references where practical.

### RLS and Storage test matrix

For each affected table/policy, test with an active Owner, active Admin Pusat, active Manager Cabang in-scope, active Manager Cabang out-of-scope, active employee, inactive user with stale membership, and a user whose profile row is missing.

At minimum include:
- Direct self SELECT paths: `profiles`, `branch_memberships`, `attendance_records`, `employee_schedules`, `employee_invitations`, `payroll_items`, and `payroll_runs`.
- Operational writes: POS, attendance, expenses, stock, transfers, cash sessions, schedules, employee assignment, payroll generation and pay changes.
- Reference data: preserve active authenticated read behavior only where intentionally public to authenticated users; inactive users must not use it as an application session.
- Storage: own-folder attendance-photo INSERT and SELECT, KTP own-folder INSERT, Owner KTP SELECT, manager/admin attendance-photo review, wrong-UID folder, and inactive actor with an otherwise matching folder path.
- Historical records: active authorized management retains branch history; deactivated users do not retain broad self-service access. If former-employee payroll statements are required, expose a separate narrowly scoped read-only path with no access to other employee or branch data.

### Offboarding/reactivation state-transition tests

Use disposable Auth users and isolated branches only. Never use the one live Owner as a fixture.

- Offboard ordinary employee: profile inactive, employee status resigned/inactive, all memberships removed, pending invitations revoked, audit event inserted once.
- Offboard branch manager: same database transition; no other employee or branch records altered.
- Attempt by Manager Cabang, Admin Pusat, employee, anon, missing-profile actor, or inactive Owner: rejected.
- Attempt to offboard any Owner, including the only/final Owner: always rejected.
- Concurrent offboard requests for the same target: one logical transition and one audit event; retries return the already-completed state.
- Inject failure before transaction commit: all database changes roll back.
- Inject Auth ban/session-revocation failure after commit: database authorization remains denied; response reports partial completion and retry only repeats the Auth step.
- Reactivation: explicit active branch and role required; only that membership is restored; old memberships are not restored implicitly.
- Normal assignment/onboarding/linking cannot reactivate an inactive profile.
- Historical attendance, schedules, payroll, POS, cash, stock, employee record, profile, and private Storage objects remain present.
- Future unworked schedules follow the explicit cancellation rule; past schedules and attendance remain unchanged.

### Safe validation sequence and release gate

1. Freeze the exact production schema/function/policy/grant snapshot into version-controlled review artifacts (no secrets or personal data).
2. Finish the 43-function signature/grant inventory and map every authenticated callable RPC to one or more tests.
3. Build disposable PostgreSQL tests for pure SQL transaction logic and Supabase staging tests for Auth JWT/session claims, RLS, Storage, Edge Functions, and browser UI.
4. Verify all four roles on at least two branches, including cross-branch denials and existing active workflows.
5. Test PR #1 invitation registration, PR #2 POS retry/cash concurrency, PR #3 schedule/profile changes, and PR #4 admin overview together with the access gates; test integration rather than only isolated PR checks.
6. Run Security Advisor again and classify each remaining SECURITY DEFINER warning against the reviewed inventory.
7. Obtain explicit Owner approval for the exact migration and Edge Function deployment plan. Apply to staging first; production remains unchanged until separately approved.

**Current release decision:** no production migration or deployment is authorized by this audit. The live project still has one Owner account, so no destructive offboarding test may run against production. The five draft PRs remain unmerged; their code is not live.


## Tenth-pass live SECURITY DEFINER catalog and privilege snapshot

A fresh read-only catalog query against the production project enumerated all public SECURITY DEFINER functions, exact signatures, effective EXECUTE access, function-level configuration, trigger attachments, and the relevant pg_cron job. No schema, privilege, function, job, or application data was changed.

### Verified counts and effective grants

| Catalog result | Count / state |
|---|---:|
| Public SECURITY DEFINER functions | 43 |
| Executable by `authenticated` | 29 |
| Executable by `service_role` | 3 |
| Not executable by anon/authenticated/service_role (internal/trigger/cron class) | 11 |
| Effective EXECUTE inherited from PUBLIC | 0 |
| Functions without a function-level `search_path` setting | 0 |
| SECURITY DEFINER functions attached to non-internal table triggers | 9 |
| PUBLIC / anon / authenticated / service_role can CREATE in schema public | No |

The 29 authenticated-callable functions match the previously observed Security Advisor warning count. The warning therefore corresponds to a real, intentional-or-not API surface of 29 functions; it is not a reason to revoke all 29. Every one needs a recorded caller-role decision and a body-level test.

### Exact function inventory by effective caller class

**Authenticated API (29):**
- `akbms_adjust_warehouse_stock(uuid,text,numeric,text)`
- `akbms_admin_read_overview()`
- `akbms_assign_employee(uuid,text,text,uuid,text)`
- `akbms_complete_employee_onboarding(text,text,text)`
- `akbms_create_branch(text,text,text,double precision,double precision,integer,boolean,boolean)`
- `akbms_create_pos_transaction(uuid,date,text,jsonb,text)`
- `akbms_finish_cash_session(uuid,numeric,text,text)`
- `akbms_generate_central_payroll(date,date,text)`
- `akbms_generate_payroll(uuid,date,date,text)`
- `akbms_get_branch_direct_use_stock(uuid)`
- `akbms_get_cash_reconciliation(uuid)`
- `akbms_get_financial_report(date,date,uuid)`
- `akbms_issue_stock_to_branch(uuid,jsonb,text)`
- `akbms_owner_dashboard(date,date)`
- `akbms_owner_workforce_dashboard(date)`
- `akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid)`
- `akbms_return_stock_to_warehouse(uuid,jsonb,text)`
- `akbms_review_operational_expense(uuid,text,text)`
- `akbms_set_central_employee_pay(uuid,numeric,numeric,date)`
- `akbms_set_central_payroll_status(uuid,text,text)`
- `akbms_set_employee_pay(uuid,uuid,numeric,numeric,date)`
- `akbms_set_payroll_status(uuid,text,text)`
- `akbms_submit_daily_sales(uuid,date,jsonb,jsonb,text)`
- `can_manage_branch(uuid)`
- `can_operate_pos_branch(uuid)`
- `is_branch_member(uuid)`
- `is_global_admin()`
- `is_global_manager()`
- `is_owner()`

**Service-role-only internal API (3):**
- `akbms_apply_employee_assignment(uuid,uuid,uuid,text)`
- `akbms_is_global_admin(uuid)`
- `akbms_link_employee_account_atomic(uuid,uuid,uuid,uuid,text)`

These three must remain unavailable to anon/authenticated. The two actor-UUID RPCs must continue to be called only by verified Edge Functions deriving actor identity from the JWT, never from a client-supplied actor field.

**No effective EXECUTE for anon, authenticated, or service_role (11):**
- `akbms_allocate_direct_use_fifo()`
- `akbms_auto_open_daily_cash_sessions()`
- `akbms_log_product_recipe_change()`
- `akbms_pos_addon_rollup()`
- `akbms_pos_addon_snapshot_cogs()`
- `akbms_pos_rollup()`
- `akbms_pos_snapshot_cogs()`
- `akbms_record_stock_movement(uuid,uuid,text,numeric,text)`
- `akbms_rollup_daily_sales_cogs()`
- `akbms_snapshot_item_cogs()`
- `enforce_attendance_geofence()`

Do not label all 11 as triggers without evidence. Nine are confirmed attached to table triggers (listed below); `akbms_auto_open_daily_cash_sessions()` is invoked by the active cron job; `akbms_record_stock_movement(...)` has no direct trigger attachment in the current catalog result and requires a call-site/dependency trace before final classification.

### Confirmed trigger bindings

Nine SECURITY DEFINER functions are attached to these table triggers:
- `akbms_allocate_direct_use_fifo()` → `pos_transaction_ingredient_usage`
- `akbms_log_product_recipe_change()` → `product_recipes`
- `akbms_pos_addon_rollup()` → `pos_transaction_item_addons`
- `akbms_pos_addon_snapshot_cogs()` → `pos_transaction_item_addons`
- `akbms_pos_rollup()` → `pos_transaction_items`
- `akbms_pos_snapshot_cogs()` → `pos_transaction_items`
- `akbms_rollup_daily_sales_cogs()` → `daily_sales_items`
- `akbms_snapshot_item_cogs()` → `daily_sales_items`
- `enforce_attendance_geofence()` → `attendance_records`

These trigger functions should generally not be granted as direct API RPCs. Their behavior must still be tested through the relevant INSERT/UPDATE operation and trigger rollback paths.

### Cron job verification

The active pg_cron job is:
- Name: `akbms-auto-open-cash-0300-wib`
- Schedule: `0 20 * * *` (UTC), corresponding to 03:00 WIB.
- Command: `select public.akbms_auto_open_daily_cash_sessions();`

This confirms the daily automatic cash-session opening is driven by cron, not a client-callable RPC. Keep the function inaccessible to app roles and validate the job after any future migration without editing the production schedule during this audit.

### search_path assessment: configured, but not yet ideal

All 43 functions have a function-level `search_path`; none is missing it. The current configurations break down as:
- `search_path=public`: 19 functions.
- `search_path=public, pg_temp`: 19 functions.
- `search_path=public, auth`: 1 function.
- `search_path=public, auth, pg_temp`: 3 functions.
- `search_path=public, auth, storage`: 1 function.

The four checked database roles (PUBLIC, anon, authenticated, service_role) do not have CREATE privilege on schema `public`, which reduces the ability to plant shadow objects there. However, a non-empty search path is not the strongest configuration. Current Supabase guidance recommends an empty `search_path` for SECURITY DEFINER functions and fully schema-qualified references. Do not mass-rewrite functions: first inspect each body for unqualified table/function/type references, extension objects, and intentional auth/storage calls; then test with a disposable schema-shadowing fixture. Functions that require Supabase schemas should schema-qualify those references and use an explicitly minimal path. A change to search_path can break legitimate trigger, auth, storage, or extension behavior if done mechanically.

### Immediate follow-up priorities

1. Trace `akbms_record_stock_movement(...)` call sites and classify whether it is a helper invoked from a privileged function, an orphan, or a function used by a separate trusted process.
2. Capture exact function bodies for the remaining authenticated-callable functions and finish the per-signature caller-role / active-profile / branch-scope matrix.
3. Review the 19 functions using only `search_path=public` for unqualified object resolution and temporary-schema shadowing risk; prioritize the 29 authenticated-callable functions and service-role helpers.
4. Keep the 9 trigger functions and cron function internal; verify no accidental direct grants or future default-privilege regression.
5. Re-run the same catalog query after any staging-only changes and compare counts, signatures, and grants before production approval.

**Scope:** This was a read-only production catalog review. No production function, grant, cron job, schema, table, row, Auth account, or session was modified.


## Eleventh-pass trace of the unclassified stock-movement helper

The remaining non-trigger SECURITY DEFINER function, `akbms_record_stock_movement(uuid,uuid,text,numeric,text)`, was inspected read-only after the catalog inventory.

Observed:
- It has no effective EXECUTE grant to PUBLIC, anon, authenticated, or service_role.
- It is not attached to a table trigger.
- A search of the other public SQL function definitions found no function body calling it.
- A search of the repository's default-branch code index found no direct application reference to the function name.
- Its body checks that `auth.uid()` is non-null and calls `public.can_manage_branch(p_branch_id)`; it validates movement type, positive quantity, active product, records the movement with `created_by = auth.uid()`, updates branch inventory, and rejects a negative resulting stock quantity.
- The body currently relies on `can_manage_branch` for authorization and does not independently verify the actor's active profile. Because no app-role EXECUTE grant is present, this is not currently a direct authenticated RPC path. If the function is ever re-enabled or invoked through another privileged function, it must receive the same active-profile and branch-scope review first.

**Classification:** currently unreferenced / dormant candidate based on the inspected production function catalog, SQL function bodies, trigger map, and repository default-branch search. This is not proof that no external process or unindexed branch references it. Do not drop it or grant it as part of this security project; retain it until full deployment history and all branches/callers are checked.

No production changes were made.


## Twelfth-pass authenticated RPC body review: operational, workforce, and finance paths

This pass fetched live production definitions for the shared role helpers and the highest-impact authenticated RPCs in POS, warehouse/branch stock, attendance, cash, expenses, daily sales, payroll, employee assignment, branch creation, and owner reporting. Queries were read-only. Findings describe production definitions, not draft PR implementations.

### Shared authorization helpers: confirmed root cause

The live definitions of all six shared helpers are membership predicates:
- `is_owner()`: global `owner` membership.
- `is_global_admin()`: global `owner` or `central_admin` membership.
- `is_global_manager()`: global `branch_manager` membership.
- `can_manage_branch(branch)`: Owner, global Manager, or Manager membership on that branch.
- `is_branch_member(branch)`: global Admin, global Manager, or any membership on that branch.
- `can_operate_pos_branch(branch)`: global Admin, manager allowed to manage that branch, or `employee` membership on that branch.

None checks that `auth.uid()` has a matching `profiles` row with `is_active IS TRUE`. Many operational RPCs and RLS policies rely on these helpers, making this the highest-leverage shared defect. The replacement must fail closed for NULL UID, missing profile, or inactive profile before evaluating the existing membership semantics. Preserve the existing role matrix; the active-profile predicate must not grant a role.

### Confirmed RPC findings by workflow

| Function / workflow | Live body finding | Required remediation / regression |
|---|---|---|
| `akbms_create_pos_transaction(...)` | Checks non-NULL `auth.uid()`, then relies on `can_operate_pos_branch`; no independent active-profile or active-employment check. | Harden shared helper and add active actor guard as defense in depth. Test cashier own branch, unrelated branch, inactive profile with stale membership, cash-session race, duplicate idempotency, and full stock rollback. |
| `akbms_adjust_warehouse_stock(...)` | Requires Owner or global Manager through helpers; validates movement type, positive quantity, active product, locks warehouse inventory and rejects negative stock. No active-profile check. | Active actor gate; preserve warehouse-only role rule and atomic movement ledger. Test concurrent adjustment and no negative stock. |
| `akbms_issue_stock_to_branch(...)` / `akbms_return_stock_to_warehouse(...)` | Both rely on `can_manage_branch`; lock relevant stock/transfer rows and validate quantities/status. Neither independently checks active profile. | Active actor gate; test cross-branch UUID, duplicate/closed transfer, partial return, direct-use receipt allocation, and rollback on invalid lines. |
| `akbms_get_branch_direct_use_stock(...)` | Requires membership or branch-management helper, but no independent active-profile check. | Active actor gate through helpers; test own branch vs unrelated branch and stale membership. |
| `akbms_record_attendance(...)` | Checks UID, active branch, employee/manager/admin membership, photo ownership in private Storage, optional schedule match, one check-in per Jakarta date, and cashier geofence. No profile-active or employee-status check. | Add active actor and employee-employment checks. Preserve manager/admin attendance behavior and cashier 100m default geofence. Test inactive employee, stale membership, wrong-UID photo, invalid schedule, duplicate check-in, and out-of-radius cashier. |
| `akbms_finish_cash_session(...)` / `akbms_get_cash_reconciliation(...)` | Require login and branch-manager helper (reconciliation also permits global Admin); finish locks session and calculates cash sales minus approved cash expenses. No active-profile check. | Active actor gate; preserve role semantics. Test cross-branch session ID, non-open session, concurrent close vs cash POS, and calculation boundaries. |
| `akbms_review_operational_expense(...)` | Requires login and `can_manage_branch(expense.branch_id)`, locks pending expense, validates decision/reason, and records reviewer. No active-profile check. | Active actor gate; test branch boundary, repeated review, rejection reason, and Admin Pusat non-approval unless separately authorized. |
| `akbms_submit_daily_sales(...)` | Requires login and `can_manage_branch(p_branch_id)`; validates date/menu array, rejects manual ingredient usage, rejects duplicate submitted report, validates payment method and menu quantity. No active-profile check. | Active actor gate; preserve automatic recipe usage and rollback. Test branch boundary, duplicate report, payment validation, and stock shortage rollback. |
| `akbms_generate_payroll(...)` | Actor branch access uses `can_manage_branch`; staff CTE is sourced from `branch_memberships` with role `employee`, without filtering profile active or employment status. | Active actor gate plus active profile and active employment filter for staff on that branch. Test resigned/inactive staff with stale membership, effective pay settings, weekly incentive, per-day sales bonus, and cross-branch isolation. |
| `akbms_generate_central_payroll(...)` | Requires Owner helper; central staff CTE uses `branch_manager` and `central_admin` memberships and checks pay settings, but does not filter profile active or employee employment status. | Active Owner gate plus active profile/employment filter for central staff. Test inactive former manager/admin and duplicate payroll period. |
| `akbms_set_employee_pay(...)` / `akbms_set_central_employee_pay(...)` | Both require Owner; target validation is membership-based. Neither verifies target profile active or employee-record active status. Central pay function's error says “aktif” but query only checks membership role. | Require target profile active and current employment/central assignment. Prevent new pay settings for offboarded users. Preserve historical pay settings and effective dates. |
| `akbms_set_payroll_status(...)` / `akbms_set_central_payroll_status(...)` | Require Owner helper, lock payroll run, and enforce draft → approved → paid transition. No active-profile check except through helper. | Active Owner gate; preserve transition rules and test cross-run ID, repeated status changes, and payment references. |
| `akbms_assign_employee(...)` | Directly checks Owner/Manager membership. Its profile upsert sets `is_active=true` on conflict. It rejects existing memberships and linked employee records, but can reactivate an inactive orphan profile. | Add active actor check and reject an existing inactive target profile. Ordinary assignment must never reactivate an offboarded account; only dedicated Owner reactivation may do that. |
| `akbms_complete_employee_onboarding(...)` | Legacy authenticated self-onboarding checks confirmed email, creates profile with `is_active=true`, employee record, private KTP document, and invitation acceptance. It is not the requested no-email-verification invitation-bound path. | PR #1 must revoke/disable this legacy callable route and prove the new invitation-bound, exact-Auth-user onboarding path is the only registration route. Never let legacy onboarding reactivate a deactivated profile. |
| `akbms_admin_read_overview()` / `akbms_get_financial_report(...)` | Both derive authorization directly from membership rows rather than active-aware shared helpers. Overview returns employee identifiers and precise attendance GPS fields in the live definition. Financial report directly computes Owner/global Manager/branch Manager booleans. | Add explicit active actor checks. PR #4 draft reduces overview data; retain its minimization and test Admin Pusat vs Manager/employee denial. |
| `akbms_owner_dashboard(...)` / `akbms_owner_workforce_dashboard(...)` | Owner checks rely on `is_owner()`. Workforce dashboard counts `employee_records.employment_status='active'` but does not additionally require linked profile active. | Harden Owner helper and count linked staff only when both employment and profile are active; define handling of unlinked employee records. |
| `akbms_create_branch(...)` | Requires Owner or global Manager; validates name/code/GPS/radius and automatically adds the global Manager as branch Manager of the new branch. | Active actor gate. Confirm global Manager branch-creation behavior remains intentional and test branch uniqueness, coordinate bounds, and geofence radius. |

### Compatibility and product observations

1. The active-profile gate must be implemented in shared helpers and direct-membership RPCs. Updating only `can_operate_pos_branch` would leave attendance, reports, payroll, employee assignment, and Owner-only routines with independent membership checks.
2. Target/staff activity is separate from actor activity. A valid active Owner must not generate new payroll or set new pay for an offboarded employee merely because stale memberships remain. Payroll staff CTEs and pay-setting targets must check profile and employment status.
3. Assignment and onboarding are potential reactivation routes. Any ordinary assignment or registration path that writes `profiles.is_active=true` must reject an existing inactive profile. Reactivation must be a dedicated audited Owner operation.
4. The deployed onboarding path does not match the Owner's no-email-verification requirement. The current production legacy function explicitly requires `email_confirmed_at`; PR #1 is still draft and must not be represented as live.
5. These findings were obtained by fetching function definitions and querying catalog metadata. No production write was required.

### Updated implementation order

1. Implement and test a fail-closed active-profile predicate, then harden all six shared helpers without changing active-user role semantics.
2. Add explicit active actor checks to RPCs that compute role booleans directly: overview, financial report, attendance, assignment, onboarding, and other Owner/Manager direct-membership routines.
3. Add active target/staff checks to branch and central payroll generation, pay-setting RPCs, assignment, and onboarding.
4. Preserve existing row locks, idempotency, atomic stock deductions, cash-session serialization, geofence, recipe usage, and payroll formula behavior.
5. Test all four roles across at least two branches, plus inactive/missing-profile actors with stale membership, inactive target employees, and old JWTs.
6. Validate combined behavior with draft PRs #1–#4 in a Supabase staging project before production deployment.

**Scope:** This twelfth-pass review was read-only. No production SQL, grants, functions, policies, Auth users, sessions, cron jobs, or application data were modified.


## Thirteenth-pass live RLS, direct-DML, and Storage review

This pass queried live `pg_policies`, RLS flags, effective table/column privileges, view options, Storage bucket metadata, and the current invitation/schedule/POS client flows. It also compared the findings against the three relevant draft feature branches. All production queries were read-only.

### RLS inventory and anonymous access

- All **39/39 public tables** have RLS enabled. None currently has `FORCE ROW LEVEL SECURITY`; this is not automatically a vulnerability because table owners and service roles intentionally bypass RLS, but all client paths must remain covered by explicit grants and policies.
- The live catalog has **52 public policies** and **4 Storage object policies**.
- No `anon` SELECT, INSERT, UPDATE, or DELETE privilege was found on the public application tables/views examined.
- Four public reference-data SELECT policies use `USING (true)`: `material_revenue_benchmarks`, `pos_addon_ingredients`, `product_recipes`, and `products`. These policies allow any authenticated account to read the relevant reference data, including an inactive account. They are not anonymous exposure, but should be gated by an active-profile predicate if offboarding is intended to remove all application access.
- Five reporting views have `security_invoker=true`. No effective SELECT privilege was found for `anon` or `authenticated` on those views, so they are not currently an alternate client read path.
- Some table reads are granted at column level rather than table level. The relevant application-selected columns on branches, products, POS transactions, employee records, schedules, and profiles remain selectable under their corresponding RLS policies; do not misread a false table-level SELECT check as proof that every column is inaccessible.

### Direct self-identity policy branches requiring active-account handling

The following policy expressions include direct `auth.uid()` comparisons that do not automatically inherit a hardened shared role helper:

| Table / policy | Current direct branch | Required treatment |
|---|---|---|
| `attendance_records.attendance_read` | `employee_user_id = auth.uid()` | Require active profile and active employee status for self-read; retain active manager/Admin historical oversight. |
| `branch_memberships.membership_read` | `user_id = auth.uid()` | Require active profile for self-read; stale memberships must not keep a disabled account visible/authorized. |
| `employee_schedules.schedule_read` | `employee_user_id = auth.uid()` | Require active profile and active employment for employee self-read; retain branch-manager access. |
| `payroll_items.payroll_items_select_scope` | `employee_user_id = auth.uid()` | Require active profile for self-read; Owner/authorized manager access remains available for historical payroll. |
| `payroll_runs.payroll_runs_select_scope` | Subquery finds an item with `employee_user_id = auth.uid()` | Apply the same active-profile gate to the employee-owned branch. |
| `profiles.profile_read_self_or_admin` | `id = auth.uid()` | Require active profile for self-read. Branch-manager profile lookup must also require an active actor; preserve approved historical staff lookup for active managers. |
| `employee_invitations.employee_invitations_owner_admin_read` | `invited_auth_user_id = auth.uid()` | This needs a deliberate exception: a newly invited Auth user has no profile until onboarding completes. Allow only the exact bound, unexpired, pending invite, and only when the account is not inactive/already linked. |

The `profile_update_self_or_manager` policy also contains direct self and branch-manager branches. However, the current live privilege state gives `authenticated` no UPDATE table/column privilege on `profiles`, so the policy is dormant for direct PostgREST writes today. Keep that privilege denied; if it is ever granted, the policy must be active-account-aware and column-scoped.

### Storage buckets and exact live policies

Both buckets are private:
- `attendance-photos`: 8 MiB maximum; JPEG, PNG, WEBP.
- `employee-ktp`: 5 MiB maximum; JPEG, PNG, WEBP, PDF.

The four live policies are:
- `attendance_photo_insert_own`: own UID folder only, no active-profile check.
- `attendance_photo_read_own_or_manager`: own-folder OR global Admin OR manager of the attendance branch. The own-folder OR branch has no active-profile check; the manager branches will inherit active gating only after shared helpers are hardened.
- `employee_ktp_owner_read`: Owner-only through `is_owner()`; harden the helper, preserve private access.
- `employee_ktp_upload_own`: any authenticated user can upload to their own UID folder, without a pending invitation check.

**Important onboarding compatibility:** the PR #1 registration page uploads the KTP directly to the private bucket before the onboarding RPC creates a `profiles` row. A blanket “profile must exist and be active” Storage rule would break legitimate new hires. The safe exception is a SECURITY DEFINER predicate that permits upload only when the Auth UID has an exact reserved, unexpired pending invitation, has no existing employee record or branch membership, and does not have an inactive profile. After invitation acceptance, expiry, revocation, or offboarding, upload/read access must stop. Keep KTP and attendance objects private and preserve them as historical evidence.

### Direct DML is a real bypass surface despite RLS

The live effective privilege inventory shows authenticated direct DML on these tables:

| Table | Authenticated direct DML | Current control / issue |
|---|---|---|
| `cash_sessions` | INSERT | `cash_session_manager_insert` checks branch management and `opening_cash=0`, but does not bind `status`, opened/closed timestamps, actor IDs, counted/expected cash, or variance. A manager could forge a session/reconciliation row through direct insert. |
| `employee_schedules` | INSERT, UPDATE, DELETE | `schedule_manager_write` is `FOR ALL`. Direct INSERT/UPDATE can bypass the atomic schedule RPC's active-target, 5,000-row batch, full time/date/note validation and atomicity. The current manager UI still deletes schedules directly. |
| `employee_records` | INSERT, UPDATE | The sensitive-field trigger blocks account linking and resignation changes, but a direct UPDATE can still change linked employee name/phone without synchronizing `profiles`. The new master-update RPC is not enforceable while table UPDATE remains granted. |
| `operational_expenses` | INSERT | This is an intentional cashier/employee workflow; its policy forces self-created, pending expenses with no reviewer fields and branch membership. Preserve it, with active-actor gating through the shared helper. |
| `branches` | INSERT, UPDATE | Direct RLS policy is Owner-only. Manager branch creation is via the dedicated validated RPC. Retain deliberate Owner-only direct policy unless a separately scoped edit flow is introduced. |
| `business_settings` | INSERT, UPDATE | Policy allows Owner **or global Manager**, while the Data Master UI hides settings from non-Owner users. This is a UI/RLS mismatch: a global Manager can bypass the UI and edit brand/legal identity settings directly. Recommended policy is Owner-only unless the Owner explicitly wants global Managers to manage business identity. |
| `products` | INSERT, UPDATE | Policy allows Owner/global Manager and the product-management UI exposes this to global Manager. This appears intentional; retain the same role boundary and active-profile gate. |

### Draft PR hardening applied after this review

The following changes have been made only on draft GitHub branches; they have not been merged or deployed:

**PR #2 — POS cash session and idempotency**
- Revokes authenticated direct INSERT on `cash_sessions`.
- Drops `cash_session_manager_insert`.
- Rationale: production already has the scheduled 03:00 WIB automatic opener; the POS client only reads session state and writes sales through the POS RPC. Cash-session creation should not be forged through PostgREST.
- The disposable test fixture now creates its open session as a privileged scheduled job before granting client access.

**PR #3 — Atomic schedules and employee profile sync**
- Revokes authenticated INSERT/UPDATE on `employee_schedules`; retains DELETE because the current manager UI deletes individual schedules directly.
- Replaces the broad `schedule_manager_write FOR ALL` policy with DELETE-only branch-scoped policy. New schedules must go through `akbms_save_employee_schedules`.
- Revokes authenticated UPDATE on `employee_records`; keeps INSERT for unlinked employee master records and replaces the broad ALL policy with INSERT-only policy. Linked/unlinked edits must go through `akbms_update_employee_master` so validations and profile synchronization cannot be bypassed.
- These permission changes were added to the migration and the test fixture now models RLS.

**PR #1 — Secure employee invitations**
- Adds `akbms_can_use_pending_employee_invitation()`, a narrowly scoped SECURITY DEFINER predicate that allows only a reserved, unexpired pending invitation with no existing employee record/membership and no inactive profile.
- Changes invitation self-read to the same pending-invite exception.
- Replaces unrestricted own-folder KTP upload with the pending-invite-bound Storage policy.
- Adds a row lock and explicit inactive-profile rejection before onboarding can upsert a profile, preventing registration from reactivating a disabled orphan account.
- Adds tests for new-user upload before profile creation, no-invite denial, and inactive-profile denial.

### Validation state of these draft hardening changes

- PR #2 latest head `1641e91b8829d1ffc0cd82cac9b100d527454489`: POS validation and PostgreSQL integration tests passed after the direct cash-session INSERT restriction.
- PR #3 latest head `da95389869775155cf5d426ce8f5724207558814`: schedule/profile validation and PostgreSQL integration tests passed after direct schedule/employee UPDATE restrictions.
- PR #1 latest head `bc959fb852d85ff5fe26751dffd29576b2f20f0c`: invitation validation and database tests were still running when this section was written; do not call the new KTP policy tested until both runs complete successfully.

### Remaining release blockers from this pass

1. Finish PR #1 invitation-bound Storage tests and inspect their results.
2. Decide whether `business_settings` should be Owner-only at RLS level. Current UI behavior strongly indicates yes, but keep this as a separate reviewed policy change rather than silently broadening or narrowing roles.
3. Add active-profile predicates to direct self-read RLS paths and the four reference-data read policies, with the pending-invitation exception above.
4. Harden the four attendance/KTP Storage policies without breaking pending-invite onboarding or historical reviewer access.
5. Add a privilege regression matrix to the staging suite proving each direct table DML grant is intentional and cannot bypass its RPC.
6. Keep all production changes blocked until a full Supabase staging project is available and all roles are tested across multiple branches.

**Scope:** This thirteenth-pass review and the draft-branch updates were read-only against Supabase production. No production RLS policy, grant, Storage policy, bucket, object, user, session, or business data was changed.


## Follow-up verification after the thirteenth-pass draft hardening

The draft branch tests have now completed for the invitation-bound Storage and direct-write controls:

- **PR #1** — head `21182c4ce2fcba8ca15c578a37969f41d96e45fd`: invitation static validation **passed** and PostgreSQL integration tests **passed**. The test suite now verifies pending invitation self-read, pre-profile KTP upload, UID-folder and owner binding, denial without a reserved invite, denial after acceptance, and rejection of an inactive profile.
- **PR #2** — latest head `c33629694e46509fbaac6814ab11f6a3bc2018a5`: POS validation and PostgreSQL integration tests **passed** after direct cash-session INSERT was revoked; the documentation-only follow-up records the automatic 03:00 WIB creation boundary.
- **PR #3** — head `103e6e53b03b01ca080c34b47fe57947c93057a8`: schedule/profile static validation and PostgreSQL integration tests **passed** after adding RPC-only schedule creation/updates, RPC-only employee updates, and attribution/anti-linking checks on direct unlinked employee inserts.

These are disposable PostgreSQL/static tests, not full Supabase staging or Android/WhatsApp end-to-end tests. The PRs remain draft and unmerged; no production deployment has occurred.


## Fourteenth-pass verification: assignment can reactivate an inactive profile

A fresh read-only fetch of the live production definitions confirmed the earlier reactivation concern in the exact body of `public.akbms_assign_employee(uuid,text,text,uuid,text)`:

- The function checks the caller's Owner/Manager membership, target account email confirmation, duplicate memberships, and existing employee-record links.
- It does **not** reject an existing `profiles` row with `is_active = false`.
- Its profile write uses `INSERT ... ON CONFLICT (id) DO UPDATE` and explicitly sets `is_active = true` on conflict.
- Therefore, an inactive profile that has no current branch membership and no employee-record link can be reactivated through ordinary account assignment. This bypasses the intended dedicated Owner reactivation workflow.
- The live function also checks the target's Auth email but does not independently enforce an active employment record for a pre-existing orphan profile.

The draft PR #3 migration currently changes schedule creation and employee-master synchronization; it does not replace `akbms_assign_employee`. The fix is therefore not covered by the PR #3 tests as they currently stand.

### Required correction before release

1. Change ordinary assignment so it may create a profile only when none exists; if a profile already exists with `is_active = false`, reject and direct the operator to the dedicated Owner-only reactivation workflow.
2. If an existing active profile is allowed to be assigned, update only the permitted identity fields and preserve `is_active`; never set it to true as a side effect of assignment.
3. Add a row lock on the target profile (and the target employee record/membership checks) so concurrent assignment and offboarding cannot race.
4. Add tests for: brand-new Auth user with no profile (allowed); existing active unassigned profile (allowed only under the approved assignment rules); inactive orphan profile (denied); already assigned account (denied); and concurrent offboarding/assignment (one serial outcome, never silent reactivation).
5. Keep the dedicated reactivation RPC Owner-only, requiring an explicit active branch and role, and audit the exact restored membership.

### Legacy onboarding cross-check

The live `public.akbms_complete_employee_onboarding(text,text,text)` also upserts `profiles.is_active = true`. Its body does not reject an existing inactive profile before the upsert. The draft PR #1 migration is intended to retire the legacy self-onboarding path and replace it with invitation-bound onboarding; verify that the migration revokes the old function's authenticated execution and that no page or Edge Function still calls it before release. The new invitation-bound path must continue to reject inactive profiles while permitting a genuinely new invitee to upload KTP before profile creation.

### Authorization implementation sequence

The safe implementation order is:

1. Add an internal, fail-closed current-actor active-profile predicate or inline equivalent, then apply it to all six shared role helpers. Preserve each helper's current role semantics for active users.
2. Add active-profile checks to authenticated SECURITY DEFINER RPCs that perform authorization directly rather than through those six helpers; specifically recheck `akbms_assign_employee`, `akbms_complete_employee_onboarding`, `akbms_admin_read_overview`, and `akbms_get_financial_report`.
3. Apply active-actor conditions to operational RLS and Storage policy branches, while preserving the pending-invitation exception required for pre-profile KTP upload.
4. Decide explicitly whether deactivated former employees may read historical payroll statements; do not leave broad self-read policies as an accidental exception.
5. Run disposable PostgreSQL tests and a full Supabase staging suite with old JWTs, every role, multiple branches, invitation onboarding, and concurrent assignment/offboarding before any production migration.

**Verification boundary:** This pass only read production function definitions and the draft PR #3 migration. It did not execute DDL, change grants or policies, edit production rows, revoke sessions, or deploy code.


## Fifteenth-pass follow-up: draft assignment safeguard implemented and tested

The earlier fourteenth-pass finding about ordinary assignment has now been addressed in the **draft PR #3** migration, not in production:

- public.akbms_assign_employee(uuid,text,text,uuid,text) now requires the caller to have an existing active profile before proceeding.
- It serializes assignment attempts by target Auth UID using a transaction-scoped advisory lock.
- It checks that the target Auth account has a confirmed email, retains the existing role/branch and duplicate-assignment restrictions, and locks any existing target profile row.
- A pre-existing inactive target profile is rejected. An existing active orphan profile may be updated without changing its active flag. A genuinely new Auth user without a profile may receive a new active profile.
- The ordinary assignment path no longer upserts an existing inactive profile to active. A separate Owner-only reactivation workflow remains required.

Additional regression coverage now verifies that a stale branch-manager membership does not let an inactive actor assign another account. The test creates an inactive profile with a lingering branch-manager membership, authenticates as that account, and confirms the RPC rejects it before assignment.

**Latest draft validation:**
- PR #3 head: a83fccc1bfdeb6436281334424a22c71bbc2a40d.
- PostgreSQL 16 disposable integration run: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49057410560 — **passed**, including the inactive-target and inactive-actor assignment cases.
- Static validation had passed on the immediately preceding migration/test-fixture head; the latest commit only adds SQL regression coverage. Full Supabase staging and browser/Android end-to-end validation remain pending.

**Production status is unchanged:** the live production assignment function still contains the earlier reactivation behavior until a reviewed migration is explicitly merged and deployed. No production DDL, grants, data, Auth accounts, sessions, or Edge Functions were changed in this follow-up.


## Sixteenth-pass follow-up: shared role-helper hardening drafted

A separate draft PR #6 now implements the first shared authorization layer from the fourteenth-pass sequence:

- Adds a private, non-exposed current-actor predicate requiring a matching active profile and no linked employee record with a non-active employment status.
- Applies that predicate to all six shared helpers: is_owner, is_global_admin, is_global_manager, can_manage_branch, is_branch_member, and can_operate_pos_branch.
- Preserves the existing role matrix for active Owner, Admin Pusat, global Manager, branch Manager, and employee accounts.
- Keeps the private predicate unavailable to anon, authenticated, and service_role; the six public helpers remain authenticated-only.
- Uses SECURITY DEFINER with an empty search_path and fully qualified references for the internal predicate and shared helpers.

PR #6: https://github.com/ardyanwidodo/akbms-arjuna-kebab/pull/6

Disposable PostgreSQL 16 integration workflow passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49057691999. Tests include stale membership on an inactive profile, active profile with resigned employment, missing profile, unassigned account, missing auth UID, branch scoping, and helper grants.

**Important boundary:** PR #6 is a draft migration only. It does not yet harden the direct-authorizing SECURITY DEFINER RPCs or the self-scoped RLS/Storage branches identified in the audit. It has not been applied to Supabase production. Full staging and old-JWT end-to-end tests remain mandatory.


## Seventeenth-pass follow-up: attendance RPC now checks active actor state

Draft PR #7 replaces `public.akbms_record_attendance` with the existing attendance rules plus an explicit call to the private active-actor predicate from PR #6. A stale branch membership no longer permits attendance when the profile is inactive or the linked employee record is non-active/resigned.

- Active cashier, branch manager, and central Admin behavior is preserved in the disposable integration matrix.
- GPS validation, cashier geofence, photo ownership, schedule matching, and one check-in per Jakarta date are retained.
- PostgreSQL 16 integration tests passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49062364553.
- PR #7 is draft and depends on PR #6. No production database or Storage data was changed.

Remaining direct-authorization review includes the financial report and admin overview RPCs, plus self-scoped RLS/Storage paths. Full Supabase staging and old-JWT tests remain release blockers.


## Eighteenth-pass follow-up: direct reporting RPCs now check actor state

Draft PR #8 adds active-actor checks to `akbms_admin_read_overview()` and `akbms_get_financial_report(date,date,uuid)`. Both previously made role decisions directly from membership rows, bypassing the new shared-helper gate.

- Owner/Admin Pusat overview access remains intact; employees and managers remain excluded.
- Owner, global Manager, and branch Manager financial-report scopes remain intact; Admin Pusat and employees remain excluded.
- Inactive profiles and active profiles linked to resigned/non-active employee records are denied, even with stale memberships.
- Both SECURITY DEFINER RPCs use an empty search_path and remain authenticated-only.
- Disposable PostgreSQL 16 tests passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49062506781.

PR #8 remains draft and depends on PR #7 and PR #6. No production migration was applied. Remaining work includes self-scoped RLS/Storage policies, invitation-specific exceptions, and a full staging suite.


## Nineteenth-pass follow-up: self-scoped RLS and attendance Storage policies hardened in draft

Draft PR #9 adds an authenticated-only current-actor-state wrapper around the private predicate and uses it to gate self-scoped reads and attendance photo operations.

Updated policies: attendance read, branch-membership read, employee-schedule read, profile read, four reference-data read policies, attendance-photo upload, and attendance-photo read. Active branch managers retain their assigned-branch access; active unassigned users can still read reference data and their own profile; inactive and resigned users with stale membership rows lose self-scoped access and attendance-photo upload/read.

Disposable PostgreSQL 16 tests passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49062729477. The first attempt caught a syntax error in the test-only `storage.foldername` fixture; that fixture was corrected before the passing run.

**Explicitly not changed:** employee KTP upload/invitation policies (PR #1 must preserve its pending-invitation exception); payroll self-read (requires a decision on former employees' historical payslip access); dormant profile UPDATE policy (authenticated currently lacks UPDATE privilege). PR #9 is draft and depends on PRs #6–#8. No production policy or object was changed.


## Twentieth-pass follow-up: Owner-only offboarding transaction drafted and tested

Draft PR #10 now adds a database transaction and replaces the legacy archive Edge Function.

Database transaction:
- Requires an active Owner and rejects a target holding the global Owner role.
- Uses the same per-target Auth UID advisory lock as ordinary assignment, then locks the employee record and checks that its account link did not change.
- Marks the employee record resigned, sets the linked profile inactive, removes all branch memberships, revokes/expirs pending invitations, and writes an immutable audit event with prior branch/role snapshot and request ID.
- Preserves Auth user, profile row, schedules, attendance, payroll, and private documents. Unlinked employee records can be marked resigned too.
- Request-ID retries are idempotent; audit reads are Owner-only and direct authenticated/service-role audit writes are revoked.

Edge Function:
- Keeps JWT verification enabled and independently verifies the caller.
- Calls the Owner-only database RPC with the caller JWT; actor identity comes from `auth.uid()`, not a client-supplied UUID.
- Bans the target Auth account only after the database transaction commits. If the Auth ban fails, returns a retryable HTTP 202 partial-success response; the same request ID can safely retry.
- Existing access JWTs are not instantly invalidated by a ban and can remain cryptographically valid until expiry. The active-profile/RLS/Storage gates deny AKBMS data access immediately after database offboarding. No refresh tokens or Auth internals are read or modified.

Disposable PostgreSQL 16 integration tests and TypeScript syntax validation passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49063172256.

PR #10 remains draft and depends on the ordered PR #6–#9 chain. No production migration, Edge Function deployment, Auth account, session, or business record was changed. Full Supabase staging and true concurrent assignment/offboarding tests remain mandatory.


## Twenty-first-pass follow-up: service-role assignment RPCs hardened

Read-only inspection of the live service-role-only RPCs found that `akbms_is_global_admin(uuid)`, `akbms_apply_employee_assignment(...)`, and `akbms_link_employee_account_atomic(...)` authorize directly from membership rows and did not consistently check actor profile/employment state.

Draft PR #11 addresses these paths:
- Adds a private predicate for a specified Auth UID requiring an active profile and no linked non-active employment record.
- Makes the global-admin predicate reject inactive/resigned actors.
- Makes service-role assignment and linking reject inactive/resigned actors.
- Rejects linking to an existing inactive target profile rather than attaching a membership to it.
- Adds target-UID advisory locking and changed-link detection so assignment/linking and offboarding use a consistent lock order where applicable.
- Keeps all actor-UUID RPCs service-role-only; the Edge Functions must continue verifying JWTs and deriving actor IDs server-side.

Disposable PostgreSQL 16 tests passed: https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49063464398. The initial failure was a test-fixture omission: the inactive target account's profile row had not been seeded. The fixture was corrected and the complete suite passed.

PR #11 remains draft and depends on PR #10 and the earlier security chain. No production functions, grants, Auth accounts, or data were changed.
