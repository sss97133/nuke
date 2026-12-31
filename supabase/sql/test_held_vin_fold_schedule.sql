-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_held_vin_schedule -f this-file.sql
-- Contract for 20261225023000_schedule_held_vin_fold.sql. fold_held_vin_pairs is a stand-in with the live pick and return
-- shape (its own contract is test_held_vin_fold.sql); a pair whose listed car is in public.stuck is skipped and stays approved.
--   * a full page of unmergeable pairs at the head does not stop the pairs after them;
--   * a pair filed behind the place is merged on the next lap;
--   * a holder named by 3 pairs is left alone, merged ones counted, and its neighbours still merge;
--   * the watch fails on a walk that has not got round for 36 hours; nothing here is callable by anon or authenticated.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT lpad(n::text, 32, '0')::uuid $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, status text DEFAULT 'active', merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.merge_proposals (id uuid PRIMARY KEY, vehicle_a_id uuid REFERENCES public.vehicles(id), vehicle_b_id uuid REFERENCES public.vehicles(id),
  detection_source text DEFAULT 'held_vin_v1', status text DEFAULT 'approved', ai_decision text DEFAULT 'MERGE', ai_verified boolean DEFAULT true,
  preferred_primary text DEFAULT 'A', created_at timestamptz DEFAULT now(), UNIQUE (vehicle_a_id, vehicle_b_id));
CREATE TABLE public.stuck (listed uuid PRIMARY KEY);
CREATE TABLE public.job_registry (jobname text PRIMARY KEY);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES (p_jobname) $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["other"]}');
CREATE FUNCTION public.fold_held_vin_pairs(p_execute boolean, p_max integer, p_after uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE q record; v_seen int := 0; v_last uuid; v_m jsonb := '[]'; v_s jsonb := '[]';
BEGIN
  FOR q IN SELECT m.id, CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS holder,
           CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AS listed
      FROM merge_proposals m JOIN vehicles d ON d.id = CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND m.id > coalesce(p_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    IF EXISTS (SELECT 1 FROM stuck WHERE listed = q.listed) THEN v_s := v_s || jsonb_build_object('listed', q.listed, 'why', 'holds derived claims'); CONTINUE; END IF;
    UPDATE vehicles SET status = 'merged', merged_into_vehicle_id = q.holder WHERE id = q.listed;
    UPDATE merge_proposals SET status = 'executed' WHERE id = q.id;
    v_m := v_m || jsonb_build_object('listed', q.listed, 'holder', q.holder);
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_m, 'skipped', v_s);
END $$;

\ir ../migrations/20261225023000_schedule_held_vin_fold.sql
\ir ../migrations/20261225023000_schedule_held_vin_fold.sql

SELECT pg_temp.ok('both jobs are registered, once', (SELECT array_agg(jobname ORDER BY jobname) = '{fold-held-vin-pairs,held-vin-walk-watch}' FROM job_registry));
SELECT pg_temp.ok('the job yields to closing lots, once', (SELECT config_value -> 'jobs' = '["other", "fold-held-vin-pairs"]'::jsonb FROM platform_config));

INSERT INTO vehicles (id) SELECT pg_temp.u(n) FROM generate_series(1, 400) n;
-- proposals 10..12 cannot merge; 20 can; 30..32 name one holder; 40 can and names its holder as B
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id) SELECT pg_temp.u(n), pg_temp.u(100 + n), pg_temp.u(200 + n) FROM unnest('{10,11,12,20}'::int[]) n;
INSERT INTO stuck SELECT pg_temp.u(200 + n) FROM unnest('{10,11,12}'::int[]) n;
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id) SELECT pg_temp.u(n), pg_temp.u(130), pg_temp.u(200 + n) FROM generate_series(30, 32) n;
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id, preferred_primary) VALUES (pg_temp.u(40), pg_temp.u(240), pg_temp.u(140), 'B');
-- a reading under the gate is never touched
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id, status) VALUES (pg_temp.u(41), pg_temp.u(141), pg_temp.u(241), 'pending');

