# QA — Historical employee roster in branch payroll

## Scope
Branch and central payroll must not lose an employee's earned wages merely because their current role or branch assignment changed after the payroll period. The current assignment table is mutable, so this migration uses current memberships plus active, scoped pay settings with attendance or completed POS sales in the selected period.

## Required tests in a non-production database

| Test | Expected result |
|---|---|
| Current employee at branch with valid active pay settings | Included in payroll, including zero attendance if still assigned |
| Employee worked at Branch A, then was reassigned to Branch B before Branch A payroll is generated; active Branch A pay setting and attendance exist in period | Included in Branch A historical payroll |
| Employee worked at Branch A, then was reassigned to Branch B; completed POS sales exist in Branch A period and active Branch A pay setting exists | Included in Branch A historical payroll and eligible sales bonus is calculated |
| Operational Admin or Manager records POS transactions but has no employee pay setting for the branch | Not treated as a branch employee payroll item |
| Current employee has no applicable active pay setting | Payroll generation fails with a missing-pay-configuration message |
| Former employee has no retained active branch pay setting | Not inferred as an employee from attendance/sales alone; Owner must review historical pay setup |
| Existing employee has a new active pay setting effective mid-period | Payroll generation is rejected with a clear message; it must not silently use the new rate for all days |
| New employee's only/first pay setting starts mid-period | Allowed; their first attendance date is not before their first effective pay setting |
| Employee has a second pay setting effective later in the same payroll period, even if their first setting also started mid-period | Payroll generation is rejected; multiple effective rates in one period are not silently collapsed |
| New rate starts on the first day of the payroll period | Allowed |
| Owner schedules a future rate effective next month before generating this month's payroll; old central setting is now marked inactive | Current month payroll still selects the historical rate effective during that month |
| Existing employee has a mid-period rate change and a later future rate has also been entered (making the mid-period row inactive) | Payroll is still blocked for the period containing the mid-period change |
| Same employee has multiple active pay settings for one branch but no rate change inside the selected period | The latest rate effective on/before period start is used for the period |
| Manager/Admin Pusat changes role after working in the period, with active central pay settings and attendance or completed POS sales in the period | Included in central payroll |
| Employee pay settings are used as a source for central payroll | Not included; branch and central pay settings remain separate scopes |

## Important existing calculation behavior
- Attendance days are counted by distinct WIB calendar date and check_in records only.
- Weekly incentive counts six or more distinct check-in days in a Monday–Sunday calendar week; the incentive is assigned to the payroll period containing that week's Sunday.
- Sales bonus counts completed POS item quantities per creator per transaction date and applies Rp500 to each portion above 25 for that day.
- The current data model stores a single daily_wage and weekly incentive amount on each payroll item. If pay rates change mid-period, the current payroll function still selects the latest applicable pay setting for the period rather than splitting the period by rate-effective dates. This remains a separate known limitation.

## Production audit (read-only, 2026-12-15)
- No branch payroll runs or payroll items currently exist.
- There are two employee pay-setting rows in production, so there is not enough historical data to validate a complete moved-employee payroll scenario.
- No production data is changed by this PR.

## Safety and rollout
- Migration is transactional and replaces akbms_generate_payroll(uuid,date,date,text) and akbms_generate_central_payroll(date,date,text).
- Static JavaScript syntax check passed for AKBMS_Modul_Absensi_Penggajian.html.
- Apply and test only in a non-production database before production rollout.
- Do not generate or approve payroll as part of QA using real employee data.