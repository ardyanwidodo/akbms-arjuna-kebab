# Active-profile guard for attendance recording

## Why this follow-up exists

The shared role helpers are hardened by migration 20261213000400, but the live attendance RPC determines eligibility by querying branch_memberships directly. A stale membership row could therefore remain sufficient for attendance unless the RPC checks account state itself.

## Change

Migration 20261213000600 replaces public.akbms_record_attendance with the same attendance behavior and an additional fail-closed check through private.akbms_actor_is_active() immediately after validating auth.uid().

The check requires:
- A matching profiles row with is_active = true.
- No linked employee_records row whose employment_status is anything other than active.

The function keeps the existing controls for active users:
- Active outlet required.
- Only check_in accepted.
- Valid GPS coordinates.
- Assigned branch membership and role rules.
- Photo path must belong to the caller and match a private Storage object.
- Cashier geofence enforcement uses the outlet radius (default 100m).
- Optional schedule must match the employee, branch, and Jakarta date.
- One check-in per Jakarta date.

## Compatibility

- Active cashier, branch manager, and central Admin retain the same attendance eligibility as before.
- Owner attendance behavior is not expanded; this change preserves the existing membership-role rules.
- No email confirmation is required for this check.
- No change is made to the attendance photo bucket or existing attendance rows.

## Tests

Disposable PostgreSQL 16 integration workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions

The test suite applies migration 00400 first, then the attendance migration. It checks successful attendance for active cashier, branch manager, and central Admin; rejects an inactive profile with a stale membership; rejects an active profile linked to a resigned employee record; and verifies authenticated-only execution grants.

## Release gates

- Draft PR only; no production migration has been applied.
- This migration depends on PR #6's migration 00400. Keep PR #6 as its base/dependency.
- Full Supabase staging must verify the actual table constraints, Storage owner behavior, RLS interactions, and geofence behavior.
- Continue the separate audit for direct-authorizing reporting RPCs and self-scoped RLS/Storage policies.