CREATE TEMP TABLE t AS SELECT 1 n, held_vin_fold_tick(3) r;
SELECT pg_temp.ok('the first page is all stuck', (SELECT r @> '{"seen": 3, "merged": 0, "skipped": 3, "lap_finished": false, "why": {"holds derived claims": 3}}' FROM t WHERE n = 1));
INSERT INTO t SELECT 2, held_vin_fold_tick(3);
SELECT pg_temp.ok('the next page still merges its pair and leaves the crowded holder', (SELECT r @> '{"seen": 3, "merged": 1, "crowded": 2}' FROM t WHERE n = 2));
INSERT INTO t SELECT 3, held_vin_fold_tick(3);
SELECT pg_temp.ok('the lap ends', (SELECT r @> '{"seen": 2, "merged": 1, "crowded": 1, "lap_finished": true}' FROM t WHERE n = 3));
SELECT pg_temp.ok('the lap is counted and the place starts over', (SELECT place IS NULL AND lap = '{}' AND last_lap_finished_at IS NOT NULL
  AND last_lap = '{"seen": 8, "merged": 2, "skipped": 3, "crowded": 3}' FROM held_vin_walk WHERE walk = 'fold'));
SELECT pg_temp.ok('the listed page went into the holder, both ways round', (SELECT count(*) = 2 FROM vehicles
  WHERE (id, merged_into_vehicle_id) IN ((pg_temp.u(220), pg_temp.u(120)), (pg_temp.u(240), pg_temp.u(140)))));
SELECT pg_temp.ok('nothing else merged', (SELECT count(*) = 2 FROM vehicles WHERE status = 'merged'));

-- the walk stands at 12 when 5 is filed
SELECT held_vin_fold_tick(3);
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id) VALUES (pg_temp.u(5), pg_temp.u(105), pg_temp.u(205));
SELECT held_vin_fold_tick(50);
SELECT pg_temp.ok('a pair filed behind the place waits', (SELECT status = 'active' FROM vehicles WHERE id = pg_temp.u(205)));
SELECT held_vin_fold_tick(50);
SELECT pg_temp.ok('and merges on the next lap', (SELECT status = 'merged' FROM vehicles WHERE id = pg_temp.u(205)));

-- two merged already this month, a third arrives alone: still a crowd
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id, status) SELECT pg_temp.u(n), pg_temp.u(150), pg_temp.u(200 + n), 'executed' FROM generate_series(50, 51) n;
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id) VALUES (pg_temp.u(52), pg_temp.u(150), pg_temp.u(252));
SELECT held_vin_fold_tick(50);
SELECT pg_temp.ok('merged pairs count towards a crowd', (SELECT status = 'active' FROM vehicles WHERE id = pg_temp.u(252)));
UPDATE merge_proposals SET created_at = now() - interval '31 days' WHERE id IN (pg_temp.u(50), pg_temp.u(51));
SELECT held_vin_fold_tick(50);
SELECT pg_temp.ok('old ones do not', (SELECT status = 'merged' FROM vehicles WHERE id = pg_temp.u(252)));
SELECT pg_temp.ok('the reading under the gate was never touched', (SELECT status = 'pending' FROM merge_proposals WHERE id = pg_temp.u(41)));

SELECT pg_temp.ok('the watch is quiet on a fresh walk', held_vin_walk_watch() ? 'fold');
UPDATE held_vin_walk SET lap_started_at = now() - interval '40 hours' WHERE walk = 'read';
DO $$ BEGIN PERFORM held_vin_walk_watch(); RAISE EXCEPTION 'no alarm'; EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'held-VIN walk behind: read (last full lap never)%' THEN RAISE; END IF; RAISE NOTICE 'PASS the watch names a reader that never got round'; END $$;
SELECT held_vin_read_lap_done('{"approved": 4}');
SELECT pg_temp.ok('a reported lap clears it', held_vin_walk_watch() -> 'read' -> 'last_lap' = '{"approved": 4}');

SELECT pg_temp.ok('service_role only', NOT EXISTS (SELECT 1 FROM unnest('{anon,authenticated}'::text[]) x,
  unnest('{held_vin_fold_tick(integer),held_vin_read_lap_done(jsonb),held_vin_walk_watch()}'::text[]) f WHERE has_function_privilege(x, 'public.' || f, 'EXECUTE'))
  AND NOT has_table_privilege('anon', 'public.held_vin_walk', 'SELECT') AND has_function_privilege('service_role', 'public.held_vin_fold_tick(integer)', 'EXECUTE'));
