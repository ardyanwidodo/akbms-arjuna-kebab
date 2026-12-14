# AKBMS Role and Permission Matrix

Status: design record based on a read-only review of the live database and the business rules confirmed by the Owner. This document does not change database permissions or application behavior.

## Confirmed business rules

- **Owner**: full control.
- **Admin Pusat**: central administration. Existing application/database permissions are not equivalent to the separate operational Admin role.
- **Manager Cabang**: broader operational authority than operational Admin; may manage their branch. A proposed change to allow assigned branch managers to create outlets is tracked separately in PR #21.
- **Admin operasional**: intended as a cashier cover/replacement. The Owner confirmed that this role may submit operational expenses.
- **Kasir/Karyawan**: works at assigned outlet and uses POS/attendance according to existing rules.

## Operational Admin target permissions

| Area | Target permission |
|---|---|
| POS | Operate POS as a cover cashier |
| Sales | View sales information |
| Operational expenses | View and submit new expenses; new entries remain pending |
| Expense approval | No approval/rejection permission |
| Employee records | View only; no create/edit/assign |
| Outlet placement | View only; no create/edit |
| Schedules | View only; no create/edit |
| Attendance | View only; no create/edit |
| Stock | View stock; may record warehouse receipt (`receipt`) only |
| Stock adjustment/opening/outflow | No permission |
| Stock distribution/returns | View only; no create/edit |
| Payroll | No management permission unless separately approved |

The scope of Admin's POS and read access (all outlets versus assigned outlets) must be explicitly settled before implementing the role. The role should not inherit broad permissions merely because it is a global user.

## Read-only database findings (2026-12-15)

1. The `public.akbms_role` enum currently contains only `owner`, `central_admin`, `branch_manager`, and `employee`. There is no `admin` role yet.
2. `akbms_assign_employee` accepts only `employee` and `branch_manager`; it cannot assign operational Admin.
3. `akbms_adjust_warehouse_stock` currently permits only Owner or global Manager and accepts `opening`, `receipt`, `adjustment_in`, and `adjustment_out`. It is too broad to reuse for a receipt-only Admin permission.
4. `operational_expenses` permits authenticated branch members to INSERT only their own `pending` expense rows, with approval fields unset. Read access is branch membership scoped (plus global admin access for unassigned/global expenses).
5. `akbms_review_operational_expense` checks `can_manage_branch` and only reviews pending records. This keeps approval separate from expense submission.
6. `akbms_get_financial_report` currently authorizes Owner and Manager, not `central_admin` or operational Admin.
7. `akbms_admin_read_overview` is Owner/Admin Pusat only and returns broad operational information. It must not be granted to operational Admin because its payload includes personal employee data and exact attendance coordinates.
8. `can_operate_pos_branch` currently authorizes global admins, branch managers, and employees. The inactive-branch guard is proposed separately in PR #20.

## Implementation safeguards

- Add operational Admin as a distinct role only after deciding whether it is global or branch-scoped.
- Prefer narrowly scoped authorization helpers/RPCs over adding Admin to broad helpers such as `is_global_admin()` or `can_manage_branch()`.
- For warehouse stock-in, use a dedicated receipt-only operation or an explicit allow-list that rejects `opening`, `adjustment_in`, and `adjustment_out` for operational Admin. Preserve audit rows in `warehouse_movements`.
- Keep expense submission and expense approval separate. Admin submissions must remain `pending`; only Owner/authorized Manager may approve or reject.
- Do not grant operational Admin employee-management, schedule-management, attendance-write, outlet-management, stock-adjustment, or stock-distribution capabilities.
- Do not broaden access to KTP documents, employee private data, or exact attendance GPS coordinates.
- Review direct table grants, RLS policies, RPC EXECUTE grants, frontend navigation, and Edge Functions together. Hiding a menu item is not authorization.
- Preserve existing memberships and records when adding the role. Test every role against active and inactive outlets before rollout.

## Release status

This is documentation only. No production migration, function deployment, or Pages deployment was performed. PRs #17–#21 remain separate proposed changes and must be reviewed and tested before release.