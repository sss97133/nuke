-- PG17: scripts/ci/run-db-contracts.sh test_pricing_v3_score_next.sql
\set ON_ERROR_STOP on
-- The harness uses a Unix socket locally and localhost via a published
-- container port in CI. The server sees a bridge address in the latter.
SELECT current_database() = 'dm_refinement_pricing_v3_score_next'
   AND (inet_server_addr() IS NULL OR :'HOST' = 'localhost')
   AND NOT EXISTS (SELECT FROM pg_extension WHERE extname = 'pg_cron')
   AND NOT EXISTS (SELECT FROM pg_class WHERE relnamespace = 'public'::regnamespace)
   AND NOT EXISTS (SELECT FROM pg_proc WHERE pronamespace = 'public'::regnamespace)
   AS disposable_pricing_db \gset
\if :disposable_pricing_db
\else
  DO $$ BEGIN RAISE EXCEPTION 'requires an empty local dm_refinement_pricing_v3_score_next without cron'; END $$;
\endif

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE public.pricing_config (key text PRIMARY KEY, value text, set_at timestamptz, set_by text, reason text);
CREATE TABLE public.pricing_runs (run_id text PRIMARY KEY, params jsonb, kind text, result jsonb, finished_at timestamptz);
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, is_for_sale boolean DEFAULT true, deleted_at timestamptz,
  asking_price numeric DEFAULT 1, year int DEFAULT 2000, listing_updated_at timestamptz,
  sale_status text DEFAULT 'for_sale', updated_at timestamptz
);
CREATE TABLE public.nuke_estimates_v2 (
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, run_id text, computed_at timestamptz DEFAULT now(), PRIMARY KEY (vehicle_id, run_id)
);
CREATE TABLE public.pricing_v2_skips (
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, run_id text, skipped_at timestamptz DEFAULT now(), PRIMARY KEY (vehicle_id, run_id)
);
-- Record the exact handoff. Simulate two unscoreable asks, never run a model.
CREATE TEMP TABLE calls (ids uuid[]);
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE
  AS $$ SELECT lpad(to_hex(i), 32, '0')::uuid $$;
CREATE FUNCTION public.pricing_v3_score_vehicles(r text, ids uuid[]) RETURNS int LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  IF r IS DISTINCT FROM 'target' THEN RAISE EXCEPTION 'wrong run'; END IF;
  INSERT INTO calls VALUES (ids);
  INSERT INTO public.nuke_estimates_v2 SELECT i, r, now() FROM unnest(ids) i WHERE i NOT IN (pg_temp.uid(5), pg_temp.uid(15))
    ON CONFLICT (vehicle_id, run_id) DO UPDATE SET computed_at = now();
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

\ir ../migrations/20261209270000_pricing_v3_coverage_and_promote_gate.sql
CREATE TEMP TABLE before_fix AS
  SELECT proname, proacl, proconfig, prosrc FROM pg_proc WHERE pronamespace = 'public'::regnamespace;
\ir ../migrations/20261213032900_pricing_v3_score_next.sql
CREATE TEMP TABLE protected_definition AS
  SELECT oid, pg_get_functiondef(oid) AS body FROM pg_proc
  WHERE oid = 'public.pricing_v3_promote_if_ready(text)'::regprocedure;
\ir ../migrations/20261213071230_pricing_v3_bounded_picker.sql
\ir ../migrations/20261213071230_pricing_v3_bounded_picker.sql

BEGIN;
SET LOCAL plpgsql.check_asserts = on;
INSERT INTO pricing_config (key, value) VALUES ('active_v2_run','source'), ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id, params) VALUES ('target','{"src_run":"source"}');
DO $$
BEGIN
  ASSERT NOT EXISTS (
    SELECT FROM before_fix b LEFT JOIN pg_proc p ON p.proname=b.proname AND p.pronamespace='public'::regnamespace
    WHERE p.oid IS NULL OR (b.proacl,b.proconfig) IS DISTINCT FROM (p.proacl,p.proconfig)
       OR (b.proname = 'pricing_v3_score_vehicles' AND b.prosrc <> p.prosrc)
  ), 'model stub or function settings changed';
  ASSERT (SELECT pg_get_functiondef(oid) = body FROM protected_definition), 'promotion changed';
  ASSERT has_function_privilege('service_role','public.pricing_v3_score_next(integer)','EXECUTE')
     AND NOT has_function_privilege('anon','public.pricing_v3_score_next(integer)','EXECUTE')
     AND NOT has_function_privilege('authenticated','public.pricing_v3_score_next(integer)','EXECUTE'),
     'scheduled picker must remain service-only';
  ASSERT pricing_v3_score_next() = 0 AND NOT EXISTS (SELECT FROM calls), 'uncalibrated';
