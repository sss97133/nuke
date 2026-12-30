-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_close_yield_unknown -f this-file.sql
-- Contract for 20261231054500_auction_close_yield_refuses_unknown.sql, on top of 20261126033500. Synthetic rows only.
--   * a job in jobs waits while a lot closes, one in runs_on does not, one in neither is refused with its name and the two ways out;
--   * no job that asks today changes what it does: the names asked in cron commands and inside functions go to runs_on unless they are in jobs;
--   * a name in both lists waits; a tuned rule row and names added later survive a second apply; rights stay; the undo gives back the function word for word.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.monitored_auctions') IS NOT NULL THEN RAISE EXCEPTION 'run only on an empty disposable database'; END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE 'CREATE ROLE ' || r || ' NOLOGIN'; END IF; END LOOP; END $$;
CREATE FUNCTION pg_temp.ok(p_what text, p boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF p IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', p_what; END IF; RAISE WARNING 'PASS %', p_what; END $$;
CREATE FUNCTION pg_temp.says(p_job text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN RETURN public.auction_close_yield(p_job)::text; EXCEPTION WHEN raise_exception THEN RETURN SQLERRM; END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb, description text, updated_at timestamptz DEFAULT now(), updated_by uuid);
CREATE TABLE public.monitored_auctions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid, external_auction_id text, auction_end_time timestamptz, is_live boolean, is_in_soft_close boolean);
\ir ../migrations/20261126033500_backfill_jobs_yield_to_auction_close.sql

INSERT INTO cron.job (jobname, schedule, command, active) VALUES
  ('data-set-public-counts', '18 * * * *', $c$SELECT 1 WHERE NOT public.auction_close_yield('data-set-public-counts');$c$, true),
  ('pricing-score', '11,41 * * * *', $c$SELECT 1 WHERE NOT public.auction_close_yield('pricing-score');$c$, true),
  ('asks-twice', '* * * * *', $c$SELECT 1 WHERE NOT public.auction_close_yield('asks-twice'); SELECT 2 WHERE NOT public.auction_close_yield('asks-as-another');$c$, true),
  ('switched-off', '* * * * *', $c$SELECT 1 WHERE NOT public.auction_close_yield('switched-off');$c$, false),
  ('never-asks', '* * * * *', 'SELECT 1', true);
CREATE FUNCTION public.a_drain() RETURNS text LANGUAGE plpgsql AS $$ BEGIN IF public.auction_close_yield('asks-inside') THEN RETURN 'yielded'; END IF; RETURN 'ran'; END $$;
CREATE FUNCTION public.a_listed_drain() RETURNS text LANGUAGE plpgsql AS $$ BEGIN IF public.auction_close_yield('data-set-public-counts') THEN RETURN 'yielded'; END IF; RETURN 'ran'; END $$;
INSERT INTO public.monitored_auctions (auction_end_time, is_live, is_in_soft_close) VALUES (now() + interval '10 min', true, false);
CREATE TEMP TABLE _before AS SELECT j.name, pg_temp.says(j.name) AS said FROM unnest(ARRAY['data-set-public-counts', 'pricing-score', 'asks-twice', 'asks-as-another', 'switched-off', 'asks-inside', 'backfill-metric-drain', 'nobody']) j(name);
CREATE TEMP TABLE _was AS SELECT pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl, obj_description(p.oid) AS said, c.description, c.config_value
  FROM pg_proc p, public.platform_config c WHERE p.proname = 'auction_close_yield' AND c.config_key = 'auction_close_yield';
SELECT pg_temp.ok('before: a listed job waits, and every other name is told to run on, one that does not exist too', (SELECT array_agg(said ORDER BY said) = ARRAY['false', 'false', 'false', 'false', 'false', 'false', 'false', 'true'] FROM _before));

\ir ../migrations/20261231054500_auction_close_yield_refuses_unknown.sql
SELECT pg_temp.ok('no name that asks today is answered otherwise', (SELECT bool_and(pg_temp.says(b.name) = b.said) FROM _before b WHERE b.name <> 'nobody'));
SELECT pg_temp.ok('the drains that ask from inside a function run, and wait, as before', public.a_drain() = 'ran' AND public.a_listed_drain() = 'yielded');
SELECT pg_temp.ok('a name nobody listed is refused, with its name and both ways out', pg_temp.says('nobody') ~ 'job nobody is on neither list.*jobs \(it waits.*runs_on \(it does not');
SELECT pg_temp.ok('each on one list only, once, and a job that never asks on none', (SELECT config_value -> 'runs_on' = '["asks-as-another", "asks-inside", "asks-twice", "backfill-metric-drain", "pricing-score", "switched-off"]'
  AND config_value -> 'jobs' = (SELECT config_value -> 'jobs' FROM _was) FROM public.platform_config));
UPDATE public.platform_config SET config_value = jsonb_set(jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["pricing-score"]'), '{minutes_before_end}', '31') || jsonb_build_object('runs_on', (config_value -> 'runs_on') || '["added-later"]');
SELECT pg_temp.ok('a name on both lists waits', pg_temp.says('pricing-score') = 'true' AND pg_temp.says('added-later') = 'false');
TRUNCATE public.monitored_auctions;
SELECT pg_temp.ok('and nobody waits when nothing closes; an unknown name is still refused', pg_temp.says('pricing-score') = 'false' AND pg_temp.says('data-set-public-counts') = 'false' AND pg_temp.says('nobody') ~ 'neither list');
\ir ../migrations/20261231054500_auction_close_yield_refuses_unknown.sql
SELECT pg_temp.ok('applying again keeps a tuned row and the names added since', (SELECT config_value ->> 'minutes_before_end' = '31' AND (config_value -> 'runs_on') ? 'added-later' AND (config_value -> 'jobs') ? 'pricing-score'
  AND NOT (config_value -> 'runs_on') ? 'pricing-score' FROM public.platform_config));
SELECT pg_temp.ok('only the service role may ask', NOT has_function_privilege('anon', 'public.auction_close_yield(text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.auction_close_yield(text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.auction_close_yield(text)', 'EXECUTE'));
UPDATE public.platform_config SET config_value = config_value - 'jobs';
SELECT pg_temp.ok('a broken rule row raises as before', pg_temp.says('data-set-public-counts') ~ 'missing or has no jobs array');

UPDATE public.platform_config SET config_value = (SELECT config_value FROM _was);
\ir ../rollbacks/20261231054500_auction_close_yield_refuses_unknown_down.sql
SELECT pg_temp.ok('the undo gives back the function, its rights and its words', (SELECT pg_get_functiondef(p.oid) = w.def AND p.proacl::text = w.acl AND obj_description(p.oid) = w.said AND c.description = w.description AND c.config_value = w.config_value
  FROM pg_proc p, public.platform_config c, _was w WHERE p.proname = 'auction_close_yield'));
\ir ../migrations/20261231054500_auction_close_yield_refuses_unknown.sql
SELECT pg_temp.ok('done: an unknown name is refused', pg_temp.says('nobody') ~ 'neither list');
