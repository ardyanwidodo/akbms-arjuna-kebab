create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create or replace function auth.uid()
returns uuid language sql stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$function$;

create schema private;
create table public.profiles(
  id uuid primary key,
  is_active boolean not null default true
);
create table public.branches(
  id uuid primary key,
  is_active boolean not null default true
);
create table public.branch_memberships(
  user_id uuid not null,
  branch_id uuid,
  role text not null
);
create table public.cash_sessions(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  opened_by uuid not null references public.profiles(id),
  closed_by uuid references public.profiles(id),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  opening_cash numeric not null default 0,
  expected_cash numeric,
  counted_cash numeric,
  variance numeric,
  handover_notes text,
  status text not null default 'open',
  opening_source text not null default 'manual',
  opening_business_date date,
  opened_automatically boolean not null default false,
  constraint cash_sessions_opening_cash_zero check (opening_cash = 0),
  constraint cash_sessions_status_check check (status in ('open','closed','handed_over')),
  constraint cash_sessions_opening_source_check check (opening_source in ('manual','automatic'))
);
create unique index cash_sessions_one_open_per_branch
  on public.cash_sessions(branch_id) where status='open';

create or replace function private.akbms_actor_is_active()
returns boolean language sql stable security definer
set search_path=''
as $function$
  select auth.uid() is not null and exists(
    select 1 from public.profiles p where p.id=auth.uid() and p.is_active
  );
$function$;

create or replace function public.can_manage_branch(target_branch uuid)
returns boolean language sql stable security definer
set search_path=''
as $function$
  select exists(
    select 1 from public.branch_memberships bm
    where bm.user_id=auth.uid()
      and (bm.role='owner' and bm.branch_id is null
           or bm.role='branch_manager' and (bm.branch_id=target_branch or bm.branch_id is null))
  );
$function$;

insert into public.profiles(id,is_active) values
 ('00000000-0000-0000-0000-000000000001',true),
 ('00000000-0000-0000-0000-000000000002',true),
 ('00000000-0000-0000-0000-000000000003',false),
 ('00000000-0000-0000-0000-000000000004',true);

insert into public.branches(id,is_active) values
 ('10000000-0000-0000-0000-000000000001',true),
 ('10000000-0000-0000-0000-000000000002',true);

insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001',null,'owner'),
 ('00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','branch_manager'),
 ('00000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','branch_manager');

grant usage on schema public,auth to anon,authenticated,service_role;
grant execute on function auth.uid() to authenticated;
grant select,insert on public.profiles,public.branches,public.branch_memberships,public.cash_sessions to authenticated;
grant usage on schema private to authenticated;
