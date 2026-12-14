-- Allow an assigned Branch Manager to create an additional outlet.
-- The creator is automatically assigned as branch_manager on the new outlet.
-- Owner and existing global-manager behavior remains unchanged.

begin;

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
  v_is_assigned_manager boolean;
begin
  if v_uid is null then
    raise exception 'Sesi login tidak valid.';
  end if;

  v_is_owner := public.is_owner();

  select exists (
    select 1
    from public.branch_memberships bm
    join public.branches b on b.id = bm.branch_id
    where bm.user_id = v_uid
      and bm.role = 'branch_manager'
      and b.is_active = true
  )
  into v_is_assigned_manager;

  if not (v_is_owner or public.is_global_manager() or v_is_assigned_manager) then
    raise exception 'Hanya Owner atau Manager Cabang aktif yang dapat menambahkan outlet.';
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

  if p_geofence_radius_m is null
     or p_geofence_radius_m < 10
     or p_geofence_radius_m > 1000 then
    raise exception 'Radius absensi harus 10 sampai 1.000 meter.';
  end if;

  insert into public.branches(
    branch_code, branch_name, address, latitude, longitude,
    geofence_radius_m, geofence_enabled, is_active
  )
  values(
    upper(trim(p_branch_code)), trim(p_branch_name),
    nullif(trim(p_address),''), p_latitude, p_longitude,
    p_geofence_radius_m, p_geofence_enabled, p_is_active
  )
  returning * into v_branch;

  if not v_is_owner then
    insert into public.branch_memberships(user_id, branch_id, role)
    values(v_uid, v_branch.id, 'branch_manager');
  end if;

  return v_branch;
end;
$function$;

commit;
