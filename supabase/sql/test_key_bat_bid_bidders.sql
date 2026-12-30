-- Isolated PostgreSQL 17 contract for 20261230001500_key_bat_bid_bidders.sql: every BaT bid names its bidder by key,
-- whichever writer lands it. Synthetic rows only; never production. Run in an empty disposable dm_refinement_* database:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_key_bat_bid_bidders -f supabase/sql/test_key_bat_bid_bidders.sql
-- Sections: the rule for a handle; bids at insert; both live writers' upsert shapes; the sweep (steps, resume, late
-- identity, statistics, rest, refusals); what must stay separate; the job; a second apply; the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.bat_bids') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

-- Live shapes (prod, 2026-12-29).
CREATE TABLE public.external_identities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL,
  CONSTRAINT external_identities_platform_handle_key UNIQUE (platform, handle));
CREATE TABLE public.bat_bids (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), bat_listing_id uuid NOT NULL, vehicle_id uuid, bat_user_id uuid,
  bat_username text NOT NULL,
  external_identity_id uuid CONSTRAINT bat_bids_external_identity_id_fkey REFERENCES public.external_identities (id) ON DELETE SET NULL,
  bid_amount numeric NOT NULL, bid_timestamp timestamptz NOT NULL, is_winning_bid boolean, is_final_bid boolean,
  source text CHECK (source = ANY (ARRAY['comment', 'bid_history', 'manual'])), bat_comment_id uuid, auction_event_id uuid,
  metadata jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT bat_bids_unique_bid UNIQUE (bat_listing_id, bat_username, bid_amount, bid_timestamp));
CREATE TABLE public.standing_sweep_cursors (
  sweep text PRIMARY KEY, next_block bigint NOT NULL DEFAULT 0, passes integer NOT NULL DEFAULT 0, last_result jsonb,
  updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.write_receipts (
  id bigserial PRIMARY KEY, tbl text, op text, rows bigint, writer text, db_role text, app_name text, txid bigint);
CREATE TABLE public.pipeline_registry (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text, owned_by text NOT NULL,
  description text NOT NULL, valid_values text[], do_not_write_directly boolean, write_via text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), UNIQUE (table_name, column_name));
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text UNIQUE, config_value jsonb);
INSERT INTO public.platform_config (config_key, config_value) VALUES ('auction_close_yield', '{"jobs": ["model-group-resolve"]}');
CREATE TABLE public.closing_now (yes boolean);
INSERT INTO public.closing_now VALUES (false);
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT (SELECT yes FROM public.closing_now) AND (SELECT (config_value -> 'jobs') ? p_job FROM public.platform_config WHERE config_key = 'auction_close_yield') $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_name text) RETURNS boolean LANGUAGE sql AS
$$ DELETE FROM cron.job WHERE jobname = p_name RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runtime_ms integer);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.job_registry VALUES (p_jobname, p_max_runtime_ms) ON CONFLICT (jobname) DO UPDATE SET max_runtime_ms = EXCLUDED.max_runtime_ms $$;

INSERT INTO public.external_identities (id, platform, handle) VALUES
  ('00000000-0000-4000-8000-000000000001', 'bat', 'alice'),
  ('00000000-0000-4000-8000-000000000002', 'bat', 'Alice'),            -- another account: case is identity
  ('00000000-0000-4000-8000-000000000003', 'cars_and_bids', 'bob'),    -- the same handle on another house
  ('00000000-0000-4000-8000-000000000004', 'bat', 'carol'),
  ('00000000-0000-4000-8000-00000000000a', 'bat', 'Unknown'),          -- these three identities exist on prod too
  ('00000000-0000-4000-8000-00000000000b', 'bat', 'Anonymous'),
  ('00000000-0000-4000-8000-00000000000c', 'bat', 'bid_snapshot');

-- The backlog, landed before the migration. About 1 KB a row spreads it over a few hundred pages.
INSERT INTO public.bat_bids (bat_listing_id, bat_username, bid_amount, bid_timestamp, source, metadata)
SELECT gen_random_uuid(), (ARRAY['alice', 'Alice', 'bob', 'carol', 'late', 'bid_snapshot', 'Unknown', ' '])[1 + g % 8],
       g, '2026-09-28 12:00+00'::timestamptz + g * interval '1 second', 'comment',
       jsonb_build_object('pad', (SELECT string_agg(md5(g::text || i::text), '') FROM generate_series(1, 30) i))
  FROM generate_series(0, 1999) g;
