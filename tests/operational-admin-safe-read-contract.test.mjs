import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync("supabase/migrations/20261216003800_admin_safe_read_surfaces.sql", "utf8");
const original = readFileSync("supabase/migrations/20261213000500_operational_admin_permissions.sql", "utf8");
const authorization = readFileSync("supabase/migrations/20261213000400_active_profile_role_guards.sql", "utf8");

test("remove direct operational Admin reads of sensitive tables and photos", () => {
  for (const policy of [
    "operational_admin_branches_read",
    "operational_admin_profiles_read",
    "operational_admin_employee_records_read",
    "operational_admin_schedules_read",
    "operational_admin_attendance_read",
    "operational_admin_employee_pay_settings_read",
    "operational_admin_payroll_items_read",
    "operational_admin_payroll_runs_read",
    "operational_admin_cash_sessions_read",
    "operational_admin_attendance_photo_read"
  ]) {
    assert.match(sql, new RegExp("drop policy if exists " + policy, "i"));
  }
  assert.match(original, /create policy operational_admin_cash_sessions_read/i);
  assert.match(original, /create policy operational_admin_attendance_photo_read/i);
});

test("branch direct read blocks operational Admin even with legacy branch memberships", () => {
  assert.match(sql, /drop policy if exists operational_admin_branches_read on public\.branches/i);
  assert.match(sql, /not public\.is_operational_admin\(\)\s+and public\.is_branch_member\(id\)/i);
  assert.match(sql, /public\.is_global_admin\(\)/i);
});

test("safe employee and attendance RPCs omit sensitive employee and location fields", () => {
  const employee = sql.slice(sql.indexOf("function public.akbms_admin_read_employee_directory"), sql.indexOf("-- Schedule feed"));
  assert.match(employee, /full_name text[\s\S]*position_name text[\s\S]*branch_id uuid[\s\S]*employment_status text/i);
  assert.doesNotMatch(employee, /phone text|email text|ktp|storage_path|auth_user_id/i);

  const attendance = sql.slice(sql.indexOf("function public.akbms_admin_read_attendance"), sql.indexOf("-- Direct-use stock summary"));
  assert.match(attendance, /location_accuracy_m double precision/i);
  assert.doesNotMatch(attendance, /latitude|longitude|photo_path|notes text/i);
});

test("schedule and stock read RPCs are active-Admin-only and range bounded", () => {
  assert.match(sql, /not private\.akbms_actor_is_active\(\) or not public\.is_operational_admin\(\)/i);
  assert.match(sql, /p_to - p_from > 90/i);
  assert.match(sql, /function public\.akbms_admin_read_schedules\(date,date\)/i);
  assert.match(sql, /function public\.akbms_admin_read_direct_use_stock\(\)/i);
});

test("safe read RPCs are authenticated-only", () => {
  for (const signature of [
    "akbms_admin_read_branches()",
    "akbms_list_pos_branches()",
    "akbms_admin_read_employee_directory()",
    "akbms_admin_read_schedules(date,date)",
    "akbms_admin_read_attendance(date,date)",
    "akbms_admin_read_direct_use_stock()"
  ]) {
    assert.ok(sql.includes("revoke all on function public." + signature + " from public, anon"));
    assert.ok(sql.includes("grant execute on function public." + signature + " to authenticated"));
  }
});

test("POS branch picker rejects inactive actors before listing outlets", () => {
  const picker = sql.slice(
    sql.indexOf("function public.akbms_list_pos_branches"),
    sql.indexOf("-- Employee directory")
  );
  assert.match(picker, /language plpgsql[\s\S]*security definer[\s\S]*set search_path = ''/i);
  assert.match(picker, /if not private\.akbms_actor_is_active\(\) then[\s\S]*raise exception/i);
  assert.match(picker, /where public\.can_operate_pos_branch\(b\.id\)/i);
});

test("operational Admin migration does not introduce write policies or grants", () => {
  assert.doesNotMatch(sql, /create\s+policy\s+operational_admin_[a-z0-9_]+\s+on[\s\S]*?for\s+(insert|update|delete|all)\b/i);
  assert.doesNotMatch(sql, /grant\s+(insert|update|delete|all)\b[\s\S]*?to\s+authenticated/i);
  assert.doesNotMatch(sql, /grant\s+[^;]*\b(insert|update|delete|all)\b[^;]*\bon\s+public\./i);
});


test("branch directory policy preserves global Manager while excluding operational Admin", () => {
  const policy = sql.slice(sql.indexOf("create policy branch_read"), sql.indexOf("-- Safe branch directory"));
  assert.match(policy, /public\.is_global_admin\(\)/i);
  assert.match(policy, /not public\.is_operational_admin\(\)[\s\S]*public\.is_branch_member\(id\)/i);
  assert.match(authorization, /create or replace function public\.is_branch_member\(target_branch uuid\)[\s\S]*public\.is_global_manager\(\)/i);
});

test("operational Admin warehouse writes remain supplier ingredient receipts only", () => {
  const warehouse = original.slice(
    original.indexOf("create or replace function public.akbms_adjust_warehouse_stock"),
    original.indexOf("-- Treat the operational Admin")
  );
  assert.match(warehouse, /v_is_admin and p_movement_type <> 'receipt'/i);
  assert.match(warehouse, /v_is_admin or product_type = 'ingredient'/i);
  assert.match(warehouse, /p_movement_type not in \('opening','receipt','adjustment_in','adjustment_out'\)/i);
  assert.match(warehouse, /grant execute on function public\.akbms_adjust_warehouse_stock\(uuid,text,numeric,text\) to authenticated/i);
});


test("every safe-read RPC declares an explicit active-actor and role guard", () => {
  const guards = new Map([
    ["akbms_admin_read_branches", /not private\\.akbms_actor_is_active\\(\\) or not public\\.is_operational_admin\\(\\)/i],
    ["akbms_list_pos_branches", /not private\\.akbms_actor_is_active\\(\\)/i],
    ["akbms_admin_read_employee_directory", /not private\\.akbms_actor_is_active\\(\\) or not public\\.is_operational_admin\\(\\)/i],
    ["akbms_admin_read_schedules", /not private\\.akbms_actor_is_active\\(\\) or not public\\.is_operational_admin\\(\\)/i],
    ["akbms_admin_read_attendance", /not private\\.akbms_actor_is_active\\(\\) or not public\\.is_operational_admin\\(\\)/i],
    ["akbms_admin_read_direct_use_stock", /not private\\.akbms_actor_is_active\\(\\) or not public\\.is_operational_admin\\(\\)/i]
  ]);

  for (const [name, guard] of guards) {
    const start = sql.indexOf("function public." + name + "(");
    assert.notEqual(start, -1, name + " definition exists");
    const end = sql.indexOf("$function$;", start);
    assert.notEqual(end, -1, name + " function body terminates");
    const definition = sql.slice(start, end);
    assert.match(definition, /security definer/i, name + " is security definer");
    assert.match(definition, /set search_path = ''/i, name + " has an empty search_path");
    assert.match(definition, guard, name + " checks the intended active actor and role");
    assert.ok(definition.indexOf("raise exception") < definition.indexOf("return query"), name + " rejects unauthorized actors before returning rows");
  }
});
