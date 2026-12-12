create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create schema extensions;
create schema storage;
create extension pgcrypto with schema extensions;

create table auth.users (
  id uuid primary key,
  email text,
  email_confirmed_at timestamptz
);

create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create table public.employee_invitations (
  id uuid primary key default gen_random_uuid(),
  email text not null,
  invited_auth_user_id uuid,
  invited_by uuid not null references auth.users(id),
  status text not null check (status in ('pending', 'accepted', 'revoked', 'expired')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  accepted_at timestamptz,
  constraint employee_invitations_email_key unique (email)
);

create table public.employee_records (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text,
  email text,
  employment_status text not null default 'active'
    check (employment_status in ('active', 'inactive', 'resigned')),
  auth_user_id uuid unique references auth.users(id),
  created_by uuid not null references auth.users(id),
  notes text
);

create table public.branch_memberships (
  user_id uuid not null references auth.users(id)
);

create table public.profiles (
  id uuid primary key references auth.users(id),
  full_name text not null,
  phone text,
  is_active boolean not null default true
);

create table public.employee_private_documents (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employee_records(id),
  document_type text not null,
  storage_path text not null,
  uploaded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create table storage.objects (
  bucket_id text,
  name text,
  owner_id text
);

grant usage on schema public, auth, extensions, storage to authenticated, service_role;
grant all privileges on all tables in schema public to authenticated, service_role;
grant all privileges on all tables in schema auth to authenticated, service_role;
grant all privileges on all tables in schema storage to authenticated, service_role;
grant execute on function auth.uid() to authenticated, service_role;

insert into auth.users(id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000001', 'owner@example.test', now()),
  ('00000000-0000-0000-0000-000000000002', 'candidate@example.test', null),
  ('00000000-0000-0000-0000-000000000003', 'other@example.test', null);
