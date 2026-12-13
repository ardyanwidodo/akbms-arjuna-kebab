do $test$
begin
  if has_function_privilege('authenticated',
      'public.akbms_assign_employee(uuid,text,text,uuid,text)','EXECUTE') then
    raise exception 'Authenticated can still execute the legacy employee assignment RPC';
  end if;
  if has_function_privilege('anon',
      'public.akbms_assign_employee(uuid,text,text,uuid,text)','EXECUTE') then
    raise exception 'Anon can still execute the legacy employee assignment RPC';
  end if;
end;
$test$;

select 'legacy employee assignment RPC privilege test passed' as result;
