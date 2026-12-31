-- Rollback of 20261215170100_nameplate_reference. These are live reference tables read by apply_nameplate_type_basis and the taxonomy drain;
-- run only to undo a fresh database (drain_vehicle_taxonomy_queue then needs its pre-nameplate version).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DROP FUNCTION IF EXISTS public.apply_nameplate_type_basis(uuid,jsonb);
DROP FUNCTION IF EXISTS public.text_names_nameplate(text,text[]);
DROP FUNCTION IF EXISTS public.vin_series_nameplate(text,text,integer);
DROP TABLE IF EXISTS public.nameplate_vehicle_types;
DROP TABLE IF EXISTS public.vin_series_nameplates;
COMMIT;