END $$;
UPDATE pricing_runs SET params = params || '{"disp_cut1":1}'::jsonb;

-- A deep fresh prefix, a tie and a NULL clock. All updated_at values are NULL.
INSERT INTO vehicles (id, listing_updated_at) SELECT pg_temp.uid(i), now() FROM generate_series(100,12100) i;
INSERT INTO nuke_estimates_v2 SELECT id, 'target', now() FROM vehicles;
INSERT INTO vehicles (id, listing_updated_at, is_for_sale, deleted_at, asking_price, year) VALUES
  (pg_temp.uid(15),now(),true,NULL,1,2000),
  (pg_temp.uid(1),now(),true,NULL,1,2000),
  (pg_temp.uid(2),now(),true,NULL,1,2000),
  (pg_temp.uid(3),now()-interval '1 day',true,NULL,1,2000),
  (pg_temp.uid(4),now()-interval '1 day',true,NULL,1,2000),
  (pg_temp.uid(5),NULL,true,NULL,1,2000),
  (pg_temp.uid(6),now(),false,NULL,1,2000),
  (pg_temp.uid(7),now(),true,now(),1,2000),
  (pg_temp.uid(8),now(),true,NULL,0,2000),
  (pg_temp.uid(9),now(),true,NULL,1,NULL);
INSERT INTO nuke_estimates_v2 VALUES
  (pg_temp.uid(15),'target',now()-interval '8 days'),
  (pg_temp.uid(15),'other',now()),
  (pg_temp.uid(1),'target',now()), (pg_temp.uid(3),'target',now()-interval '7 days'),
  (pg_temp.uid(4),'other',now());
INSERT INTO pricing_v2_skips VALUES
  (pg_temp.uid(2),'target',now()), (pg_temp.uid(3),'other',now()),
  (pg_temp.uid(5),'target',now()-interval '7 days');
INSERT INTO vehicles (id, is_for_sale) SELECT pg_temp.uid(i), false FROM generate_series(10,14) i;
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i), 'source', now() FROM generate_series(10,14) i;
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i), 'target', now() FROM generate_series(11,13) i;
-- The coverage branch has always filtered fresh estimates only, not skips.
INSERT INTO pricing_v2_skips VALUES (pg_temp.uid(10),'target',now());

ANALYZE vehicles;
ANALYZE nuke_estimates_v2;
ANALYZE pricing_v2_skips;

CREATE FUNCTION pg_temp.check_page(expected uuid[], scored int, cursor_id int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  TRUNCATE calls;
  n := pricing_v3_score_next(2);
  ASSERT n = scored, 'wrong score count';
  ASSERT (SELECT ids FROM calls) IS NOT DISTINCT FROM expected, 'wrong candidate page';
  ASSERT (SELECT (params->>'score_cursor')::uuid FROM pricing_runs WHERE run_id='target')
    IS NOT DISTINCT FROM pg_temp.uid(cursor_id), 'wrong cursor';
END $$;
-- The newest ask keeps its stale estimate when scoring returns no row.
-- Skip it for one interval so the next page, then coverage, can proceed.
SELECT pg_temp.check_page(ARRAY[pg_temp.uid(15),pg_temp.uid(3)],1,NULL);
DO $$ BEGIN
  ASSERT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(15) AND run_id='target'
                 AND skipped_at=now()), 'stale estimate hid a missed refresh';
  ASSERT EXISTS (SELECT FROM nuke_estimates_v2 WHERE vehicle_id=pg_temp.uid(15) AND run_id='target'
                 AND computed_at=now()-interval '8 days'), 'old estimate changed';
  ASSERT NOT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(3) AND run_id='target');
