import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = (path) => readFileSync(path, 'utf8');

function functionDefinition(sql, qualifiedName) {
  const escaped = qualifiedName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const start = sql.search(new RegExp('create\\s+or\\s+replace\\s+function\\s+' + escaped + '\\s*\\(', 'i'));
  assert.notEqual(start, -1, `Missing function definition: ${qualifiedName}`);
  const end = sql.indexOf('$function$;', start);
  assert.notEqual(end, -1, `Unterminated function definition: ${qualifiedName}`);
  return sql.slice(start, end + '$function$;'.length);
}

test('fully-qualified stock and financial RPCs keep an empty search_path', () => {
  const stock = read('supabase/migrations/20261213002900_secure_remaining_stock_and_financial_read_rpcs.sql');
  const cash = read('supabase/migrations/20261213002800_cash_reconciliation_admin_read.sql');
  for (const [sql, name] of [
    [stock, 'public.akbms_get_branch_direct_use_stock'],
    [stock, 'public.akbms_get_financial_report'],
    [cash, 'public.akbms_get_cash_reconciliation'],
  ]) {
    assert.match(functionDefinition(sql, name), /set\\s+search_path\\s*=\\s*''/i, `${name} must retain an empty search_path`);
  }
});

test('attendance RPC places trusted schemas before pg_temp', () => {
  const sql = read('supabase/migrations/20261213001300_enforce_cashier_geofence.sql');
  const definition = functionDefinition(sql, 'public.akbms_record_attendance');
  assert.match(definition, /set\\s+search_path\\s*=\\s*public\\s*,\\s*auth\\s*,\\s*storage\\s*,\\s*pg_temp/i);
});

test('shared SECURITY DEFINER helper migrations keep pg_temp last', () => {
  for (const path of [
    'supabase/migrations/20261213001600_harden_remaining_rpc_search_paths.sql',
    'supabase/migrations/20261213001800_harden_trigger_search_paths.sql',
  ]) {
    const sql = read(path);
    const statements = [...sql.matchAll(/alter\\s+function\\s+[^;]+?set\\s+search_path\\s*=\\s*([^;]+);/gi)];
    assert.ok(statements.length > 0, `No search_path statements found in ${path}`);
    for (const statement of statements) {
      assert.match(statement[1].trim(), /(?:^|,\\s*)pg_temp$/i, `pg_temp must be last in ${path}: ${statement[0]}`);
    }
  }
});
