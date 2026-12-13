-- Enforce the business rule at the database boundary: cashier geofence radius is exactly 100m.
-- The Data Master UI already submits 100m, but this protects direct RPC callers too.
-- No existing outlet or coordinate is changed by this migration.

create or replace function public.akbms_create_branch(
  p_branch_code text,
  p_branch_name text,
  p_address text default null,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_geofence_radius_m integer default 100,
  p_geofence_enabled boolean default true,
  p_is_active boolean default true
)
returns public.branches
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_branch public.branches;
  v_is_owner boolean;
begin
  if v_uid is null then
    raise exception 'Sesi login tidak valid.';
  end if;

  v_is_owner := public.is_owner();
  if not (v_is_owner or public.is_global_manager()) then
    raise exception 'Hanya Owner atau Manager Global yang dapat menambahkan outlet.';
  end if;

  if nullif(trim(p_branch_code),'') is null
     or nullif(trim(p_branch_name),'') is null then
    raise exception 'Kode dan nama outlet wajib diisi.';
  end if;

  if p_latitude is null or p_longitude is null
     or p_latitude < -90 or p_latitude > 90
     or p_longitude < -180 or p_longitude > 180 then
    raise exception 'Koordinat GPS outlet tidak valid.';
  end if;

  if p_geofence_radius_m is distinct from 100 then
    raise exception 'Radius absensi Kasir ditetapkan tepat 100 meter.';
  end if;

  insert into public.branches(
    branch_code, branch_name, address, latitude, longitude,
    geofence_radius_m, geofence_enabled, is_active
  )
  values(
    upper(trim(p_branch_code)), trim(p_branch_name), nullif(trim(p_address),''),
    p_latitude, p_longitude, 100, coalesce(p_geofence_enabled,true), p_is_active
  )
  returning * into v_branch;

  if not v_is_owner then
    insert into public.branch_memberships(user_id,branch_id,role)
    values(v_uid,v_branch.id,'branch_manager');
  end if;

  return v_branch;
end;
$function$;

revoke all on function public.akbms_create_branch(text,text,text,double precision,double precision,integer,boolean,boolean) from public, anon;
grant execute on function public.akbms_create_branch(text,text,text,double precision,double precision,integer,boolean,boolean) to authenticated;