END $$;
SELECT pg_temp.check_page(ARRAY[pg_temp.uid(4),pg_temp.uid(5)],1,NULL);
DO $$ BEGIN
  ASSERT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(5) AND run_id='target' AND skipped_at=now());
  ASSERT NOT (SELECT params ? 'score_cursor' FROM pricing_runs WHERE run_id='target');
END $$;
SELECT pg_temp.check_page(ARRAY[pg_temp.uid(10)],1,11);
SELECT pg_temp.check_page(NULL,0,13);
SELECT pg_temp.check_page(ARRAY[pg_temp.uid(14)],1,14);
SELECT pg_temp.check_page(NULL,0,NULL);
SELECT pg_temp.check_page(NULL,0,11);
-- The exact seven-day boundary makes the stale ask eligible again.
UPDATE pricing_v2_skips SET skipped_at=now()-interval '7 days' WHERE vehicle_id=pg_temp.uid(15) AND run_id='target';
SELECT pg_temp.check_page(ARRAY[pg_temp.uid(15)],0,11);
SELECT pg_temp.check_page(NULL,0,13);
DO $$ BEGIN
  ASSERT (SELECT value FROM pricing_config WHERE key='active_v2_run') = 'source';
END $$;
ROLLBACK;

-- Advance both cursors, then deliver new listings behind the UUID cursor.
-- Year and freshness exclusions must not pull the 65th listing into the head.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
SET LOCAL plan_cache_mode = force_generic_plan;
INSERT INTO pricing_config (key, value) VALUES ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id,params) VALUES ('target','{"src_run":"source","disp_cut1":1}');
INSERT INTO vehicles (id,listing_updated_at)
SELECT pg_temp.uid(i),now()-i*interval '1 minute' FROM generate_series(1001,9200) i;
INSERT INTO nuke_estimates_v2 SELECT id,'target',now() FROM vehicles;
DO $$
DECLARE p jsonb;
BEGIN
  ASSERT pricing_v3_score_next()=0;
  ASSERT pricing_v3_score_next()=0;
  SELECT params INTO p FROM pricing_runs WHERE run_id='target';
  ASSERT (p->>'ask_after')::uuid=pg_temp.uid(5096) AND (p->>'ask_before')::timestamptz=now()-interval '2600 minutes';

  INSERT INTO vehicles (id,listing_updated_at,year)
  SELECT pg_temp.uid(i),now()-i*interval '1 second',CASE WHEN i<>3 THEN 2000 END FROM generate_series(1,65) i;
  INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'target',now() FROM generate_series(4,64) i;
  INSERT INTO pricing_v2_skips SELECT pg_temp.uid(i),'target',now() FROM generate_series(2,32) i;
  UPDATE nuke_estimates_v2 SET computed_at=now()-interval '7 days' WHERE vehicle_id=pg_temp.uid(5100);
  ASSERT pricing_v3_score_next(4)=2, 'newest ask missed behind both cursors';
  ASSERT (SELECT ids FROM calls)=ARRAY[pg_temp.uid(1),pg_temp.uid(5100)], 'fresh, excluded or overflow key';
  SELECT params INTO p FROM pricing_runs WHERE run_id='target';
  ASSERT (p->>'ask_after')::uuid=pg_temp.uid(7144) AND (p->>'ask_before')::timestamptz=now()-interval '3400 minutes';

  -- The walks are now clear. The latest ask also occurs in the source page.
  TRUNCATE calls;
  INSERT INTO vehicles (id,listing_updated_at,is_for_sale) VALUES
    (pg_temp.uid(66),now(),true),(pg_temp.uid(700),NULL,false),(pg_temp.uid(701),NULL,false);
  INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'source',now() FROM unnest(ARRAY[66,700,701]) i;
  ASSERT pricing_v3_score_next(3)=2;
  ASSERT (SELECT ids FROM calls)=ARRAY[pg_temp.uid(66),pg_temp.uid(700)], 'head and coverage must share one deduplicated batch';
  ASSERT (SELECT (params->>'score_cursor')::uuid=pg_temp.uid(700) FROM pricing_runs WHERE run_id='target');
