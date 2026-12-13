-- AKBMS: introduce a distinct operational Admin (cashier-cover) role.
-- This migration intentionally changes schema only; it does not assign the role
-- to any existing account or modify operational data.
ALTER TYPE public.akbms_role ADD VALUE IF NOT EXISTS 'admin';
