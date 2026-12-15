# QA — Attendance geofence and WIB date handling

## Scope
This change hardens employee/cashier check-in so the 100m outlet geofence cannot be bypassed by leaving the outlet geofence disabled or its coordinates unset. It also makes attendance and schedule date boundaries explicitly use Asia/Jakarta (WIB), independent of the device timezone, in the employee, manager-schedule, and Owner attendance modules.

## Preconditions
- Apply the migration only in a non-production test database first.
- Create synthetic employee, Manager Cabang, and Admin Pusat accounts.
- Configure one active outlet with latitude/longitude, geofence enabled, and radius 100m.
- Keep a second active test outlet with geofence disabled or missing coordinates.
- Use private attendance-photo storage and upload each test photo under that test user's own UUID folder.

## Required tests

| Test | Expected result |
|---|---|
| Employee checks in at assigned active outlet, within 100m, GPS accuracy within radius, valid own photo | Accepted |
| Employee checks in more than 100m from assigned outlet | Rejected by server RPC |
| Employee checks in at outlet with geofence disabled | Rejected; instruct Owner to configure outlet |
| Employee checks in at outlet with missing latitude or longitude | Rejected; no fallback to unrestricted attendance |
| Employee has a Manager membership at another outlet but is an employee at this outlet | Employee geofence still enforced |
| Manager Cabang checks in at an outlet allowed by their membership | Accepted without employee geofence |
| Global Manager or Admin Pusat checks in at an outlet allowed by their global membership | Accepted without employee geofence |
| Employee submits a photo path outside their own UUID folder | Rejected |
| Employee submits a photo that is not present in private attendance storage | Rejected |
| Employee checks in twice on the same WIB calendar date, including across two outlets | Second check-in rejected |
| Employee supplies a schedule ID belonging to another employee, outlet, or date | Rejected |
| Employee checks in without a schedule ID | Accepted if other attendance requirements pass; schedules remain flexible |
| Device timezone is changed away from WIB | Employee schedule list, Manager schedule form, Owner schedule form, dashboard counts, and attendance history still use WIB |
| Check-in occurs near 00:00 WIB | It is grouped into the correct WIB business date |

## Production configuration audit (read-only, 2026-12-15)
- Two active outlets already have coordinates, geofencing enabled, and a 100m radius.
- One active outlet (ARJUNA TEST) has no coordinates and geofencing disabled. After this migration, employee/cashier attendance there will be rejected until Owner configures its location and enables geofencing.
- The production attendance table currently has one row, so end-to-end payroll/attendance verification is not possible from existing production records.
- Production has 1,925 schedule rows. There are 462 duplicate employee/outlet/date groups, each containing two identical shift-time rows. Their created_at timestamps fall within a three-second window on 2026-12-12 WIB, consistent with a repeated batch insertion. The current duplicate-schedule guard is present; this PR does not delete or rewrite existing schedule rows. This PR does not delete or rewrite existing schedule rows.

## Safety and rollout
- The migration is transactional and changes only the two attendance functions.
- No production migration, Edge Function deployment, or Pages deployment is performed by this PR.
- Validate with synthetic accounts in a non-production database before applying to production.
- Do not remove duplicate schedules or change outlet coordinates without Owner review.