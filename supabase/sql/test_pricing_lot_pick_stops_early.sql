-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261224233000_pricing_lot_pick_stops_early (empty disposable PG17; dependencies stubbed).
-- PG17: scripts/ci/run-db-contracts.sh test_pricing_lot_pick_stops_early.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.pricing_config (key text PRIMARY KEY, value text, set_at timestamptz DEFAULT now(), set_by text, reason text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int DEFAULT 1985, deleted_at timestamptz);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  auction_end_date timestamptz, duplicate_of uuid);
CREATE INDEX idx_auction_events_end_date ON public.auction_events (auction_end_date);
CREATE INDEX idx_auction_events_vehicle ON public.auction_events (vehicle_id);
CREATE TABLE public.nuke_estimates_v2 (vehicle_id uuid REFERENCES public.vehicles(id), run_id text, computed_at timestamptz,
  PRIMARY KEY (vehicle_id, run_id));
CREATE TABLE public.pricing_v2_skips (vehicle_id uuid REFERENCES public.vehicles(id), run_id text,
  skipped_at timestamptz DEFAULT now(), PRIMARY KEY (vehicle_id, run_id));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer, max_runs_per_hour integer,
  max_failure_rate numeric, failure_window interval, max_daily_db_share numeric, budget_basis text,
  min_runs_for_rate integer, status text DEFAULT 'active', paused_at timestamptz);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms, p_max_runs_per_hour, p_max_failure_rate,
       p_failure_window, p_max_daily_db_share, p_budget_basis, p_min_runs_for_rate) $$;
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ UPDATE public.job_registry SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour,
       max_failure_rate = p_max_failure_rate, failure_window = p_failure_window, max_daily_db_share = p_max_daily_db_share,
       budget_basis = p_budget_basis, min_runs_for_rate = p_min_runs_for_rate WHERE jobname = p_jobname $$;
CREATE FUNCTION public.job_governor_resume(p_jobname text, p_actor text, p_reason text) RETURNS void LANGUAGE sql AS
  $$ UPDATE public.job_registry SET status = 'active', paused_at = NULL WHERE jobname = p_jobname $$;
CREATE TABLE public.calls (ids uuid[]);
CREATE FUNCTION public.uid(i int) RETURNS uuid IMMUTABLE LANGUAGE sql AS $$ SELECT lpad(to_hex(i), 32, '0')::uuid $$;
CREATE FUNCTION public.pricing_v2_score_vehicles(r text, cond text, ids uuid[]) RETURNS int LANGUAGE sql AS
  $$ INSERT INTO public.calls VALUES (ids); SELECT cardinality(ids) $$;

\ir ../migrations/20261224140000_pricing_score_auction_lots_first.sql

-- The pick before this migration, kept beside it for the comparison.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.pricing_v2_score_auction_lots(integer)'::regprocedure),
                  'FUNCTION public.pricing_v2_score_auction_lots(', 'FUNCTION public.lots_before(');
END $$;

-- As production stands: paused by the governor at the time the migration names.
UPDATE public.job_registry SET status = 'paused_by_governor', paused_at = '2026-12-24 14:30:00.779737+00';
\ir ../migrations/20261224233000_pricing_lot_pick_stops_early.sql

DO $$
DECLARE g public.job_registry%ROWTYPE;
BEGIN
  SELECT * INTO STRICT g FROM job_registry;
  IF g.status <> 'active' OR g.max_runtime_ms <> 30000 OR g.failure_window <> interval '3 hours' OR g.min_runs_for_rate <> 10
     OR g.max_failure_rate <> 0.10 THEN RAISE EXCEPTION 'budget or resume wrong: %', g; END IF;
  IF has_function_privilege('anon', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'grants changed';
  END IF;
END $$;

-- Replay: a later pause and a later budget stay.
UPDATE public.job_registry SET status = 'paused_by_governor', paused_at = '2026-12-25 00:00+00', max_runtime_ms = 31000;
\ir ../migrations/20261224233000_pricing_lot_pick_stops_early.sql
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM job_registry WHERE status = 'paused_by_governor' AND max_runtime_ms = 31000) THEN
    RAISE EXCEPTION 'replay overrode a later pause or budget';
  END IF;
END $$;
-- First apply over a human hold, then over a later governor pause: the budget moves, the pause stays.
UPDATE public.job_registry SET status = 'paused_by_human', paused_at = '2026-12-24 20:00+00', max_runtime_ms = 45000,
  failure_window = '1 hour';