END $$;
ROLLBACK;

-- At the scheduled cap, let 64 new asks arrive behind both cursors while
-- 800 older dated asks and 901 undated asks are due. Fill the head again
-- just as the busy sweep wraps. All 800 source keys also need coverage.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
INSERT INTO pricing_config (key, value) VALUES ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id,params) VALUES ('target',jsonb_build_object(
  'src_run','source','disp_cut1',1,'ask_after',pg_temp.uid(2048),'ask_before',now()-interval '1 hour'));
INSERT INTO vehicles (id,listing_updated_at)
SELECT pg_temp.uid(i),now()-i*interval '1 minute' FROM generate_series(1200,1999) i;
INSERT INTO vehicles (id) SELECT pg_temp.uid(i) FROM generate_series(2049,2949) i;
INSERT INTO vehicles (id,is_for_sale) SELECT pg_temp.uid(i),false FROM generate_series(300,1099) i;
INSERT INTO nuke_estimates_v2 SELECT id,'source',now() FROM vehicles WHERE NOT is_for_sale;
INSERT INTO vehicles (id,listing_updated_at)
SELECT pg_temp.uid(i),now()-i*interval '1 second' FROM generate_series(101,164) i;
DO $$
DECLARE batch uuid[];
BEGIN
  ASSERT pricing_v3_score_next()=800;
  SELECT ids INTO STRICT batch FROM calls;
  ASSERT batch[1:64]=ARRAY(SELECT pg_temp.uid(i) FROM generate_series(101,164) i)
     AND batch[799]=pg_temp.uid(1934) AND batch[800]=pg_temp.uid(2049), 'lost the head or sweep reservation';
  ASSERT (SELECT (params->>'ask_resume')::uuid=pg_temp.uid(2050) FROM pricing_runs WHERE run_id='target');
  ASSERT pricing_v3_score_next()=800;
  ASSERT pricing_v3_score_next()=165;
  ASSERT (SELECT (params->>'ask_wrap_due')::boolean FROM pricing_runs WHERE run_id='target');
  INSERT INTO vehicles (id,listing_updated_at)
  SELECT pg_temp.uid(i),now()-i*interval '1 millisecond' FROM generate_series(201,264) i;
  ASSERT pricing_v3_score_next()=800;
  SELECT ids INTO STRICT batch FROM calls WHERE ids[1]=pg_temp.uid(201);
  ASSERT batch[64]=pg_temp.uid(264) AND batch[65]=pg_temp.uid(300) AND batch[800]=pg_temp.uid(1035),
    'busy wrap must fit the latest 64 plus 736 source keys';
  ASSERT (SELECT (params->>'score_cursor')::uuid=pg_temp.uid(1035) FROM pricing_runs WHERE run_id='target');
  ASSERT pricing_v3_score_next()=64;
  ASSERT (SELECT count(*)=5 AND max(cardinality(ids))=800 FROM calls);
  ASSERT (SELECT count(*)=2629 AND count(DISTINCT id)=2629 FROM calls CROSS JOIN unnest(ids) id),
    'fresh key retried or eligible key lost';
END $$;
ROLLBACK;

