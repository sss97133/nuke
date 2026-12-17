-- Disposable PG17: grade_closed_hammer_predictions budget after the range list (20261217013000), and its rollback.
-- Covers: when building the range list takes longer than p_budget_ms (a concurrent ACCESS EXCLUSIVE lock holds the
-- table for 1.6 s against a 1000 ms budget), the previous body skips every range and writes nothing, while the new body
-- still grades; the new body keeps the checked-row behaviour of 20261216220000; the rollback restores the old body.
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
INSERT INTO cron.job (jobname, schedule, command, active) VALUES
  ('grade-closed-hammer-predictions', '5 */6 * * *', 'SET statement_timeout = ''55s''; SELECT public.grade_closed_hammer_predictions(20000);', false);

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

\i supabase/migrations/20261216220000_hammer_grade_checked_at.sql
\i supabase/migrations/20261216220100_hammer_and_monitor_partial_indexes.sql

-- c: closed 3 days ago and resolvable.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes) VALUES
  ('00000000-0000-0000-0000-00000000000c', 32, now() - interval '4 days', 24, '{}');
INSERT INTO public.auction_events (vehicle_id) VALUES ('00000000-0000-0000-0000-00000000000c');

-- The background locker connects by -d, because CI passes the database with -d and not PGDATABASE.
SELECT current_database() AS dbname \gset
\setenv LOCK_DB :dbname

-- Hold the table so the range list takes about 1.6 s, longer than the 1000 ms budget.
CREATE TABLE public.lock_log (released_at timestamptz);
CREATE PROCEDURE public.hold_hammer_predictions() LANGUAGE plpgsql AS $$
BEGIN
  LOCK TABLE public.hammer_predictions IN ACCESS EXCLUSIVE MODE;
  PERFORM pg_sleep(1.6);
  INSERT INTO public.lock_log VALUES (clock_timestamp());
  COMMIT;
END $$;

-- Old body: the budget is spent while the range list waits for the lock, so nothing is graded.
\! ( psql -X -q -d "$LOCK_DB" -c "SET statement_timeout='20s'" -c "CALL public.hold_hammer_predictions()" & ) ; sleep 0.3
SELECT public.grade_closed_hammer_predictions(1000) AS old_res \gset
SELECT public.assert_true((:'old_res'::jsonb->>'calls')::int = 0 AND (:'old_res'::jsonb->>'ranges_left')::int = 1,
  'old body skips every range when the range list outlasts the budget: ' || :'old_res');
SELECT public.assert_true((SELECT auction_event_id IS NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000c'), 'old body graded nothing');
\! sleep 1

\i supabase/migrations/20261217013000_grade_closed_budget_after_ranges.sql

-- New body: same delay, the budget starts after the range list, so c is graded.
\! ( psql -X -q -d "$LOCK_DB" -c "SET statement_timeout='20s'" -c "CALL public.hold_hammer_predictions()" & ) ; sleep 0.3
SELECT public.grade_closed_hammer_predictions(1000) AS new_res \gset
SELECT public.assert_true((:'new_res'::jsonb->>'calls')::int = 1 AND (:'new_res'::jsonb->>'written')::int = 1
  AND (:'new_res'::jsonb->>'ranges_ms')::numeric >= 1000, 'new body grades after a slow range list: ' || :'new_res');
SELECT public.assert_true((SELECT auction_event_id IS NOT NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000c'), 'c graded by the new body');

-- Checked-row behaviour is kept: an unresolvable row closed more than 48 h ago is marked checked after its range.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_at, hours_remaining, notes) VALUES
  ('00000000-0000-0000-0000-00000000000a', 33, now() - interval '4 days', 24, NULL),
  ('00000000-0000-0000-0000-00000000000b', 33, now() - interval '20 hours', 10, NULL);
SELECT public.grade_closed_hammer_predictions(5000) AS run_res \gset
SELECT public.assert_true((SELECT grade_checked_at IS NOT NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000a'), 'a checked');
SELECT public.assert_true((SELECT grade_checked_at IS NULL FROM public.hammer_predictions
  WHERE vehicle_id = '00000000-0000-0000-0000-00000000000b'), 'b (closed 10 h ago) not checked');
SELECT public.assert_true((:'run_res'::jsonb->>'target_rows')::int = 2, 'run targets a and b: ' || :'run_res');

-- Rollback restores the previous body.
\i supabase/rollbacks/20261217013000_grade_closed_budget_after_ranges_down.sql
SELECT public.assert_true(pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) NOT LIKE '%v_budget_start%'
  AND pg_get_functiondef('public.grade_closed_hammer_predictions(integer)'::regprocedure) LIKE '%grade_checked_at%',
  'rollback restores the 20261216220000 body');
SELECT 'test_grade_closed_budget_after_ranges: ok' AS result;