\ir ../migrations/20261224233000_pricing_lot_pick_stops_early.sql
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM job_registry WHERE status = 'paused_by_human' AND max_runtime_ms = 30000) THEN
    RAISE EXCEPTION 'a human hold was overridden';
  END IF;
END $$;

UPDATE public.job_registry SET status = 'paused_by_governor', paused_at = '2026-12-25 00:00+00', max_runtime_ms = 45000,
  failure_window = '1 hour';
\ir ../migrations/20261224233000_pricing_lot_pick_stops_early.sql
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM job_registry WHERE status = 'paused_by_governor' AND max_runtime_ms = 30000) THEN
    RAISE EXCEPTION 'a later governor pause was resumed';
  END IF;
END $$;

INSERT INTO pricing_config (key, value) VALUES ('scoring_v2_run', 'target'), ('scoring_condition_run', 'condition');

-- The ordered ids a lane hands to the writer; everything the lane wrote is undone.
CREATE FUNCTION public.handed(fn text, lim int) RETURNS uuid[] LANGUAGE plpgsql AS $$
DECLARE v uuid[];
BEGIN
  BEGIN
    EXECUTE format('SELECT public.%I($1)', fn) USING lim;
    SELECT ids INTO v FROM calls;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL;
  END;
  RETURN v;
END $$;

BEGIN;
INSERT INTO vehicles (id) SELECT uid(i) FROM generate_series(1, 9) i;
INSERT INTO vehicles (id, deleted_at) VALUES (uid(10), now());
INSERT INTO vehicles (id, year) VALUES (uid(11), NULL);
INSERT INTO auction_events (vehicle_id, auction_end_date, duplicate_of) VALUES
  (uid(2), now() - interval '1 hour', NULL), (uid(1), now() + interval '1 hour', NULL),    -- a tie across now
  (uid(3), now() + interval '2 hours', NULL), (uid(3), now() + interval '2 hours', NULL),  -- one car, same end twice
  (uid(4), now() - interval '5 hours', NULL), (uid(4), now() + interval '3 hours', NULL),  -- one car on both sides
  (uid(5), now() - interval '20 days', NULL), (uid(5), now() + interval '16 days', NULL),  -- nearer lot is outside
  (uid(6), now() + interval '30 minutes', uid(99)), (uid(6), now() - interval '9 days', NULL), -- nearer lot is a duplicate
  (uid(7), now(), NULL),                                                                    -- ends now
  (uid(8), now() - interval '30 days', NULL), (uid(9), now() + interval '14 days', NULL),  -- window edges: in, out
  (uid(10), now(), NULL), (uid(11), now(), NULL), (NULL, now(), NULL);                      -- never eligible
DO $$
DECLARE want uuid[] := ARRAY[uid(7), uid(1), uid(2), uid(3), uid(4), uid(6), uid(5), uid(8)]; n int;
BEGIN
  IF handed('pricing_v2_score_auction_lots', 50) IS DISTINCT FROM want THEN
    RAISE EXCEPTION 'pick % expected %', handed('pricing_v2_score_auction_lots', 50), want; END IF;
  FOR n IN 1..9 LOOP
    IF handed('pricing_v2_score_auction_lots', n) IS DISTINCT FROM want[1:n] THEN RAISE EXCEPTION 'limit % differs', n; END IF;
  END LOOP;
END $$;
ROLLBACK;

-- Every lot on one side at one end time, in shuffled heap order: the limit cuts through the tie by vehicle id.
BEGIN;
INSERT INTO vehicles (id) SELECT uid(i) FROM generate_series(1, 40) i;
DO $$
DECLARE d interval;
BEGIN
  FOREACH d IN ARRAY ARRAY[interval '-3 hours', interval '3 hours'] LOOP
    DELETE FROM auction_events;
    INSERT INTO auction_events (vehicle_id, auction_end_date) SELECT uid(i), now() + d FROM generate_series(1, 40) i ORDER BY i * 17 % 41;
    IF handed('pricing_v2_score_auction_lots', 5) IS DISTINCT FROM ARRAY[uid(1), uid(2), uid(3), uid(4), uid(5)] THEN
      RAISE EXCEPTION 'tie at the cut (%) picked %', d, handed('pricing_v2_score_auction_lots', 5); END IF;
  END LOOP;
END $$;
ROLLBACK;

