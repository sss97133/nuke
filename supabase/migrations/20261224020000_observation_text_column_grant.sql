-- anon and authenticated keep SELECT on every column of vehicle_observations except content_text.
--
-- Defect: the rule for who reads captured text is applied in each reader; the column itself is open to every reader of the row.
-- Change: the table-wide SELECT of anon and authenticated becomes SELECT on each column except content_text. They read text from
--   vehicle_observations_read, which gives it as captured to the submitter, a person tied to the car and the service role, and
--   with contact details masked to anyone else (20261224010000). INSERT, UPDATE, the row policies and service_role stay.
-- Not covered: structured_data stays selectable. iOS builds already installed select and filter it on this table.
-- After this, a column added to vehicle_observations is not readable by anon or authenticated until it is granted, and is
--   not in vehicle_observations_read until the view is replaced. A whole-row reference (text_for_viewer(o), o.*) fails for them.
-- Tables changed: grants on vehicle_observations. No row is changed.
-- Merge only after 20261224010000 and the web and edge readers of vehicle_observations_read are deployed.
-- Undo: supabase/sql/revert_20261224020000_observation_text_column_grant.sql
-- Contract: supabase/sql/test_observation_text_column_grant.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $ready$
DECLARE
  v_left text;
BEGIN
  IF to_regclass('public.vehicle_observations_read') IS NULL THEN
    RAISE EXCEPTION 'vehicle_observations_read is missing: deploy 20261224010000 first';
  END IF;
  -- The readers 20261224010000 moved, by what they hold now: another migration may have replaced one since.
  SELECT string_agg(x.name, ', ' ORDER BY x.name) INTO v_left FROM (
    SELECT p.oid::regprocedure::text AS name, p.prosrc AS body FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND NOT p.prosecdef
       AND (p.proname IN ('vehicle_profile_read', 'get_my_garage_owner_corrections', 'get_my_owner_statements', 'classified_ask_finds',
                          'classified_low_ask_until', 'get_vehicle_observations', 'get_effective_observations',
                          'retained_listing_property_result_matches')
            OR (p.proname = 'popup_vehicle_intel' AND p.pronargs = 1) OR (p.proname = 'search_vehicles_in_band' AND p.pronargs = 15))
    UNION ALL
    SELECT c.relname, pg_get_viewdef(c.oid) FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace
       AND c.relname IN ('vehicle_observations_decayed', 'vehicle_comments_unified', 'v_user_daily_activity')) x
   WHERE position('viewer_text.' IN x.body) = 0;
  IF v_left IS NOT NULL THEN
    RAISE EXCEPTION 'still reads observation text from the table: %', v_left;
  END IF;
END
$ready$;

DO $grant$
DECLARE
  v_columns text;
BEGIN
  SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) INTO v_columns
    FROM pg_attribute a
   WHERE a.attrelid = 'public.vehicle_observations'::regclass AND a.attnum > 0 AND NOT a.attisdropped AND a.attname <> 'content_text';
  REVOKE SELECT ON public.vehicle_observations FROM anon, authenticated;
  EXECUTE format('GRANT SELECT (%s) ON public.vehicle_observations TO anon, authenticated', v_columns);
  IF has_column_privilege('anon', 'public.vehicle_observations', 'content_text', 'SELECT')
     OR has_column_privilege('authenticated', 'public.vehicle_observations', 'content_text', 'SELECT') THEN
    RAISE EXCEPTION 'content_text is still selectable through another grant';
  END IF;
END
$grant$;

NOTIFY pgrst, 'reload schema';
COMMIT;
