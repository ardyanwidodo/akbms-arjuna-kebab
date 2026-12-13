-- Apply the same temporary-schema hardening to SECURITY DEFINER trigger
-- and legacy helper functions. Their table references are schema-qualified;
-- pg_temp is explicitly placed last to prevent temporary-object shadowing.

alter function public.akbms_allocate_direct_use_fifo()
  set search_path = public, pg_temp;

alter function public.akbms_log_product_recipe_change()
  set search_path = public, pg_temp;

alter function public.akbms_pos_addon_rollup()
  set search_path = public, pg_temp;

alter function public.akbms_pos_addon_snapshot_cogs()
  set search_path = public, pg_temp;

alter function public.akbms_pos_rollup()
  set search_path = public, pg_temp;

alter function public.akbms_pos_snapshot_cogs()
  set search_path = public, pg_temp;

alter function public.akbms_rollup_daily_sales_cogs()
  set search_path = public, pg_temp;

alter function public.akbms_snapshot_item_cogs()
  set search_path = public, pg_temp;

alter function public.enforce_attendance_geofence()
  set search_path = public, pg_temp;

alter function public.akbms_record_stock_movement(uuid, uuid, text, numeric, text)
  set search_path = public, pg_temp;
