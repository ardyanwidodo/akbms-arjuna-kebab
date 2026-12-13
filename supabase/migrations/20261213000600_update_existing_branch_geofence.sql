-- Allow Owner and Manager Global to repair GPS/geofence settings on existing outlets.
-- This changes only the selected branch coordinates and radius; it does not move branches
-- or change sales, stock, cash, schedules, attendance, or membership data.

create or replace function public.akbms_update_branch_geofence(
  p_branch_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_geofence_radius_m integer default 100,
  p_geofence_enabled boolean default true
) returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null then
    raise exception 'Login diperlukan.';
  end if;
  if not (public.is_owner() or public.is_global_manager()) then
    raise exception 'Hanya Owner atau Manager Global yang dapat memperbarui koordinat outlet.';
  end if;
  if p_branch_id is null or not exists (
    select 1 from public.branches where id = p_branch_id
  ) then
    raise exception 'Outlet tidak ditemukan.';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude < -90 or p_latitude > 90
     or p_longitude < -180 or p_longitude > 180 then
    raise exception 'Koordinat GPS outlet tidak valid.';
  end if;
  if p_geofence_radius_m is null
     or p_geofence_radius_m < 10
     or p_geofence_radius_m > 1000 then
    raise exception 'Radius absensi harus 10 sampai 1.000 meter.';
  end if;

  update public.branches
  set latitude = p_latitude,
      longitude = p_longitude,
      geofence_radius_m = p_geofence_radius_m,
      geofence_enabled = coalesce(p_geofence_enabled, true)
  where id = p_branch_id;
end;
$function$;

revoke all on function public.akbms_update_branch_geofence(uuid,double precision,double precision,integer,boolean) from public, anon;
grant execute on function public.akbms_update_branch_geofence(uuid,double precision,double precision,integer,boolean) to authenticated;
