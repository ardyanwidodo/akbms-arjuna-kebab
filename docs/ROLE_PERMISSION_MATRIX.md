# AKBMS Role and Permission Matrix

Status: design record based on a read-only review of the live database and the business rules confirmed by the Owner. This document does not change database permissions or application behavior.

## Confirmed business rules

- **Owner**: full control.
- **Admin Pusat**: central administration. Existing application/database permissions are not equivalent to the separate operational Admin role.
- **Manager Cabang**: broader operational authority than operational Admin; may manage their branch. A proposed change to allow assigned branch managers to create outlets is tracked separately in PR #21.
- **Admin operasional**: a global role with POS access and read access across all outlets. The Owner confirmed that this role may submit operational expenses.
- **Kasir/Karyawan**: works at assigned outlet and uses POS/attendance according to existing rules.

## Operational Admin target permissions

| Area | Target permission |
|---|---|
| POS | Operate POS at all outlets as a cover cashier |
| Sales | View sales information for all outlets |
| Operational expenses | View and submit new expenses for all outlets; new entries remain pending |
| Expense approval | No approval/rejection permission |
| Employee records | View only across all outlets; no create/edit/assign |
| Outlet placement | View only across all outlets; no create/edit |
| Schedules | View only across all outlets; no create/edit |
| Attendance | View only across all outlets; no create/edit |
| Stock | View stock across all outlets; may record warehouse receipt (`receipt`) for active ingredient products only |
| Stock adjustment/opening/outflow | No permission |
| POS pricing | Read branch-specific sale prices required to operate POS; no price changes |
| Stock distribution/returns | View only across all outlets, including item-level transfer history; no create/edit |
| Cash drawer sessions/reconciliation | No broad read access |
| Payroll | No management permission unless separately approved |

Global scope does not mean global administrative authority. Implement Admin as a distinct role and grant only the specific cross-outlet read/operate/submit capabilities listed above. Do not add it to `is_global_admin()` or `can_manage_branch()` as a shortcut.

## Read-only database findings (2026-12-15)

1. The `public.akbms_role` enum currently contains only `owner`, `central_admin`, `branch_manager`, and `employee`. There is no `admin` role yet.
2. `akbms_assign_employee` accepts only `employee` and `branch_manager`; it cannot assign operational Admin.
3. `akbms_adjust_warehouse_stock` currently permits only Owner or global Manager and accepts `opening`, `receipt`, `adjustment_in`, and `adjustment_out`. It is too broad to reuse for a receipt-only Admin permission.
4. `operational_expenses` permits authenticated branch members to INSERT only their own `pending` expense rows, with approval fields unset. Read access is branch membership scoped (plus global admin access for unassigned/global expenses). Admin's all-outlet scope requires an explicit, narrow path rather than broadening every existing global-admin policy.
5. `akbms_review_operational_expense` checks `can_manage_branch` and only reviews pending records. This keeps approval separate from expense submission.
6. `akbms_get_financial_report` currently authorizes Owner and Manager, not `central_admin` or operational Admin.
7. `akbms_admin_read_overview` is Owner/Admin Pusat only and returns broad operational information. It must not be granted to operational Admin because its payload includes personal employee data and exact attendance coordinates.
8. `can_operate_pos_branch` currently authorizes global admins, branch managers, and employees. PR #20 adds the inactive-branch guard; PR #23's Admin-aware replacement also retains the active-branch check and adds the separate operational Admin role.
9. The existing `products_read_authenticated` policy uses `USING (true)`, but column-level grants do not include `SELECT` on `products.cost_price` for `authenticated`. A read-only grant audit confirmed cost price is not directly selectable by signed-in users; no change is needed for this item.

## Implementation safeguards

- The proposed implementation is tracked in PR #23 (database) and PR #24 (frontend). The new `admin` role is distinct and uses `is_operational_admin()`; it is not added to `is_global_admin()` or `can_manage_branch()`.
- For cross-outlet reads, expose only the required datasets and columns. Do not expose KTP documents, private employee profile data, or exact attendance GPS coordinates.
- For warehouse stock-in, operational Admin is limited to `receipt` for active ingredient products. The backend rejects `opening`, `adjustment_in`, and `adjustment_out`; audit rows are preserved in `warehouse_movements`.
- Keep expense submission and expense approval separate. Admin submissions must remain `pending`; only Owner/authorized Manager may approve or reject.
- Do not grant operational Admin employee-management, schedule-management, attendance-write, outlet-management, stock-adjustment, or stock-distribution capabilities.
- Review direct table grants, RLS policies, RPC EXECUTE grants, frontend navigation, and Edge Functions together. Hiding a menu item is not authorization.
- POS transaction history/report reads require authenticated SELECT grants on the POS header/detail tables in addition to RLS; keep anonymous/PUBLIC SELECT revoked and verify cross-outlet isolation.
- Attendance and schedule date filters use WIB (`Asia/Jakarta`). The safe Admin read RPCs omit exact GPS coordinates and photo paths.
- The operational Admin authorization helper requires an active linked employee record; stale memberships stop granting operational access when the employee record is inactive or resigned.
- Payroll remains outside Admin management access. Existing employee self-service visibility is limited to that Admin's own payroll rows, if any; other employees' payroll and pay settings remain restricted.
- Admin branch lists use a safe RPC that omits latitude, longitude, and geofence settings. The `branch_read` RLS policy also explicitly excludes operational Admin from direct branch-table reads, including accounts with a legacy/extra branch membership.
- Employee invitation creation and onboarding reject email addresses already present in `employee_records` to avoid duplicate employee rows; Owner should link existing records through Data Master.
- Preserve existing memberships and records when adding the role. Test every role against active and inactive outlets before rollout.

## Release status

This is documentation only. No production migration, Edge Function deployment, or Pages deployment was performed. Backend implementation is drafted in PR #23 and dependent UI integration in PR #24. Both remain open draft PRs and require non-production testing before release. PRs #17–#21 remain separate proposed changes.