-- A full fresh prefix, an oversized tie and an undated tail. The first
-- window advances coverage without scanning through to the distant ask.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
SET LOCAL plan_cache_mode = force_generic_plan;
INSERT INTO pricing_config (key, value) VALUES ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id,params) VALUES ('target','{"src_run":"source","disp_cut1":1,"keep":"yes"}');
INSERT INTO vehicles (id,listing_updated_at,is_for_sale)
SELECT pg_temp.uid(i), CASE WHEN i<=64 THEN now()+interval '1 second' WHEN i<=4000 THEN now() END,
       i<=6100 FROM generate_series(1,7700) i;
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'source',now() FROM generate_series(6101,7700) i;
INSERT INTO nuke_estimates_v2 SELECT id,'target',now() FROM vehicles
WHERE id NOT IN (pg_temp.uid(3999),pg_temp.uid(6100),pg_temp.uid(6899));
INSERT INTO pricing_v2_skips SELECT id,'target',now() FROM vehicles WHERE id <= pg_temp.uid(2048);
-- Active checks both clocks. Coverage checks only the estimate, ignoring this skip.
INSERT INTO pricing_v2_skips VALUES (pg_temp.uid(6899),'target',now());
UPDATE nuke_estimates_v2 SET computed_at=now() WHERE run_id='target' AND vehicle_id>=pg_temp.uid(6000);
ANALYZE vehicles;
ANALYZE nuke_estimates_v2;
ANALYZE pricing_v2_skips;
DO $$
DECLARE p jsonb;
BEGIN
  ASSERT pricing_v3_score_next()=1;
  SELECT params INTO p FROM pricing_runs WHERE run_id='target';
  ASSERT (p->>'ask_after')::uuid=pg_temp.uid(2048) AND (p->>'score_cursor')::uuid=pg_temp.uid(6900);
  ASSERT (SELECT ids FROM calls)=ARRAY[pg_temp.uid(6899)], 'skipped or duplicated the only missing source';
  ASSERT pricing_v3_score_next()=1;
  ASSERT pricing_v3_score_next()=1;
  ASSERT (SELECT count(*) FROM calls)=3 AND
         (SELECT count(DISTINCT id) FROM calls CROSS JOIN unnest(ids) id
          WHERE id IN (pg_temp.uid(3999),pg_temp.uid(6100)))=2, 'oversized tie or NULL clock lost';
  ASSERT pricing_v3_score_next()=0;
  SELECT params INTO p FROM pricing_runs WHERE run_id='target';
  ASSERT p->>'keep'='yes' AND (p->>'score_cursor')::uuid=pg_temp.uid(7700), 'fresh source page stalled';
  ASSERT pricing_v3_score_next()=0;
  ASSERT (SELECT params->>'score_cursor' IS NULL FROM pricing_runs WHERE run_id='target'), 'source did not wrap';
END $$;
ROLLBACK;

-- Saturate the dated walk with new arrivals while a NULL-clock row is
-- waiting. The UUID walk must make progress even with a one-slot batch.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
INSERT INTO pricing_config (key, value) VALUES ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id,params) VALUES ('target','{"src_run":"source","disp_cut1":1}');
INSERT INTO vehicles (id,listing_updated_at,is_for_sale) VALUES
  (pg_temp.uid(21),NULL,true), (pg_temp.uid(22),NULL,true), (pg_temp.uid(23),NULL,true),
  (pg_temp.uid(24),NULL,false);
INSERT INTO nuke_estimates_v2 VALUES (pg_temp.uid(24),'source',now());
DO $$
DECLARE i int;
BEGIN
  FOR i IN 1..4 LOOP
    INSERT INTO vehicles (id,listing_updated_at) VALUES (pg_temp.uid(10+i),now()+i*interval '1 second');
    ASSERT pricing_v3_score_next(1)=1;
    IF i=1 THEN
      ASSERT (SELECT (params->>'ask_resume')::uuid=pg_temp.uid(21) FROM pricing_runs WHERE run_id='target');
    END IF;
  END LOOP;
  ASSERT (SELECT bool_and(cardinality(ids)=1) AND count(*)=4 FROM calls);
  ASSERT (SELECT count(DISTINCT id) FROM calls CROSS JOIN unnest(ids) id
          WHERE id IN (pg_temp.uid(21),pg_temp.uid(22),pg_temp.uid(23)))=3, 'UUID sweep stalled';
  -- Even an arrival beyond the prior last UUID cannot steal the wrap turn.
  INSERT INTO vehicles (id,listing_updated_at) VALUES (pg_temp.uid(25),now()+interval '5 seconds');
  ASSERT pricing_v3_score_next(1)=1;
  ASSERT (SELECT count(*)=5 AND bool_or(ids=ARRAY[pg_temp.uid(24)]) FROM calls);
  ASSERT (SELECT (params->>'score_cursor')::uuid=pg_temp.uid(24) FROM pricing_runs WHERE run_id='target'),
    'continuous arrivals blocked the coverage turn';
END $$;
ROLLBACK;

