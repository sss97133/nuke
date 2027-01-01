-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_api_usage_per_call.sql
-- Contract for 20261215143000_api_usage_per_call.sql.
-- Every call let in with a person's key is one usage row that names the agent; a step of a call counts nothing; a call is
-- never refused because its row could not be written; a result is reported once; the limiter decides exactly as before; and
-- the watch says when any of that stops being true.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
\ir fixtures/agent_usage_base.sql
\ir ../migrations/20261215131500_agent_usage.sql

ALTER TABLE public.api_keys ADD COLUMN rate_limit_per_hour integer DEFAULT 1000, ADD COLUMN rate_limit_remaining integer DEFAULT 1000,
  ADD COLUMN rate_limit_reset_at timestamptz;
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text NOT NULL UNIQUE, config_value jsonb NOT NULL,
  description text, updated_at timestamptz DEFAULT now(), updated_by uuid REFERENCES auth.users (id));

-- The revert carries the limiter production ran on 2026-12-15. Run on a database without one, it creates it.
\ir revert_20261215143000_api_usage_per_call.sql
REVOKE ALL ON FUNCTION public.check_api_key_rate_limit(text, text) FROM PUBLIC, anon, authenticated;
CREATE FUNCTION pg_temp.limiter() RETURNS text LANGUAGE sql AS $$
  SELECT md5(prosrc) || ' ' || proacl::text FROM pg_proc WHERE oid = 'public.check_api_key_rate_limit(text, text)'::regprocedure $$;
SELECT pg_temp.ok('the revert holds the limiter production ran', pg_temp.limiter() LIKE '712d683e0b5586bbfef0b0f0833a534e %');
SELECT pg_temp.limiter() AS limiter_before \gset
SELECT md5(prosrc) AS reader_before FROM pg_proc WHERE oid = 'public.my_agent_usage(integer, text)'::regprocedure \gset

-- 1: own script (506), Claude signed in (502), a local proxy (504). 2: ChatGPT (505). 512 spent, 513 expired, 514 off,
-- 515 belongs to nobody.
INSERT INTO public.oauth_clients VALUES ('c1', 'Claude'), ('c3', 'MCP CLI Proxy'), ('c4', 'ChatGPT');
INSERT INTO public.api_keys (id, user_id, name, key_hash, key_prefix, scopes, is_active, expires_at, rate_limit_per_hour, rate_limit_remaining, rate_limit_reset_at) VALUES
  (pg_temp.u(502), pg_temp.u(1), 'OAuth MCP connection', 'h502', 'oauth', '{read,write:observations}', true, now() + interval '1 hour', 1000, 1000, NULL),
  (pg_temp.u(504), pg_temp.u(1), 'OAuth MCP connection', 'h504', 'oauth', '{read}', true, now() + interval '1 hour', 1000, 1000, NULL),
  (pg_temp.u(505), pg_temp.u(2), 'OAuth MCP connection', 'h505', 'oauth', '{read}', true, now() + interval '1 hour', 1000, 1000, NULL),
  (pg_temp.u(506), pg_temp.u(1), 'my script', 'h506', 'abcd1234', '{read}', true, NULL, 100, 40, now() - interval '1 minute'),
  (pg_temp.u(512), pg_temp.u(1), 'spent', 'h512', 'abcd1235', '{read}', true, NULL, 100, 0, now() + interval '30 minutes'),
  (pg_temp.u(513), pg_temp.u(1), 'expired', 'h513', 'abcd1236', '{read}', true, now() - interval '1 day', 100, 100, NULL),
  (pg_temp.u(514), pg_temp.u(1), 'off', 'h514', 'abcd1237', '{read}', false, NULL, 100, 100, NULL),
  (pg_temp.u(515), NULL, 'a registered agent', 'h515', 'abcd1238', '{read}', true, NULL, 100, 100, NULL);
INSERT INTO public.oauth_login_sessions (session_id, client_id, redirect_uri, completed_at, user_id, access_key_id) VALUES
  ('s-claude', 'c1', 'https://claude.ai/api/mcp/auth_callback', now() - interval '20 days', pg_temp.u(1), pg_temp.u(502)),
  ('s-proxy', 'c3', 'http://localhost:1/cb', now() - interval '9 days', pg_temp.u(1), pg_temp.u(504)),
  ('s-chatgpt', 'c4', 'https://chatgpt.com/cb', now() - interval '1 day', pg_temp.u(2), pg_temp.u(505));

