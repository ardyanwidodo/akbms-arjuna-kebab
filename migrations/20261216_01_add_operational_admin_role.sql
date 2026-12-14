-- Add the separate operational Admin role.
-- Keep this migration isolated: PostgreSQL requires a newly added enum value
-- to be committed before it can be used in constraints or SQL statements.
ALTER TYPE public.akbms_role ADD VALUE IF NOT EXISTS 'admin';
