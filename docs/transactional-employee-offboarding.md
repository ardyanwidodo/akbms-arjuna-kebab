# Transactional employee offboarding (database layer)

## Scope

Migration 20261213000900 introduces an Owner-only RPC, public.akbms_offboard_employee(employee_id, reason, request_id), and an immutable audit table.

Within one database transaction, the RPC:
1. Requires an active Owner.
2. Locks the linked Auth UID using the same advisory-lock key as ordinary assignment, then locks the employee row and rejects a changed link.
3. Rejects any target that currently holds the global Owner role.
4. Marks the employee record resigned and records resignation time/reason.
5. Sets the linked profile inactive.
6. Removes all branch memberships for the target Auth user.
7. Revokes pending invitations reserved to that Auth user and expires them immediately.
8. Inserts an audit event with actor, employee, target Auth UID, reason, previous branch/role snapshot, and request ID.

The audit table is readable by active Owner only. Authenticated clients have no direct INSERT/UPDATE/DELETE privilege. A trigger rejects audit UPDATE/DELETE operations. A request ID makes successful retries idempotent.

Unlinked employee records can also be marked resigned without deleting their history.

## Deliberate protections

- Managers cannot revoke account access. They must escalate to Owner.
- A target with the global Owner role is rejected.
- The function does not delete profiles, Auth users, schedules, attendance, payroll, KTP documents, or other history.
- It does not silently restore memberships or reactivate a profile.
- It does not automatically cancel future schedules; historical and future schedule rows remain for a separate explicit operational decision.
- The same target-UID advisory lock used by ordinary assignment serializes linked-account assignment and offboarding. If the link changes during the initial read/lock sequence, the RPC aborts and asks for a retry.

## Important incomplete step: Supabase Auth ban and session revocation

This migration intentionally performs only the transactional database portion. It cannot ban the Auth user or revoke active Auth sessions inside the PostgreSQL transaction.

The trusted Edge Function must be updated in a separate reviewed change to:
- Verify the caller JWT with Supabase Auth.
- Invoke the Owner-only RPC using the caller's JWT so the database derives the actor from auth.uid().
- After the RPC commits, ban the target Auth user and revoke sessions using the Admin Auth API.
- Return an explicit partial-success result if the database offboarding succeeded but Auth ban/session revocation failed, and allow an idempotent retry using the same request ID.

Until that Edge Function work is complete and deployed, database access is blocked by inactive-profile and removed-membership guards, but the Auth account itself is not yet banned.

## Tests

Disposable PostgreSQL 16 integration workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions

Tests cover:
- Owner-only authorization and inactive Owner denial.
- Refusal to offboard a target Owner.
- Employee record resignation, profile deactivation, membership removal, pending invitation revocation/expiry, and audit snapshot.
- Same-request idempotency and already-offboarded retry behavior.
- Unlinked employee record preservation.
- Owner-only audit reads and no direct authenticated audit writes.

## Dependencies and release gates

- Draft only; no production migration has been applied.
- Depends on PR #6 active-profile role helpers.
- The Edge Function Auth ban/session revocation step is not included in this PR.
- Full Supabase staging and true concurrent assignment/offboarding tests remain required.
- A separate policy decision is still needed for former employees' access to historical payroll statements.
