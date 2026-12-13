-- PG17: scripts/ci/run-db-contracts.sh test_pricing_v2_score_next.sql
\set ON_ERROR_STOP on
-- The harness uses a Unix socket locally and localhost via a published
-- container port in CI. The server sees a bridge address in the latter.
SELECT current_database() = 'dm_refinement_pricing_v2_score_next'
   AND (inet_server_addr() IS NULL OR :'HOST' = 'localhost')
   AND NOT EXISTS (SELECT FROM pg_extension WHERE extname = 'pg_cron')
   AND NOT EXISTS (SELECT FROM pg_class WHERE relnamespace = 'public'::regnamespace)
   AND NOT EXISTS (SELECT FROM pg_proc WHERE pronamespace = 'public'::regnamespace)
   AS disposable_pricing_db \gset
\if :disposable_pricing_db
\else
  DO $$ BEGIN RAISE EXCEPTION 'requires an empty local dm_refinement_pricing_v2_score_next without cron'; END $$;
\endif

CREATE TABLE public.pricing_config (key text PRIMARY KEY, value text);
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, updated_at timestamptz DEFAULT now(), year int DEFAULT 1985,
  deleted_at timestamptz, is_for_sale boolean DEFAULT true, sale_status text
);
CREATE TABLE public.nuke_estimates_v2 (
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, run_id text, computed_at timestamptz, PRIMARY KEY (vehicle_id, run_id)
);
CREATE TABLE public.pricing_v2_skips (
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, run_id text, skipped_at timestamptz DEFAULT now(), PRIMARY KEY (vehicle_id, run_id)
);
CREATE TEMP TABLE calls (ids uuid[]);
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid IMMUTABLE LANGUAGE sql
  AS $$ SELECT lpad(to_hex(i), 32, '0')::uuid $$;
-- Record the ordered handoff. IDs 6 and 8 return no projection.
CREATE FUNCTION public.pricing_v2_score_vehicles(r text, cond text, ids uuid[]) RETURNS int LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  IF r IS DISTINCT FROM 'target' OR cond IS DISTINCT FROM 'condition' THEN RAISE EXCEPTION 'wrong run'; END IF;
  INSERT INTO calls VALUES (ids);
  INSERT INTO public.nuke_estimates_v2 SELECT i, r, now() FROM unnest(ids) i
    WHERE i NOT IN (pg_temp.uid(6), pg_temp.uid(8))
    ON CONFLICT (vehicle_id, run_id) DO UPDATE SET computed_at = now();
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

\ir ../migrations/20261209220500_pricing_v2_score_cursor.sql
REVOKE EXECUTE ON FUNCTION pricing_v2_score_next(integer) FROM PUBLIC;
CREATE TEMP TABLE before_fix AS
  SELECT oid, proacl, proconfig FROM pg_proc WHERE oid='pricing_v2_score_next(integer)'::regprocedure;
\ir ../migrations/20261213062340_pricing_v2_score_window.sql

BEGIN;
SET LOCAL plpgsql.check_asserts = on;
DO $$
BEGIN
  ASSERT EXISTS (SELECT FROM before_fix b JOIN pg_proc p USING (oid)
                 WHERE (b.proacl,b.proconfig) IS NOT DISTINCT FROM (p.proacl,p.proconfig));
  ASSERT pricing_v2_score_next() = 0 AND NOT EXISTS (SELECT FROM pricing_v2_cursor);
END $$;

INSERT INTO pricing_config VALUES ('scoring_v2_run','target'), ('scoring_condition_run','condition');
INSERT INTO vehicles (id, updated_at, is_for_sale, sale_status) VALUES
  (pg_temp.uid(10),now(),NULL,'for_sale'),
  (pg_temp.uid(9),now(),false,'for_sale'),
  (pg_temp.uid(8),now(),true,NULL),
  (pg_temp.uid(7),now(),true,NULL),
  (pg_temp.uid(6),now(),true,NULL),
  (pg_temp.uid(5),now(),true,NULL),
  (pg_temp.uid(4),now(),true,NULL),
  (pg_temp.uid(3),now(),true,NULL),
  (pg_temp.uid(2),now()+interval '1 day',NULL,NULL),
  (pg_temp.uid(1),NULL,true,NULL);
INSERT INTO vehicles (id, deleted_at) VALUES (pg_temp.uid(11),now());
INSERT INTO vehicles (id, year) VALUES (pg_temp.uid(12),NULL);
INSERT INTO nuke_estimates_v2 VALUES
  (pg_temp.uid(10),'target',now()),
  (pg_temp.uid(9),'target',now()-interval '7 days'),
  (pg_temp.uid(8),'target',now()-interval '8 days'),
  (pg_temp.uid(8),'other',now()), (pg_temp.uid(3),'target',now());
INSERT INTO pricing_v2_skips VALUES
  (pg_temp.uid(9),'other',now()), (pg_temp.uid(7),'target',now()),
  (pg_temp.uid(6),'target',now()-interval '7 days');

