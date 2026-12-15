-- Canonical migration location: Supabase CLI discovers supabase/migrations.
-- Token-based employee registration links for WhatsApp/SMS sharing.
-- Additive only: existing invitation rows, auth users, and assignments remain intact.

begin;

alter table public.employee_invitations
  add column if not exists phone text,
  add column if not exists invited_name text,
  add column if not exists token_hash text,
  add column if not exists token_claim_id uuid,
  add column if not exists token_claimed_at timestamptz;

create unique index if not exists employee_invitations_token_hash_key
  on public.employee_invitations(token_hash)
  where token_hash is not null;

-- Service-role-only lookup avoids incomplete auth.admin.listUsers pagination.
create or replace function public.akbms_auth_email_exists(p_email text)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1 from auth.users
    where lower(email) = lower(trim(p_email))
  );
$$;

create or replace function public.akbms_employee_email_exists(p_email text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.employee_records
    where lower(trim(email)) = lower(trim(p_email))
  );
$$;

create or replace function public.akbms_claim_employee_invitation_token(
  p_email text, p_token_hash text, p_claim_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_id uuid;
begin
  if p_email is null or p_token_hash is null or p_claim_id is null then
    raise exception 'Invalid invitation claim.';
  end if;
  update public.employee_invitations
     set token_claim_id = p_claim_id, token_claimed_at = now()
   where lower(email) = lower(trim(p_email))
     and token_hash = p_token_hash
     and status = 'pending'
     and expires_at > now()
     and (token_claim_id is null or token_claimed_at < now() - interval '5 minutes')
  returning id into v_id;
  if v_id is null then
    raise exception 'Invitation link is invalid, expired, or already used.';
  end if;
  return v_id;
end;
$$;

create or replace function public.akbms_finalize_employee_invitation_token(
  p_invitation_id uuid, p_claim_id uuid, p_auth_user_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if p_invitation_id is null or p_claim_id is null or p_auth_user_id is null then
    raise exception 'Invalid invitation finalization.';
  end if;
  update public.employee_invitations
     set invited_auth_user_id = p_auth_user_id,
         token_hash = null, token_claim_id = null, token_claimed_at = null
   where id = p_invitation_id and token_claim_id = p_claim_id
     and status = 'pending' and expires_at > now();
  return found;
end;
$$;

create or replace function public.akbms_release_employee_invitation_claim(
  p_invitation_id uuid, p_claim_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  update public.employee_invitations
     set token_claim_id = null, token_claimed_at = null
   where id = p_invitation_id and token_claim_id = p_claim_id
     and invited_auth_user_id is null and token_hash is not null;
  return found;
end;
$$;

revoke all on function public.akbms_auth_email_exists(text) from public, anon, authenticated;
revoke all on function public.akbms_employee_email_exists(text) from public, anon, authenticated;
revoke all on function public.akbms_claim_employee_invitation_token(text,text,uuid) from public, anon, authenticated;
revoke all on function public.akbms_finalize_employee_invitation_token(uuid,uuid,uuid) from public, anon, authenticated;
revoke all on function public.akbms_release_employee_invitation_claim(uuid,uuid) from public, anon, authenticated;
grant execute on function public.akbms_auth_email_exists(text) to service_role;
grant execute on function public.akbms_employee_email_exists(text) to service_role;
grant execute on function public.akbms_claim_employee_invitation_token(text,text,uuid) to service_role;
grant execute on function public.akbms_finalize_employee_invitation_token(uuid,uuid,uuid) to service_role;
grant execute on function public.akbms_release_employee_invitation_claim(uuid,uuid) to service_role;

commit;
