import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";

const read = (path) => readFileSync(path, "utf8");
const tokenMigration = read("supabase/migrations/20261216003500_employee_invitation_tokens.sql");
const onboardingMigration = read("supabase/migrations/20261216003600_require_employee_invitation_for_onboarding.sql");
const legacyDisableMigration = read("supabase/migrations/20261216003700_disable_legacy_employee_invitation_flow.sql");
const createInvite = read("supabase/functions/akbms-create-employee-link/index.ts");
const registerInvite = read("supabase/functions/akbms-register-employee-link/index.ts");
const registrationPage = read("AKBMS_Daftar_Karyawan_Token.html");
const createPage = read("AKBMS_Buat_Link_Undangan.html");
const menu = read("AKBMS_Menu_Utama_Sederhana.html");

test("token invitation has unique hashes and one-use atomic claim/finalize RPCs", () => {
  assert.match(tokenMigration, /create unique index if not exists employee_invitations_token_hash_key/i);
  assert.match(tokenMigration, /akbms_claim_employee_invitation_token/i);
  assert.match(tokenMigration, /status = 'pending'/i);
  assert.match(tokenMigration, /expires_at > now\(\)/i);
  assert.match(tokenMigration, /akbms_finalize_employee_invitation_token/i);
  assert.match(tokenMigration, /token_hash = null/i);
  assert.match(tokenMigration, /grant execute on function public\.akbms_claim_employee_invitation_token\(text,text,uuid\) to service_role/i);
  assert.match(tokenMigration, /revoke all on function public\.akbms_claim_employee_invitation_token\(text,text,uuid\) from public, anon, authenticated/i);
});

test("all SECURITY DEFINER invitation and onboarding RPCs use an empty search_path", () => {
  const tokenFunctions = tokenMigration.match(/security definer\\s+set search_path = ''/gi) || [];
  const onboardingFunctions = onboardingMigration.match(/security definer\\s+set search_path = ''/gi) || [];
  assert.equal(tokenFunctions.length, 5, "all five token RPCs must use an empty search_path");
  assert.equal(onboardingFunctions.length, 1, "onboarding RPC must use an empty search_path");
  assert.doesNotMatch(tokenMigration, /set search_path = (?:public|auth)/i);
  assert.doesNotMatch(onboardingMigration, /set search_path = (?:public|auth)/i);
});

test("invitation creator rejects inactive profiles before checking global role", () => {
  const activeCheck = createInvite.indexOf('.from("profiles")');
  const roleCheck = createInvite.indexOf('rpc("akbms_is_global_admin"');
  assert.ok(activeCheck >= 0 && roleCheck > activeCheck);
  assert.match(createInvite, /if \(!profile\?\.is_active\) return json\(\{ error: "Akun tidak aktif dan tidak dapat membuat undangan\."/);
  assert.match(createInvite, /employee_invitations/);
  assert.match(createInvite, /AKBMS_Daftar_Karyawan_Token\.html#token=/);
});

test("registration consumes token server-side and creates a pre-confirmed account without email verification", () => {
  assert.ok(registerInvite.indexOf("akbms_claim_employee_invitation_token") < registerInvite.indexOf("auth.admin.createUser"));
  assert.match(registerInvite, /email_confirm:\s*true/);
  assert.match(registerInvite, /akbms_finalize_employee_invitation_token/);
  assert.match(registerInvite, /deleteUser\(created\.user\.id\)/);
  assert.match(registerInvite, /akbms_release_employee_invitation_claim/);
});

test("onboarding requires the invited account and leaves role assignment to Owner", () => {
  assert.match(onboardingMigration, /invited_auth_user_id = v_uid/i);
  assert.match(onboardingMigration, /status = 'pending'/i);
  assert.match(onboardingMigration, /expires_at > now\(\)/i);
  assert.match(onboardingMigration, /menunggu penempatan outlet dan penetapan peran oleh Owner/i);
  assert.match(onboardingMigration, /akbms_complete_employee_onboarding/);
});

test("superseded registration lifecycle is disabled and not exposed in the menu", () => {
  assert.match(legacyDisableMigration, /revoke all on public\.employee_registration_invites/i);
  assert.match(legacyDisableMigration, /revoke all on function public\.akbms_complete_employee_invited_onboarding/i);
  assert.equal(existsSync("supabase/functions/akbms-employee-registration/index.ts"), false);
  assert.equal(existsSync("AKBMS_Daftar_Karyawan_Invite.html"), false);
  assert.match(menu, /AKBMS_Buat_Link_Undangan\.html/);
  assert.doesNotMatch(menu, /AKBMS_Undang_Karyawan\.html/);
});

test("registration UI uses the canonical one-time token and private KTP onboarding RPC", () => {
  assert.match(registrationPage, /akbms-register-employee-link/);
  assert.match(registrationPage, /akbms_complete_employee_onboarding/);
  assert.match(registrationPage, /employee-ktp/);
  assert.match(registrationPage, /Email tidak perlu diverifikasi/);
  assert.match(createPage, /akbms-create-employee-link/);
});
