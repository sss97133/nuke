-- Run only on an empty, disposable PG17 database through run-db-contracts.sh.
-- Use the 11 real projection fixture pairs, private-shape reader and v1/v2 fingerprints.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicle_observations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
\ir test_retained_projection_verdicts_private_shapes.sql
\ir ../migrations/20261126111500_retained_projection_census_adaptive.sql
\ir ../migrations/20261126164000_retained_projection_closing_read_bound.sql
\ir ../migrations/20261208220600_retained_projection_fp_version_gb15.sql

-- A single 11-row ingestion window and a 10-row chunk. Give one statement
-- the rest of the start budget, without changing the procedure clock.
UPDATE public.platform_config SET config_value=config_value || '{"budget_ms":3000,"chunk":10}'::jsonb
 WHERE config_key='retained_projection_verdicts';
CREATE FUNCTION pg_temp.slow_grade() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF current_setting('fixture.slow_grade',true)='on' THEN PERFORM pg_sleep(0.65); END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER slow_fixture_grade AFTER INSERT ON public.retained_projection_verdicts
  FOR EACH STATEMENT EXECUTE FUNCTION pg_temp.slow_grade();

CREATE FUNCTION pg_temp.new_window() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM public.retained_projection_verdicts;
  UPDATE public.retained_projection_grading_state SET
         tail_watermark=(SELECT min(ingested_at) - interval '1 minute' FROM public.vehicle_observations
                          WHERE extraction_method='retained_listing_property_projection_v1'),
         census_done=true, backfill_done=true, sweep_cursor=NULL WHERE id;
END $$;
SELECT pg_temp.new_window();
SET fixture.slow_grade='on';
CALL public.retained_projection_grade_tick();
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF (SELECT count(*) FROM public.retained_projection_verdicts)<>10 THEN
    RAISE EXCEPTION 'Fixture did not reproduce the repeated first chunk';
  END IF;
  RAISE NOTICE 'Reproduced original tick: still 10 of 11 after two unpaused calls';
END $$;
CREATE TEMP TABLE old_grades AS SELECT * FROM public.retained_projection_verdicts;
CREATE TEMP TABLE before_tick AS
  SELECT split_part(split_part(prosrc,E'BEGIN\n',2),'  fns := public.retained_projection_closure();',1) AS pause_block,
         proacl AS permissions
    FROM pg_proc WHERE oid='public.retained_projection_grade_tick()'::regprocedure;
CREATE TEMP TABLE other_functions AS
  SELECT oid,prosrc,proacl FROM pg_proc WHERE proname IN
    ('retained_projection_grade_ids','retained_projection_verdicts_for','retained_projection_record_assay');

\ir ../migrations/20261221201000_retained_projection_tick_progress.sql
\ir ../migrations/20261221201000_retained_projection_tick_progress.sql
CALL public.retained_projection_grade_tick();
DO $$
DECLARE st public.retained_projection_grading_state;
BEGIN
  SELECT * INTO st FROM public.retained_projection_grading_state WHERE id;
  IF (SELECT count(*) FROM public.retained_projection_verdicts)<>11
     OR EXISTS(SELECT * FROM old_grades EXCEPT SELECT * FROM public.retained_projection_verdicts)
     OR (st.last_run->>'tail')::int<>1 OR st.next_stage<>'sweep' THEN
    RAISE EXCEPTION 'Failed to resume the last row, or rewrote an existing verdict: %',st.last_run;
  END IF;
  IF EXISTS(SELECT * FROM other_functions EXCEPT SELECT oid,prosrc,proacl FROM pg_proc)
     OR EXISTS(SELECT 1 FROM before_tick b, pg_proc p
                WHERE p.oid='public.retained_projection_grade_tick()'::regprocedure
                  AND (b.permissions IS DISTINCT FROM p.proacl OR
                     b.pause_block IS DISTINCT FROM
                       split_part(split_part(p.prosrc,E'BEGIN\n',2),'  fns := public.retained_projection_closure();',1))) THEN
    RAISE EXCEPTION 'Pause checks, permissions or reader/writer changed';
  END IF;
  RAISE NOTICE 'PASS old 10 untouched, last 1 committed, reader and guards intact';
END $$;
SET fixture.slow_grade='off';
SELECT pg_temp.check_e('private shape still withheld', 0);
UPDATE public.vehicle_observation_private_shapes SET active=false WHERE shape_key='fixture_red_listing';
SELECT pg_temp.check_e('current stored verdicts and live matcher agree', 8);

-- A close must not consume the next turn. No stage is allowed to bypass it.
INSERT INTO public.monitored_auctions (is_live,auction_end_time) VALUES (true,now()+interval '2 minutes');
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.retained_projection_grading_state
       WHERE next_stage='sweep' AND last_run->>'paused' LIKE 'lots closing%') THEN
    RAISE EXCEPTION 'Auction pause advanced the turn';
  END IF;
END $$;
DELETE FROM public.monitored_auctions;
-- A stale receipt is still withheld and handled by the sweep, even with tail work waiting.
UPDATE public.retained_projection_verdicts SET body_key=md5('superseded')
 WHERE projection_id='00000000-0000-0000-0000-00000000e001';
DO $$ BEGIN
  IF pg_temp.counted('00000000-0000-0000-0000-00000000e001') THEN RAISE EXCEPTION 'Served stale verdict'; END IF;
END $$;
SET fixture.slow_grade='on';
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.retained_projection_grading_state
       WHERE next_stage='inventory' AND last_run->>'first_stage'='sweep' AND (last_run->>'stale')::int>0)
     OR NOT pg_temp.counted('00000000-0000-0000-0000-00000000e001') THEN RAISE EXCEPTION 'Sweep starved'; END IF;
  RAISE NOTICE 'PASS auction close preserved the turn, sweep repaired the stale verdict';
