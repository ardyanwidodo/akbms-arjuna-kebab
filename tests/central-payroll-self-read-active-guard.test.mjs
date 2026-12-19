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

test("central payroll self-read requires an active actor", () => {
  assert.match(migration, /private\.akbms_actor_is_active\(\)/i);
  assert.match(migration, /employee_user_id = \(select auth\.uid\(\)\)/i);
  assert.match(actorGuard, /p\.is_active is true/i);
  assert.match(actorGuard, /er\.employment_status <> 'active'/i);
});

test("central payroll run self-read is limited to own items or active Owner", () => {
  assert.match(migration, /public\.is_owner\(\)/i);
  assert.match(migration, /pi\.employee_user_id = \(select auth\.uid\(\)\)/i);
  assert.match(migration, /pi\.payroll_run_id = central_payroll_runs\.id/i);
});

test("self-service policies grant SELECT only and do not add write policies", () => {
  assert.match(migration, /for select\s+to authenticated/i);
  assert.doesNotMatch(migration, /for (?:insert|update|delete|all)/i);
  assert.doesNotMatch(migration, /grant\s+(?:insert|update|delete|all)/i);
});
