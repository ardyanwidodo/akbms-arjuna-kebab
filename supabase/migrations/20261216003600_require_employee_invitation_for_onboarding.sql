-- Canonical migration location: Supabase CLI discovers supabase/migrations.
-- Require a valid pending invitation before creating an employee record.
-- Keeps both existing email invitations and the new one-time token flow compatible.

begin;

create or replace function public.akbms_complete_employee_onboarding(
 p_full_name text,
 p_phone text,
 p_ktp_path text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $function$
declare
 v_uid uuid := auth.uid();
 v_email text;
 v_employee_id uuid;
begin
 if v_uid is null then
   raise exception 'Login diperlukan.';
 end if;

 select lower(email) into v_email
 from auth.users
 where id = v_uid and email_confirmed_at is not null;

 if v_email is null then
   raise exception 'Email belum diverifikasi. Akun undangan harus dibuat melalui proses pendaftaran resmi.';
 end if;

 if exists(select 1 from public.employee_records where auth_user_id = v_uid)
    or exists(select 1 from public.branch_memberships where user_id = v_uid) then
   raise exception 'Akun ini sudah memiliki akses AKBMS dan tidak dapat digunakan untuk pendaftaran karyawan baru.';
 end if;

 if not exists (
   select 1
   from public.employee_invitations i
   where lower(i.email) = v_email
     and i.invited_auth_user_id = v_uid
     and i.status = 'pending'
     and i.expires_at > now()
 ) then
   raise exception 'Undangan karyawan tidak ditemukan, sudah kedaluwarsa, atau tidak cocok dengan akun ini. Hubungi Owner.';
 end if;

 if exists (
   select 1 from public.employee_records
   where lower(email) = v_email
 ) then
   raise exception 'Email ini sudah tercatat pada data karyawan. Hubungi Owner agar akun baru dihubungkan ke data karyawan yang sudah ada.';
 end if;

 if nullif(trim(coalesce(p_full_name,'')),'') is null then
   raise exception 'Nama lengkap wajib diisi.';
 end if;
 if nullif(trim(coalesce(p_phone,'')),'') is null then
   raise exception 'Nomor telepon wajib diisi.';
 end if;
 if p_ktp_path is null or split_part(p_ktp_path,'/',1) <> v_uid::text then
   raise exception 'Foto KTP wajib diunggah ke folder privat milik akun.';
 end if;
 if not exists (
   select 1 from storage.objects
   where bucket_id = 'employee-ktp'
     and name = p_ktp_path
     and owner_id = v_uid::text
 ) then
   raise exception 'File KTP tidak ditemukan pada penyimpanan privat akun.';
 end if;

 insert into public.profiles(id,full_name,phone,is_active)
 values(v_uid,trim(p_full_name),trim(p_phone),true)
 on conflict(id) do update
 set full_name = excluded.full_name,
     phone = excluded.phone,
     is_active = true;

 insert into public.employee_records(
   full_name,phone,email,employment_status,auth_user_id,created_by,notes
 )
 values(
   trim(p_full_name),trim(p_phone),v_email,'active',v_uid,v_uid,
   'Pendaftaran mandiri melalui undangan; menunggu penempatan outlet dan penetapan peran oleh Owner.'
 )
 returning id into v_employee_id;

 insert into public.employee_private_documents(employee_id,document_type,storage_path,uploaded_by)
 values(v_employee_id,'ktp',p_ktp_path,v_uid);

 update public.employee_invitations
 set status = 'accepted', accepted_at = now()
 where lower(email) = v_email
   and invited_auth_user_id = v_uid
   and status = 'pending';

 return jsonb_build_object(
   'success',true,
   'employee_id',v_employee_id,
   'message','Pendaftaran selesai. Menunggu Owner menetapkan peran dan outlet.'
 );
end;
$function$;

revoke all on function public.akbms_complete_employee_onboarding(text,text,text) from public, anon;
grant execute on function public.akbms_complete_employee_onboarding(text,text,text) to authenticated;

commit;
