-- Disposable PG17: scripts/ci/run-db-contracts.sh test_library_intake_assay.sql
-- Proves 20270101151127: photos the app skipped on purpose do not read as lost, photos that are stuck still do, and the backlog tells what
-- will be sent from what the gate holds.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.library_inventory') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS 'SELECT NULL::text';
CREATE TABLE public.library_inventory (user_id uuid, asset_local_id text, media_type text DEFAULT 'image', gate_verdict text, drain_state text, first_seen_at timestamptz, last_seen_at timestamptz DEFAULT now());
\ir ../migrations/20270101151127_library_intake_counts_skipped_as_settled.sql
CREATE FUNCTION pg_temp.put(p_n int, p_state text, p_gate text, p_ago interval) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.library_inventory (user_id, gate_verdict, drain_state, first_seen_at)
  SELECT '00000000-0000-0000-0000-000000000001', p_gate, p_state, now() - p_ago FROM generate_series(1, p_n) $$;
-- The week of 2027-01-01, then a library that is nearly all in.
SELECT pg_temp.put(24, 'uploaded', 'off_site', '2 days'), pg_temp.put(27, 'not_own_camera', 'no_location', '2 days'), pg_temp.put(3, 'off_site', 'screenshot', '2 days'),
       pg_temp.put(2000, 'uploaded', 'at_site', '90 days');
DO $$ BEGIN
  ASSERT public.assay_library_intake()->'reasons' = '[]', 'skipped on purpose is not lost';
  ASSERT (public.assay_library_intake()#>>'{users,0,window_skipped}') = '30', 'and is counted';
END $$;
-- 60 new photos stuck: 24 of 84.
SELECT pg_temp.put(50, 'pending', 'at_site', '1 day'), pg_temp.put(10, 'gave_up', 'at_site', '1 day');
DO $$ DECLARE v jsonb := public.assay_library_intake(false); BEGIN
  ASSERT jsonb_array_length(v->'reasons') = 1 AND v#>>'{reasons,0}' LIKE 'new photos not landing%114 first seen in 7 days, 30 skipped by the app, 24 captured (28.6% of the rest)', v::text;
  BEGIN PERFORM public.assay_library_intake(); RAISE EXCEPTION 'quiet'; EXCEPTION WHEN raise_exception THEN ASSERT SQLERRM LIKE 'library intake: new photos%', SQLERRM; END;
END $$;
-- An old backlog: 1,050 to send with the 50 above, 400 held.
SELECT pg_temp.put(1000, 'pending', 'at_site', '90 days'), pg_temp.put(300, 'pending', 'no_location', '90 days'), pg_temp.put(100, 'pending', NULL, '90 days');
DO $$ DECLARE v jsonb := public.assay_library_intake(false); BEGIN
  ASSERT v#>>'{reasons,1}' LIKE 'library not landed%1050 waiting to be sent, 400 held by the gate', v::text;
END $$;