\ir ../migrations/20261215143000_api_usage_per_call.sql
SELECT config_value ->> 'calls_since' AS since FROM public.platform_config WHERE config_key = 'agent_usage' \gset
-- A second run changes nothing, and does not move the date the watch counts from.
\ir ../migrations/20261215143000_api_usage_per_call.sql
-- The watch as production runs it now.
\ir ../migrations/20270101051700_agent_usage_watch_reads_receipts_first.sql
SELECT pg_temp.ok('the watch keeps its first date', (SELECT config_value ->> 'calls_since' = :'since' FROM public.platform_config WHERE config_key = 'agent_usage'));
SELECT pg_temp.ok('one watch, hourly, beside the job that files photo reads', (SELECT string_agg(jobname || ' ' || schedule, ', ' ORDER BY jobname) FROM cron.job)
  = 'agent-usage-tick 6-59/10 * * * *, agent-usage-watch 43 * * * *');
SELECT pg_temp.ok('the limiter is open to the same callers as before', split_part(pg_temp.limiter(), ' ', 2) = split_part(:'limiter_before', ' ', 2));
SELECT pg_temp.ok('the index is there once', (SELECT count(*) FROM pg_indexes WHERE indexname = 'api_usage_logs_key_time_idx') = 1);

-- 1. Who may call what: the API's service role, and nobody signed in or signed out.
CREATE FUNCTION pg_temp.closed() RETURNS boolean LANGUAGE sql AS $$
  SELECT pg_temp.fails($q$SELECT public.check_api_key_rate_limit('h506')$q$, '42501') AND pg_temp.fails($q$SELECT public.open_api_usage(NULL, 'x')$q$, '42501')
     AND pg_temp.fails($q$SELECT public.finish_api_usage(NULL, 'done')$q$, '42501') AND pg_temp.fails('SELECT public.api_key_agent(NULL)', '42501')
     AND pg_temp.fails('SELECT public.assay_agent_usage(false)', '42501') $$;
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('signed in: none of it', pg_temp.closed());
RESET ROLE; SET ROLE anon;
SELECT pg_temp.ok('signed out: none of it', pg_temp.closed());
RESET ROLE; SET ROLE service_role;

-- 2. The person's own code. The first call of an hour opens a new window, the second counts down in it.
SELECT public.check_api_key_rate_limit('h506', 'vision') AS first \gset
SELECT public.check_api_key_rate_limit('h506', 'vision') AS second \gset
SELECT pg_temp.ok('the first call of the hour: let in as before, with its row and its agent: ' || :'first', (SELECT f ->> 'allowed' = 'true' AND f ->> 'remaining' = '99'
  AND f ->> 'user_id' = pg_temp.u(1)::text AND f ->> 'key_id' = pg_temp.u(506)::text AND f -> 'scopes' = '["read"]' AND f ? 'agent_registration_id'
  AND f ->> 'agent' = 'api' AND f ->> 'usage_id' IS NOT NULL FROM (SELECT :'first'::jsonb) t(f)));
SELECT pg_temp.ok('the second: one fewer, a row of its own', (SELECT f ->> 'allowed' = 'true' AND f ->> 'remaining' = '98' AND f ->> 'agent' = 'api'
  AND f ->> 'usage_id' IS NOT NULL AND f ->> 'usage_id' <> :'first'::jsonb ->> 'usage_id' FROM (SELECT :'second'::jsonb) t(f)));
