-- Disposable PG17: grade_closed_hammer_predictions smaller ranges and wider statement-timeout margin (20261217083000),
-- and its rollback.
-- Covers: with statement_timeout 8 s, a fast first call followed by a range whose by_lot call takes 9 s: the previous
-- body (20261217013000) starts that call because it reserves only 1.5x the slowest call so far, and the statement
-- timeout cancels the run; the new body reserves at least 15 s, stops with statement_timeout_margin, and keeps the
-- first call's writes. Also: one call scans at most 50 blocks, grading and checked-row marking still work, and the
-- rollback restores the 20261217013000 body.
-- Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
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

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL, command text NOT NULL,
  active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command),
     active = coalesce(alter_job.active, j.active) WHERE j.jobid = alter_job.job_id $$;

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
CREATE TABLE public.by_lot_calls (from_block bigint, batch integer, at timestamptz DEFAULT clock_timestamp());

-- Stub grader: records each call. A call starting at block 0 grades the rows of the newest range. A call starting
-- further on is the slow dense range: it sleeps 9 s and grades nothing.
CREATE FUNCTION public.grade_hammer_predictions_by_lot(p_batch integer, p_from_block bigint) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE n bigint := 0;
BEGIN
  INSERT INTO public.by_lot_calls (from_block, batch) VALUES (p_from_block, p_batch);
  -- The newest range holds only c (model 32). Any range holding older rows (model 33) is the slow dense range.
  IF NOT EXISTS (SELECT 1 FROM public.hammer_predictions h
                  WHERE h.model_version = 33
                    AND h.ctid >= format('(%s,0)', p_from_block)::tid
                    AND h.ctid < format('(%s,0)', p_from_block + greatest(1, ceil(p_batch / 90.0)))::tid) THEN
    UPDATE public.hammer_predictions h SET auction_event_id = e.id
      FROM public.auction_events e
     WHERE e.vehicle_id = h.vehicle_id AND h.auction_event_id IS NULL
       AND h.model_version = 32;
    GET DIAGNOSTICS n = ROW_COUNT;
  ELSE
    PERFORM pg_sleep(9);
  END IF;
  RETURN jsonb_build_object('graded', n, 'written', n, 'blocks_scanned', 1);
END $$;

\i supabase/migrations/20261216220000_hammer_grade_checked_at.sql
\i supabase/migrations/20261216220100_hammer_and_monitor_partial_indexes.sql
\i supabase/migrations/20261217013000_grade_closed_budget_after_ranges.sql

-- Newest range: block 0, closed 3 days ago, resolvable.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes) VALUES
  ('00000000-0000-0000-0000-00000000000c', 32, now() - interval '4 days', 24, '{}');
INSERT INTO public.auction_events (vehicle_id) VALUES ('00000000-0000-0000-0000-00000000000c');
-- Filler rows that are not targets (model_version 1), so the older range starts well past the 16-block gap.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes)
SELECT '00000000-0000-0000-0000-00000000000f', 1, now(), 24, '{}' FROM generate_series(1, 6000);
-- Older range, far from block 0 so it is a separate range: closed 4 days ago, unresolvable.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes)
SELECT '00000000-0000-0000-0000-00000000000d', 33, now() - interval '5 days', 24, '{}'
  FROM generate_series(1, 9000);
SELECT public.assert_true((SELECT min((ctid::text::point)[0]::bigint) FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000d') > 16, 'older rows are past the gap from block 0');

-- Previous body under statement_timeout 8 s: starts the slow call and is cancelled.
CREATE TEMP TABLE res (label text, outcome text, detail text);
SET statement_timeout = '8s';
DO $$
BEGIN
  BEGIN
    PERFORM public.grade_closed_hammer_predictions(20000);
    INSERT INTO res VALUES ('old', 'returned', '');
  EXCEPTION WHEN query_canceled THEN
    INSERT INTO res VALUES ('old', 'timeout', SQLERRM);
  END;
END $$;
SELECT public.assert_true((SELECT outcome FROM res WHERE label = 'old') = 'timeout',
  'previous body runs into the statement timeout: ' || (SELECT outcome || ' ' || detail FROM res WHERE label = 'old'));
SELECT public.assert_true((SELECT auction_event_id IS NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000c'), 'previous body: timeout rolled back the first call');

\i supabase/migrations/20261217083000_grade_closed_smaller_ranges.sql
TRUNCATE public.by_lot_calls;

-- New body, same conditions: stops before the slow call and keeps the first call's writes.
SET statement_timeout = '8s';
DO $$
DECLARE r jsonb;
BEGIN
  r := public.grade_closed_hammer_predictions(20000);
  INSERT INTO res VALUES ('new', 'returned', r::text);
EXCEPTION WHEN query_canceled THEN
  INSERT INTO res VALUES ('new', 'timeout', SQLERRM);
END $$;
SELECT public.assert_true((SELECT outcome FROM res WHERE label = 'new') = 'returned',
  'new body returns before the statement timeout: ' || (SELECT detail FROM res WHERE label = 'new'));
SELECT public.assert_true(((SELECT detail FROM res WHERE label = 'new')::jsonb->>'stop') = 'statement_timeout_margin',
  'new body stops on the margin: ' || (SELECT detail FROM res WHERE label = 'new'));
SELECT public.assert_true((SELECT auction_event_id IS NOT NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000c'), 'new body kept the first call''s writes');
SELECT public.assert_true((SELECT count(*) FROM public.by_lot_calls) = 1,
  'new body made only the first call: ' || (SELECT count(*) FROM public.by_lot_calls));

-- The range split and the margin are in the installed body.
SELECT public.assert_true(pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) LIKE '%c_span constant bigint := 50%'
  AND pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) LIKE '%greatest(v_max_call_ms * 3, 15000)%',
  'new body has c_span 50 and the wider margin');

-- With time to spare (statement_timeout 60 s), the new body goes on to the older ranges and marks unresolvable rows
-- closed more than 48 h ago as checked.
UPDATE public.hammer_predictions SET grade_checked_at = NULL WHERE model_version = 33;
SELECT set_config('statement_timeout', '60s', false);
SELECT public.grade_closed_hammer_predictions(25000) AS full_res \gset
SELECT public.assert_true((:'full_res'::jsonb->>'calls')::int >= 2, 'new body calls the older ranges when time allows: ' || :'full_res');
SELECT public.assert_true((SELECT count(*) FROM public.hammer_predictions
  WHERE model_version = 33 AND grade_checked_at IS NULL) = 0, 'older unresolvable rows marked checked');

-- Rollback restores the previous body.
\i supabase/rollbacks/20261217083000_grade_closed_smaller_ranges_down.sql
SELECT public.assert_true(pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) LIKE '%c_span constant bigint := 200%'
  AND pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) LIKE '%v_max_call_ms * 1.5%',
  'rollback restores the 20261217013000 body');
SELECT 'test_grade_closed_smaller_ranges: ok' AS result;
