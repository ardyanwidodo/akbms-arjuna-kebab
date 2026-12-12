-- Secure WhatsApp/SMS employee invitations.
-- Apply only after review and controlled deployment to the intended Supabase project.

alter table public.employee_invitations
  alter column email drop not null,
  drop constraint if exists employee_invitations_email_key;

alter table public.employee_invitations
  add column if not exists phone text,
  add column if not exists token_hash text;

create unique index if not exists employee_invitations_token_hash_uidx
  on public.employee_invitations(token_hash)
  where token_hash is not null;

create index if not exists employee_invitations_phone_status_idx
  on public.employee_invitations(phone, status, expires_at);

create unique index if not exists employee_invitations_one_pending_phone_uidx
  on public.employee_invitations(phone)
  where phone is not null and status = 'pending';

alter table public.employee_invitations
  drop constraint if exists employee_invitations_token_hash_format;

alter table public.employee_invitations
  add constraint employee_invitations_token_hash_format
  check (token_hash is null or token_hash ~ '^[0-9a-f]{64}$');

-- This RPC is service-role-only. The Edge Function must authorize the caller
-- as Owner/Admin Pusat before invoking it.
create or replace function public.akbms_create_employee_invitation(
  p_phone text,
  p_token_hash text,
  p_invited_by uuid,
  p_expires_at timestamptz
) returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
  v_id uuid;
  v_reserved_user uuid;
begin
  if p_phone is null or p_phone !~ '^62[0-9]{7,13}$' then
    raise exception 'Nomor telepon tidak valid.';
  end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Hash undangan tidak valid.';
  end if;
  if p_invited_by is null or not exists (
    select 1 from auth.users where id = p_invited_by
  ) then
    raise exception 'Pembuat undangan tidak valid.';
  end if;
  if p_expires_at is null or p_expires_at <= now()
     or p_expires_at > now() + interval '7 days 1 minute' then
    raise exception 'Masa berlaku undangan tidak valid.';
  end if;

  if exists (
    select 1
    from public.employee_records er
    cross join lateral (
      select regexp_replace(coalesce(er.phone, ''), '[^0-9]', '', 'g') as digits
    ) n
    where case
      when left(n.digits, 1) = '0' then '62' || substr(n.digits, 2)
      when left(n.digits, 1) = '8' then '62' || n.digits
      else n.digits
    end = p_phone
  ) then
    raise exception 'Nomor ini sudah tercatat pada data karyawan. Periksa Data Master sebelum membuat akun baru.';
  end if;

  -- Carry forward an account already created for the previous pending invitation.
  select invited_auth_user_id
  into v_reserved_user
  from public.employee_invitations
  where phone = p_phone and status = 'pending'
  for update;

  if v_reserved_user is not null and (
    exists (select 1 from public.employee_records where auth_user_id = v_reserved_user)
    or exists (select 1 from public.branch_memberships where user_id = v_reserved_user)
  ) then
    raise exception 'Akun yang terikat pada undangan lama sudah memiliki penugasan. Periksa Data Master sebelum membuat undangan baru.';
  end if;

  update public.employee_invitations
  set status = 'revoked'
  where phone = p_phone and status = 'pending';

  insert into public.employee_invitations (
    email, phone, token_hash, invited_auth_user_id, invited_by,
    status, created_at, expires_at
  ) values (
    null, p_phone, p_token_hash, v_reserved_user, p_invited_by,
    'pending', now(), p_expires_at
  )
  returning id into v_id;

  return v_id;
end;
$function$;

revoke all on function public.akbms_create_employee_invitation(text, text, uuid, timestamptz)
  from public, anon, authenticated;
grant execute on function public.akbms_create_employee_invitation(text, text, uuid, timestamptz)
  to service_role;

