-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Contract for 20261224140000_pricing_score_auction_lots_first (empty disposable PG17; dependencies stubbed).
-- PG17: scripts/ci/run-db-contracts.sh test_pricing_score_auction_lots_first.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): nuke_estimates_v2.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): pricing_v2_skips.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
CREATE TABLE public.pricing_config (key text PRIMARY KEY, value text, set_at timestamptz DEFAULT now(), set_by text, reason text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int DEFAULT 1985, deleted_at timestamptz);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source text,
  auction_end_date timestamptz, duplicate_of uuid);
CREATE TABLE public.nuke_estimates_v2 (vehicle_id uuid, run_id text, computed_at timestamptz, PRIMARY KEY (vehicle_id, run_id));
CREATE TABLE public.pricing_v2_skips (vehicle_id uuid, run_id text, skipped_at timestamptz DEFAULT now(), PRIMARY KEY (vehicle_id, run_id));
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer, budget_basis text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms, p_budget_basis) $$;
CREATE TABLE public.calls (ids uuid[]);
CREATE FUNCTION public.uid(i int) RETURNS uuid IMMUTABLE LANGUAGE sql AS $$ SELECT lpad(to_hex(i), 32, '0')::uuid $$;
-- The writer stub records the ordered handoff. Vehicle 4 returns no estimate, as a car without a family does.
CREATE FUNCTION public.pricing_v2_score_vehicles(r text, cond text, ids uuid[]) RETURNS int LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  IF r IS DISTINCT FROM 'target' OR cond IS DISTINCT FROM 'condition' THEN RAISE EXCEPTION 'wrong run'; END IF;
  INSERT INTO public.calls VALUES (ids);
  INSERT INTO public.nuke_estimates_v2 SELECT i, r, now() FROM unnest(ids) i WHERE i <> public.uid(4)
    ON CONFLICT (vehicle_id, run_id) DO UPDATE SET computed_at = now();
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

\ir ../migrations/20261224140000_pricing_score_auction_lots_first.sql

BEGIN;
SET LOCAL plpgsql.check_asserts = on;
DO $$
BEGIN
  ASSERT (SELECT value FROM pricing_config WHERE key = 'auction_lane_days_back') = '30';
  ASSERT (SELECT value FROM pricing_config WHERE key = 'auction_lane_days_ahead') = '14';
  ASSERT EXISTS (SELECT FROM cron.job WHERE jobname = 'pricing-v2-score-auction-lots' AND command LIKE '%pricing_v2_score_auction_lots(150)%');
  ASSERT (SELECT max_runtime_ms FROM job_registry WHERE jobname = 'pricing-v2-score-auction-lots') = 45000;
  ASSERT NOT has_function_privilege('anon', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE');
  ASSERT NOT has_function_privilege('authenticated', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE');
  ASSERT has_function_privilege('service_role', 'public.pricing_v2_score_auction_lots(integer)', 'EXECUTE');
  -- No scoring run set: idle.
  ASSERT pricing_v2_score_auction_lots(10) = 0 AND NOT EXISTS (SELECT FROM calls);
END $$;

INSERT INTO pricing_config (key, value) VALUES ('scoring_v2_run', 'target'), ('scoring_condition_run', 'condition');
INSERT INTO vehicles (id) SELECT uid(i) FROM generate_series(1, 9) i;
INSERT INTO vehicles (id, deleted_at) VALUES (uid(10), now());
INSERT INTO vehicles (id, year) VALUES (uid(11), NULL);
INSERT INTO auction_events (vehicle_id, source, auction_end_date, duplicate_of) VALUES
  (uid(1), 'house_a', now() - interval '1 hour', NULL),          -- closed an hour ago: first
  (uid(2), 'house_b', now() + interval '3 hours', NULL),         -- open, ends in 3 hours: second
  (uid(3), 'house_c', now() - interval '2 days', NULL),          -- third
  (uid(3), 'house_c', now() - interval '20 days', NULL),         -- same car, older lot: picked once
  (uid(4), 'house_b', now() - interval '3 days', NULL),          -- writer returns nothing: skip row
  (uid(5), 'house_a', now() - interval '31 days', NULL),         -- past the window back
  (uid(6), 'house_a', now() + interval '15 days', NULL),         -- past the window ahead
  (uid(7), 'house_a', now() - interval '1 day', NULL),           -- fresh estimate
  (uid(8), 'house_a', now() - interval '1 day', NULL),           -- fresh skip
  (uid(9), 'house_a', now() - interval '1 day', uid(1)),         -- duplicate lot only
  (uid(10), 'house_a', now() - interval '1 day', NULL),          -- deleted vehicle
  (uid(11), 'house_a', now() - interval '1 day', NULL);          -- no year
INSERT INTO nuke_estimates_v2 VALUES (uid(7), 'target', now() - interval '1 day'), (uid(3), 'target', now() - interval '8 days'),
  (uid(1), 'other', now());
INSERT INTO pricing_v2_skips VALUES (uid(8), 'target', now() - interval '1 day'), (uid(2), 'target', now() - interval '8 days');

DO $$
BEGIN
  -- Limit 2: the two nearest end dates, closed and open, from two houses.
  ASSERT pricing_v2_score_auction_lots(2) = 2;
  ASSERT (SELECT ids FROM calls) = ARRAY[uid(1), uid(2)], 'nearest end date first, any house';
  DELETE FROM calls;
  -- The rest: stale estimate 3 is refreshed once; 4 gets a skip row; 5..11 never leave the pick.
  ASSERT pricing_v2_score_auction_lots(50) = 1;
  ASSERT (SELECT ids FROM calls) = ARRAY[uid(3), uid(4)], 'one handoff per vehicle, window and filters hold';
  ASSERT (SELECT computed_at FROM nuke_estimates_v2 WHERE vehicle_id = uid(3) AND run_id = 'target') = now();
  ASSERT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id = uid(4) AND run_id = 'target' AND skipped_at = now());
  ASSERT NOT EXISTS (SELECT FROM nuke_estimates_v2 WHERE vehicle_id IN (uid(5), uid(6), uid(9), uid(10), uid(11)));
  DELETE FROM calls;
  -- Nothing due: no writer call.
  ASSERT pricing_v2_score_auction_lots(50) = 0 AND NOT EXISTS (SELECT FROM calls);
  -- The window is a rule row.
  UPDATE pricing_config SET value = '40' WHERE key = 'auction_lane_days_back';
  ASSERT pricing_v2_score_auction_lots(50) = 1;
  ASSERT (SELECT ids FROM calls) = ARRAY[uid(5)], 'days back read from pricing_config';
  UPDATE pricing_config SET value = 'soon' WHERE key = 'auction_lane_days_ahead';
  BEGIN
    PERFORM pricing_v2_score_auction_lots(50);
    RAISE EXCEPTION 'a non-numeric window must raise';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'pricing_v2_score_auction_lots:%' THEN RAISE; END IF;
  END;
END $$;
ROLLBACK;
\echo test_pricing_score_auction_lots_first: PASS
