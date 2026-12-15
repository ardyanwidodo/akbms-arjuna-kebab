-- Regression tests for the combined attendance authorization/geofence guard.
-- The workflow applies the active-profile helper and original RPC migrations first.

-- Missing GPS accuracy must fail closed for a cashier.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000001/checkin.jpg',
      -6.2,106.9,null,null,null
    );
    raise exception 'EXPECTED_MISSING_ACCURACY_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_MISSING_ACCURACY_REJECTION' then raise; end if;
    if sqlerrm not like 'Absensi ditolak: akurasi GPS wajib tersedia%' then raise; end if;
  end;
end;
$test$;

-- GPS accuracy greater than 100m must fail.
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000001/checkin.jpg',
      -6.2,106.9,101,null,null
    );
    raise exception 'EXPECTED_HIGH_ACCURACY_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_HIGH_ACCURACY_REJECTION' then raise; end if;
    if sqlerrm not like 'Absensi ditolak: akurasi GPS wajib tersedia%' then raise; end if;
  end;
end;
$test$;

-- A cashier outside the configured 100m radius must fail.
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000001/checkin.jpg',
      -6.202,106.9,5,null,null
    );
    raise exception 'EXPECTED_OUTSIDE_GEOFENCE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_OUTSIDE_GEOFENCE_REJECTION' then raise; end if;
    if sqlerrm not like 'Absensi Kasir ditolak. Jarak dari outlet sekitar%' then raise; end if;
  end;
end;
$test$;
reset role;

-- A misconfigured radius must fail closed instead of silently accepting 150m.
update public.branches set geofence_radius_m = 150
where id = '10000000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $test$
begin
  begin
    perform public.akbms_record_attendance(
      '10000000-0000-0000-0000-000000000001','check_in',
      '00000000-0000-0000-0000-000000000001/checkin.jpg',
      -6.2,106.9,5,null,null
    );
    raise exception 'EXPECTED_NON_100M_RADIUS_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_NON_100M_RADIUS_REJECTION' then raise; end if;
    if sqlerrm not like 'Konfigurasi radius absensi Kasir harus tepat 100 meter%' then raise; end if;
  end;
end;
$test$;
reset role;
update public.branches set geofence_radius_m = 100
where id = '10000000-0000-0000-0000-000000000001';

-- The trigger provides the same GPS-accuracy protection for trusted direct writes.
do $test$
begin
  begin
    insert into public.attendance_records(
      branch_id,employee_user_id,attendance_type,photo_path,
      latitude,longitude,location_accuracy_m
    ) values (
      '10000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000001',
      'check_in','00000000-0000-0000-0000-000000000001/direct.jpg',
      -6.2,106.9,null
    );
    raise exception 'EXPECTED_TRIGGER_ACCURACY_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_TRIGGER_ACCURACY_REJECTION' then raise; end if;
    if sqlerrm not like 'Absensi ditolak: akurasi GPS wajib tersedia%' then raise; end if;
  end;
end;
$test$;

-- A valid active cashier inside the exact 100m boundary is accepted.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
select public.akbms_record_attendance(
  '10000000-0000-0000-0000-000000000001','check_in',
  '00000000-0000-0000-0000-000000000001/checkin.jpg',
  -6.2,106.9,5,'valid cashier check-in',null
);
reset role;

-- Active Manager remains exempt from employee geofence accuracy checks.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
set role authenticated;
select public.akbms_record_attendance(
  '10000000-0000-0000-0000-000000000001','check_in',
  '00000000-0000-0000-0000-000000000004/checkin.jpg',
  -6.2,106.9,null,'manager without employee geofence',null
);
reset role;

-- Inactive and resigned actors remain denied after the final replacement.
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

-- A still-active profile linked to a resigned employee is also denied.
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

select 'attendance geofence accuracy regression tests passed' as result;
