-- Behavioral and privilege checks against a disposable PostgreSQL instance.
DO $privileges$
DECLARE
  fn record;
  acl record;
BEGIN
  FOR fn IN
    SELECT p.oid, p.proname, p.proconfig, p.prosecdef, p.proacl
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'akbms_admin_read_branch_stock',
        'akbms_admin_read_warehouse_stock',
        'akbms_admin_read_transfers'
      )
  LOOP
    IF NOT fn.prosecdef THEN RAISE EXCEPTION '% must be SECURITY DEFINER', fn.proname; END IF;
    IF NOT ('search_path=""' = ANY(coalesce(fn.proconfig, ARRAY[]::text[]))) THEN
      RAISE EXCEPTION '% must pin an empty search_path', fn.proname;
    END IF;
    IF NOT has_function_privilege('authenticated', fn.oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated must execute %', fn.proname;
    END IF;
    IF has_function_privilege('anon', fn.oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'anon must not execute %', fn.proname;
    END IF;
    FOR acl IN
      SELECT * FROM aclexplode(coalesce(fn.proacl, acldefault('f', (SELECT proowner FROM pg_proc WHERE oid=fn.oid))))
    LOOP
      IF acl.grantee = 0 AND acl.privilege_type = 'EXECUTE' THEN
        RAISE EXCEPTION 'PUBLIC must not execute %', fn.proname;
      END IF;
    END LOOP;
  END LOOP;
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='public' AND p.proname IN
      ('akbms_admin_read_branch_stock','akbms_admin_read_warehouse_stock','akbms_admin_read_transfers')) <> 3
  THEN RAISE EXCEPTION 'Expected all three monitoring RPCs to exist'; END IF;
END
$privileges$;

SELECT set_config('akbms.test_active','true',false);
SELECT set_config('akbms.test_admin','true',false);
SET ROLE authenticated;

DO $authorized$
DECLARE
  qty numeric;
  ledger numeric;
  unknown_count bigint;
  v_item_count bigint;
  transfer_qty numeric;
BEGIN
  SELECT quantity_available INTO qty
  FROM public.akbms_admin_read_branch_stock()
  WHERE product_name = 'Saus';
  IF qty IS DISTINCT FROM 3.5 THEN
    RAISE EXCEPTION 'direct-use stock should be 3.5 kg, got %', qty;
  END IF;

  SELECT ledger_quantity, unknown_movement_count INTO ledger, unknown_count
  FROM public.akbms_admin_read_warehouse_stock()
  WHERE product_name = 'Lettuce';
  IF ledger IS DISTINCT FROM 80 OR unknown_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'warehouse ledger mismatch: quantity %, unknown %', ledger, unknown_count;
  END IF;

  SELECT item_count, total_quantity INTO v_item_count, transfer_qty
  FROM public.akbms_admin_read_transfers(current_date,current_date);
  IF v_item_count IS DISTINCT FROM 2 OR transfer_qty IS DISTINCT FROM 9 THEN
    RAISE EXCEPTION 'transfer summary mismatch: items %, quantity %', v_item_count, transfer_qty;
  END IF;
END
$authorized$;

SELECT set_config('akbms.test_active','false',false);
DO $inactive$
BEGIN
  BEGIN
    PERFORM * FROM public.akbms_admin_read_branch_stock();
    RAISE EXCEPTION 'inactive actor unexpectedly read branch stock';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'inactive actor unexpectedly read branch stock' THEN RAISE; END IF;
  END;
END
$inactive$;

SELECT set_config('akbms.test_active','true',false);
SELECT set_config('akbms.test_admin','false',false);
DO $wrong_role$
BEGIN
  BEGIN
    PERFORM * FROM public.akbms_admin_read_warehouse_stock();
    RAISE EXCEPTION 'non-Admin unexpectedly read warehouse stock';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = 'non-Admin unexpectedly read warehouse stock' THEN RAISE; END IF;
  END;
END
$wrong_role$;

SELECT set_config('akbms.test_admin','true',false);
DO $date_range$
BEGIN
  BEGIN
    PERFORM * FROM public.akbms_admin_read_transfers(current_date - 91,current_date);
    RAISE EXCEPTION '91-day date span unexpectedly accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = '91-day date span unexpectedly accepted' THEN RAISE; END IF;
  END;
END
$date_range$;

RESET ROLE;
