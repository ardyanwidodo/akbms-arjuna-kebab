# SECURITY DEFINER search_path policy

AKBMS migrations must preserve a safe `search_path` for every `SECURITY DEFINER` function.

## Preferred configuration

- Use `SET search_path = ''` when the function body schema-qualifies every application object. This avoids resolving application relations or functions through a caller-controlled schema.
- When a function must resolve trusted objects without qualification (for example, Supabase `auth` or `storage` objects), list only the required trusted schemas and place `pg_temp` last, such as `public, auth, storage, pg_temp`.
- Never place `pg_temp` before trusted schemas.
- Do not overwrite an existing empty search path with a broader path merely to make two migrations look uniform. Review the function body first.
- Search-path hardening does not replace explicit authorization checks, RLS, or least-privilege `EXECUTE` grants.

## Integration note

The stock-summary and cash-reconciliation RPCs in migrations `20261213002800` and `20261213002900` deliberately use an empty search path. A later broad `ALTER FUNCTION ... SET search_path = public, pg_temp` would weaken that stricter configuration. Keep those definitions intact unless a reviewed code change proves that a different trusted path is required.

## Regression check

```bash
node --test tests/security-definer-search-path.test.mjs
```

GitHub Actions runs the same contract test when relevant migration, test, or workflow files change. This is a source-level regression check; it does not replace disposable PostgreSQL/Supabase integration testing.