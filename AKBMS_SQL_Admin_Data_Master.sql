-- AKBMS: data karyawan tanpa akun login + kebijakan akses
-- Aman dijalankan berulang; tidak menghapus atau mengubah data lama.
create table if not exists public.employee_records (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text,
  email text,
  position_name text,
  branch_id uuid references public.branches(id) on delete set null,
  employment_status text not null default 'active'
    check (employment_status in ('active','inactive')),
  notes text,
  auth_user_id uuid unique references auth.users(id) on delete set null,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists employee_records_branch_idx
  on public.employee_records(branch_id, employment_status);
create index if not exists employee_records_name_idx
  on public.employee_records(full_name);
alter table public.employee_records enable row level security;
grant select, insert, update on public.employee_records to authenticated;
drop policy if exists employee_records_admin_all on public.employee_records;
create policy employee_records_admin_all
  on public.employee_records for all to authenticated
  using (public.is_global_admin())
  with check (public.is_global_admin());
