-- Idempotent POS transaction wrapper. The unique request key serializes retries:
-- a retry with the same actor/branch/key and same payload returns the first tx id;
-- reusing a key with a different payload is rejected.

create table public.pos_transaction_requests(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  created_by uuid not null references public.profiles(id),
  request_id uuid not null,
  request_payload jsonb not null,
  transaction_id uuid references public.pos_transactions(id),
  created_at timestamptz not null default now(),
  constraint pos_transaction_requests_actor_key
    unique(branch_id, created_by, request_id)
);

revoke all on table public.pos_transaction_requests
  from public, anon, authenticated, service_role;

create or replace function public.akbms_create_pos_transaction_idempotent(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text,
  p_request_id uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_payload jsonb;
  v_transaction_id uuid;
  v_existing_payload jsonb;
  v_inserted integer;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;

  if p_request_id is null then
    raise exception 'Kunci permintaan transaksi wajib tersedia.';
  end if;

  if not public.can_operate_pos_branch(p_branch_id) then
    raise exception 'Akun ini tidak memiliki hak mencatat transaksi outlet.';
  end if;

  v_payload := jsonb_build_object(
    'transaction_date', p_transaction_date,
    'payment_method', p_payment_method,
    'items', p_items,
    'notes', nullif(trim(p_notes), '')
  );

  insert into public.pos_transaction_requests(
    branch_id, created_by, request_id, request_payload
  )
  values (
    p_branch_id, v_uid, p_request_id, v_payload
  )
  on conflict (branch_id, created_by, request_id) do nothing
  returning transaction_id into v_transaction_id;

  get diagnostics v_inserted = row_count;

  if v_inserted = 0 then
    select r.request_payload, r.transaction_id
      into v_existing_payload, v_transaction_id
    from public.pos_transaction_requests r
    where r.branch_id = p_branch_id
      and r.created_by = v_uid
      and r.request_id = p_request_id;

    if not found then
      raise exception 'Permintaan transaksi tidak dapat ditemukan. Silakan ulangi.';
    end if;

    if v_existing_payload is distinct from v_payload then
      raise exception 'Kunci permintaan sudah digunakan untuk data transaksi berbeda. Muat ulang transaksi sebelum mencoba kembali.';
    end if;

    if v_transaction_id is null then
      raise exception 'Permintaan transaksi sebelumnya belum selesai. Silakan coba kembali dengan kunci yang sama.';
    end if;

    return v_transaction_id;
  end if;

  v_transaction_id := public.akbms_create_pos_transaction(
    p_branch_id,
    p_transaction_date,
    p_payment_method,
    p_items,
    p_notes
  );

  update public.pos_transaction_requests
  set transaction_id = v_transaction_id
  where branch_id = p_branch_id
    and created_by = v_uid
    and request_id = p_request_id;

  return v_transaction_id;
end;
$function$;

revoke all on function public.akbms_create_pos_transaction_idempotent(
  uuid, date, text, jsonb, text, uuid
) from public, anon, authenticated;
grant execute on function public.akbms_create_pos_transaction_idempotent(
  uuid, date, text, jsonb, text, uuid
) to authenticated;

-- Clients must use the idempotent wrapper, never the legacy non-idempotent RPC.
revoke all on function public.akbms_create_pos_transaction(
  uuid, date, text, jsonb, text
) from public, anon, authenticated;