-- Random lots on a coarse clock (many ties), several lots a car, duplicates, estimates and skips fresh and stale:
-- the same ordered ids as before at every limit, clamps included.
DO $$
DECLARE r int; n int; a uuid[]; b uuid[]; v_full int := 0;
BEGIN
  PERFORM setseed(0.42);
  FOR r IN 1..12 LOOP
    TRUNCATE vehicles, auction_events, nuke_estimates_v2, pricing_v2_skips;
    INSERT INTO vehicles SELECT uid(i), CASE WHEN random() < 0.95 THEN 1985 END, CASE WHEN random() < 0.05 THEN now() END
      FROM generate_series(1, 700) i;
    INSERT INTO auction_events (vehicle_id, auction_end_date, duplicate_of)
      SELECT uid(1 + floor(random() * 700)::int), now() + make_interval(hours => (floor(random() * 1200) - 800)::int),
             CASE WHEN random() < 0.1 THEN uid(1) END FROM generate_series(1, 200 * r) i;
    INSERT INTO nuke_estimates_v2 SELECT uid(i), CASE WHEN random() < 0.9 THEN 'target' ELSE 'other' END,
      now() - make_interval(days => floor(random() * 10)::int) FROM generate_series(1, 700) i WHERE random() < r / 14.0;
    INSERT INTO pricing_v2_skips SELECT uid(i), 'target', now() - make_interval(days => floor(random() * 10)::int)
      FROM generate_series(1, 700) i WHERE random() < 0.1;
    ANALYZE vehicles, auction_events, nuke_estimates_v2, pricing_v2_skips;
    FOREACH n IN ARRAY ARRAY[NULL, -5, 1, 7, 150, 500, 9999] LOOP
      a := handed('lots_before', n); b := handed('pricing_v2_score_auction_lots', n);
      IF a IS NULL OR a IS DISTINCT FROM b THEN RAISE EXCEPTION 'round % limit %: before % now %', r, n, a, b; END IF;
      IF n = 150 AND cardinality(b) = 150 THEN v_full := v_full + 1; END IF;
    END LOOP;
  END LOOP;
  IF v_full = 0 THEN RAISE EXCEPTION 'no round filled the limit'; END IF;
END $$;

-- The walk stops: 20,000 due lots, limit 10, and the scans fetch a small part of them.
DO $$
DECLARE v_plan json; v_src text; v_rows numeric;
BEGIN
  TRUNCATE vehicles, auction_events, nuke_estimates_v2, pricing_v2_skips;
  INSERT INTO vehicles SELECT uid(i) FROM generate_series(1, 20000) i;
  INSERT INTO auction_events (vehicle_id, auction_end_date) SELECT uid(i), now() + make_interval(mins => i * 2 - 28000)
    FROM generate_series(1, 20000) i;
  ANALYZE vehicles, auction_events, nuke_estimates_v2, pricing_v2_skips;
  SELECT prosrc INTO v_src FROM pg_proc WHERE oid = 'public.pricing_v2_score_auction_lots(integer)'::regprocedure;
  v_src := substring(v_src FROM 'SELECT array_agg.*?\) q;');
  v_src := replace(replace(replace(replace(replace(v_src, ' INTO v_ids', ''), 'v_limit', '10'), 'v_back', '30'),
                   'v_ahead', '14'), 'v_run', quote_literal('target'));
  EXECUTE 'EXPLAIN (ANALYZE, FORMAT JSON) ' || rtrim(v_src, ';') INTO v_plan;
  SELECT sum((n ->> 'Actual Rows')::numeric * (n ->> 'Actual Loops')::numeric) INTO v_rows
    FROM jsonb_path_query(v_plan::jsonb, 'strict $.**?(@."Relation Name" == "auction_events")') n;
  IF v_rows IS NULL OR v_rows > 500 THEN RAISE EXCEPTION 'the pick read % lots for a limit of 10', v_rows; END IF;
END $$;

-- The undo gives back the earlier body; a body that is neither stops the migration.
\ir revert_20261224233000_pricing_lot_pick_stops_early.sql
DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.pricing_v2_score_auction_lots(integer)'::regprocedure)
     <> 'f73a076c916a1f18961a06663787c2c8' OR NOT EXISTS (SELECT FROM job_registry WHERE max_runtime_ms = 45000 AND min_runs_for_rate = 3) THEN
    RAISE EXCEPTION 'undo did not restore the body and budget';
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.pricing_v2_score_auction_lots(p_limit integer DEFAULT 150) RETURNS integer
  LANGUAGE plpgsql AS $$ BEGIN RETURN 7; END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224233000_pricing_lot_pick_stops_early.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF pricing_v2_score_auction_lots(1) <> 7 THEN RAISE EXCEPTION 'the guard let an unknown body be replaced'; END IF;
END $$;
\echo test_pricing_lot_pick_stops_early: PASS
