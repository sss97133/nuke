-- Disposable PG17: hammer_grade_checked_at (20261216220000) and its partial indexes (20261216220100), with their rollbacks.
-- Covers: grade_closed_hammer_predictions marks rows by_lot left unresolved more than 48 h after close (not younger ones,
-- not resolved ones), the next run's targets skip them, reopen_checked_hammer_predictions clears the mark only when an
-- auction_events row for the vehicle changed after the check, cron 727 gets the reopen-first command with its active
-- flag untouched, the four partial indexes are valid with their predicates, anon/authenticated cannot run the reopen,
-- and both rollbacks restore the previous shape. Synthetic fixtures only. Run from the repo root in an empty database
-- named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.hammer_predictions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;

-- pg_cron stub with the live columns alter_job touches.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL, command text NOT NULL,
  active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command),
     active = coalesce(alter_job.active, j.active) WHERE j.jobid = alter_job.job_id $$;
INSERT INTO cron.job (jobname, schedule, command, active) VALUES
  ('grade-closed-hammer-predictions', '5 */6 * * *', 'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000);', false);

-- Live shapes the migrations read or write (stubs; the live tables carry their own keys).
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: synthetic stub of the live table in a disposable test database
-- guardrail-allow(center-key-fk): hammer_predictions.vehicle_id: synthetic stub of the live table in a disposable test database
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.hammer_predictions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, auction_event_id uuid,
  model_version integer, predicted_at timestamptz, hours_remaining numeric, notes text);
CREATE INDEX idx_hammer_predictions_ungraded_v31_33 ON public.hammer_predictions (predicted_at)
  WHERE auction_event_id IS NULL AND model_version IN (31, 32, 33);
CREATE TABLE public.monitored_auctions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid, is_live boolean,
  auction_end_time timestamptz, last_synced_at timestamptz, last_comment_synced_at timestamptz);
-- The grader stub: resolves the rows in its block range whose vehicle has an auction_events row (the live one resolves
-- only through an auction_events lot row too).
CREATE FUNCTION public.grade_hammer_predictions_by_lot(p_batch integer, p_from_block bigint) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  UPDATE public.hammer_predictions h SET auction_event_id = e.id
    FROM public.auction_events e
   WHERE e.vehicle_id = h.vehicle_id AND h.auction_event_id IS NULL
     AND h.ctid >= format('(%s,0)', p_from_block)::tid;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN jsonb_build_object('graded', n, 'written', n, 'blocks_scanned', 1);
END $$;

-- Fixtures (vehicle ids by role): a closed 3 days ago, unresolvable -> checked; b closed 10 h ago -> not checked;
-- c closed 3 days ago, resolvable -> graded, never checked; d still open -> not a target; e model 30 -> not a target.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes) VALUES
  ('00000000-0000-0000-0000-00000000000a', 33, now() - interval '4 days', 24, NULL),
  ('00000000-0000-0000-0000-00000000000b', 33, now() - interval '20 hours', 10, NULL),
  ('00000000-0000-0000-0000-00000000000c', 32, now() - interval '4 days', 24, '{}'),
  ('00000000-0000-0000-0000-00000000000d', 31, now() - interval '1 hour', 48, NULL),
  ('00000000-0000-0000-0000-00000000000e', 30, now() - interval '4 days', 24, NULL);
INSERT INTO public.auction_events (vehicle_id, created_at, updated_at)
  VALUES ('00000000-0000-0000-0000-00000000000c', now() - interval '5 days', now() - interval '5 days');

\i supabase/migrations/20261216220000_hammer_grade_checked_at.sql
\i supabase/migrations/20261216220100_hammer_and_monitor_partial_indexes.sql

SELECT public.assert_true((SELECT count(*) = 4 FROM pg_index i
  WHERE i.indisvalid AND i.indexrelid IN (to_regclass('public.idx_hammer_predictions_ungraded_open_v31_33'),
    to_regclass('public.idx_hammer_predictions_grade_checked'), to_regclass('public.idx_monitored_auctions_live'),
    to_regclass('public.idx_monitored_auctions_unaccounted'))), 'four valid partial indexes');
