-- Enforce an open cash session at the database boundary for every POS transaction.
-- FOR SHARE serializes POS inserts with cash-session closure (which locks the same
-- session FOR UPDATE), preventing a sale from racing past cash close.

create or replace function private.akbms_require_open_cash_session_for_pos()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_session_id uuid;
begin
  select cs.id
    into v_session_id
  from public.cash_sessions cs
  where cs.branch_id = new.branch_id
    and cs.status = 'open'
  for share;

  if not found then
    raise exception 'Sesi kas outlet belum terbuka. Buka sesi kas terlebih dahulu sebelum mencatat transaksi POS.';
  end if;

  return new;
end;
$function$;

revoke all on function private.akbms_require_open_cash_session_for_pos()
  from public, anon, authenticated, service_role;

drop trigger if exists trg_akbms_require_open_cash_session_for_pos
  on public.pos_transactions;

create trigger trg_akbms_require_open_cash_session_for_pos
before insert on public.pos_transactions
for each row
execute function private.akbms_require_open_cash_session_for_pos();
