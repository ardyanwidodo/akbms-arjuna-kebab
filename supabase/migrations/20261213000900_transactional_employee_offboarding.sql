-- Owner-only, transactional employee offboarding. Auth ban/session revocation
-- is performed by the trusted Edge Function after this DB transaction commits.

create table if not exists public.employee_access_audit (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  created_by uuid not null,
  target_employee_id uuid not null,
  target_auth_user_id uuid,
  action text not null check (action in ('offboard', 'reactivate')),
  reason text not null check (length(reason) between 1 and 500),
  branch_role_snapshot jsonb not null default '[]'::jsonb,
  request_id uuid not null unique
);

alter table public.employee_access_audit enable row level security;

drop policy if exists employee_access_audit_owner_read
  on public.employee_access_audit;
create policy employee_access_audit_owner_read
  on public.employee_access_audit
  for select to authenticated
  using (public.is_owner());

revoke all on table public.employee_access_audit from public, anon, authenticated, service_role;
grant select on table public.employee_access_audit to authenticated;


create or replace function private.akbms_prevent_employee_access_audit_mutation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  raise exception 'Audit akses karyawan bersifat permanen dan tidak dapat diubah atau dihapus.';
end;
$function$;

revoke all on function private.akbms_prevent_employee_access_audit_mutation()
  from public, anon, authenticated, service_role;

drop trigger if exists employee_access_audit_immutable
  on public.employee_access_audit;
create trigger employee_access_audit_immutable
before update or delete on public.employee_access_audit
for each row execute function private.akbms_prevent_employee_access_audit_mutation();


create or replace function public.akbms_offboard_employee(
  p_employee_id uuid,
  p_reason text,
  p_request_id uuid default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_initial_user uuid;
  v_target_user uuid;
  v_employee public.employee_records%rowtype;
  v_profile_active boolean;
  v_snapshot jsonb;
  v_audit_id uuid;
  v_request_id uuid := coalesce(p_request_id, gen_random_uuid());
  v_already_offboarded boolean;
begin
  if v_actor is null then
    raise exception 'Login diperlukan.';
  end if;
  if not public.is_owner() then
    raise exception 'Hanya Owner aktif yang dapat menonaktifkan akses karyawan.';
  end if;
  if p_employee_id is null then
    raise exception 'Data karyawan wajib dipilih.';
  end if;
  if nullif(trim(coalesce(p_reason, '')), '') is null
     or length(trim(p_reason)) > 500 then
    raise exception 'Alasan penonaktifan wajib diisi (maksimal 500 karakter).';
  end if;

  -- Read the linked Auth UID first, then take the same per-user advisory lock
  -- as ordinary assignment. If the link changes before the row lock, abort
  -- and require a retry so the two workflows cannot cross.
  select er.auth_user_id into v_initial_user
  from public.employee_records er
  where er.id = p_employee_id;

  if not found then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;

  if v_initial_user is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_initial_user::text, 0));
  end if;

  select * into v_employee
  from public.employee_records er
  where er.id = p_employee_id
  for update;

  if not found then
    raise exception 'Data karyawan tidak ditemukan.';
  end if;

  if v_employee.auth_user_id is distinct from v_initial_user then
    raise exception 'Penautan akun berubah saat proses berjalan. Ulangi penonaktifan.';
  end if;

  v_target_user := v_employee.auth_user_id;

  -- A request ID is a retry key. It may only replay the exact same actor,
  -- target, and action.
  select a.id into v_audit_id
  from public.employee_access_audit a
  where a.request_id = v_request_id
    and a.created_by = v_actor
    and a.target_employee_id = p_employee_id
    and a.target_auth_user_id is not distinct from v_target_user
    and a.action = 'offboard';

  if v_audit_id is not null then
    return jsonb_build_object(
      'success', true,
      'already_offboarded', true,
      'audit_id', v_audit_id,
      'auth_user_id', v_target_user
    );
  end if;

  if exists (
    select 1
    from public.employee_access_audit a
    where a.request_id = v_request_id
  ) then
    raise exception 'ID permintaan sudah digunakan untuk tindakan audit yang berbeda.';
  end if;

  if v_target_user is not null then
    if exists (
      select 1
      from public.branch_memberships bm
      where bm.user_id = v_target_user
        and bm.branch_id is null
        and bm.role = 'owner'
    ) then
      raise exception 'Akun Owner tidak dapat dinonaktifkan melalui proses karyawan.';
    end if;

    select p.is_active into v_profile_active
    from public.profiles p
    where p.id = v_target_user
    for update;
  else
    v_profile_active := null;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object('branch_id', bm.branch_id, 'role', bm.role::text)
      order by bm.branch_id nulls first, bm.role::text
    ),
    '[]'::jsonb
  ) into v_snapshot
  from public.branch_memberships bm
  where bm.user_id = v_target_user;

  v_already_offboarded :=
    v_employee.employment_status = 'resigned'
    and (v_target_user is null or v_profile_active is not true)
    and not exists (
      select 1 from public.branch_memberships bm
      where bm.user_id = v_target_user
    )
    and not exists (
      select 1 from public.employee_invitations i
      where i.invited_auth_user_id = v_target_user
        and i.status = 'pending'
    );

  if v_already_offboarded then
    return jsonb_build_object(
      'success', true,
      'already_offboarded', true,
      'audit_id', null,
      'auth_user_id', v_target_user
    );
  end if;

  update public.employee_records
  set employment_status = 'resigned',
      resigned_at = coalesce(resigned_at, now()),
      resignation_note = trim(p_reason),
      updated_at = now()
  where id = p_employee_id;

  if v_target_user is not null then
    update public.profiles
    set is_active = false
    where id = v_target_user;

    delete from public.branch_memberships
    where user_id = v_target_user;

    update public.employee_invitations
    set status = 'revoked',
        expires_at = least(expires_at, now())
    where invited_auth_user_id = v_target_user
      and status = 'pending';
  end if;

  insert into public.employee_access_audit(
    created_by, target_employee_id, target_auth_user_id,
    action, reason, branch_role_snapshot, request_id
  ) values (
    v_actor, p_employee_id, v_target_user,
    'offboard', trim(p_reason), v_snapshot, v_request_id
  )
  returning id into v_audit_id;

  return jsonb_build_object(
    'success', true,
    'already_offboarded', false,
    'audit_id', v_audit_id,
    'auth_user_id', v_target_user,
    'message', 'Akses database dinonaktifkan. Edge Function perlu menyelesaikan pemblokiran Auth dan pencabutan sesi.'
  );
end;
$function$;

revoke all on function public.akbms_offboard_employee(uuid, text, uuid)
  from public, anon, service_role;
grant execute on function public.akbms_offboard_employee(uuid, text, uuid)
  to authenticated;
