-- Rollback of 20261215170000_identifier_rules_vehicle_types. The column and rules 93-99 are live and in use by land_identifier_claims;
-- run this only to undo a fresh database. identifier_rule_for_year and land_identifier_claims keep their definitions
-- (the pre-vehicle_types versions are in nuke-strategy/backup_*_pre_vtype_20261215.sql).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DELETE FROM public.identifier_rules WHERE id BETWEEN 93 AND 99 AND vehicle_types IS NOT NULL;
ALTER TABLE public.identifier_rules DROP CONSTRAINT IF EXISTS identifier_rules_vehicle_types_check;
DROP FUNCTION IF EXISTS public.identifier_rule_for_vehicle(text,text,text,text,integer,text) CASCADE;
ALTER TABLE public.identifier_rules DROP COLUMN IF EXISTS vehicle_types;
COMMIT;