-- Compare the entire drained set, including multiplicity, to the old
-- eligibility predicate. The two walks overlap and ordering is per batch.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
INSERT INTO pricing_config (key, value) VALUES ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id,params) VALUES ('target','{"src_run":"source","disp_cut1":1}');
INSERT INTO vehicles (id,listing_updated_at,is_for_sale,year,deleted_at,asking_price)
SELECT pg_temp.uid(i), CASE WHEN i%4>0 THEN now()-(i/7)*interval '1 minute' END,
       i%19<>0, CASE WHEN i%17<>0 THEN 1980 END, CASE WHEN i%13=0 THEN now() END,
       CASE WHEN i%11=0 THEN NULL WHEN i%23=0 THEN 0 ELSE 1 END
FROM generate_series(1,6200) i;
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'target',now() FROM generate_series(1,6200) i WHERE i%3=0;
INSERT INTO pricing_v2_skips SELECT pg_temp.uid(i),'target',now() FROM generate_series(1,6200) i WHERE i%5=0;
UPDATE nuke_estimates_v2 SET computed_at=now()-interval '7 days' WHERE vehicle_id=pg_temp.uid(21);
CREATE TEMP TABLE eligible AS
  SELECT v.id FROM vehicles v
  WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL AND v.asking_price IS NOT NULL AND v.asking_price>0 AND v.year IS NOT NULL
    AND NOT EXISTS (SELECT FROM nuke_estimates_v2 e WHERE e.vehicle_id=v.id AND e.run_id='target' AND e.computed_at>now()-interval '7 days')
    AND NOT EXISTS (SELECT FROM pricing_v2_skips s WHERE s.vehicle_id=v.id AND s.run_id='target' AND s.skipped_at>now()-interval '7 days');
DO $$
DECLARE i int;
BEGIN
  FOR i IN 1..25 LOOP PERFORM pricing_v3_score_next(137); END LOOP;
  ASSERT NOT EXISTS (
    (SELECT id FROM eligible EXCEPT ALL SELECT unnest(ids) FROM calls)
    UNION ALL
    (SELECT unnest(ids) FROM calls EXCEPT ALL SELECT id FROM eligible)
  ), 'different eligibility, repeated or starved key';
  ASSERT NOT EXISTS (
    SELECT FROM calls c WHERE cardinality(c.ids)>137 OR c.ids IS DISTINCT FROM
      (SELECT array_agg(v.id ORDER BY v.listing_updated_at DESC NULLS LAST,v.id)
       FROM vehicles v WHERE v.id=ANY(c.ids))
  ), 'batch bound or listing order changed';
  ASSERT NOT EXISTS (SELECT FROM pricing_v2_skips WHERE vehicle_id=pg_temp.uid(21)),
    'post-score freshness check failed to see an updated estimate';
END $$;
ROLLBACK;

-- No pg_cron extension or actual scheduler. Exercise the success branch with
-- a transaction-local test double and roll back every simulated switch.
BEGIN;
SET LOCAL plpgsql.check_asserts = on;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint, jobname text);
INSERT INTO vehicles (id, is_for_sale) SELECT pg_temp.uid(i), false FROM generate_series(1,2000) i;
INSERT INTO cron.job VALUES (1,'pricing-v3-promote'), (2,'pricing-v3-score');
CREATE TEMP TABLE unscheduled (id bigint);
CREATE FUNCTION cron.unschedule(bigint) RETURNS boolean LANGUAGE sql AS $$
  INSERT INTO unscheduled VALUES ($1) RETURNING true
$$;
INSERT INTO pricing_config (key, value) VALUES
  ('active_estimate_model','v2'), ('active_v2_run','source'), ('scoring_v3_run','target');
INSERT INTO pricing_runs (run_id, kind, params, result) VALUES
  ('source','fit','{}',NULL),
  ('target','backtest','{"src_run":"source"}',
   '{"calibrate":{"n_oot":12000,"mdape_v2":0.28,"mdape_v3":0.24,"coverage":{"stated_80":0.75}},
     "calibrate_raw":{"mdape_v2":0.23,"mdape_v3":0.33,"coverage":{"stated_80":0.69}}}');

