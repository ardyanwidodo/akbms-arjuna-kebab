# QA — Central payroll self-service access

## Scope
Allow a Manager Cabang or Admin Pusat who is included in a central payroll run to read only their own payroll detail and the associated run header. The central payroll page also provides a read-only self-service view for these roles. Owner retains full central payroll visibility and management controls. This change adds no write privileges and does not expose central pay-setting tables.

## Required tests in a non-production database

| Test | Expected result |
|---|---|
| Owner selects central_payroll_items and central_payroll_runs | All central payroll rows remain visible under existing Owner policies |
| Manager Cabang included in a central payroll run selects central_payroll_items | Only rows where employee_user_id equals auth.uid() are visible |
| Admin Pusat included in a central payroll run selects central_payroll_items | Only their own rows are visible |
| Manager/Admin Pusat selects central_payroll_runs | Only run headers containing their own payroll item are visible |
| Manager/Admin Pusat opens AKBMS_Penggajian_Pusat.html from the main menu | Menu link is visible; only their own central payroll history and detail are shown; period generation, staff list, pay settings, approval and payment controls are hidden |
| Owner opens AKBMS_Penggajian_Pusat.html | Existing full management interface remains available |
| Manager/Admin Pusat attempts to select another employee's central payroll item by ID | Zero rows returned by RLS |
| Manager/Admin Pusat attempts direct INSERT/UPDATE/DELETE on central payroll tables | Denied; no write policy or authenticated write grant is added |
| Operational Admin (role admin) with no central payroll item selects central payroll tables | No rows visible; role does not imply central payroll membership |
| Anonymous client selects central payroll tables | Denied by table privileges/RLS |
| Any authenticated employee selects central_employee_pay_settings | Still denied unless Owner; this PR does not expose pay-setting configuration |

## Production audit (read-only, 2026-12-15)
- central_payroll_items and central_payroll_runs have RLS enabled.
- Authenticated has SELECT table privileges but no INSERT/UPDATE/DELETE privileges.
- Existing policies allowed Owner-only reads, so central employees could not read their own central payroll items even when included in a payroll run.
- No central payroll runs or items currently exist, so positive self-service visibility requires synthetic QA data in a non-production database.

## Safety and rollout
- Transactional policy-only migration; no data is changed.
- Static JavaScript syntax check passed for AKBMS_Penggajian_Pusat.html and AKBMS_Menu_Utama_Sederhana.html.
- No production migration or deployment is performed by this PR.
- Validate all positive and negative role tests before release.