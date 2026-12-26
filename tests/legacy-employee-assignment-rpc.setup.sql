create role anon nologin;
create role authenticated nologin;
create schema if not exists public;

create or replace function public.akbms_assign_employee(
  uuid, text, text, uuid, text
) returns jsonb
language sql
security definer
as $function$ select '{}'::jsonb; $function$;

grant execute on function public.akbms_assign_employee(uuid,text,text,uuid,text)
  to anon, authenticated;

do $test$
begin
  if not has_function_privilege('authenticated',
      'public.akbms_assign_employee(uuid,text,text,uuid,text)','EXECUTE') then
    raise exception 'Fixture error: authenticated must have legacy RPC execute before migration';
  end if;
end;
$test$;