DO $$
BEGIN
  -- Same timestamp. Stop at 8 despite fresh skip 7 before the next due ID.
  ASSERT pricing_v2_score_next(2) = 1;
  ASSERT (SELECT ids FROM calls) = ARRAY[pg_temp.uid(9),pg_temp.uid(8)];
  ASSERT (SELECT after_id FROM pricing_v2_cursor WHERE for_sale) = pg_temp.uid(8);
  ASSERT EXISTS (SELECT FROM nuke_estimates_v2 WHERE vehicle_id=pg_temp.uid(8)
                 AND run_id='target' AND computed_at=now()-interval '8 days');
  ASSERT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(8)
                 AND run_id='target' AND skipped_at=now()), 'missed refresh needs a retry clock';
  ASSERT NOT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(9) AND run_id='target');
  DELETE FROM calls;
  -- Exactly three due. Advance through fresh tail 3. Renew an expired skip.
  ASSERT pricing_v2_score_next(3) = 2;
  ASSERT (SELECT ids FROM calls) = ARRAY[pg_temp.uid(6),pg_temp.uid(5),pg_temp.uid(4)];
  ASSERT (SELECT after_id FROM pricing_v2_cursor WHERE for_sale) = pg_temp.uid(3);
  ASSERT (SELECT skipped_at FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(6)) = now();
  DELETE FROM calls;
  ASSERT pricing_v2_score_next(2) = 1;
  ASSERT (SELECT ids FROM calls) = ARRAY[pg_temp.uid(2)];
  ASSERT NOT EXISTS (SELECT FROM pricing_v2_cursor WHERE after_id IS NOT NULL OR after_ts IS NOT NULL);
  DELETE FROM calls;
  ASSERT pricing_v2_score_next(2) = 0 AND NOT EXISTS (SELECT FROM calls), 'retry too early';
  UPDATE pricing_v2_skips SET skipped_at=now()-interval '7 days' WHERE vehicle_id=pg_temp.uid(8);
  ASSERT pricing_v2_score_next(2) = 0;
  ASSERT (SELECT ids FROM calls) = ARRAY[pg_temp.uid(8)], 'retry exactly at seven days';
END $$;

-- A fully fresh prefix consumes all eight windows. No early wrap or
-- extra window, even when the second class has work waiting.
DELETE FROM calls;
DELETE FROM pricing_v2_cursor;
INSERT INTO vehicles (id,updated_at)
  SELECT pg_temp.uid(i),now()+interval '2 days' FROM generate_series(100,24099) i;
INSERT INTO nuke_estimates_v2
  SELECT pg_temp.uid(i),'target',now() FROM generate_series(100,24099) i;
INSERT INTO vehicles (id,updated_at,is_for_sale) VALUES
  (pg_temp.uid(98),now()+interval '1 day',true), (pg_temp.uid(99),now()+interval '3 days',false);
ANALYZE vehicles;
ANALYZE nuke_estimates_v2;
DO $$
BEGIN
  ASSERT pricing_v2_score_next(700) = 0 AND NOT EXISTS (SELECT FROM calls);
  ASSERT (SELECT after_id FROM pricing_v2_cursor WHERE for_sale) = pg_temp.uid(100);
  ASSERT pricing_v2_score_next(700) = 2;
  ASSERT (SELECT ids FROM calls) = ARRAY[pg_temp.uid(98),pg_temp.uid(99)];
END $$;

-- Measure freshness probes, independent of machine speed. Make all rows
-- due. A batch of one must not check all 3000 stale estimates. Allow
-- executor prefetch, and count the skip writer's extra lookup as well.
DELETE FROM pricing_v2_cursor;
UPDATE nuke_estimates_v2 SET computed_at=now()-interval '8 days' WHERE run_id='target';
ALTER TABLE nuke_estimates_v2 RENAME TO stored_estimates;
CREATE TEMP SEQUENCE probes;
CREATE VIEW nuke_estimates_v2 AS
  SELECT vehicle_id, run_id, computed_at
  FROM stored_estimates WHERE nextval('pg_temp.probes') > 0;
CREATE OR REPLACE FUNCTION pricing_v2_score_vehicles(r text, cond text, ids uuid[]) RETURNS int LANGUAGE plpgsql AS $$
BEGIN
  ASSERT ids = ARRAY[pg_temp.uid(24099)];
  RETURN 0;
END $$;
DO $$
BEGIN
  ASSERT pricing_v2_score_next(1) = 0;
  RAISE NOTICE 'freshness probes %', currval('pg_temp.probes');
  ASSERT currval('pg_temp.probes') BETWEEN 2 AND 100, 'probed beyond the first batch';
  ASSERT (SELECT after_id FROM pricing_v2_cursor WHERE for_sale) = pg_temp.uid(24099);
END $$;
ROLLBACK;