ANALYZE public.bat_bids;
SELECT pg_temp.ok('the backlog starts unkeyed', (SELECT count(*) = 2000 FROM public.bat_bids WHERE external_identity_id IS NULL));
SELECT pg_temp.ok('the backlog spans many pages', pg_relation_size('public.bat_bids') / 8192 > 100);

\ir ../migrations/20261230001500_key_bat_bid_bidders.sql

-- The rule for a handle.
SELECT pg_temp.ok('a real handle names a bidder', public.bat_handle_names_a_bidder('alice') AND public.bat_handle_names_a_bidder('unknown'));
SELECT pg_temp.ok('a placeholder names nobody', NOT (public.bat_handle_names_a_bidder('bid_snapshot') OR public.bat_handle_names_a_bidder('Unknown')
  OR public.bat_handle_names_a_bidder('ANONYMOUS') OR public.bat_handle_names_a_bidder('') OR public.bat_handle_names_a_bidder('  ')));

-- At insert.
INSERT INTO public.bat_bids (bat_listing_id, bat_username, bid_amount, bid_timestamp, source, external_identity_id) VALUES
  ('10000000-0000-4000-8000-000000000001', 'alice', 1, '2026-12-30', 'comment', NULL),
  ('10000000-0000-4000-8000-000000000001', 'Alice', 2, '2026-12-30', 'comment', NULL),
  ('10000000-0000-4000-8000-000000000001', 'bob', 3, '2026-12-30', 'comment', NULL),
  ('10000000-0000-4000-8000-000000000001', 'bid_snapshot', 4, '2026-12-30', 'bid_history', NULL),
  ('10000000-0000-4000-8000-000000000001', 'Unknown', 5, '2026-12-30', 'comment', NULL),
  ('10000000-0000-4000-8000-000000000001', 'anonymous', 6, '2026-12-30', 'comment', NULL),
  ('10000000-0000-4000-8000-000000000001', 'carol', 7, '2026-12-30', 'comment', '00000000-0000-4000-8000-000000000001');
CREATE TEMP VIEW lot AS SELECT bid_amount::int AS n, right(external_identity_id::text, 1) AS k
  FROM public.bat_bids WHERE bat_listing_id = '10000000-0000-4000-8000-000000000001';
SELECT pg_temp.ok('two accounts that differ only in case get their own keys',
  (SELECT k FROM lot WHERE n = 1) = '1' AND (SELECT k FROM lot WHERE n = 2) = '2');
SELECT pg_temp.ok('a handle known only at another house stays unkeyed', (SELECT k IS NULL FROM lot WHERE n = 3));
SELECT pg_temp.ok('placeholders stay unkeyed though identities with those handles exist',
  (SELECT count(*) = 3 FROM lot WHERE n IN (4, 5, 6) AND k IS NULL));
SELECT pg_temp.ok('a key the writer passed is not second-guessed', (SELECT k FROM lot WHERE n = 7) = '1');

-- extract-bat-core's upsert: the payload has no key column (supabase/functions/extract-bat-core/index.ts).
INSERT INTO public.bat_bids AS b (bat_listing_id, bat_username, bid_amount, bid_timestamp, source, updated_at) VALUES
  ('10000000-0000-4000-8000-000000000002', 'alice', 1, '2026-12-30', 'comment', now()),
  ('10000000-0000-4000-8000-000000000002', 'late', 2, '2026-12-30', 'comment', now())
ON CONFLICT (bat_listing_id, bat_username, bid_amount, bid_timestamp) DO UPDATE SET bat_username = EXCLUDED.bat_username, updated_at = EXCLUDED.updated_at;
SELECT pg_temp.ok('extract-bat-core: a bid with no key column arrives keyed', (SELECT external_identity_id IS NOT NULL
  FROM public.bat_bids WHERE bat_listing_id = '10000000-0000-4000-8000-000000000002' AND bat_username = 'alice'));

