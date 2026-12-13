create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
create or replace function auth.uid()
returns uuid language sql stable
as $function$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid;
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
create table public.pos_transactions(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id),
  transaction_date date not null,
  payment_method text not null,
  created_by uuid not null references public.profiles(id),
  notes text
);

create or replace function private.akbms_actor_is_active()
returns boolean language sql stable security definer
set search_path=''
as $function$
  select auth.uid() is not null and exists(
    select 1 from public.profiles p where p.id=auth.uid() and p.is_active
  );
$function$;

create or replace function public.can_operate_pos_branch(target_branch uuid)
returns boolean language sql stable security definer
set search_path=''
as $function$
  select private.akbms_actor_is_active() and exists(
    select 1 from public.branch_memberships bm
    join public.branches b on b.id=target_branch and b.is_active
    where bm.user_id=auth.uid()
      and (bm.branch_id=target_branch or (bm.branch_id is null and bm.role in ('owner','central_admin','admin','branch_manager')))
  );
$function$;

create or replace function public.akbms_create_pos_transaction(
  p_branch_id uuid,
  p_transaction_date date,
  p_payment_method text,
  p_items jsonb,
  p_notes text default null
) returns uuid
language plpgsql security definer
set search_path=''
as $function$
declare v_id uuid;
begin
  if not public.can_operate_pos_branch(p_branch_id) then
    raise exception 'Akun ini tidak memiliki hak mencatat transaksi outlet.';
  end if;
  perform pg_sleep(2); -- hold the first request open so the parallel retry must wait on the unique key
  insert into public.pos_transactions(branch_id,transaction_date,payment_method,created_by,notes)
  values(p_branch_id,p_transaction_date,p_payment_method,auth.uid(),p_notes)
  returning id into v_id;
  return v_id;
end;
$function$;

insert into public.profiles(id,is_active) values
 ('00000000-0000-0000-0000-000000000001',true),
 ('00000000-0000-0000-0000-000000000002',false),
 ('00000000-0000-0000-0000-000000000003',true);
insert into public.branches(id,is_active) values
 ('10000000-0000-0000-0000-000000000001',true),
 ('10000000-0000-0000-0000-000000000002',true);
insert into public.branch_memberships(user_id,branch_id,role) values
 ('00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','employee'),
 ('00000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','employee');

grant usage on schema public,auth to anon,authenticated,service_role;
grant execute on function auth.uid() to authenticated;
grant execute on function public.can_operate_pos_branch(uuid) to authenticated;
grant execute on function public.akbms_create_pos_transaction(uuid,date,text,jsonb,text) to authenticated;
grant select on public.pos_transactions to authenticated;