END $$;
SELECT pg_temp.new_window();
UPDATE public.retained_projection_backfill_cars SET graded_at=NULL,attempts=0;
UPDATE public.retained_projection_grading_state SET backfill_done=false WHERE id;
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.retained_projection_grading_state
       WHERE next_stage='tail' AND last_run->>'first_stage'='inventory' AND last_run->>'tail'='0'
         AND last_run->>'backfill'='9' AND last_run->>'cars_graded'='1') THEN
    RAISE EXCEPTION 'Inventory starved or consumed a second stage outside budget: %',
       (SELECT last_run FROM public.retained_projection_grading_state);
  END IF;
  RAISE NOTICE 'PASS inventory earned a turn with pending tail and sweep';
END $$;
SET fixture.slow_grade='off';
CALL public.retained_projection_grade_tick();
SELECT pg_temp.check_e('finished after interrupted work',8);

-- A new matcher body invalidates even a committed receipt. A page may skip
-- only the current body's work before the sweep next reaches that UUID.
UPDATE public.retained_projection_grading_state SET next_stage='tail',
  tail_watermark=(SELECT min(ingested_at)-interval '1 minute' FROM public.vehicle_observations
                   WHERE extraction_method='retained_listing_property_projection_v1') WHERE id;
UPDATE public.retained_projection_verdicts SET body_key=md5('former matcher')
 WHERE projection_id='00000000-0000-0000-0000-00000000e001';
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF (SELECT last_run->>'tail' FROM public.retained_projection_grading_state)<>'1'
     OR NOT pg_temp.counted('00000000-0000-0000-0000-00000000e001') THEN
    RAISE EXCEPTION 'Stale matcher version blocked the tail';
  END IF;
  RAISE NOTICE 'PASS tail ran the new matcher for exactly the obsolete receipt';
END $$;

-- Exercise an all-nonprojection page, a restart and an observation timestamp tie.
-- Only this test's inventory SELECT reads a padded view. The source rows, grader,
-- fingerprints, visibility rules and the production-sized minimum chunk stay real.
CREATE TEMP VIEW inventory_fixture AS
  SELECT o.id, o.vehicle_id, timestamptz '2026-01-02 00:00+00' AS observed_at, o.extraction_method
    FROM public.vehicle_observations o
  UNION ALL
  SELECT ('ffffffff-ffff-ffff-ffff-'||lpad(i::text,12,'0'))::uuid,
         '00000000-0000-0000-0000-0000000000a1'::uuid, timestamptz '2026-01-02 00:00+00', 'fixture_noise'
    FROM generate_series(1,40) i;
DO $$
DECLARE d text := pg_get_functiondef('public.retained_projection_grade_tick()'::regprocedure);
        source text := 'SELECT o.id, o.observed_at, o.extraction_method' || E'\n' ||
                       '            FROM public.vehicle_observations o';
BEGIN
  IF position(source IN d)=0 THEN RAISE EXCEPTION 'Missing inventory selector'; END IF;
  EXECUTE replace(d,source,replace(source,'public.vehicle_observations','pg_temp.inventory_fixture'));
END $$;
CREATE FUNCTION pg_temp.end_page() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.scan_before_id IS NULL AND NEW.scan_before_id IS NOT NULL THEN PERFORM pg_sleep(0.65); END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER end_page AFTER UPDATE ON public.retained_projection_backfill_cars
  FOR EACH ROW EXECUTE FUNCTION pg_temp.end_page();
UPDATE public.retained_projection_grading_state SET next_stage='inventory',backfill_done=false,
  tail_watermark=now()-interval '10 minutes' WHERE id;
UPDATE public.retained_projection_backfill_cars SET graded_at=NULL
 WHERE vehicle_id='00000000-0000-0000-0000-0000000000a1';
UPDATE public.retained_projection_verdicts d SET body_key=md5('prior inventory matcher') FROM public.vehicle_observations o
 WHERE o.id=d.projection_id AND o.vehicle_id='00000000-0000-0000-0000-0000000000a1';
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.retained_projection_backfill_cars
                  WHERE vehicle_id='00000000-0000-0000-0000-0000000000a1' AND attempts=0
                    AND scan_before_id='ffffffff-ffff-ffff-ffff-000000000001'
                    AND scan_observed_at='2026-01-02 00:00+00' AND graded_at IS NULL)
     OR (SELECT count(*) FROM public.retained_projection_verdicts WHERE body_key=md5('prior inventory matcher'))<>9 THEN
    RAISE EXCEPTION 'Full page without projections prematurely closed the car';
  END IF;
END $$;
UPDATE public.retained_projection_grading_state SET next_stage='inventory' WHERE id;
CALL public.retained_projection_grade_tick();
DO $$ BEGIN
  IF (SELECT last_run->>'backfill' FROM public.retained_projection_grading_state)<>'9'
     OR EXISTS(SELECT 1 FROM public.retained_projection_backfill_cars
             WHERE graded_at IS NULL OR attempts<>0 OR scan_before_id IS NOT NULL OR scan_observed_at IS NOT NULL)
     OR (SELECT count(*) FROM public.retained_projection_verdicts)<>11 THEN
    RAISE EXCEPTION 'Timestamp tie skipped a projection or failed to finish';
  END IF;
  RAISE NOTICE 'PASS bounded page, durable boundary, same timestamp across pages, no skipped row';
END $$;
SELECT pg_temp.check_e('restarted at a tied timestamp',8);
