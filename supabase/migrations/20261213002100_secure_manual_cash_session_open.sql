-- Move manual cash-session opening behind a validated SECURITY DEFINER RPC.
-- Authenticated clients may no longer insert cash-session rows directly.
-- The server derives the opener and fixes all session metadata.

create or replace function public.akbms_open_cash_session(
  p_branch_id uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_session_id uuid;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau status kepegawaian tidak berlaku. Hubungi Owner.';
  end if;

  if p_branch_id is null or not exists (
    select 1 from public.branches
    where id = p_branch_id and is_active is true
  ) then
    raise exception 'Outlet tidak ditemukan atau tidak aktif.';
  end if;

  if not public.can_manage_branch(p_branch_id) then
    raise exception 'Anda tidak memiliki hak membuka sesi kas outlet ini.';
  end if;

  insert into public.cash_sessions(
    branch_id,
    opened_by,
    opening_cash,
    status,
    opening_source,
    opening_business_date,
    opened_automatically,
    handover_notes
  )
  values (
    p_branch_id,
    v_uid,
    0,
    'open',
    'manual',
    null,
    false,
    null
  )
  returning id into v_session_id;

  return v_session_id;
exception
  when unique_violation then
    raise exception 'Sesi kas outlet ini sudah terbuka. Muat ulang halaman untuk melihat sesi aktif.';
end;
$function$;

revoke all on function public.akbms_open_cash_session(uuid)
  from public, anon, authenticated;
grant execute on function public.akbms_open_cash_session(uuid)
  to authenticated;

-- No direct client inserts: all manual sessions must use the RPC above.
revoke insert on table public.cash_sessions
  from public, anon, authenticated;
drop policy if exists cash_session_manager_insert on public.cash_sessions;
