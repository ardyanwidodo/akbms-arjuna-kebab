# Active-state guards for service-role assignment RPCs

## Scope

Migration 20261213001000 hardens three service-role-only functions that accept an actor UUID from trusted Edge Functions:

- public.akbms_is_global_admin(uuid)
- public.akbms_apply_employee_assignment(uuid, uuid, uuid, text)
- public.akbms_link_employee_account_atomic(uuid, uuid, uuid, uuid, text)

A private SECURITY DEFINER predicate checks a specified profile exists, is active, and has no linked employee record with non-active employment status. The predicate is not executable by API roles.

## Changes

- Global-admin checks now reject inactive or resigned users, not just stale membership rows.
- Assignment and account-linking RPCs validate the actor's active state before evaluating role membership.
- Assignment validates that the target linked profile is active.
- Account linking rejects an existing inactive target profile rather than attaching a new membership to it.
- Linking and assignment use the same target-UID advisory lock as offboarding where applicable, and abort if the target account link changes while assignment is in progress.
- Existing service-role-only function grants remain service-role-only. The actor UUID arguments are still trusted only because the calling Edge Functions must verify the caller JWT and derive those IDs server-side.

## Tests

Disposable PostgreSQL 16 integration workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions

Tests cover:
- Active Owner and Admin Pusat global-admin checks.
- Inactive and resigned actors with stale Owner memberships.
- Assignment by active Owner.
- Denial for inactive/resigned actors and inactive target profiles.
- Linking a genuinely new account without a profile.
- Linking an existing active orphan profile without changing active state.
- Denial when target profile already exists but is inactive.
- Service-role-only grants remain unchanged.

## Release gates

- Draft only; no production functions or grants were changed.
- Depends on PR #6 active-profile helper migration 00500.
- The deployed Edge Functions that call these RPCs must continue to verify JWTs and derive actor IDs server-side. Never expose these RPCs to authenticated clients or accept a client-supplied actor UUID.
- Full Supabase staging and multi-session concurrency tests remain required.