CREATE FUNCTION pg_temp.refuse(shared bigint DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE before_config jsonb; ev jsonb;
BEGIN
  SELECT jsonb_object_agg(key,value) INTO before_config FROM pricing_config;
  ev := pricing_v3_promote_if_ready('target');
  ASSERT (ev->>'status' IN ('not_ready','not_calibrated')), ev::text;
  ASSERT shared IS NULL OR (ev->>'rows_shared')::bigint = shared, ev::text;
  ASSERT before_config = (SELECT jsonb_object_agg(key,value) FROM pricing_config);
  ASSERT NOT EXISTS (SELECT FROM pricing_runs WHERE kind='promote');
  ASSERT NOT EXISTS (SELECT FROM unscheduled);
END $$;

SELECT pg_temp.refuse(0); -- empty
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'target',now() FROM generate_series(1001,2000) i;
SELECT pg_temp.refuse(0); -- empty denominator with extra candidate vehicles
INSERT INTO nuke_estimates_v2 SELECT pg_temp.uid(i),'source',now() FROM generate_series(1,1000) i;
SELECT pg_temp.refuse(0); -- 1000 vs 1000 disjoint
UPDATE nuke_estimates_v2 SET vehicle_id=pg_temp.uid(i)
FROM generate_series(1,979) i WHERE run_id='target' AND vehicle_id=pg_temp.uid(1000+i);
SELECT pg_temp.refuse(979); -- same row count, only 97.9% shared
UPDATE nuke_estimates_v2 SET vehicle_id=pg_temp.uid(980) WHERE run_id='target' AND vehicle_id=pg_temp.uid(1980);

SAVEPOINT eligible;
UPDATE pricing_config SET value='v1' WHERE key='active_estimate_model';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
UPDATE pricing_config SET value='different' WHERE key='scoring_v3_run';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
UPDATE pricing_config SET value='other' WHERE key='active_v2_run';
SELECT pg_temp.refuse();
UPDATE pricing_config SET value=NULL WHERE key='active_v2_run';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
DELETE FROM pricing_runs WHERE run_id='source';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
UPDATE pricing_runs SET params='{"src_run":"different"}' WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET params='{"src_run":null}' WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET params='{}' WHERE run_id='target';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
UPDATE pricing_runs SET result=jsonb_set(result,'{calibrate,coverage,stated_80}','null') WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET result=jsonb_set(result,'{calibrate,coverage,stated_80}','0.851') WHERE run_id='target';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;
UPDATE pricing_runs SET result=jsonb_set(result,'{calibrate,mdape_v3}','0.28') WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET result=result #- '{calibrate,mdape_v3}' WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET result=jsonb_set(result,'{calibrate,mdape_v3}','"missing"') WHERE run_id='target';
SELECT pg_temp.refuse();
UPDATE pricing_runs SET result=result - 'calibrate' WHERE run_id='target';
SELECT pg_temp.refuse();
ROLLBACK TO eligible;

CREATE FUNCTION pg_temp.accept(shared int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE ev jsonb;
BEGIN
  ev := pricing_v3_promote_if_ready('target');
  ASSERT ev->>'status'='promoted', ev::text;
  ASSERT ev @> jsonb_build_object('rows_shared',shared,'rows_active',1000,'rows_run',1000,
                                'src_run','source','mdape_v3',0.24,'n_oot',12000), ev::text;
  ASSERT (SELECT result = ev - 'status' AND params->>'src_run'='source' FROM pricing_runs WHERE run_id='promote-target');
  ASSERT (SELECT value='target' FROM pricing_config WHERE key='active_v2_run');
  ASSERT pricing_v3_promote_if_ready('target')->>'status'='already_active';
  ASSERT (SELECT array_agg(id) FROM unscheduled) = ARRAY[1::bigint];
END $$;
SAVEPOINT boundary;
SELECT pg_temp.accept(980);
ROLLBACK TO boundary;
UPDATE nuke_estimates_v2 SET vehicle_id=pg_temp.uid(981) WHERE run_id='target' AND vehicle_id=pg_temp.uid(1981);
UPDATE pricing_runs SET result=jsonb_set(result,'{calibrate,coverage,stated_80}','0.85') WHERE run_id='target';
SELECT pg_temp.accept(981);
ROLLBACK;
