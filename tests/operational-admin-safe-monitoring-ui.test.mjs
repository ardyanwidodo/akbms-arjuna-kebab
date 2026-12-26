import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync("supabase/migrations/20261227000100_admin_safe_monitoring_inventory.sql", "utf8");
const ui = readFileSync("AKBMS_Admin_Monitoring_ReadOnly.html", "utf8");
const menu = readFileSync("AKBMS_Menu_Utama_Sederhana.html", "utf8");

function definition(name) {
  const start = sql.indexOf("create or replace function public." + name + "(");
  assert.notEqual(start, -1, name + " definition exists");
  const end = sql.indexOf("$function$;", start);
  assert.notEqual(end, -1, name + " function body terminates");
  return sql.slice(start, end + "$function$;".length);
}

test("Admin inventory and transfer RPCs require an active operational Admin", () => {
  for (const name of [
    "akbms_admin_read_branch_stock",
    "akbms_admin_read_warehouse_stock",
    "akbms_admin_read_transfers"
  ]) {
    const body = definition(name);
    assert.match(body, /language plpgsql[\s\S]*stable[\s\S]*security definer/i);
    assert.match(body, /set search_path = ''/i);
    assert.match(body, /not private\.akbms_actor_is_active\(\) or not public\.is_operational_admin\(\)/i);
    assert.ok(body.indexOf("raise exception") < body.indexOf("return query"));
  }
});

test("branch stock summary includes regular and direct-use ingredients without exposing raw rows", () => {
  const body = definition("akbms_admin_read_branch_stock");
  assert.match(body, /public\.branch_inventory/i);
  assert.match(body, /public\.branch_direct_use_receipts/i);
  assert.match(body, /public\.branch_direct_use_allocations/i);
  assert.match(body, /p\.product_type = 'ingredient'/i);
  assert.match(body, /p\.inventory_mode = 'direct_use'/i);
  assert.doesNotMatch(body, /latitude|longitude|phone|email|photo_path|auth_user_id|notes/i);
});

test("warehouse stock is calculated from the warehouse movement ledger", () => {
  const body = definition("akbms_admin_read_warehouse_stock");
  assert.match(body, /public\.warehouse_movements/i);
  assert.match(body, /'opening','receipt','adjustment_in','return_from_branch'/i);
  assert.match(body, /'adjustment_out','dispatch_to_branch'/i);
  assert.match(body, /unknown_movement_count/i);
  assert.doesNotMatch(body, /created_by|notes|latitude|longitude/i);
});

test("transfer summary is date-bounded and omits notes and actor identifiers", () => {
  const body = definition("akbms_admin_read_transfers");
  assert.match(body, /p_to - p_from > 90/i);
  assert.match(body, /public\.stock_transfers/i);
  assert.match(body, /public\.stock_transfer_items/i);
  assert.match(body, /count\(sti\.id\)/i);
  assert.match(body, /sum\(sti\.quantity_sent\)/i);
  assert.doesNotMatch(body, /dispatch_notes|return_notes|prepared_by|returned_by/i);
});

test("new monitoring RPCs are executable by authenticated users only", () => {
  for (const signature of [
    "akbms_admin_read_branch_stock()",
    "akbms_admin_read_warehouse_stock()",
    "akbms_admin_read_transfers(date,date)"
  ]) {
    assert.ok(sql.includes("revoke all on function public." + signature + " from public, anon"));
    assert.ok(sql.includes("grant execute on function public." + signature + " to authenticated"));
  }
});

test("operational Admin uses safe RPCs instead of the legacy overview", () => {
  assert.match(ui, /const isAdmin=memberships\.some\(x=>x\.role==='admin'&&x\.branch_id===null\)/);
  assert.match(ui, /if\(isAdmin\)\{\s*mode='safe'/);
  assert.match(ui, /await safeAdminLoad\(\)/);
  for (const name of [
    "akbms_admin_read_employee_directory",
    "akbms_admin_read_schedules",
    "akbms_admin_read_attendance",
    "akbms_admin_read_branch_stock",
    "akbms_admin_read_warehouse_stock",
    "akbms_admin_read_transfers"
  ]) assert.ok(ui.includes("sb.rpc('" + name + "'"));
  assert.match(ui, /else if\(isCentralAdmin\|\|isOwner\)[\s\S]*akbms_admin_read_overview/);
});

test("operational Admin display fields exclude employee PII and precise attendance details", () => {
  const safeBlock = ui.slice(ui.indexOf("const safeFields"), ui.indexOf("const labels"));
  assert.doesNotMatch(safeBlock, /phone|email|notes|latitude|longitude|photo_path|auth_user_id/i);
  assert.match(safeBlock, /location_accuracy_m/);
  assert.doesNotMatch(safeBlock, /latitude|longitude/);
});

test("monitoring menu is available to operational Admin and Admin Pusat", () => {
  assert.match(menu, /data-roles="owner,admin_pusat,admin" href="AKBMS_Admin_Monitoring_ReadOnly\.html"/);
});