-- extract-auction-comments' upsert: the payload carries the key column, NULL when its own lookup missed.
INSERT INTO public.bat_bids AS b (bat_listing_id, bat_username, bid_amount, bid_timestamp, source, external_identity_id, updated_at) VALUES
  ('10000000-0000-4000-8000-000000000002', 'alice', 1, '2026-12-30', 'comment', NULL, now())
ON CONFLICT (bat_listing_id, bat_username, bid_amount, bid_timestamp) DO UPDATE
  SET external_identity_id = EXCLUDED.external_identity_id, updated_at = EXCLUDED.updated_at;
SELECT pg_temp.ok('extract-auction-comments: a NULL key does not clear a keyed bid', (SELECT external_identity_id = '00000000-0000-4000-8000-000000000001'
  FROM public.bat_bids WHERE bat_listing_id = '10000000-0000-4000-8000-000000000002' AND bat_username = 'alice'));

-- The sweep refuses a caller without a bounded statement_timeout, and bad arguments.
SET statement_timeout = 0;
DO $$ BEGIN PERFORM public.key_bat_bid_bidders_tick(); RAISE EXCEPTION 'ran without a statement_timeout';
EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%caller must set statement_timeout%' THEN RAISE; END IF; END $$;
SET statement_timeout = '50s';
DO $$ BEGIN PERFORM public.key_bat_bid_bidders_tick(0); RAISE EXCEPTION 'accepted p_blocks 0';
EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%p_blocks must be%' THEN RAISE; END IF; END $$;

-- One small step, then resume: a 1 ms budget runs exactly the first step.
SELECT public.key_bat_bid_bidders_tick(10, 1) AS step \gset
SELECT pg_temp.ok('a spent budget stops after one step', (:'step'::jsonb ->> 'next_block')::int = 10 AND NOT (:'step'::jsonb ->> 'done')::boolean);
SELECT pg_temp.ok('the step keyed something and stopped short of the end', (:'step'::jsonb ->> 'keyed')::int BETWEEN 1 AND 200);
SELECT pg_temp.ok('the position is kept', (SELECT next_block = 10 AND passes = 0 FROM public.standing_sweep_cursors WHERE sweep = 'key-bat-bid-bidders'));
SELECT public.key_bat_bid_bidders_tick(10, 1) AS step2 \gset
SELECT pg_temp.ok('the next run resumes there', (:'step2'::jsonb ->> 'from_block')::int = 10
  AND (:'step2'::jsonb ->> 'pass_keyed')::int = (:'step'::jsonb ->> 'keyed')::int + (:'step2'::jsonb ->> 'keyed')::int);
SELECT public.key_bat_bid_bidders_tick() AS pass \gset
SELECT pg_temp.ok('a full budget finishes the pass', (:'pass'::jsonb ->> 'done')::boolean AND (:'pass'::jsonb ->> 'next_block')::int = 0);
SELECT pg_temp.ok('every bid by a known bidder is keyed', NOT EXISTS (
  SELECT 1 FROM public.bat_bids b JOIN public.external_identities e ON e.platform = 'bat' AND e.handle = b.bat_username
   WHERE b.external_identity_id IS NULL AND public.bat_handle_names_a_bidder(b.bat_username)));
SELECT pg_temp.ok('and keyed to that bidder alone', NOT EXISTS (
  SELECT 1 FROM public.bat_bids b JOIN public.external_identities e ON e.id = b.external_identity_id
   WHERE (e.platform <> 'bat' OR e.handle <> b.bat_username) AND b.bid_amount <> 7));
SELECT pg_temp.ok('750 backlog bids, no more', (:'pass'::jsonb ->> 'pass_keyed')::int = 750);
SELECT pg_temp.ok('placeholders and unknown handles are untouched', (SELECT count(*) = 1250 FROM public.bat_bids
  WHERE created_at < now() AND external_identity_id IS NULL AND metadata IS NOT NULL));
SELECT pg_temp.ok('the pass refreshed the statistics the coverage gauge reads', (SELECT null_frac BETWEEN 0.60 AND 0.65
  FROM pg_stats WHERE schemaname = 'public' AND tablename = 'bat_bids' AND attname = 'external_identity_id'));
