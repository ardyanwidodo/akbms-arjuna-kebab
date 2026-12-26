-- Active cashier can record attendance within the configured geofence.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
select public.akbms_record_attendance(
 '10000000-0000-0000-0000-000000000001','check_in',
 '00000000-0000-0000-0000-000000000001/checkin.jpg',
 -6.2,106.9,5,'test',null
);
reset role;

-- A stale branch membership cannot let an inactive profile record attendance.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000002/checkin.jpg',
      -6.2,106.9,5,null,null
    );
    raise exception 'EXPECTED_INACTIVE_ACTOR_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_INACTIVE_ACTOR_REJECTION' then raise; end if;
    if sqlerrm not like 'Akun tidak aktif atau status kepegawaian tidak berlaku%' then raise; end if;
  end;
end;
$test$;
reset role;

-- A still-active profile whose linked employee record is resigned is denied.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000003/checkin.jpg',
      -6.2,106.9,5,null,null
    );
    raise exception 'EXPECTED_RESIGNED_ACTOR_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_RESIGNED_ACTOR_REJECTION' then raise; end if;
    if sqlerrm not like 'Akun tidak aktif atau status kepegawaian tidak berlaku%' then raise; end if;
  end;
end;
$test$;
reset role;

-- An active branch manager remains allowed by the existing attendance rules.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
select public.akbms_record_attendance(
 '10000000-0000-0000-0000-000000000001','check_in',
 '00000000-0000-0000-0000-000000000004/checkin.jpg',
 -6.2,106.9,5,'manager test',null
);
reset role;

-- A global Admin Pusat remains allowed by the existing attendance rules.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',false);
set role authenticated;
select public.akbms_record_attendance(
 '10000000-0000-0000-0000-000000000001','check_in',
 '00000000-0000-0000-0000-000000000005/checkin.jpg',
 -6.2,106.9,5,'admin test',null
);
reset role;

-- The new attendance RPC remains unavailable to anon and public.
do $test$
begin
  if has_function_privilege('anon',
    'public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid)',
    'EXECUTE') then
    raise exception 'Anonymous attendance execution unexpectedly granted';
  end if;
  if has_function_privilege('authenticated',
    'public.akbms_record_attendance(uuid,text,text,double precision,double precision,double precision,text,uuid)',
    'EXECUTE') is not true then
    raise exception 'Authenticated attendance execution unexpectedly revoked';
  end if;
end;
$test$;

select 'active attendance authorization tests passed' as result;
