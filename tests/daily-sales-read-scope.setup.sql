create role anon;
create role authenticated;

create schema auth;
create or replace function auth.uid() returns uuid
language sql stable
as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.profiles(id uuid primary key, is_active boolean not null default true);
create table public.branch_memberships(
  user_id uuid not null,
  branch_id uuid,
  role text not null
);
create table public.daily_sales(
  id uuid primary key,
  branch_id uuid not null,
  sales_date date not null
);
create table public.daily_sales_items(
  id uuid primary key,
  daily_sale_id uuid not null references public.daily_sales(id),
  quantity numeric not null
);

create or replace function public.is_global_admin() returns boolean
language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_active)
    and exists(select 1 from public.branch_memberships bm
      where bm.user_id=auth.uid() and bm.branch_id is null
        and bm.role in ('owner','central_admin'))
$$;

create or replace function public.is_operational_admin() returns boolean
language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_active)
    and exists(select 1 from public.branch_memberships bm
      where bm.user_id=auth.uid() and bm.branch_id is null and bm.role='admin')
$$;

create or replace function public.can_manage_branch(target_branch uuid) returns boolean
language sql stable security definer set search_path=''
as $$
  select auth.uid() is not null
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.is_active)
    and exists(select 1 from public.branch_memberships bm
      where bm.user_id=auth.uid()
        and (bm.role in ('owner','central_admin')
          or (bm.role='branch_manager' and (bm.branch_id is null or bm.branch_id=target_branch))))
$$;

create or replace function public.is_branch_member(target_branch uuid) returns boolean
language sql stable security definer set search_path=''
as $$
  select exists(select 1 from public.branch_memberships bm
    where bm.user_id=auth.uid() and bm.branch_id=target_branch)
$$;

alter table public.daily_sales enable row level security;
alter table public.daily_sales_items enable row level security;
create policy daily_sales_read_member on public.daily_sales
  for select to authenticated using (public.is_branch_member(branch_id));
create policy daily_sales_items_read_member on public.daily_sales_items
  for select to authenticated using (
    exists(select 1 from public.daily_sales s
      where s.id=daily_sales_items.daily_sale_id and public.is_branch_member(s.branch_id))
  );
grant select on public.daily_sales,public.daily_sales_items to authenticated;

insert into public.profiles(id,is_active) values
 ('00000000-0000-0000-0000-000000000001',true),
 ('00000000-0000-0000-0000-000000000002',true),
 ('00000000-0000-0000-0000-000000000003',true),
 ('00000000-0000-0000-0000-000000000004',true),
 ('00000000-0000-0000-0000-000000000005',true),
 ('00000000-0000-0000-0000-000000000006',true),
 ('00000000-0000-0000-0000-000000000007',false);
insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001',null,'owner'),
 ('00000000-0000-0000-0000-000000000002',null,'central_admin'),
 ('00000000-0000-0000-0000-000000000003',null,'branch_manager'),
 ('00000000-0000-0000-0000-000000000004','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','branch_manager'),
 ('00000000-0000-0000-0000-000000000005','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','employee'),
 ('00000000-0000-0000-0000-000000000006',null,'admin'),
 ('00000000-0000-0000-0000-000000000007','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','employee');
insert into public.daily_sales(id,branch_id,sales_date) values
 ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',current_date),
 ('cccccccc-cccc-cccc-cccc-cccccccccccc','dddddddd-dddd-dddd-dddd-dddddddddddd',current_date);
insert into public.daily_sales_items(id,daily_sale_id,quantity) values
 ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',5),
 ('ffffffff-ffff-ffff-ffff-ffffffffffff','cccccccc-cccc-cccc-cccc-cccccccccccc',7);
