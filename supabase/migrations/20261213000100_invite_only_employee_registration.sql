-- Invite-only employee registration without email confirmation.
-- Apply only after reviewing and deploying the matching Edge Function and frontend.
create table if not exists public.employee_registration_invites (
  id uuid primary key default gen_random_uuid(),
  token_hash text not null unique,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending','accepted','revoked','expired')),
  registered_user_id uuid references auth.users(id),
  accepted_at timestamptz,
  check (expires_at > created_at)
);

create index if not exists employee_registration_invites_pending_expiry_idx
  on public.employee_registration_invites (expires_at)
  where status = 'pending';

alter table public.employee_registration_invites enable row level security;
revoke all on public.employee_registration_invites from anon, authenticated;
grant all on public.employee_registration_invites to service_role;

create or replace function public.akbms_complete_employee_invited_onboarding(
  p_full_name text,
  p_phone text,
  p_ktp_path text,
  p_token text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, extensions, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_employee_id uuid;
  v_invite_id uuid;
  v_hash text;
begin
  if v_uid is null then raise exception 'Login diperlukan.'; end if;
  if p_token is null or length(p_token) <> 64 or p_token !~ '^[0-9a-fA-F]+$' then
    raise exception 'Tautan undangan tidak valid.';
  end if;
  v_hash := encode(extensions.digest(convert_to(lower(p_token), 'UTF8'), 'sha256'), 'hex');

  select id into v_invite_id
  from public.employee_registration_invites
  where token_hash = v_hash
    and status = 'pending'
    and expires_at > now()
    and registered_user_id = v_uid
  for update;

  if v_invite_id is null then
    raise exception 'Undangan tidak valid, sudah digunakan, atau kedaluwarsa.';
  end if;

  select lower(email) into v_email
  from auth.users
  where id = v_uid and email_confirmed_at is not null;

  if v_email is null then
    raise exception 'Akun belum siap. Silakan ulangi proses pendaftaran melalui tautan undangan.';
  end if;

  if exists(select 1 from public.employee_records where auth_user_id = v_uid)
     or exists(select 1 from public.branch_memberships where user_id = v_uid) then
    raise exception 'Akun ini sudah memiliki penugasan AKBMS.';
  end if;

  if nullif(trim(coalesce(p_full_name, '')), '') is null then
    raise exception 'Nama lengkap wajib diisi.';
  end if;
  if nullif(trim(coalesce(p_phone, '')), '') is null then
    raise exception 'Nomor telepon wajib diisi.';
  end if;
  if p_ktp_path is null or split_part(p_ktp_path, '/', 1) <> v_uid::text then
    raise exception 'Foto KTP wajib diunggah ke folder privat akun.';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'employee-ktp'
      and name = p_ktp_path
      and owner_id = v_uid::text
  ) then
    raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
  end if;

  insert into public.profiles(id, full_name, phone, is_active)
  values(v_uid, trim(p_full_name), trim(p_phone), true)
  on conflict(id) do update
    set full_name = excluded.full_name,
        phone = excluded.phone,
        is_active = true;

  insert into public.employee_records(
    full_name, phone, email, employment_status, auth_user_id, created_by, notes
  )
  values(
    trim(p_full_name), trim(p_phone), v_email, 'active', v_uid, v_uid,
    'Pendaftaran melalui tautan undangan; menunggu penetapan peran dan outlet oleh Owner.'
  )
  returning id into v_employee_id;

  insert into public.employee_private_documents(employee_id, document_type, storage_path, uploaded_by)
  values(v_employee_id, 'ktp', p_ktp_path, v_uid);

  update public.employee_registration_invites
  set status = 'accepted', accepted_at = now()
  where id = v_invite_id and status = 'pending';

  return jsonb_build_object(
    'success', true,
    'employee_id', v_employee_id,
    'message', 'Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.'
  );
end;
$function$;

revoke all on function public.akbms_complete_employee_invited_onboarding(text,text,text,text) from public, anon;
grant execute on function public.akbms_complete_employee_invited_onboarding(text,text,text,text) to authenticated;

-- Disable the former open self-registration RPC; all new registrations must prove an invitation.
revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public, anon, authenticated;
