# Admin overview data minimization

## Scope

The read-only central monitoring page consumes only display fields. The database RPC previously returned internal row IDs, linked Auth user IDs, and exact attendance GPS coordinates that the page did not render. It also returned several unused branch-code and transfer-note fields.

## Changes

- Keep Owner/Admin Pusat authorization inside the SECURITY DEFINER RPC.
- Continue returning the fields used by the monitoring page: employee contact/status data, schedule details, attendance time/accuracy/notes, stock quantities, and transfer status/dispatch notes.
- Stop returning employee, schedule, attendance, and transfer row IDs.
- Stop returning `auth_user_id` from employee rows.
- Stop returning exact attendance latitude and longitude; retain only `location_accuracy_m`, which the UI displays.
- Remove branch codes and return notes that the current monitoring page does not display.
- Preserve the existing date windows and row limits.
- Keep the RPC executable only by authenticated users; the function independently checks Owner/Admin Pusat role.

## Deployment and tests

1. Review `supabase/migrations/20261213000400_admin_overview_data_minimization.sql`.
2. Apply to a staging project and call the RPC as Owner, Admin Pusat, branch manager, employee, and anonymous user.
3. Verify Owner/Admin Pusat still see all current monitoring tabs.
4. Verify the payload no longer contains `id`, `auth_user_id`, `latitude`, `longitude`, `branch_code`, or `return_notes`.
5. Verify branch manager, employee, and anonymous calls are rejected.
6. Apply to production only after staging tests pass.

## Safety status

- Draft-only migration.
- No production database changes or employee/attendance records modified.
- Static SQL parsing does not execute the PL/pgSQL body or prove runtime authorization.


## Validation status

- Static SQL parsing and field-minimization checks pass in GitHub Actions.
- A disposable PostgreSQL 16 integration suite compiles the function and verifies Owner/Admin Pusat access, rejection of branch-manager/employee/anonymous callers, preservation of the six monitoring sections, and omission of unused IDs and exact GPS coordinates.
- This minimal schema test does not replace full Supabase staging validation.