RESET ROLE; SET ROLE dm_contract_deployer;
CREATE FUNCTION pg_temp.row(answer jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ', resource, action, agent, unit, units, coalesce(units_done::text, '-'), coalesce(outcome, '-'), coalesce(paid_by, '-'))
    FROM public.api_usage_logs WHERE id = (answer ->> 'usage_id')::uuid $$;
SELECT pg_temp.ok('the row: ' || pg_temp.row(:'first'), pg_temp.row(:'first') = 'vision call api call 1 - - api');
SELECT pg_temp.ok('the key and its row carry one clock', (SELECT k.last_used_at = max(l."timestamp") FROM public.api_keys k JOIN public.api_usage_logs l ON l.api_key_id = k.id
  WHERE k.id = pg_temp.u(506) GROUP BY k.last_used_at));

-- 3. Which agent, and what it was asked. The text after the colon can be the caller's own.
SELECT pg_temp.ok(want || ' / got ' || coalesce(pg_temp.row(a), 'no row'), pg_temp.row(a) = want)
  FROM (VALUES
    ('h502', 'mcp-connector:query_library', 'mcp-connector query_library claude call 1 - - own_plan'),
    ('h505', 'mcp-connector:submit_observation', 'mcp-connector submit_observation chatgpt call 1 - - own_plan'),
    ('h504', 'mcp-connector:query_library', 'mcp-connector query_library other call 1 - - -'),
    ('h506', 'mcp-connector:find_asset', 'mcp-connector find_asset api call 1 - - api'),
    ('h506', NULL, 'api call api call 1 - - api'),
    ('h506', 'ingest-observation:accounting_books', 'ingest-observation accounting_books api call 1 - - api'),
    ('h502', 'mcp-connector:no such tool'' <b>', 'mcp-connector nosuchtoolb claude call 1 - - own_plan'),
    ('h502', 'mcp-connector:' || repeat('x', 300), 'mcp-connector ' || repeat('x', 80) || ' claude call 1 - - own_plan'),
    -- Steps of a call: an assistant saying hello, and the same request asked about again.
    ('h502', 'mcp-connector:initialize', 'mcp-connector initialize claude call 0 0 done own_plan'),
    ('h502', 'mcp-connector:ping', 'mcp-connector ping claude call 0 0 done own_plan'),
    ('h502', 'mcp-connector:tools/list', 'mcp-connector tools/list claude call 0 0 done own_plan'),
    ('h502', 'mcp-connector:notifications/initialized', 'mcp-connector notifications/initialized claude call 0 0 done own_plan'),
    ('h502', 'ingest-observation:recheck', 'ingest-observation recheck claude call 0 0 done own_plan')
  ) c(hash, endpoint, want) CROSS JOIN LATERAL (SELECT public.check_api_key_rate_limit(hash, endpoint)) x(a);

-- 4. submit_vehicle_event hands the caller's key to the events API: one call, and one step of it. Everything else the key
-- does meanwhile is a call of its own, and so is the events API once the tool has answered.
SELECT public.check_api_key_rate_limit('h502', 'events') AS direct \gset
SELECT public.check_api_key_rate_limit('h502', 'mcp-connector:submit_vehicle_event') AS tool \gset
SELECT public.check_api_key_rate_limit('h502', 'events') AS relayed \gset
SELECT public.check_api_key_rate_limit('h502', 'vision') AS beside \gset
SELECT public.check_api_key_rate_limit('h506', 'events') AS other_key \gset
SELECT public.finish_api_usage((:'tool'::jsonb ->> 'usage_id')::uuid, 'done', NULL, 'obs-1') AS finished \gset
SELECT public.check_api_key_rate_limit('h502', 'events') AS afterwards \gset
SELECT pg_temp.ok('before the tool: a call', pg_temp.row(:'direct') = 'events call claude call 1 - - own_plan');
SELECT pg_temp.ok('the tool itself', :'finished' = 't' AND pg_temp.row(:'tool') = 'mcp-connector submit_vehicle_event claude call 1 1 done own_plan');
SELECT pg_temp.ok('the events API while it runs: a step', pg_temp.row(:'relayed') = 'events call claude call 0 0 done own_plan');
SELECT pg_temp.ok('the photo API meanwhile: a call', pg_temp.row(:'beside') = 'vision call claude call 1 - - own_plan');
SELECT pg_temp.ok('another key meanwhile: a call', pg_temp.row(:'other_key') = 'events call api call 1 - - api');
SELECT pg_temp.ok('the events API afterwards: a call', pg_temp.row(:'afterwards') = 'events call claude call 1 - - own_plan');
-- accounting_books hands it to the books intake the same way, and to nothing else.
SELECT public.check_api_key_rate_limit('h502', 'mcp-connector:accounting_books') AS books \gset
SELECT public.check_api_key_rate_limit('h502', 'ingest-observation:accounting_books') AS books_relayed \gset
SELECT public.check_api_key_rate_limit('h502', 'events') AS books_beside \gset
SELECT pg_temp.ok('the books tool: one call', public.finish_api_usage((:'books'::jsonb ->> 'usage_id')::uuid, 'done')
  AND pg_temp.row(:'books') = 'mcp-connector accounting_books claude call 1 1 done own_plan');
SELECT pg_temp.ok('the books intake while it runs: a step', pg_temp.row(:'books_relayed') = 'ingest-observation accounting_books claude call 0 0 done own_plan');
SELECT pg_temp.ok('the events API while it runs: a call', pg_temp.row(:'books_beside') = 'events call claude call 1 - - own_plan');

-- 5. Refusals are what they were, and leave no row.
SELECT count(*) AS n FROM public.api_usage_logs \gset
SELECT pg_temp.ok('unknown key', public.check_api_key_rate_limit('nope', 'vision') = '{"allowed": false, "error": "invalid_key"}');
SELECT pg_temp.ok('key switched off', public.check_api_key_rate_limit('h514', 'vision') = '{"allowed": false, "error": "key_inactive"}');
SELECT pg_temp.ok('key expired', public.check_api_key_rate_limit('h513', 'vision') = '{"allowed": false, "error": "key_expired"}');
SELECT pg_temp.ok('hour spent', (SELECT a - 'reset_at' - 'retry_after' = '{"allowed": false, "error": "rate_limit_exceeded", "remaining": 0}' AND (a ->> 'retry_after')::int BETWEEN 1790 AND 1800
  FROM (SELECT public.check_api_key_rate_limit('h512', 'vision')) t(a)));
SELECT pg_temp.ok('a key of nobody''s: let in, nobody to show it to', (SELECT a ->> 'allowed' = 'true' AND a ->> 'agent' = 'api' AND NOT a ? 'usage_id' AND a -> 'user_id' = 'null'
  FROM (SELECT public.check_api_key_rate_limit('h515', 'vision')) t(a)));
SELECT pg_temp.ok('none of them left a row', (SELECT count(*) FROM public.api_usage_logs) = :n);

-- 6. A row that cannot be written never costs the call.
SET client_min_messages = error;
ALTER TABLE public.api_usage_logs ADD CONSTRAINT broken CHECK (agent IS DISTINCT FROM 'chatgpt') NOT VALID;
SELECT pg_temp.ok('let in without a row', (SELECT a ->> 'allowed' = 'true' AND a ->> 'user_id' = pg_temp.u(2)::text AND (a ->> 'remaining')::int = 998 AND NOT a ? 'usage_id'
  FROM (SELECT public.check_api_key_rate_limit('h505', 'mcp-connector:submit_observation')) t(a)));
SELECT pg_temp.ok('and the key was counted', (SELECT rate_limit_remaining = 998 AND last_used_at > now() - interval '1 minute' FROM public.api_keys WHERE id = pg_temp.u(505)));
SELECT public.assay_agent_usage(false) AS missed \gset
SELECT pg_temp.ok('the watch names the key whose call left no row: ' || :'missed', (SELECT m ->> 'keys_unrecorded' = '1'
  AND m #>> '{reasons,0}' LIKE '1 of 4 keys used in the last day have no usage row for their last call (newest: key ' || pg_temp.u(505) || ')' AND jsonb_array_length(m -> 'reasons') = 1
  FROM (SELECT :'missed'::jsonb) t(m)));
SELECT pg_temp.ok('and fails its job', pg_temp.fails('SELECT public.assay_agent_usage()', 'P0001'));
ALTER TABLE public.api_usage_logs DROP CONSTRAINT broken;
SET client_min_messages = warning;
SELECT pg_temp.ok('the next call is recorded again', public.check_api_key_rate_limit('h505', 'mcp-connector:submit_observation') ? 'usage_id');
SELECT pg_temp.ok('and the watch is quiet', public.assay_agent_usage() -> 'reasons' = '[]');

-- 7. What came back, once.
SELECT pg_temp.ok('a batch of photos', public.finish_api_usage((:'first'::jsonb ->> 'usage_id')::uuid, 'done', 'batch', NULL, 'photo', 20, 18, 'yono', 5200));
SELECT pg_temp.ok('its row: ' || pg_temp.row(:'first'), pg_temp.row(:'first') = 'vision batch api photo 20 18 done api'
  AND (SELECT model = 'yono' AND response_time_ms = 5200 FROM public.api_usage_logs WHERE id = (:'first'::jsonb ->> 'usage_id')::uuid));
SELECT pg_temp.ok('a second report changes nothing', NOT public.finish_api_usage((:'first'::jsonb ->> 'usage_id')::uuid, 'failed', 'other')
  AND pg_temp.row(:'first') = 'vision batch api photo 20 18 done api');
SELECT pg_temp.ok('a failed call did none of it, and keeps what it was asked', public.finish_api_usage((:'second'::jsonb ->> 'usage_id')::uuid, 'failed', NULL, NULL, 'photo', 3)
  AND pg_temp.row(:'second') = 'vision call api photo 3 0 failed api');
SELECT pg_temp.ok('a step is already finished', NOT public.finish_api_usage((:'relayed'::jsonb ->> 'usage_id')::uuid, 'done'));
SELECT pg_temp.ok('an invented result is refused', pg_temp.fails(format('SELECT public.finish_api_usage(%L, %L)', :'afterwards'::jsonb ->> 'usage_id', 'great'), '23514'));
SELECT pg_temp.ok('no row, no report', NOT public.finish_api_usage(NULL, 'done') AND NOT public.finish_api_usage(pg_temp.u(9), 'done'));
-- A photo read filed from its receipt is not a call anyone may finish.
INSERT INTO public.vehicle_images (id, user_id) VALUES (pg_temp.u(1001), pg_temp.u(1));
INSERT INTO public.image_stage_receipts (image_id, stage, outcome, detail) VALUES (pg_temp.u(1001), 'classifier', 'succeeded', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}');
SELECT pg_temp.ok('the receipt filed itself', (SELECT count(*) FROM public.api_usage_logs WHERE receipt_id IS NOT NULL) = 1);
UPDATE public.api_usage_logs SET outcome = NULL, api_key_id = pg_temp.u(506) WHERE receipt_id IS NOT NULL;
SELECT pg_temp.ok('and nobody finishes it', (SELECT NOT public.finish_api_usage(id, 'done') FROM public.api_usage_logs WHERE receipt_id IS NOT NULL));
UPDATE public.api_usage_logs SET outcome = 'done', api_key_id = NULL WHERE receipt_id IS NOT NULL;

-- 8. It reaches the person's profile, through the readers that were there.
SET ROLE authenticated;
SELECT set_config('test.auth_uid', pg_temp.u(1)::text, false);
CREATE TEMP TABLE seen AS SELECT a ->> 'agent' AS agent, a -> 'usage' AS usage FROM jsonb_array_elements(public.my_agent_usage() -> 'agents') a;
SELECT pg_temp.ok('Claude: one photo read, and nine calls without the steps: ' || (SELECT usage::text FROM seen WHERE agent = 'claude'),
  (SELECT usage ->> 'reads' = '1' AND usage ->> 'calls' = '9' FROM seen WHERE agent = 'claude'));
SELECT pg_temp.ok('their own code: photos as photos, calls as calls: ' || (SELECT usage::text FROM seen WHERE agent = 'api'),
  (SELECT usage ->> 'reads' = '18' AND usage ->> 'reads_asked' = '23' AND usage ->> 'calls' = '4' FROM seen WHERE agent = 'api'));
SELECT pg_temp.ok('what Claude was asked, with no hello in it', (SELECT bool_and(x ->> 'action' !~ 'initialize|ping|/|recheck') AND count(*) FILTER (WHERE x ->> 'action' = 'submit_vehicle_event') = 1
  FROM seen, jsonb_array_elements(usage -> 'by_action') x WHERE agent = 'claude'));
-- A call is named by its function and what it was asked: "batch" alone would not say of what.
SELECT pg_temp.ok('what their own code was asked: ' || (SELECT string_agg(x ->> 'action', ', ' ORDER BY x ->> 'action') FROM seen, jsonb_array_elements(usage -> 'by_action') x WHERE agent = 'api'),
  (SELECT string_agg(x ->> 'action', ', ' ORDER BY x ->> 'action') = 'accounting_books, api, events, find_asset, vision, vision batch' FROM seen, jsonb_array_elements(usage -> 'by_action') x WHERE agent = 'api'));
SELECT pg_temp.ok('a photo stage and a tool keep their own names', (SELECT count(*) = 2 FROM seen, jsonb_array_elements(usage -> 'by_action') x
  WHERE agent = 'claude' AND x ->> 'action' IN ('classifier', 'submit_vehicle_event')));
SELECT set_config('test.auth_uid', '', false);
RESET ROLE; SET ROLE dm_contract_deployer;

-- 9. The other things the watch says.
SELECT pg_temp.ok('an hour later, quiet calls are still fine', public.assay_agent_usage() ->> 'calls' = '0');
-- As if all of it had happened two hours ago, with the file applied three hours ago.
BEGIN;
UPDATE public.platform_config SET config_value = jsonb_build_object('calls_since', now() - interval '3 hours') WHERE config_key = 'agent_usage';
UPDATE public.api_usage_logs SET "timestamp" = now() - interval '2 hours';
UPDATE public.api_keys SET last_used_at = now() - interval '2 hours' WHERE last_used_at IS NOT NULL;
COMMIT;
SELECT public.assay_agent_usage(false) AS open_calls \gset
SELECT pg_temp.ok('calls that never report a result: ' || :'open_calls', (SELECT m ->> 'keys_unrecorded' = '0' AND (m ->> 'calls')::int >= 5
  AND m #>> '{reasons,0}' = format('%s of %s calls to the connector and the photo API in the last day never reported a result', m ->> 'calls_open', m ->> 'calls') AND jsonb_array_length(m -> 'reasons') = 1
  FROM (SELECT :'open_calls'::jsonb) t(m)));
UPDATE public.platform_config SET config_value = jsonb_build_object('calls_since', now() - interval '2 hours 20 minutes') WHERE config_key = 'agent_usage';
SELECT pg_temp.ok('not while the functions that report are still being deployed', public.assay_agent_usage() ->> 'calls' = '0');
UPDATE public.platform_config SET config_value = jsonb_build_object('calls_since', now() - interval '3 hours') WHERE config_key = 'agent_usage';
UPDATE public.api_usage_logs SET outcome = 'done', units_done = units WHERE outcome IS NULL AND action <> 'find_asset';
SELECT pg_temp.ok('one that never did is not a fault', public.assay_agent_usage() ->> 'calls_open' = '1');
-- A key last used before the file was applied left no row then, and is not asked for one.
UPDATE public.api_keys SET last_used_at = now() - interval '4 hours' WHERE id = pg_temp.u(512);
SELECT pg_temp.ok('a key from before is not asked about', public.assay_agent_usage() ->> 'keys_unrecorded' = '0');
UPDATE public.api_keys SET last_used_at = now() - interval '1 hour' WHERE id = pg_temp.u(515);
SELECT pg_temp.ok('nor a key of nobody''s', public.assay_agent_usage() ->> 'keys_unrecorded' = '0');
DELETE FROM public.api_usage_logs WHERE receipt_id IS NOT NULL;
SELECT pg_temp.ok('a photo read gets half an hour to be filed', public.assay_agent_usage() ->> 'reads_unfiled' = '0');
UPDATE public.image_stage_receipts SET observed_at = now() - interval '1 hour';
SELECT pg_temp.ok('then it is missed', (SELECT m #>> '{reasons,0}' LIKE '1 photo reads in the last day have no usage row (newest: receipt %)' AND jsonb_array_length(m -> 'reasons') = 1
  FROM (SELECT public.assay_agent_usage(false)) t(m)));
SELECT public.agent_usage_tick() \gset
SELECT pg_temp.ok('until the job files it', public.assay_agent_usage() ->> 'reads_unfiled' = '0');
DELETE FROM public.platform_config WHERE config_key = 'agent_usage';
SELECT pg_temp.ok('a watch with no date says so first, and then asks about every key of the day', (SELECT m #>> '{reasons,0}' = 'platform_config agent_usage has no calls_since' AND m ->> 'keys_unrecorded' = '1'
  FROM (SELECT public.assay_agent_usage(false)) t(m)));

-- 10. The revert puts the limiter back as it was, and keeps the rows.
SELECT count(*) AS n FROM public.api_usage_logs \gset
\ir revert_20261215143000_api_usage_per_call.sql
SELECT pg_temp.ok('the profile reader is back as it was', (SELECT md5(prosrc) = :'reader_before' FROM pg_proc WHERE oid = 'public.my_agent_usage(integer, text)'::regprocedure));
SELECT pg_temp.ok('reverted: ' || pg_temp.limiter(), pg_temp.limiter() = :'limiter_before'
  AND to_regprocedure('public.open_api_usage(uuid, text)') IS NULL AND to_regprocedure('public.assay_agent_usage(boolean)') IS NULL
  AND to_regclass('public.api_usage_logs_key_time_idx') IS NULL AND (SELECT string_agg(jobname, ',') FROM cron.job) = 'agent-usage-tick'
  AND NOT EXISTS (SELECT FROM public.platform_config WHERE config_key = 'agent_usage') AND (SELECT count(*) FROM public.api_usage_logs) = :n);
SELECT pg_temp.ok('and a call is let in as before', (SELECT a ->> 'allowed' = 'true' AND NOT a ? 'usage_id' FROM (SELECT public.check_api_key_rate_limit('h506', 'vision')) t(a)));
