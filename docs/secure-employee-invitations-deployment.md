# Secure employee invitations — deployment and test checklist

## Scope

This change replaces email-delivered employee invitations with one-time links that an Owner or Admin Pusat can share manually through WhatsApp or SMS. It does not send messages automatically and does not require a paid messaging provider.

## Deployment order

Schedule a short maintenance window and pause new employee invitations while the three layers are switched together. The database migration intentionally disables the old open-registration RPC; pending legacy email invitations will no longer complete through the old flow and must be reissued after deployment.

1. Review and apply `supabase/migrations/20261213000100_secure_employee_invitations.sql` to the intended Supabase project.
2. Deploy `supabase/functions/akbms-invite-employee/index.ts` as Edge Function `akbms-invite-employee` with **Verify JWT disabled**. The function handles authentication itself for create/revoke actions by validating the bearer token with Supabase Auth and checking `akbms_is_global_admin`. The public validate action only reveals the destination phone to a caller who already has the high-entropy invitation token.
3. No email-confirmation callback is required for this invitation flow. Keep the existing Site URL and other required redirect URLs unchanged for normal login and password recovery.
4. Publish the updated `AKBMS_Login.html`, `AKBMS_Daftar_Karyawan.html`, and `AKBMS_Undang_Karyawan.html` together. Do not publish only one page from this flow.
5. Verify the live flow with a dedicated test phone number and test email before inviting real employees.

## Security properties

- The invitation token is generated from 32 cryptographically random bytes.
- Only the SHA-256 hash is stored in `employee_invitations.token_hash`; the raw token is delivered in the invitation URL.
- The invitation URL uses a URL fragment on first delivery, so the token is not sent in the initial HTTP request to GitHub Pages.
- Invitations expire after seven days and can be accepted once. A new invitation to the same phone revokes its prior pending invitation atomically. If an account was already created for that pending invitation but onboarding was not completed, its account reservation is carried to the replacement link so the candidate can resume with the same login credentials.
- The old three-argument onboarding RPC is deliberately closed. The new onboarding RPC requires the token, matching phone digits, an unassigned auth account reserved to that exact invitation, and a private KTP object owned by that account. The registration function creates the Auth user with `email_confirm: true`; the candidate does not receive or need an email verification link. This Auth flag is set by the trusted server and does not prove that the candidate owns the mailbox. At account creation, the invitation is reserved to that Auth user ID; the onboarding RPC rejects attempts from a different or unreserved account.
- Owner/Admin Pusat create and revoke actions are authenticated server-side. UI visibility is not treated as authorization.
- The messaging action is manual: WhatsApp/SMS opens with a prefilled message; the sender must press Send.
- The link is a bearer credential, not phone-number OTP verification. Anyone who receives a forwarded link may attempt to use it; instruct the recipient not to share it. A future OTP step would require a configured SMS verification provider and may incur charges.
- Normal replacement of a still-pending invitation carries forward an account reservation so interrupted signup can resume. If you suspect the old link was forwarded or compromised, revoke it first in the invitation list, then create a new invitation; this deliberately does not carry the old account reservation forward.

## Manual test cases

- Owner creates an invitation using a local format such as `081234567890`; the stored/displayed number is normalized to `6281234567890`.
- Admin Pusat can create and revoke; branch manager and employee cannot.
- Invalid, expired, revoked, already accepted, and random tokens are rejected.
- A candidate with a different phone number is rejected by the database RPC.
- The registration Edge Function creates the account with `email_confirm: true` without sending a verification email, reserves the invitation to that Auth user, and establishes a session; verify that the candidate can proceed immediately.
- Retry registration after simulating a lost response; the same reserved account should be signed in rather than duplicated.
- Create a replacement invitation after account creation but before KTP submission; the new link should retain the account reservation and allow the same credentials to resume.
- An already assigned account cannot complete onboarding.
- An account not reserved to the invitation cannot complete onboarding.
- If the candidate reloads the registration page after account creation, the same browser tab resumes only when the current session belongs to the account reserved by that invitation.
- A valid invitation can create only one reserved Auth account; only that account can complete onboarding once. A second acceptance attempt fails.
- The old three-argument `akbms_complete_employee_onboarding` call fails.
- KTP upload remains private and cannot be read by the candidate after upload through public URLs.
- Two simultaneous invitation creations for one phone result in at most one pending invitation.
- Test direct account creation and immediate session establishment on Android Chrome; confirm no confirmation email is sent or required.

## Rollback considerations

Do not simply restore the old open self-registration page or re-enable the old three-argument onboarding RPC. That would reopen the self-registration gap. If this feature must be rolled back, first disable employee onboarding safely and plan a compatible rollback migration.