SELECT public.assert_true(pg_get_indexdef('public.idx_hammer_predictions_ungraded_open_v31_33'::regclass) LIKE '%grade_checked_at IS NULL%',
  'open-target index excludes checked rows');
SELECT public.assert_true(pg_get_indexdef('public.idx_monitored_auctions_live'::regclass) LIKE '%WHERE is_live%', 'live index predicate');
SELECT public.assert_true((SELECT command LIKE 'SET client_min_messages = error;%reopen_checked_hammer_predictions(5000);%grade_closed_hammer_predictions(20000);'
  AND NOT active AND schedule = '5 */6 * * *' FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions'),
  'cron 727: reopen-first command, schedule and paused flag untouched');
SELECT public.assert_true(NOT has_function_privilege('anon', 'public.reopen_checked_hammer_predictions(integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.reopen_checked_hammer_predictions(integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.reopen_checked_hammer_predictions(integer)', 'EXECUTE'), 'reopen grants');

-- Run 1: c graded; a checked; b (closed 10 h ago) and the non-targets untouched.
SELECT public.assert_true((public.grade_closed_hammer_predictions(5000)->>'target_rows')::int = 3, 'run 1 targets a, b, c');
SELECT public.assert_true((SELECT auction_event_id IS NOT NULL AND grade_checked_at IS NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000c'), 'c graded, not checked');
SELECT public.assert_true((SELECT grade_checked_at IS NOT NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000a'), 'a checked');
SELECT public.assert_true((SELECT count(*) = 0 FROM public.hammer_predictions WHERE grade_checked_at IS NOT NULL
  AND vehicle_id <> '00000000-0000-0000-0000-00000000000a'), 'only a checked');
-- Run 2: a leaves the targets.
SELECT public.assert_true((public.grade_closed_hammer_predictions(5000)->>'target_rows')::int = 1, 'run 2 targets only b');
-- Reopen: nothing new -> 0; an older lot row -> 0; a lot row after the check -> 1, and a is a target again.
SELECT public.assert_true(public.reopen_checked_hammer_predictions(5000) = 0, 'reopen without new evidence');
INSERT INTO public.auction_events (vehicle_id, created_at, updated_at)
  VALUES ('00000000-0000-0000-0000-00000000000a', now() - interval '7 days', now() - interval '7 days');
SELECT public.assert_true(public.reopen_checked_hammer_predictions(5000) = 0, 'older evidence does not reopen');
UPDATE public.auction_events SET updated_at = clock_timestamp() + interval '1 second'
 WHERE vehicle_id = '00000000-0000-0000-0000-00000000000a';
SELECT public.assert_true(public.reopen_checked_hammer_predictions(5000) = 1, 'new evidence reopens');
SELECT public.assert_true((SELECT grade_checked_at IS NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000a'), 'a reopened');

-- Rollbacks restore the previous shape.
\i supabase/rollbacks/20261216220100_hammer_and_monitor_partial_indexes_down.sql
\i supabase/rollbacks/20261216220000_hammer_grade_checked_at_down.sql
SELECT public.assert_true(NOT EXISTS (SELECT FROM information_schema.columns WHERE table_name = 'hammer_predictions'
  AND column_name = 'grade_checked_at'), 'rollback drops the column');
SELECT public.assert_true(to_regprocedure('public.reopen_checked_hammer_predictions(integer)') IS NULL
  AND to_regclass('public.idx_monitored_auctions_live') IS NULL
  AND to_regclass('public.idx_hammer_predictions_ungraded_v31_33') IS NOT NULL, 'rollback drops the new objects only');
SELECT public.assert_true(pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) NOT LIKE '%grade_checked_at%',
  'rollback restores the grader body');
SELECT public.assert_true((SELECT command = 'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000);'
  AND NOT active FROM cron.job WHERE jobname = 'grade-closed-hammer-predictions'), 'rollback restores the cron command');
SELECT 'test_hammer_grade_checked_at: ok' AS result;
