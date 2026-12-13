# Atomic schedules and employee profile synchronization

## Scope

This change addresses two data-integrity problems:

1. The schedule page previously wrote large recurring schedules in batches of 365 rows. If a later batch failed, earlier batches remained committed, leaving a partially saved period.
2. Editing a linked employee in Data Master updated `employee_records` but did not update the matching `profiles` row, so the name and phone shown in the app could become stale.

## Changes

- Add `akbms_save_employee_schedules(p_branch_id, p_employee_user_id, p_schedules)`.
- Validate the caller's branch-management scope, active branch, and employee membership before inserting.
- Validate the entire JSON batch, reject duplicate dates, invalid times, overlong notes, and batches over 5,000 rows.
- Acquire the same per-employee/branch/date advisory locks as the existing duplicate-schedule trigger, in date order.
- Insert the complete batch in one database transaction. A single invalid or conflicting date rolls back the entire batch.
- Existing dates are still identified by the UI and skipped before the RPC call; a concurrent conflict is rejected safely by the RPC/trigger.
- Add `akbms_update_employee_master(...)` to update the employee record and linked profile in one transaction.
- Linked employee names and phone numbers are synchronized to `profiles`.
- The email on a linked employee record must match the Auth account email; Data Master cannot silently change login identity.
- Status changes for a linked login account are blocked in this general edit flow. The existing role/attendance checks do not consistently use `employment_status`; a separate access-deactivation workflow must be completed before linked staff can safely be marked inactive.
- A linked employee's branch assignment remains controlled by the existing assignment workflow.
- Unlinked employee records can be moved only to a branch the caller is allowed to manage.
- Resigned records remain controlled by the separate archive workflow.

## Deployment

1. Review `supabase/migrations/20261213000300_atomic_schedules_and_profile_sync.sql`.
2. Test the migration and RPCs on a staging Supabase project first.
3. Apply the migration to production only during a controlled rollout after the staging acceptance tests pass.
4. Publish `AKBMS_Jadwal_Manager.html` and `AKBMS_Data_Master.html` together with the migration.
5. Do not delete or rewrite existing schedule rows as part of this deployment.

## Acceptance tests

### Schedules

- Owner can create a one-day schedule for an employee assigned to the selected active branch.
- A branch manager can schedule only for a branch within their management scope.
- A user without branch-management authority is rejected by the RPC even if they call it directly.
- A user cannot schedule an employee who is not assigned to that branch or whose employee record is inactive.
- Inactive or missing branches are rejected.
- A daily schedule is saved as one row.
- A weekly period with more than 365 matching dates is saved in one transaction.
- Existing dates are skipped by the UI; newly selected dates are inserted.
- Duplicate dates inside one payload cause the complete batch to fail.
- If one date conflicts with a concurrently inserted schedule, the complete batch rolls back.
- Invalid date/time, end time not after start time, notes longer than 500 characters, empty payload, and more than 5,000 rows are rejected.
- Verify that a failed batch inserts zero rows.

### Employee master and profiles

- Editing a linked employee's full name updates both `employee_records.full_name` and `profiles.full_name`.
- Editing a linked employee's phone updates both `employee_records.phone` and `profiles.phone`.
- An email different from the linked Auth account email is rejected.
- Changing a linked employee from active to inactive through the general edit RPC is rejected.
- Changing the branch of a linked employee through this form is rejected.
- A branch manager cannot edit an employee record outside their branch.
- An unlinked employee can be moved only to a branch within the caller's authority.
- A resigned employee cannot be edited through this form.
- If the RPC fails, neither the employee record nor the linked profile changes.

## Safety status

- This is a draft implementation only.
- No production migration has been applied.
- No existing schedule or employee data has been modified.
- A disposable PostgreSQL 16 integration suite compiles the migration and tests atomic batch rollback, branch authorization, inactive employee rejection, profile synchronization, and linked email/branch protections. This uses a minimal test schema and is not a substitute for staging tests against the full Supabase schema.
- Full Supabase staging execution, true concurrent-session tests, and end-to-end browser tests remain pending. A dedicated account-deactivation/access-revocation workflow remains a separate follow-up.


## Security follow-up: prevent assignment from reactivating an inactive profile

The assignment RPC is now replaced in this draft migration with a fail-closed version:

- Requires the acting account to have an existing active profile before role checks.
- Takes a transaction-scoped advisory lock keyed by the target Auth UUID, covering the case where no profile row exists yet.
- Locks an existing target profile with `FOR UPDATE`.
- Rejects any existing profile where `is_active IS NOT TRUE`; ordinary assignment cannot reactivate an inactive/orphaned account.
- Updates name/phone on an existing active unassigned profile without touching its active flag.
- Creates a new active profile only when no profile exists.
- Keeps the existing branch/role, confirmed-email, duplicate-membership, and duplicate-employee checks.
- Explicitly revokes default/public and anon execution, granting only authenticated callers.

The disposable PostgreSQL fixtures and tests now cover three cases: inactive orphan denied with no membership created; brand-new Auth account with no profile can be assigned; existing active unassigned profile can be updated and assigned without toggling its active flag.

The future offboarding transaction must take the same target-UID advisory lock before changing profile status or memberships. This migration alone does not implement offboarding or full active-profile enforcement across the six shared role helpers. Full Supabase staging and multi-session concurrency tests remain required.
