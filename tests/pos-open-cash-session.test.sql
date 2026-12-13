-- POS cannot be written without an open cash session for the same branch.
do $test$
begin
  begin
    insert into public.pos_transactions(branch_id,transaction_date,payment_method)
    values('10000000-0000-0000-0000-000000000001',current_date,'Tunai');
    raise exception 'EXPECTED_NO_OPEN_SESSION_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_NO_OPEN_SESSION_DENIAL' then raise; end if;
    if sqlerrm not like 'Sesi kas outlet belum terbuka%' then raise; end if;
  end;
end;
$test$;

insert into public.cash_sessions(branch_id,status)
values('10000000-0000-0000-0000-000000000001','open');

insert into public.pos_transactions(branch_id,transaction_date,payment_method)
values('10000000-0000-0000-0000-000000000001',current_date,'Tunai');

-- An open session at another branch does not authorize this branch.
insert into public.cash_sessions(branch_id,status)
values('10000000-0000-0000-0000-000000000002','open');

do $test$
begin
  begin
    insert into public.pos_transactions(branch_id,transaction_date,payment_method)
    values('10000000-0000-0000-0000-000000000003',current_date,'QRIS');
    raise exception 'EXPECTED_WRONG_BRANCH_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_WRONG_BRANCH_DENIAL' then raise; end if;
    if sqlerrm not like 'Sesi kas outlet belum terbuka%' then raise; end if;
  end;
end;
$test$;

update public.cash_sessions
set status='closed'
where branch_id='10000000-0000-0000-0000-000000000001';

do $test$
begin
  begin
    insert into public.pos_transactions(branch_id,transaction_date,payment_method)
    values('10000000-0000-0000-0000-000000000001',current_date,'QRIS');
    raise exception 'EXPECTED_CLOSED_SESSION_DENIAL';
  exception when others then
    if sqlerrm='EXPECTED_CLOSED_SESSION_DENIAL' then raise; end if;
    if sqlerrm not like 'Sesi kas outlet belum terbuka%' then raise; end if;
  end;
end;
$test$;

select 'POS open-cash-session trigger tests passed' as result;
