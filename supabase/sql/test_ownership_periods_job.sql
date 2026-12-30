-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_ownership_job -f this-file.sql
-- Contract for 20261230233741_ownership_periods_job.sql, on top of the two contracts of the owner-period fold. Synthetic rows only.
--   * a car that sold yesterday gets its periods in the next run, wherever the walk is; one that sold last week waits for the walk;
--   * a car listed again by the same seller, unsold, gets its flag in the next run and the winner of the fallen sale holds nothing;
--   * the walk starts where the last run stopped, takes every car once, ends, and starts again; later walks take one page a run;
--   * the first walk takes as many pages as fit, and at least one;
--   * a run while another one writes moves nothing; the same inputs write nothing and lock no row; a dry run by the old three arguments still answers;
--   * named cars: each once, no empty ones, at most 2,000;
--   * service_role only; one job, registered with a budget, stepping aside while auctions close; applying twice changes nothing;
--   * the undo gives back the writer word for word.
\ir test_ownership_fold_skip_missing_parents.sql
CREATE EXTENSION IF NOT EXISTS dblink;

-- what the migration reads and writes besides, with its live shape
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3 RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text, purpose text, max_runtime_ms integer, max_runs_per_hour integer, max_daily_db_share numeric, budget_basis text, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS public.job_registry
LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour, p_max_daily_db_share, p_budget_basis, p_defined_in) RETURNING * $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["vehicle-parse-repair"], "minutes_after_end": 15}');
CREATE TABLE public.closing_now (x integer);
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT (SELECT config_value -> 'jobs' FROM public.platform_config WHERE config_key = 'auction_close_yield') ? p_job AND EXISTS (SELECT 1 FROM public.closing_now) $$;
CREATE TABLE public.listing_place_writer_cursors (writer text PRIMARY KEY, after_id uuid, pass integer NOT NULL DEFAULT 0, last_seen integer, last_rows integer, updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.listing_place_writer_cursors (writer, pass) VALUES ('land_dealer_page_places', 4);

CREATE TEMP TABLE _job_before AS SELECT md5(prosrc) AS body, pg_get_functiondef(oid) AS def FROM pg_proc WHERE proname = 'fold_vehicle_ownership_periods';
CREATE FUNCTION pg_temp.live(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(i.handle || ' ' || coalesce(o.start_at::date::text, '?') || '..' || coalesce(o.end_at::date::text, CASE WHEN o.is_current THEN 'now' ELSE '?' END), ', ' ORDER BY o.start_at NULLS FIRST, i.handle)
    FROM public.vehicle_ownerships o JOIN public.external_identities i ON i.id = o.owner_identity_id
   WHERE o.vehicle_id = pg_temp.u(1, n) AND o.basis = 'auction_sale' AND o.superseded_at IS NULL $$;
CREATE FUNCTION pg_temp.cur() RETURNS public.listing_place_writer_cursors LANGUAGE sql AS $$ SELECT c FROM public.listing_place_writer_cursors c WHERE c.writer = 'fold_vehicle_ownership_periods' $$;

\ir ../migrations/20261230233741_ownership_periods_job.sql
CREATE TEMP TABLE _job_once AS SELECT pg_get_functiondef(oid) AS def FROM pg_proc WHERE proname LIKE 'fold_vehicle_ownership_periods%';
\ir ../migrations/20261230233741_ownership_periods_job.sql
SELECT pg_temp.ok('applying it twice changes nothing: two functions, one job, one budget, one name in the list',
  (SELECT count(*) = 2 AND bool_and(pg_get_functiondef(p.oid) IN (SELECT def FROM _job_once)) FROM pg_proc p WHERE p.proname LIKE 'fold_vehicle_ownership_periods%')
  AND (SELECT count(*) = 1 FROM cron.job) AND (SELECT count(*) = 1 FROM public.job_registry)
  AND (SELECT config_value -> 'jobs' = '["vehicle-parse-repair", "fold-ownership-periods"]' FROM public.platform_config));
SELECT pg_temp.ok('and wrote no period and no flag by itself', NOT EXISTS (SELECT 1 FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods'));
SELECT pg_temp.ok('service_role only, both', (SELECT bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  FROM pg_proc p WHERE p.proname LIKE 'fold_vehicle_ownership_periods%'));

-- What just happened comes first. V41 sold yesterday, V42 last week, V43 sold in the spring and was listed again by its seller yesterday, unsold.
INSERT INTO public.vehicles (id, is_public) SELECT pg_temp.u(1, n), true FROM generate_series(41, 46) n;
INSERT INTO public.external_identities (id, platform, handle) SELECT pg_temp.u(2, n), 'bat', 'handle_' || n FROM generate_series(81, 89) n;
SELECT pg_temp.lot(80, 43, 'v43-a', 'sold', (now() - interval '200 days')::text, 85, 86);
SELECT public.fold_vehicle_ownership_periods(p_apply => true, p_ids => ARRAY[pg_temp.u(1, 43)]) \gset r_
SELECT pg_temp.ok('before: the winner of the spring sale holds V43', pg_temp.live(43) LIKE 'handle_85 ?..%, handle_86 %..now');
SELECT pg_temp.lot(81, 41, 'v41-a', 'sold', (now() - interval '20 hours')::text, 81, 82);
SELECT pg_temp.lot(82, 42, 'v42-a', 'sold', (now() - interval '7 days')::text, 83, 84);
SELECT pg_temp.lot(83, 43, 'v43-b', 'reserve_not_met', (now() - interval '3 hours')::text, 85, NULL);
SELECT pg_temp.lot(84, 44, 'v44-a', 'live', (now() + interval '3 days')::text, 87, NULL);
SELECT public.fold_vehicle_ownership_periods_tick(0, 1) AS r1 \gset
SELECT pg_temp.ok('a run folds the cars whose lot just ended, and one page of the walk even with no time to spare',
  (:'r1'::jsonb ->> 'ended')::int = 2 AND (:'r1'::jsonb ->> 'walked')::int = 1 AND (:'r1'::jsonb ->> 'pass')::int = 0);
SELECT pg_temp.ok('V41, sold yesterday, has its seller and its buyer', pg_temp.live(41) LIKE 'handle_81 ?..%, handle_82 %..now');
SELECT pg_temp.ok('V43, listed again by the same seller: the sale is flagged and the seller holds it', pg_temp.live(43) = 'handle_85 ?..now'
  AND EXISTS (SELECT 1 FROM public.ownership_fold_flags f WHERE f.vehicle_id = pg_temp.u(1, 43) AND f.reason = 'relist_same_seller' AND f.resolved_at IS NULL));
SELECT pg_temp.ok('V42, sold last week, waits for the walk', pg_temp.live(42) IS NULL);

-- The walk.
SELECT pg_temp.ok('the place is kept: one car on', (pg_temp.cur()).after_id = (SELECT min(a.vehicle_id::text)::uuid FROM public.auction_events a WHERE a.outcome = 'sold' AND (a.seller_external_identity_id IS NOT NULL OR a.winning_bidder_external_identity_id IS NOT NULL))
  AND (pg_temp.cur()).last_seen = 1);
CREATE TEMP TABLE _job_walk (run integer, after_id uuid, seen integer, pass integer);
DO $$ BEGIN
  FOR i IN 1..200 LOOP
    PERFORM public.fold_vehicle_ownership_periods_tick(0, 3);
    INSERT INTO _job_walk SELECT i, (c).after_id, (c).last_seen, (c).pass FROM (SELECT pg_temp.cur() AS c) x;
    EXIT WHEN (pg_temp.cur()).pass = 1;
  END LOOP;
END $$;
SELECT pg_temp.ok('three at a time it takes every car with a sale once, and then the walk is over',
  (SELECT sum(seen) + 1 FROM _job_walk) = (SELECT count(DISTINCT a.vehicle_id) FROM public.auction_events a WHERE a.outcome = 'sold' AND (a.seller_external_identity_id IS NOT NULL OR a.winning_bidder_external_identity_id IS NOT NULL))
  AND (SELECT count(*) > 3 AND count(DISTINCT after_id) = count(after_id) FROM _job_walk) AND (pg_temp.cur()).after_id IS NULL);
SELECT pg_temp.ok('V42 has its periods now', pg_temp.live(42) LIKE 'handle_83 ?..%, handle_84 %..now');
CREATE TEMP TABLE _job_n AS SELECT count(*) AS n, count(superseded_at) AS s, (SELECT count(*) FROM public.ownership_fold_flags) AS f FROM public.vehicle_ownerships;
CREATE TEMP TABLE _job_x AS SELECT id, xmax::text AS x FROM public.vehicles UNION ALL SELECT id, xmax::text FROM public.external_identities;
SELECT public.fold_vehicle_ownership_periods_tick(60000, 3) AS r2 \gset
SELECT pg_temp.ok('a later walk takes one page a run, however much time there is', (:'r2'::jsonb ->> 'walked')::int = 3 AND (:'r2'::jsonb ->> 'pass')::int = 1);
SELECT pg_temp.ok('the same inputs write nothing', (:'r2'::jsonb ->> 'rows')::int = 0
  AND (SELECT (count(*), count(superseded_at), (SELECT count(*) FROM public.ownership_fold_flags)) = (SELECT n, s, f FROM _job_n) FROM public.vehicle_ownerships));
SELECT pg_temp.ok('and lock no car and no name', NOT EXISTS ((SELECT id, xmax::text FROM public.vehicles UNION ALL SELECT id, xmax::text FROM public.external_identities) EXCEPT SELECT id, x FROM _job_x));
UPDATE public.listing_place_writer_cursors SET pass = 0, after_id = NULL WHERE writer = 'fold_vehicle_ownership_periods';
SELECT public.fold_vehicle_ownership_periods_tick(60000, 3) AS r3 \gset
SELECT pg_temp.ok('a first walk with time takes page after page to the end', (:'r3'::jsonb ->> 'walked')::int = (SELECT sum(seen) + 1 FROM _job_walk) AND (:'r3'::jsonb ->> 'pass')::int = 1);
SELECT pg_temp.ok('no other writer''s place moved', (SELECT pass = 4 AND after_id IS NULL FROM public.listing_place_writer_cursors WHERE writer = 'land_dealer_page_places'));

-- A key that lands late: V45 sold last month, its winner is keyed only now.
SELECT pg_temp.lot(85, 45, 'v45-a', 'sold', (now() - interval '30 days')::text, 87, NULL);
UPDATE public.listing_place_writer_cursors SET pass = 0, after_id = NULL WHERE writer = 'fold_vehicle_ownership_periods';
SELECT public.fold_vehicle_ownership_periods_tick(60000, 500) \gset r4_
SELECT pg_temp.ok('V45 has a seller and no buyer yet', pg_temp.live(45) LIKE 'handle_87 ?..%' AND pg_temp.live(45) NOT LIKE '%,%');
UPDATE public.auction_events SET winning_bidder_external_identity_id = pg_temp.u(2, 88) WHERE vehicle_id = pg_temp.u(1, 45);
SELECT public.fold_vehicle_ownership_periods_tick(0, 500) \gset r5_
SELECT pg_temp.ok('and the next walk brings the buyer', pg_temp.live(45) LIKE 'handle_87 ?..%, handle_88 %..now');

-- Two at once.
SELECT dblink_connect('other', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
SELECT dblink_exec('other', 'BEGIN');
SELECT * FROM dblink('other', $q$SELECT pg_try_advisory_xact_lock(hashtext('fold_vehicle_ownership_periods'))$q$) AS t (got boolean);
CREATE TEMP TABLE _job_c AS SELECT pg_temp.cur() AS c;
SELECT public.fold_vehicle_ownership_periods_tick(0, 3) AS r6 \gset
SELECT pg_temp.ok('while another run writes, this one says so and moves nothing', :'r6'::jsonb ? 'skipped' AND pg_temp.cur() IS NOT DISTINCT FROM (SELECT c FROM _job_c));
UPDATE public.auction_events SET auction_end_date = now() - interval '9 days' WHERE auction_end_date > now() - interval '2 days' AND auction_end_date <= now();
SELECT public.fold_vehicle_ownership_periods_tick(0, 3) AS r7 \gset
SELECT pg_temp.ok('also when no lot has just ended', :'r7'::jsonb ? 'skipped' AND pg_temp.cur() IS NOT DISTINCT FROM (SELECT c FROM _job_c));
SELECT dblink_exec('other', 'COMMIT'), dblink_disconnect('other');

-- Named cars and the old call.
SELECT public.fold_vehicle_ownership_periods(p_apply => false, p_ids => ARRAY[pg_temp.u(1, 41), NULL, pg_temp.u(1, 41), pg_temp.u(1, 42)]) AS r8 \gset
SELECT pg_temp.ok('named cars count once and an empty one not at all', (:'r8'::jsonb ->> 'vehicles')::int = 2 AND (:'r8'::jsonb ->> 'periods')::int = 4);
SELECT pg_temp.ok('no car named is no work', (public.fold_vehicle_ownership_periods(p_apply => true, p_ids => '{}') ->> 'vehicles')::int = 0);
SELECT pg_temp.fails('more than 2,000 named cars are refused', $s$SELECT public.fold_vehicle_ownership_periods(p_apply => false, p_ids => ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 2001)))$s$);
SELECT pg_temp.ok('the page call of scripts/data/fold-ownership-periods.mjs still answers', (public.fold_vehicle_ownership_periods(NULL, 2, false) ->> 'vehicles')::int = 2);

-- The job as it is scheduled.
\set run_job 'SELECT command FROM cron.job WHERE jobname = ''fold-ownership-periods'''
SELECT pg_temp.ok('every ten minutes, registered with a budget', (SELECT schedule = '7,17,27,37,47,57 * * * *' FROM cron.job)
  AND (SELECT max_runs_per_hour = 6 AND max_runtime_ms = 9000 AND max_daily_db_share = 0.015 AND defined_in ~ '20261230233741' FROM public.job_registry));
UPDATE public.listing_place_writer_cursors SET updated_at = '2020-01-01' WHERE writer = 'fold_vehicle_ownership_periods';
INSERT INTO public.closing_now VALUES (1);
:run_job \gset job_
:job_command
SELECT pg_temp.ok('it steps aside while auctions close', (pg_temp.cur()).updated_at = '2020-01-01');
TRUNCATE public.closing_now;
:job_command
SELECT pg_temp.ok('and runs when they do not', (pg_temp.cur()).updated_at > now() - interval '1 minute');

\ir ../rollbacks/20261230233741_ownership_periods_job_down.sql
SELECT pg_temp.ok('the undo gives back the writer word for word, its readers and nothing else', (SELECT count(*) = 1 AND bool_and(pg_get_functiondef(p.oid) = b.def AND has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT has_function_privilege('anon', p.oid, 'EXECUTE'))
    FROM pg_proc p, _job_before b WHERE p.proname LIKE 'fold_vehicle_ownership_periods%')
  AND NOT EXISTS (SELECT 1 FROM cron.job) AND (SELECT config_value -> 'jobs' = '["vehicle-parse-repair"]' FROM public.platform_config)
  AND (SELECT count(*) = 1 FROM public.listing_place_writer_cursors) AND pg_temp.live(41) IS NOT NULL);
\ir ../rollbacks/20261230233741_ownership_periods_job_down.sql
\ir ../migrations/20261230233741_ownership_periods_job.sql
SELECT pg_temp.ok('and the migration applies again after it', to_regprocedure('public.fold_vehicle_ownership_periods_tick(integer,integer)') IS NOT NULL AND (SELECT count(*) = 1 FROM cron.job));
SELECT pg_temp.ok('done: ownership periods job contract', true);
