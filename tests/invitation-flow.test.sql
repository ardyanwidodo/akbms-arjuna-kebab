-- Create and rotate a pending invite after an account has already been created.
set role service_role;

do $test$
declare
  v_first uuid;
  v_second uuid;
  v_hash_one text := encode(extensions.digest(convert_to('invite-token-one-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex');
  v_hash_two text := encode(extensions.digest(convert_to('invite-token-two-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex');
begin
  v_first := public.akbms_create_employee_invitation(
    '6281234567890', v_hash_one,
    '00000000-0000-0000-0000-000000000001',
    now() + interval '6 days'
  );

  update public.employee_invitations
  set invited_auth_user_id = '00000000-0000-0000-0000-000000000002'
  where id = v_first;

  v_second := public.akbms_create_employee_invitation(
    '6281234567890', v_hash_two,
    '00000000-0000-0000-0000-000000000001',
    now() + interval '6 days'
  );

  if not exists (
    select 1 from public.employee_invitations
    where id = v_first and status = 'revoked'
  ) then
    raise exception 'Previous invitation was not revoked';
  end if;

  if not exists (
    select 1 from public.employee_invitations
    where id = v_second and status = 'pending'
      and invited_auth_user_id = '00000000-0000-0000-0000-000000000002'
  ) then
    raise exception 'Account reservation was not carried to replacement invitation';
  end if;
end;
$test$;

reset role;

-- A reserved, unexpired invite can read its own pending invitation and upload
-- KTP before a profiles row exists. Email remains unconfirmed.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $test$
declare
  v_uid uuid := auth.uid();
  v_can boolean := public.akbms_can_use_pending_employee_invitation();
  v_count integer;
begin
  select count(*) into v_count from public.employee_invitations
  where invited_auth_user_id=v_uid;
  raise notice 'invite self-read diagnostic uid=%, helper=%, visible_rows=%',v_uid,v_can,v_count;
  if v_count <> 1 then
    raise exception 'Reserved candidate cannot read its own pending invitation (uid %, helper %, visible rows %)',v_uid,v_can,v_count;
  end if;
end;
$test$;
do $test$
begin
  begin
    insert into storage.objects(bucket_id, name, owner_id) values
      ('employee-ktp', '00000000-0000-0000-0000-000000000003/forged.pdf',
       '00000000-0000-0000-0000-000000000002');
    raise exception 'EXPECTED_OTHER_FOLDER_DENIAL';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into storage.objects(bucket_id, name, owner_id) values
      ('employee-ktp', '00000000-0000-0000-0000-000000000002/forged-owner.pdf',
       '00000000-0000-0000-0000-000000000003');
    raise exception 'EXPECTED_OWNER_MISMATCH_DENIAL';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

insert into storage.objects(bucket_id, name, owner_id) values
  ('employee-ktp', '00000000-0000-0000-0000-000000000002/ktp.pdf',
   '00000000-0000-0000-0000-000000000002');

-- A valid invitation completes without email_confirmed_at being set.
select public.akbms_complete_employee_onboarding(
  'Candidate Employee',
  '081234567890',
  '00000000-0000-0000-0000-000000000002/ktp.pdf',
  'invite-token-two-01234567890123456789012345678901234567890'
);

do $test$
declare
  v_employee_id uuid;
begin
  select id into v_employee_id
  from public.employee_records
  where auth_user_id = '00000000-0000-0000-0000-000000000002';

  if v_employee_id is null then
    raise exception 'Employee record was not created';
  end if;
  if not exists (
    select 1 from public.profiles
    where id = '00000000-0000-0000-0000-000000000002'
      and full_name = 'Candidate Employee'
      and phone = '081234567890'
  ) then
    raise exception 'Profile was not created correctly';
  end if;
  if not exists (
    select 1 from public.employee_private_documents
    where employee_id = v_employee_id
      and document_type = 'ktp'
      and storage_path = '00000000-0000-0000-0000-000000000002/ktp.pdf'
  ) then
    raise exception 'Private KTP document record was not created';
  end if;
  -- The accepted invite is deliberately no longer visible to the invitee.
  if exists (
    select 1 from public.employee_invitations
    where invited_auth_user_id = auth.uid()
  ) then
    raise exception 'Accepted invitation must not remain visible to the invitee';
  end if;
  begin
    insert into storage.objects(bucket_id, name, owner_id) values
      ('employee-ktp', '00000000-0000-0000-0000-000000000002/extra.pdf',
       '00000000-0000-0000-0000-000000000002');
    raise exception 'EXPECTED_ACCEPTED_INVITE_UPLOAD_DENIAL';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

-- The invitation cannot be replayed.
do $test$
begin
  begin
    perform public.akbms_complete_employee_onboarding(
      'Candidate Employee', '081234567890',
      '00000000-0000-0000-0000-000000000002/ktp.pdf',
      'invite-token-two-01234567890123456789012345678901234567890'
    );
    raise exception 'EXPECTED_REPLAY_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_REPLAY_REJECTION' then raise; end if;
  end;
end;
$test$;

-- Legacy three-argument self-registration stays closed.
do $test$
begin
  begin
    perform public.akbms_complete_employee_onboarding(
      'Candidate Employee', '081234567890',
      '00000000-0000-0000-0000-000000000002/ktp.pdf'
    );
    raise exception 'EXPECTED_LEGACY_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_LEGACY_REJECTION' then raise; end if;
  end;
end;
$test$;

reset role;

-- Verify the invitation was accepted using the privileged test role; the
-- invitee's own RLS branch intentionally exposes pending invitations only.
set role service_role;
do $test$
begin
  if not exists (
    select 1 from public.employee_invitations
    where token_hash = encode(extensions.digest(convert_to('invite-token-two-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex')
      and status = 'accepted'
      and invited_auth_user_id = '00000000-0000-0000-0000-000000000002'
  ) then
    raise exception 'Invitation was not marked accepted';
  end if;
end;
$test$;
reset role;

-- A different Auth user cannot consume a reservation made for the candidate.
set role service_role;
select public.akbms_create_employee_invitation(
  '6281111111111',
  encode(extensions.digest(convert_to('invite-token-three-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex'),
  '00000000-0000-0000-0000-000000000001',
  now() + interval '6 days'
);
update public.employee_invitations
set invited_auth_user_id = '00000000-0000-0000-0000-000000000002'
where token_hash = encode(extensions.digest(convert_to('invite-token-three-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex');
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
set role authenticated;

-- An account that is not reserved by a pending invitation cannot upload KTP.
do $test$
begin
  begin
    insert into storage.objects(bucket_id, name, owner_id) values
      ('employee-ktp', '00000000-0000-0000-0000-000000000003/ktp.pdf',
       '00000000-0000-0000-0000-000000000003');
    raise exception 'EXPECTED_KTP_UPLOAD_DENIAL';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.akbms_complete_employee_onboarding(
      'Other User', '081111111111',
      '00000000-0000-0000-0000-000000000003/ktp.pdf',
      'invite-token-three-01234567890123456789012345678901234567890'
    );
    raise exception 'EXPECTED_ACCOUNT_BINDING_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_ACCOUNT_BINDING_REJECTION' then raise; end if;
  end;
end;
$test$;

reset role;

-- A reserved invitation must not reactivate a profile already marked inactive.
set role service_role;
select public.akbms_create_employee_invitation(
  '6282222222222',
  encode(extensions.digest(convert_to('invite-token-four-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex'),
  '00000000-0000-0000-0000-000000000001',
  now() + interval '6 days'
);
update public.employee_invitations
set invited_auth_user_id = '00000000-0000-0000-0000-000000000004'
where token_hash = encode(extensions.digest(convert_to('invite-token-four-01234567890123456789012345678901234567890', 'UTF8'), 'sha256'), 'hex');
reset role;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', false);
set role authenticated;

do $test$
begin
  begin
    insert into storage.objects(bucket_id, name, owner_id) values
      ('employee-ktp', '00000000-0000-0000-0000-000000000004/ktp.pdf',
       '00000000-0000-0000-0000-000000000004');
    raise exception 'EXPECTED_INACTIVE_KTP_UPLOAD_DENIAL';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

-- Simulate a pre-existing object to prove the database RPC independently blocks reactivation.
reset role;
insert into storage.objects(bucket_id, name, owner_id) values
  ('employee-ktp', '00000000-0000-0000-0000-000000000004/ktp.pdf',
   '00000000-0000-0000-0000-000000000004');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', false);
set role authenticated;

do $test$
begin
  begin
    perform public.akbms_complete_employee_onboarding(
      'Inactive Orphan', '082222222222',
      '00000000-0000-0000-0000-000000000004/ktp.pdf',
      'invite-token-four-01234567890123456789012345678901234567890'
    );
    raise exception 'EXPECTED_INACTIVE_PROFILE_REJECTION';
  exception when others then
    if sqlerrm = 'EXPECTED_INACTIVE_PROFILE_REJECTION' then raise; end if;
  end;
end;
$test$;

reset role;
select 'invitation-flow tests passed' as result;
