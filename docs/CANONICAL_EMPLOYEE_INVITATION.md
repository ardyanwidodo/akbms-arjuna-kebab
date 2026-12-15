# Canonical employee invitation flow

## Decision
Use the tokenized `employee_invitations` lifecycle from the WhatsApp/SMS link implementation as the single onboarding path.

- Owner/Admin Pusat creates a high-entropy, one-time token link.
- The candidate opens the link from WhatsApp or SMS and enters the invited email, name, phone, and password.
- The registration Edge Function claims the token atomically, creates a Supabase Auth user with `email_confirm: true`, and finalizes the invite against that user. No email verification message is required.
- The candidate signs in, uploads their own KTP to the private `employee-ktp` bucket, and completes onboarding.
- Onboarding creates the employee record but no role or branch membership. Owner assigns the first role and outlet later.
- The link expires after seven days and is single-use. The raw token is kept in the URL fragment and stored only as a hash in the database.

## Security reconciliation
- Invite creation checks the caller's authenticated identity, active `profiles.is_active`, and global Owner/Admin Pusat role before inserting an invitation.
- Token claim, finalization, and release RPCs are service-role-only.
- Existing Auth email addresses and existing employee email addresses are rejected during invite creation; existing accounts are not overwritten.
- Token claim is atomic and expires stale claims after five minutes. The registration handler recovers only an Auth account carrying the exact invite ID, and requires the original password on retry.
- KTP upload remains private and must be under the candidate's own UUID folder. Onboarding validates the uploaded object.
- The legacy `employee_registration_invites` table is retained for compatibility/audit but revoked from all application roles. Its separate onboarding RPC is revoked, the superseded Edge Function is removed, and the old registration page/menu entry is removed.

## Migration order
1. `20261216003500_employee_invitation_tokens.sql`
2. `20261216003600_require_employee_invitation_for_onboarding.sql`
3. `20261216003700_disable_legacy_employee_invitation_flow.sql`

All files are under `supabase/migrations/`, the Supabase CLI migration directory used by the integration base.

## Validation
- `tests/employee-invitation-token-contract.test.mjs` checks the token lifecycle, active-profile invite creation, pre-confirmed Auth account behavior, onboarding restrictions, and removal of the superseded flow.
- GitHub Actions workflow `Employee invitation token contract tests` runs the contract checks on changes.
- These are static contract checks, not a substitute for live Supabase integration tests.

## Release gates
- Run the full migration chain against a disposable PostgreSQL/Supabase-compatible database.
- Verify Owner and Admin Pusat can create links; inactive accounts, Manager Cabang, Admin operational, employees, and anonymous users cannot.
- Verify wrong email, tampered, expired, and reused tokens fail.
- Verify duplicate Auth email and employee email do not modify existing accounts.
- Verify concurrent token submissions cannot create duplicate accounts.
- Verify KTP private storage, own-UUID ownership, MIME/size limits, and Owner-only first assignment.
- Deploy Edge Functions and Pages only after all integration tests pass and release authorization is given.

## Production safety
No production migration, Auth change, Storage change, Edge Function deployment, or Pages deployment is performed by this branch. No production invitation or employee records are changed.
