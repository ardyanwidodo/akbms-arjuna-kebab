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
