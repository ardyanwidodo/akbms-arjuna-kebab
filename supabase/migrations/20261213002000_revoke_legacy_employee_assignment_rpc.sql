-- Close the legacy direct employee-assignment RPC.
-- Current AKBMS clients must use the authenticated Edge Function, which validates
-- the caller and delegates to the service-role-only atomic assignment RPC.
-- This prevents stale/older clients from bypassing the invite/Owner approval path.
revoke all on function public.akbms_assign_employee(uuid,text,text,uuid,text)
  from public, anon, authenticated;
