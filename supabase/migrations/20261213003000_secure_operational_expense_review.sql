-- Reassert active-actor and manager-only authorization for expense review.
-- Operational Admin may inspect expenses but cannot approve or reject them.
create or replace function public.akbms_review_operational_expense(
  p_expense_id uuid,
  p_decision text,
  p_rejection_reason text default null
) returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_expense public.operational_expenses%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Silakan login terlebih dahulu.';
  end if;
  if not private.akbms_actor_is_active() then
    raise exception 'Akun tidak aktif atau tidak memiliki penugasan aktif.';
  end if;
  if p_decision is null or p_decision not in ('approved','rejected') then
    raise exception 'Keputusan harus approved atau rejected.';
  end if;
  if p_decision='rejected' and nullif(trim(p_rejection_reason),'') is null then
    raise exception 'Alasan penolakan wajib diisi.';
  end if;

  select * into v_expense
  from public.operational_expenses
  where id=p_expense_id
  for update;

  if not found then
    raise exception 'Pengeluaran tidak ditemukan.';
  end if;
  if not public.can_manage_branch(v_expense.branch_id) then
    raise exception 'Anda tidak memiliki hak meninjau pengeluaran outlet ini.';
  end if;
  if v_expense.status<>'pending' then
    raise exception 'Pengeluaran ini sudah ditinjau dan tidak dapat diproses ulang.';
  end if;

  update public.operational_expenses
  set status=p_decision,
      approved_by=auth.uid(),
      approved_at=now(),
      rejection_reason=case when p_decision='rejected' then trim(p_rejection_reason) else null end,
      updated_at=now()
  where id=p_expense_id;
end;
$function$;

revoke all on function public.akbms_review_operational_expense(uuid,text,text)
  from public, anon;
grant execute on function public.akbms_review_operational_expense(uuid,text,text)
  to authenticated;
