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

## Auth ban and access-token behavior

The same draft branch now includes a replacement for `akbms-archive-employee`:
- The Edge Function keeps JWT verification enabled and independently verifies the caller with `auth.getUser()`.
- It does not trust a client-supplied actor ID or perform its own role decision. It calls the Owner-only RPC using the caller's JWT; the database derives the actor from `auth.uid()`.
- Only after the database transaction commits does it use the Auth Admin API to ban the target account.
- If the database transaction succeeds but the Auth ban fails, the function returns HTTP 202 with `database_offboarded=true`, `auth_banned=false`, and the same request ID can be retried safely.
- If the Auth ban succeeds, the response states that the database and Auth ban are complete.

**Important token limitation:** a ban does not make already-issued access JWTs instantly disappear. Those JWTs may remain cryptographically valid until their expiry. The active-profile, role-helper, RLS, and Storage gates in the dependent migrations deny AKBMS data access immediately after the database transaction. The Edge Function does not read or expose employee refresh tokens or attempt unsupported direct edits to Supabase Auth internals.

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
- The Edge Function ban step is included in this draft branch; full staging must verify the deployed Auth ban behavior and partial-success retry.
- Full Supabase staging and true concurrent assignment/offboarding tests remain required.
- A separate policy decision is still needed for former employees' access to historical payroll statements.
