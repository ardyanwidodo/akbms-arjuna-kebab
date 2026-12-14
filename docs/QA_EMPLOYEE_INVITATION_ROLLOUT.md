# AKBMS employee invitation rollout checklist

This change is staged in PR #18. Do not deploy to production until the checklist is completed.

## Preconditions
- Confirm the Supabase project URL and publishable key in both HTML pages match the target project.
- Confirm the GitHub Pages base path is `/akbms-arjuna-kebab/`.
- Confirm the Owner account has a global `branch_memberships` row with `role='owner'` and `branch_id IS NULL`.
- Keep the existing email invitation Edge Function active for legacy invitations.

## Apply in a development environment first
1. Apply `20261214_employee_invitation_tokens.sql`.
2. Apply `20261215_require_employee_invitation_for_onboarding.sql`.
3. Deploy `akbms-create-employee-link` with JWT verification enabled.
4. Deploy `akbms-register-employee-link` with JWT verification disabled; the function validates the high-entropy invitation token and claims it server-side.
5. Publish the two HTML pages and menu update to the development Pages environment.

## Positive tests
- Owner can create a link; central admin can create a link.
- Branch manager, cashier/employee, anonymous user, and a logged-out browser cannot create a link.
- Valid token plus matching invited email creates one confirmed Auth user without sending an email verification message.
- User can sign in, upload their own KTP to the private `employee-ktp` bucket, and complete onboarding.
- Completed registration creates an employee record and marks the invitation accepted; no role or branch membership is assigned until Owner assigns it.

## Negative tests
- Wrong email, altered token, expired token, and already-used token are rejected.
- Existing Auth user email is rejected by link creation; no existing account/password/role is changed.
- Email already present on an `employee_records` row is rejected at link creation; Owner must use Data Master to link the new Auth account to the existing employee record.
- If an employee record with the same email is created after the invitation, onboarding must reject the duplicate instead of inserting a second employee record.
- Authenticated user with no pending invitation cannot call onboarding successfully.
- Existing AKBMS member cannot use the registration flow to create another employee record.
- KTP upload to another user's UUID folder, wrong bucket, unsupported MIME type, or file larger than 5 MB is rejected.
- Simultaneous attempts to claim the same invitation do not create two users.
- Service-only invitation RPCs (`akbms_auth_email_exists`, `akbms_employee_email_exists`, claim, finalize, release) cannot be executed by `anon` or `authenticated`; Edge Functions using `service_role` can execute them.

## Production rollout gates
- Review SQL and Edge Function logs in development.
- Confirm RLS and private bucket behavior with a non-admin account.
- Confirm the existing invite-by-email flow still works for legacy invitations.
- Only then merge PR #18 and apply migrations/deploy functions in the production project.
- Keep a database backup and a tested rollback plan before production DDL.

## Current verified status
- PR #18 is draft/open and GitHub reports no merge conflict.
- Production migration history does not yet include either migration in this PR.
- No production Edge Function has been deployed by this change.
- Production invitation and Auth records have not been modified by this change.
