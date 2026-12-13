# Active-profile guards for shared role helpers

## Scope

This draft migration hardens the six shared authorization helpers used by AKBMS policies and RPCs:

- is_owner()
- is_global_admin()
- is_global_manager()
- can_manage_branch(uuid)
- is_branch_member(uuid)
- can_operate_pos_branch(uuid)

It adds one internal predicate in the non-exposed private schema. The predicate fails closed unless auth.uid() has a matching profiles row with is_active = true and does not have a linked employee_records row whose employment_status is not active.

## Preserved role semantics

For active accounts, the existing role model is unchanged:

- Owner remains global Owner, global Admin, branch manager, branch member, and POS operator across branches.
- Admin Pusat remains global Admin and keeps its existing global branch-member/POS scope; it does not gain branch-management authority.
- Global Manager retains its existing all-branch management/member/POS scope.
- Branch Manager remains limited to assigned branches.
- Employee remains a POS operator/member only for the assigned branch.
- An active but unassigned account receives no role permissions.

## Security details

- The internal predicate is SECURITY DEFINER with an empty search_path and fully qualified object references.
- The private schema and predicate are not executable by anon, authenticated, or service_role.
- The six existing public helper functions remain executable by authenticated and not by anon/PUBLIC.
- CREATE OR REPLACE preserves their existing owners; the migration explicitly restores the intended authenticated EXECUTE grants.
- The migration does not remove memberships, ban users, revoke sessions, alter employee records, or modify business data.

## Validation

Disposable PostgreSQL 16 workflow:
https://github.com/ardyanwidodo/akbms-arjuna-kebab/actions/runs/49057691999

Covered:
- Role matrix for Owner, Admin Pusat, global Manager, branch Manager, and employee.
- Existing branch-scope distinctions are preserved.
- Inactive profile with a lingering branch-manager membership is denied by all six helpers.
- Active profile linked to a resigned employee record is denied.
- Active unassigned account and Auth user without a profile are denied.
- Missing auth.uid() fails closed.
- Anonymous execution remains denied; authenticated helper execution remains available.
- Internal predicate execution is denied to anon, authenticated, and service_role; empty search_path is asserted.

## Explicitly not covered

This is only the shared-helper layer. Some authenticated SECURITY DEFINER RPCs authorize directly without calling these helpers, and several self-scoped RLS/Storage policies do not use them. Those require separate, carefully scoped follow-up migrations. In particular, preserve the pending-invitation exception for pre-profile KTP upload and make an explicit policy decision for former employees' historical payroll access.

## Release gate

- Draft only; no production migration or schema change has been applied.
- Apply after the earlier ordered draft migrations (00100–00400) have been reviewed and integrated, or reconcile migration ordering before rollout.
- Run against a full Supabase staging clone, including actual RLS policies, Storage policies, Auth roles, all application RPCs, and all business roles.
- Verify old JWT behavior and branch access before any production deployment.
