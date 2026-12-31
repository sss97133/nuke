-- anon and authenticated lose SELECT on vehicles.description; every other column grant on vehicles stays.
--
-- Defect: the rule for who reads a listing's text as captured lives in vehicle_descriptions_read, while the column itself is granted
--   to every reader of the row.
-- Change: the two column grants go. Callers read the text through vehicle_descriptions_read: as captured for a person tied to the car
--   and the service role, with contact details masked for anyone else. Readers that match or measure it take it by id (20261224030000).
-- After this, naming description in a select, filter or order on vehicles fails for anon and authenticated, as does select=* (already).
--   enrichment_quality_report, stage_bat_listing_description, stage_mecum_listing_description and stage_vehicle_running_condition
--   read the column as the caller; no page, app, edge function or job was found calling them, and they still work for the service role.
-- Tables changed: grants on vehicles. No row is changed.
-- Merge only after 20261224030000 and the web build that shipped with it are deployed.
-- Undo: supabase/sql/revert_20261224040000_vehicle_description_column_grant.sql
-- Contract: supabase/sql/test_vehicle_description_column_grant.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $ready$
DECLARE
  v_left text;
BEGIN
  IF to_regprocedure('public.vehicle_descriptions_read(uuid[])') IS NULL OR to_regprocedure('viewer_text.vehicle_description(uuid)') IS NULL THEN
    RAISE EXCEPTION 'the readers by id are missing: deploy 20261224030000 first';
  END IF;
  -- The readers 20261224030000 moved, by what they hold now: another migration may have replaced one since.
  SELECT string_agg(x.name, ', ' ORDER BY x.name) INTO v_left FROM (
    SELECT p.oid::regprocedure::text AS name, p.prosrc AS body FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND NOT p.prosecdef
       AND (p.proname IN ('nuke_build_class', 'get_class_stratified_price', 'vehicle_card_face_live', 'vehicle_card_face_fold_compute')
            OR (p.proname = 'search_vehicles_in_band' AND p.pronargs = 15))
    UNION ALL
    SELECT c.relname, pg_get_viewdef(c.oid) FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('v_vehicle_canonical', 'v_daily_capture_scoreboard')) x
   WHERE position('viewer_text.vehicle_description(' IN x.body) = 0;
  IF v_left IS NOT NULL THEN
    RAISE EXCEPTION 'still reads the description from the table: %', v_left;
  END IF;
END
$ready$;

REVOKE SELECT (description) ON public.vehicles FROM anon, authenticated;

DO $done$ BEGIN
  IF has_column_privilege('anon', 'public.vehicles', 'description', 'SELECT')
     OR has_column_privilege('authenticated', 'public.vehicles', 'description', 'SELECT') THEN
    RAISE EXCEPTION 'description is still selectable through another grant';
  END IF;
END $done$;

NOTIFY pgrst, 'reload schema';
COMMIT;