-- Close the legacy self-registration RPC; it no longer creates employee records.
create or replace function public.akbms_complete_employee_onboarding(
  p_full_name text,
  p_phone text,
  p_ktp_path text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
begin
  raise exception 'Versi pendaftaran sudah diperbarui. Gunakan tautan undangan resmi.';
end;
$function$;

revoke all on function public.akbms_complete_employee_onboarding(text, text, text)
  from public, anon, authenticated;

-- The invitation must already be reserved to this exact Auth user by the
-- trusted registration Edge Function. This function consumes it exactly once.
create or replace function public.akbms_complete_employee_onboarding(
  p_full_name text,
  p_phone text,
  p_ktp_path text,
  p_invitation_token text
) returns jsonb
language plpgsql
security definer
set search_path = public, auth, extensions, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_employee_id uuid;
  v_invitation public.employee_invitations%rowtype;
  v_phone_digits text;
  v_invited_digits text;
  v_hash text;
  v_profile_active boolean;
begin
  if v_uid is null then
    raise exception 'Login diperlukan.';
  end if;
  if nullif(trim(coalesce(p_full_name, '')), '') is null then
    raise exception 'Nama lengkap wajib diisi.';
  end if;
  if nullif(trim(coalesce(p_phone, '')), '') is null then
    raise exception 'Nomor telepon wajib diisi.';
  end if;
  if length(coalesce(p_invitation_token, '')) < 40
     or length(p_invitation_token) > 128 then
    raise exception 'Tautan undangan tidak valid.';
  end if;

  v_hash := encode(
    extensions.digest(convert_to(p_invitation_token, 'UTF8'), 'sha256'),
    'hex'
  );

  select *
  into v_invitation
  from public.employee_invitations
  where token_hash = v_hash
  for update;

  if not found then
    raise exception 'Undangan tidak ditemukan atau tidak valid.';
  end if;
  if v_invitation.status <> 'pending' then
    raise exception 'Undangan sudah digunakan atau telah dicabut.';
  end if;
  if v_invitation.expires_at <= now() then
    raise exception 'Undangan sudah kedaluwarsa. Minta Owner mengirim tautan baru.';
  end if;
  if v_invitation.invited_auth_user_id is null
     or v_invitation.invited_auth_user_id <> v_uid then
    raise exception 'Undangan belum terikat ke akun pendaftaran ini. Gunakan tautan undangan untuk membuat akun atau hubungi Owner.';
  end if;

  v_phone_digits := regexp_replace(p_phone, '[^0-9]', '', 'g');
  if left(v_phone_digits, 1) = '0' then
    v_phone_digits := '62' || substr(v_phone_digits, 2);
  elsif left(v_phone_digits, 1) = '8' then
    v_phone_digits := '62' || v_phone_digits;
  end if;

  v_invited_digits := regexp_replace(coalesce(v_invitation.phone, ''), '[^0-9]', '', 'g');
  if left(v_invited_digits, 1) = '0' then
    v_invited_digits := '62' || substr(v_invited_digits, 2);
  elsif left(v_invited_digits, 1) = '8' then
    v_invited_digits := '62' || v_invited_digits;
  end if;

  if v_phone_digits <> v_invited_digits then
    raise exception 'Nomor telepon tidak sesuai dengan nomor tujuan undangan.';
  end if;

  -- The trusted Edge Function creates this Auth user with email_confirm=true.
  -- This flag is operational only; it does not prove mailbox ownership.
  select lower(email)
  into v_email
  from auth.users
  where id = v_uid;

  if v_email is null then
    raise exception 'Email akun tidak ditemukan.';
  end if;

  if exists (
    select 1 from public.employee_records where auth_user_id = v_uid
  ) or exists (
    select 1 from public.branch_memberships where user_id = v_uid
  ) then
    raise exception 'Akun ini sudah memiliki akses AKBMS dan tidak dapat dipakai untuk pendaftaran karyawan baru.';
  end if;

  -- Do not let invitation onboarding reactivate a previously disabled profile.
  select p.is_active into v_profile_active
  from public.profiles p
  where p.id = v_uid
  for update;
  if found and v_profile_active is not true then
    raise exception 'Akun ini pernah dinonaktifkan dan tidak dapat didaftarkan ulang. Hubungi Owner.';
  end if;

  if p_ktp_path is null or split_part(p_ktp_path, '/', 1) <> v_uid::text then
    raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'employee-ktp'
      and name = p_ktp_path
      and owner_id = v_uid::text
  ) then
    raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
  end if;

  insert into public.profiles (id, full_name, phone, is_active)
  values (v_uid, trim(p_full_name), trim(p_phone), true)
  on conflict (id) do update
    set full_name = excluded.full_name,
        phone = excluded.phone,
        is_active = true;

  insert into public.employee_records (
    full_name, phone, email, employment_status, auth_user_id, created_by, notes
  ) values (
    trim(p_full_name), trim(p_phone), v_email, 'active', v_uid, v_uid,
    'Pendaftaran melalui undangan; menunggu penempatan outlet dan penetapan peran oleh Owner.'
  )
  returning id into v_employee_id;

  insert into public.employee_private_documents (
    employee_id, document_type, storage_path, uploaded_by
  ) values (
    v_employee_id, 'ktp', p_ktp_path, v_uid
  );

  update public.employee_invitations
  set status = 'accepted',
      accepted_at = now(),
      invited_auth_user_id = v_uid,
      email = v_email
  where id = v_invitation.id;

  return jsonb_build_object(
    'success', true,
    'employee_id', v_employee_id,
    'message', 'Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.'
  );
end;
$function$;

revoke all on function public.akbms_complete_employee_onboarding(text, text, text, text)
  from public, anon;
grant execute on function public.akbms_complete_employee_onboarding(text, text, text, text)
  to authenticated;


-- A new invitee has no profile until onboarding finishes. Permit the exact
-- reserved, unexpired invitation to read its own pending row and upload its
-- KTP, but reject inactive/orphaned or already-linked accounts.
create or replace function public.akbms_can_use_pending_employee_invitation()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
    and not exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.is_active is not true
    )
    and not exists (
      select 1 from public.employee_records er
      where er.auth_user_id = auth.uid()
    )
    and not exists (
      select 1 from public.branch_memberships bm
      where bm.user_id = auth.uid()
    )
    and exists (
      select 1 from public.employee_invitations i
      where i.invited_auth_user_id = auth.uid()
        and i.status = 'pending'
        and i.expires_at > now()
    );
$function$;

revoke all on function public.akbms_can_use_pending_employee_invitation()
  from public, anon;
grant execute on function public.akbms_can_use_pending_employee_invitation()
  to authenticated;

drop policy if exists employee_invitations_owner_admin_read
  on public.employee_invitations;
create policy employee_invitations_owner_admin_read
  on public.employee_invitations
  for select to authenticated
  using (
    public.is_global_admin()
    or (
      invited_auth_user_id = auth.uid()
      and status = 'pending'
      and expires_at > now()
      and public.akbms_can_use_pending_employee_invitation()
    )
  );

drop policy if exists employee_ktp_upload_own on storage.objects;
drop policy if exists employee_ktp_upload_pending_invite on storage.objects;
create policy employee_ktp_upload_pending_invite
  on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'employee-ktp'
    and (storage.foldername(name))[1] = auth.uid()::text
    and owner_id = auth.uid()::text
    and public.akbms_can_use_pending_employee_invitation()
  );
