# Active-actor RLS and attendance-photo Storage policies

## Scope

Migration 20261213000800 adds a narrowly scoped authenticated RPC wrapper, public.akbms_current_actor_is_active(), around the private active-actor predicate introduced in migration 00500. The wrapper returns only the current caller's active-state boolean and has no user-supplied ID parameter. It is executable by authenticated only.

The wrapper is used by self-scoped and reference-data policies so those policies can apply the same profile/employment gate without exposing the private implementation schema.

Policies updated:
- attendance_records.attendance_read
- branch_memberships.membership_read
- employee_schedules.schedule_read
- profiles.profile_read_self_or_admin
- material_revenue_benchmarks.material_benchmarks_read_authenticated
- pos_addon_ingredients.pos_addon_ingredients_read_authenticated
- product_recipes.recipes_read_authenticated
- products.products_read_authenticated
- storage.objects.attendance_photo_insert_own
- storage.objects.attendance_photo_read_own_or_manager

## Expected behavior

- Active employees can read their own profile, membership, schedule, attendance, and attendance photo.
- Inactive profiles and profiles linked to resigned/non-active employee records cannot use stale JWTs to read those self-scoped rows, read reference data, or upload/read attendance photos.
- Active branch managers retain assigned-branch access to employee profiles, schedules, attendance, memberships, and attendance photos.
- Active unassigned accounts may read their own profile and active reference data, but do not gain employee/branch data.
- Existing role helper write policies continue to use the hardened shared role functions.

## Explicit exclusions

- The employee KTP upload policy and invitee self-read policy are not modified here. PR #1 replaces the legacy broad KTP upload policy with the pending-invitation-bound exception. Apply that reviewed migration before any coordinated rollout.
- Employee invitation policies are not modified.
- Payroll self-read policies are intentionally not changed. A separate business decision is required on whether former employees may retain access to historical payslips.
- The dormant profile UPDATE policy is not changed because authenticated currently lacks UPDATE privilege on profiles.

## Tests

Disposable PostgreSQL 16 integration workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions

Tests verify active employee self-read, inactive and resigned account denial, active manager branch scope, active unassigned reference-data access, attendance-photo upload/read, and the authenticated-only wrapper grant.

## Release gates

- Draft only; no production RLS or Storage policy has been changed.
- Depends on PR #6's migration 00500; this PR is based on the sequential draft branch chain.
- Full Supabase staging must test actual RLS grants, Storage owner semantics, invite onboarding, payroll history decision, and all role combinations before deployment.
