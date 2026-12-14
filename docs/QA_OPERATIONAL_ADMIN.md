# QA Plan — Operational Admin Role

## Scope

Validate the separate global `admin` role introduced by:
- `20261216_01_add_operational_admin_role.sql`
- `20261216_02_operational_admin_permissions.sql`

These migrations have not been applied to production. Run this plan only in a disposable development Supabase project or isolated database branch with test accounts and test data.

## Preconditions

1. Create test identities for Owner, Admin Pusat, global Manager, local Manager, operational Admin, and regular Employee.
2. Create at least two active outlets and one inactive outlet.
3. Seed representative POS sales, daily sales, expenses, warehouse inventory, stock movements, transfers, schedules, and attendance records.
4. Keep KTP documents, real employee personal data, and production transactions out of the test environment.

## Role assignment

- Owner assigns an unassigned Auth account through `akbms_assign_employee(user_id, full_name, phone, NULL, 'admin')`.
- Owner can assign an existing linked employee to the global Admin role through `akbms-update-employee-assignment` / `akbms_apply_employee_assignment`.
- Owner can link an existing unassigned Auth account to an employee record with role `admin` through `akbms-link-employee-account` / `akbms_link_employee_account_atomic`.
- Assignment by Admin Pusat, Manager, Employee, or the target user's own account must fail.
- A Manager must not promote, demote, or otherwise change an existing Admin Pusat or operational Admin account.
- Assigning `admin` with a non-NULL branch ID must fail.
- Existing employee, Admin Pusat, and branch-manager assignment flows must continue to work, including global Manager (`branch_manager` with `branch_id = NULL`) account linking.
- Duplicate memberships and duplicate employee records must remain rejected.
- `is_operational_admin()` must return false if the linked employee record is inactive/resigned or missing, even if a stale global `admin` membership remains.

## Positive tests for operational Admin

- Read branch directory, including active and inactive outlets, through `akbms_admin_read_branches()`; verify the response contains no latitude, longitude, or geofence configuration.
- Read only active POS outlets permitted for the current user through `akbms_list_pos_branches()`.
- Read branch-specific sale prices required by POS; INSERT/UPDATE/DELETE of branch prices must fail.
- Employee directory shows name, position, branch, and status only; it must not expose phone, email, KTP, or private notes.
- Operate POS on every active outlet.
- Read POS transactions and line items across all outlets.
- Verify `authenticated` has table-level SELECT on the four POS read tables (`pos_transactions`, `pos_transaction_items`, `pos_transaction_item_addons`, `pos_transaction_ingredient_usage`) and `anon`/`PUBLIC` do not; then verify RLS still restricts each role to its permitted branch scope.
- Read daily sales, branch stock, warehouse stock, stock movements, and transfers across all outlets.
- Read schedules and employee directory through the dedicated safe RPCs.
- Read attendance through `akbms_admin_read_attendance`; verify the response contains no latitude, longitude, or photo storage path, and that date boundaries are interpreted in WIB (`Asia/Jakarta`).
- Verify schedule and attendance date ranges behave correctly around midnight UTC / early morning WIB.
- Submit an operational expense against any active outlet. Verify it is created by the Admin and starts in `pending` status.
- Record warehouse stock movement with movement type `receipt` only, and only for active ingredient products.

## Negative tests for operational Admin

- POS transaction on an inactive outlet must fail.
- Direct INSERT/UPDATE/DELETE against branch, employee, schedule, attendance, stock distribution, stock transfer, and inventory tables must fail.
- Verify a signed-in user cannot read another outlet's POS rows despite the table-level SELECT grant; verify anonymous requests cannot read any POS transaction tables.
- Expense approval/rejection through `akbms_review_operational_expense` must fail.
- Expense insertion with another user's `created_by`, non-pending status, prefilled approval fields, NULL branch, or inactive branch must fail.
- Warehouse movement types `opening`, `adjustment_in`, and `adjustment_out` must fail.
- Warehouse receipt for a menu product must fail for operational Admin.
- Direct SELECT from `branches` must not expose outlet coordinates or geofence configuration to Admin; branch lists must come only from the scoped RPCs.
- If a test Admin account has a legacy/extra branch membership, direct SELECT from `branches` must still be denied by the `branch_read` policy; the safe branch-directory RPC remains available.
- Admin must not read `cash_sessions` / cash drawer reconciliation, `employee_private_documents`, KTP storage objects, other employees' payroll, employee pay settings, unrestricted profiles, or the Owner/Admin Pusat overview RPC. Preserve only the existing self-service payroll visibility where `payroll_items.employee_user_id = auth.uid()`; this is not payroll management.
- Admin must not create branches, assign users, edit employee records, change outlet placement, schedules, attendance, product prices, or approve expenses.

## Regression tests for other roles

- Owner retains existing full permissions.
- Admin Pusat retains existing central-admin permissions and does not gain the operational Admin stock receipt path unless separately assigned the `admin` role.
- Global and local Managers retain their current branch-management and stock permissions.
- Employees retain assigned-outlet POS and attendance behavior only.
- Existing historical memberships and records remain unchanged after enum/constraint migration.

## Security checks

- Confirm `is_operational_admin()` is not included in `is_global_admin()`, `is_global_manager()`, `can_manage_branch()`, or `is_branch_member()`.
- Confirm `is_operational_admin()` also requires an active linked `employee_records` row; mark the test Admin inactive and verify POS, expense, read RPC, and stock receipt access are denied.
- Confirm dedicated read RPCs expose employee directory, attendance, schedules, and direct-use stock summaries to Admin.
- Confirm branch-directory and POS-branch RPCs omit exact GPS coordinates and geofence configuration.
- Confirm attendance RPC omits GPS coordinates and photo paths.
- Confirm RPC EXECUTE is granted to `authenticated` and not `anon`/PUBLIC.
- Confirm all newly added RLS policies are SELECT-only except the Admin expense INSERT policy.
- Confirm no RLS policy grants Admin SELECT on `cash_sessions`, other employees' payroll, or pay settings, or UPDATE, DELETE, or broad ALL access on any table. Verify any payroll row visible to Admin is restricted to `employee_user_id = auth.uid()`. Admin SELECT on `branch_product_prices` is allowed only to support POS.

## Release gate

Do not apply these migrations to production until:
1. The PR has been reviewed.
2. The app's employee-role assignment UI and Admin navigation are updated to call these exact endpoints.
3. The full positive, negative, and regression test matrix passes in a non-production Supabase environment.
4. The migration order is confirmed: enum-only migration first, permissions migration second.
5. A production backup and rollback plan are ready.
