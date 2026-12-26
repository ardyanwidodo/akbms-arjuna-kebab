import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync(
  "supabase/migrations/20261216003900_central_payroll_self_read_active_guard.sql",
  "utf8",
);
const actorGuard = readFileSync(
  "supabase/migrations/20261213000400_active_profile_role_guards.sql",
  "utf8",
);

test("RLS uses a callable, narrowly-scoped active-actor wrapper", () => {
  assert.match(migration, /create or replace function public\.akbms_actor_is_active_for_rls\(\)/i);
  assert.match(migration, /security definer\s+set search_path = ''/i);
  assert.match(migration, /revoke all on function public\.akbms_actor_is_active_for_rls\(\)\s+from public, anon/i);
  assert.match(migration, /grant execute on function public\.akbms_actor_is_active_for_rls\(\)\s+to authenticated/i);
  assert.match(migration, /select private\.akbms_actor_is_active\(\)/i);
  assert.doesNotMatch(migration, /using\s*\([\s\S]*?private\.akbms_actor_is_active\(\)/i);
  assert.match(actorGuard, /revoke all on function private\.akbms_actor_is_active\(\)\s+from public, anon, authenticated, service_role/i);
});

test("central payroll self-read requires an active actor and own employee row", () => {
  assert.match(migration, /public\.akbms_actor_is_active_for_rls\(\)/i);
  assert.match(migration, /employee_user_id = \(select auth\.uid\(\)\)/i);
  assert.match(actorGuard, /p\.is_active is true/i);
  assert.match(actorGuard, /er\.employment_status <> 'active'/i);
});

test("central payroll run self-read is limited to own items or Owner", () => {
  assert.match(migration, /public\.is_owner\(\)/i);
  assert.match(migration, /pi\.employee_user_id = \(select auth\.uid\(\)\)/i);
  assert.match(migration, /pi\.payroll_run_id = central_payroll_runs\.id/i);
});

test("self-service policies grant SELECT only and do not add write policies", () => {
  assert.match(migration, /for select\s+to authenticated/i);
  assert.doesNotMatch(migration, /for (?:insert|update|delete|all)/i);
  assert.doesNotMatch(migration, /grant\s+(?:insert|update|delete|all)/i);
});


const payrollPage = readFileSync("AKBMS_Penggajian_Pusat.html", "utf8");

test("central payroll page exposes read-only self view to Manager and Admin Pusat", () => {
  assert.match(payrollPage, /x\.role==='branch_manager'\|\|x\.role==='central_admin'/);
  assert.match(payrollPage, /id="selfView"/);
  assert.match(payrollPage, /document\.querySelectorAll\('\.owner-only'\)/);
  assert.match(payrollPage, /Rincian dibatasi oleh RLS/);
});

test("central payroll mutations remain Owner-only in the UI", () => {
  assert.match(payrollPage, /if\(owner\)\{await loadStaff\(\);await loadPaySettings\(\);\}/);
  assert.match(payrollPage, /owner\?\(r\.status==='draft'/);
  assert.match(payrollPage, /\.owner-only/);
});

test("central payroll detail shows an explicit empty state when RLS returns no visible items", () => {
  assert.match(payrollPage, /if\(!\(data\|\|\[\]\)\.length\)/);
  assert.match(payrollPage, /Belum ada rincian penggajian yang dapat ditampilkan untuk akun ini/);
});


const mainMenu = readFileSync("AKBMS_Menu_Utama_Sederhana.html", "utf8");

test("central payroll menu link is available once to Owner, Manager Cabang, and Admin Pusat", () => {
  assert.match(mainMenu, /data-roles="owner,manajer_cabang,admin_pusat" href="AKBMS_Penggajian_Pusat.html"/);
  assert.equal([...mainMenu.matchAll(/href="AKBMS_Penggajian_Pusat\\.html"/g)].length, 1);
});

test("dashboard date is formatted in Asia/Jakarta", () => {
  assert.match(mainMenu, /timeZone:'Asia\\/Jakarta'/);
});