SELECT pg_temp.ok('each run that keyed bids left one receipt', (SELECT count(*) = 3 AND sum(rows) = 750 FROM public.write_receipts
  WHERE tbl = 'bat_bids' AND op = 'UPDATE' AND writer = 'key-bat-bid-bidders'));

-- Rest, then a late identity.
INSERT INTO public.external_identities (id, platform, handle) VALUES ('00000000-0000-4000-8000-000000000005', 'bat', 'late');
SELECT pg_temp.ok('a finished sweep rests', (public.key_bat_bid_bidders_tick() ->> 'resting')::boolean);
SELECT pg_temp.ok('a rested sweep keys the late arrival', (public.key_bat_bid_bidders_tick(250, 20000, interval '0') ->> 'keyed')::int = 251);
SELECT pg_temp.ok('two passes are on the cursor', (SELECT passes = 2 AND next_block = 0 FROM public.standing_sweep_cursors WHERE sweep = 'key-bat-bid-bidders'));
SELECT pg_temp.ok('a third pass finds nothing and writes no receipt', (public.key_bat_bid_bidders_tick(250, 20000, interval '0') ->> 'keyed')::int = 0
  AND (SELECT count(*) = 4 FROM public.write_receipts));

-- The job: bounded, waits for closing lots, and callable by nobody else.
SELECT pg_temp.ok('one job, joined to the close rule', (SELECT count(*) = 1 FROM cron.job WHERE jobname = 'key-bat-bid-bidders'
    AND command LIKE '%statement_timeout = ''50s''%' AND command LIKE '%WHERE NOT public.auction_close_yield(''key-bat-bid-bidders'')%')
  AND (SELECT config_value -> 'jobs' = '["model-group-resolve", "key-bat-bid-bidders"]' FROM public.platform_config)
  AND (SELECT count(*) = 1 FROM public.job_registry));
UPDATE public.standing_sweep_cursors SET last_result = '{}', updated_at = '2026-01-01';
UPDATE public.closing_now SET yes = true;
SELECT command AS job FROM cron.job WHERE jobname = 'key-bat-bid-bidders' \gset
:job
SELECT pg_temp.ok('the job does not run while lots close', (SELECT updated_at = '2026-01-01' FROM public.standing_sweep_cursors));
UPDATE public.closing_now SET yes = false;
:job
SELECT pg_temp.ok('the job runs once they have closed', (SELECT passes = 4 FROM public.standing_sweep_cursors));
SELECT pg_temp.ok('no API role can run the sweep', NOT has_function_privilege('anon', 'public.key_bat_bid_bidders_tick(integer,integer,interval)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.key_bat_bid_bidders_tick(integer,integer,interval)', 'EXECUTE')
  AND NOT has_function_privilege('service_role', 'public.key_bat_bid_bidders_tick(integer,integer,interval)', 'EXECUTE'));

-- A second apply changes nothing.
\ir ../migrations/20261230001500_key_bat_bid_bidders.sql
SELECT pg_temp.ok('applying twice leaves one trigger, one job, one yield entry and one registry row',
  (SELECT count(*) = 1 FROM pg_trigger WHERE tgrelid = 'public.bat_bids'::regclass AND NOT tgisinternal)
  AND (SELECT count(*) = 1 FROM cron.job) AND (SELECT count(*) = 1 FROM public.pipeline_registry)
  AND (SELECT jsonb_array_length(config_value -> 'jobs') = 2 FROM public.platform_config));

-- The rollback removes the machinery and keeps the keys.
SELECT count(external_identity_id) AS keyed_before FROM public.bat_bids \gset
\ir ../rollbacks/20261230001500_key_bat_bid_bidders_down.sql
SELECT pg_temp.ok('the rollback removes the trigger, sweep, job and yield entry, and keeps every key',
  NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.bat_bids'::regclass AND NOT tgisinternal)
  AND to_regprocedure('public.key_bat_bid_bidders_tick(integer,integer,interval)') IS NULL
  AND NOT EXISTS (SELECT 1 FROM cron.job) AND NOT EXISTS (SELECT 1 FROM public.standing_sweep_cursors)
  AND (SELECT config_value -> 'jobs' = '["model-group-resolve"]' FROM public.platform_config)
  AND (SELECT count(external_identity_id) = :keyed_before FROM public.bat_bids));
