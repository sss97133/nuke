-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_agent_usage.sql
-- Contract for 20261215131500_agent_usage.sql.
-- A person's AI agents: every photo read is one usage row that names the agent, the payer and the result; a receipt is
-- never lost to its usage row; history and missed rows are filed by the job; a connected assistant is one connection,
-- not one per hourly token; and the two profile readers show a person their own rows and nobody else's.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
SET client_min_messages = warning;

CREATE SCHEMA auth;
CREATE SCHEMA cron;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.auth_uid', true), '')::uuid $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','dm_contract_deployer'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA auth, cron, public TO anon, authenticated, service_role, dm_contract_deployer;
GRANT CREATE ON SCHEMA public, cron TO dm_contract_deployer;
GRANT SELECT, REFERENCES ON auth.users TO dm_contract_deployer;
-- 1: an administrator whose Mac reads photos on their own Claude plan. 2: a person. 3: a person with nothing.
INSERT INTO auth.users (id) SELECT ('20000000-0000-4000-8000-00000000000' || n)::uuid FROM generate_series(1, 3) n;

-- Production's deploy role owns the tables and is not a superuser; Supabase grants the API roles everything by default.
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
SET ROLE dm_contract_deployer;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;
CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- Only the columns the migration reads, with production's types (pg_attribute, 2026-12-15).
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(job text, sched text, cmd text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES (job, sched, cmd) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_name text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = p_name RETURNING true $$;
CREATE TABLE public.admin_users (id uuid DEFAULT gen_random_uuid(), user_id uuid NOT NULL, is_active boolean);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, deleted_at timestamptz, user_id uuid,
  merged_into_vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.vehicle_live_metrics (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), updated_at timestamptz);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE RESTRICT, is_sensitive boolean, ai_scan_metadata jsonb);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), agent_model text,
  submitted_by_user_id uuid REFERENCES auth.users (id), extraction_method text, is_superseded boolean, observer_raw jsonb,
  structured_data jsonb, source_observation_id uuid REFERENCES public.vehicle_observations (id), ingested_at timestamptz DEFAULT now());
CREATE TABLE public.image_pipeline_stages (stage text PRIMARY KEY);
INSERT INTO public.image_pipeline_stages VALUES ('classifier'), ('deep_reading'), ('keyed_values'), ('exif');
CREATE TABLE public.image_stage_receipts (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  image_id uuid NOT NULL REFERENCES public.vehicle_images (id) ON DELETE CASCADE, stage text NOT NULL REFERENCES public.image_pipeline_stages,
  outcome text NOT NULL, error_class text, observed_at timestamptz NOT NULL DEFAULT now(), detail jsonb NOT NULL DEFAULT '{}');
CREATE TABLE public.agent_registrations (id text PRIMARY KEY, name text NOT NULL, status text NOT NULL, last_seen_at timestamptz);
CREATE TABLE public.api_keys (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid REFERENCES auth.users (id) ON DELETE CASCADE,
  name text NOT NULL, key_hash text, key_prefix text NOT NULL, scopes text[], is_active boolean DEFAULT true, last_used_at timestamptz,
  expires_at timestamptz, created_at timestamptz DEFAULT now(), agent_registration_id text);
CREATE TABLE public.api_usage_logs (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE, api_key_id uuid REFERENCES public.api_keys (id) ON DELETE SET NULL,
  resource text NOT NULL, action text NOT NULL, resource_id text, response_status integer, "timestamp" timestamptz DEFAULT now());
CREATE TABLE public.oauth_clients (client_id text PRIMARY KEY, client_name text NOT NULL);
CREATE TABLE public.oauth_login_sessions (session_id text PRIMARY KEY, client_id text NOT NULL, redirect_uri text NOT NULL, scope text,
  completed_at timestamptz, user_id uuid, access_key_id uuid REFERENCES public.api_keys (id), refresh_token_hash text,
  refresh_expires_at timestamptz, revoked_at timestamptz, prev_refresh_token_hash text, prev_refresh_rotated_at timestamptz);
CREATE TABLE public.user_external_profiles (user_id uuid NOT NULL, platform text NOT NULL, username text, verified boolean, created_at timestamptz);
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, name text);
CREATE TABLE public.organization_contributors (organization_id uuid NOT NULL, user_id uuid, role text NOT NULL, status text, created_at timestamptz);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE, user_id uuid NOT NULL, role text NOT NULL, is_active boolean,
  created_at timestamptz, granted_at timestamptz, expires_at timestamptz, revoked_at timestamptz);
CREATE TABLE public.user_sites (id uuid PRIMARY KEY, user_id uuid NOT NULL, name text, lat double precision NOT NULL, lon double precision NOT NULL,
  radius_m integer NOT NULL, confirmed_at timestamptz, created_at timestamptz);
CREATE TABLE public.platform_credentials (id uuid PRIMARY KEY, user_id uuid NOT NULL, platform text NOT NULL, session_expires_at timestamptz,
  status text, validation_error text, created_at timestamptz);
ALTER TABLE public.api_keys ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.api_keys FOR SELECT USING ((SELECT auth.uid()) = user_id);
ALTER TABLE public.api_usage_logs ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON public.api_usage_logs FOR SELECT USING (auth.uid() = user_id);
ALTER TABLE public.oauth_login_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.oauth_clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_external_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_registrations ENABLE ROW LEVEL SECURITY;
\ir ../migrations/20260611211000_v_user_connections.sql
SELECT pg_temp.ok('the fixture builds the view production runs: ' || md5(pg_get_viewdef('public.v_user_connections'::regclass)),
  md5(pg_get_viewdef('public.v_user_connections'::regclass)) = 'd7cc43c7b1349a81c2d6c670462e09a2');

INSERT INTO public.admin_users (user_id, is_active) VALUES (pg_temp.u(1), true), (pg_temp.u(2), false);
INSERT INTO public.vehicles (id, user_id, year, make, model) VALUES
  (pg_temp.u(101), pg_temp.u(1), 1966, 'Ford', 'F-100'), (pg_temp.u(102), pg_temp.u(2), 1973, 'Pontiac', 'Firebird'),
  (pg_temp.u(103), pg_temp.u(3), 1980, 'Porsche', '911');
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, ai_scan_metadata)
SELECT pg_temp.u(1000 + n), pg_temp.u(CASE WHEN n <= 20 THEN 1 WHEN n <= 24 THEN 2 END), CASE WHEN n <= 18 THEN pg_temp.u(101) END,
       '{"classification":{"description":"Front of a red truck.  [Apple ML: car, truck]"}}'
  FROM generate_series(1, 25) n;
-- History, from before the migration: two first reads and one that reached the plan's limit.
INSERT INTO public.image_stage_receipts (image_id, stage, outcome, error_class, observed_at, detail) VALUES
  (pg_temp.u(1001), 'classifier', 'succeeded', NULL, now() - interval '40 days', '{"reader":"claude-cli sonnet subscription","image_type":"vehicle_exterior"}'),
  (pg_temp.u(1002), 'classifier', 'succeeded', NULL, now() - interval '3 days', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1003), 'classifier', 'rate_limited', 'reader_usage_limit', now() - interval '3 days', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}');
INSERT INTO public.api_usage_logs (user_id, resource, action) VALUES (pg_temp.u(1), 'events', 'create');

\ir ../migrations/20261215131500_agent_usage.sql
-- A second run changes nothing.
\ir ../migrations/20261215131500_agent_usage.sql
SELECT pg_temp.ok('one job, every ten minutes', (SELECT count(*) = 1 AND min(schedule) = '6-59/10 * * * *' FROM cron.job));
SELECT pg_temp.ok('the migration itself moves no history', (SELECT count(*) FROM public.api_usage_logs) = 1);
SELECT pg_temp.ok('every key to a busy table is there', (SELECT count(*) FROM pg_constraint WHERE contype = 'f'
  AND conrelid IN ('public.agent_vehicle_facts'::regclass, 'public.agent_vehicle_fact_folds'::regclass)
  AND confrelid IN ('public.vehicles'::regclass, 'auth.users'::regclass)) = 3);
SELECT pg_temp.ok('the stages with no model are marked', (SELECT string_agg(stage, ',' ORDER BY stage) FROM public.image_pipeline_stages WHERE NOT uses_model) = 'exif,keyed_values');

-- 1. Which agent: the sign-in's return address beats the name a client gives itself; then the name; then the model.
SELECT pg_temp.ok('agent of ' || coalesce(a, '-') || ' / ' || coalesce(b, '-') || ' / ' || coalesce(c, '-') || ' is ' || coalesce(want, 'unknown'),
                  public.assistant_platform_key(a, b, c) IS NOT DISTINCT FROM want)
  FROM (VALUES
    ('https://claude.ai/api/mcp/auth_callback', 'Claude', NULL, 'claude'),
    ('https://chatgpt.com/connector_platform_oauth_redirect', 'Claude', NULL, 'chatgpt'),
    ('https://claude.ai.evil.example/cb', 'My Agent', NULL, NULL),
    ('https://claude.ai@evil.example/cb', 'My Agent', NULL, NULL),
    ('http://localhost:54054/callback', 'Claude Code (nuke)', NULL, 'claude'),
    ('http://127.0.0.1:3000/cb', 'ChatGPT', NULL, 'chatgpt'),
    -- Anyone can register a client named "Claude". Only its return address says whose it is.
    ('https://evil.example/cb', 'Claude', NULL, NULL),
    ('http://localhost.evil.example/cb', 'Claude', NULL, NULL),
    (NULL, 'Claude', NULL, NULL),
    ('https://www.cursor.com/agents/mcp/oauth/callback', 'Cursor', NULL, 'cursor'),
    ('http://localhost:1/cb', 'MCP CLI Proxy', NULL, NULL),
    (NULL, NULL, 'claude-cli claude-sonnet-5-5 subscription', 'claude'),
    (NULL, NULL, 'reader:claude-cli sonnet subscription', 'claude'),
    (NULL, NULL, 'codex-cli (requested gpt-6-astra; runtime model unknown)', 'chatgpt'),
    (NULL, NULL, 'openai:gpt-4.1-mini', 'nuke'),
    (NULL, NULL, 'paddleocr', NULL),
    (NULL, NULL, NULL, NULL)) t(a, b, c, want);

-- 2. A photo receipt writes its own usage row.
INSERT INTO public.image_stage_receipts (image_id, stage, outcome, error_class, detail) VALUES
  (pg_temp.u(1004), 'classifier', 'succeeded', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription","image_type":"engine_bay"}'),
  (pg_temp.u(1005), 'deep_reading', 'succeeded', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription","model":"claude-sonnet-5-5",
     "posted":{"scene_type":"undercarriage","paint_state":"unknown","rust_severity":"surface"},
     "reads":[{"input_tokens":1000,"output_tokens":50,"notional_cost_usd":0.05},{"input_tokens":1100,"output_tokens":60,"notional_cost_usd":0.06}]}'),
  (pg_temp.u(1005), 'keyed_values', 'succeeded', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1006), 'classifier', 'rate_limited', 'reader_usage_limit', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1007), 'classifier', 'unavailable', 'reader_exited', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1008), 'classifier', 'unavailable', 'image_download_error', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1009), 'classifier', 'unavailable', 'reader_unauthorized', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1010), 'classifier', 'rate_limited', 'orchestrator_rate_limited', '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1011), 'deep_reading', 'policy_skip', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  -- A photo read twice: its first read is above.
  (pg_temp.u(1004), 'deep_reading', 'succeeded', NULL, '{"model":"claude-sonnet-5-5","reads":[{"input_tokens":1,"output_tokens":1}]}'),
  -- The sign-in had run out; production recorded 13 of these as reader_exited.
  (pg_temp.u(1013), 'deep_reading', 'unavailable', 'reader_exited', '{"model":"claude-sonnet-5-5","no_two_valid_reads":true,
     "why":"reader error: Failed to authenticate: OAuth session expired and could not be refreshed"}'),
  (pg_temp.u(1014), 'deep_reading', 'unavailable', 'reader_exited', '{"model":"claude-sonnet-5-5","no_two_valid_reads":true,"why":"reader error: exit 1"}'),
  -- The photo's own row could not be looked up, before any read; and a read whose answer was not kept.
  (pg_temp.u(1015), 'deep_reading', 'unavailable', 'review_source_unavailable', '{"model":"claude-sonnet-5-5"}'),
  (pg_temp.u(1016), 'deep_reading', 'unavailable', 'review_observation_not_persisted', '{"model":"claude-sonnet-5-5","reads":[{"input_tokens":7,"output_tokens":3}]}'),
  -- Finishing the filing of an earlier read, done or refused, spends no read.
  (pg_temp.u(1017), 'deep_reading', 'succeeded', NULL, '{"model":"claude-sonnet-5-5","landing_finished":true}'),
  (pg_temp.u(1018), 'deep_reading', 'unavailable', 'orchestrator_unauthorized', '{"model":"claude-sonnet-5-5"}'),
  (pg_temp.u(1021), 'classifier', 'succeeded', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription"}'),
  (pg_temp.u(1022), 'classifier', 'succeeded', NULL, '{"reader":"claude.ai connector","paid_by":"own_plan"}'),
  (pg_temp.u(1023), 'classifier', 'succeeded', NULL, '{"reader":"gemini:gemini-3-flash","paid_by":"on_demand"}'),
  (pg_temp.u(1025), 'classifier', 'succeeded', NULL, '{"reader":"claude-cli claude-sonnet-5-5 subscription"}');
CREATE FUNCTION pg_temp.usage(n int, s text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' ', l.agent, l.model, l.unit, l.units, l.units_done, l.outcome, coalesce(l.paid_by, '?'), l.input_tokens, l.output_tokens, l.list_cost_usd::real)
    FROM public.image_stage_receipts r JOIN public.api_usage_logs l ON l.receipt_id = r.id
   WHERE r.image_id = pg_temp.u(n) AND r.stage = s $$;
SELECT pg_temp.ok('usage of photo ' || n || ' ' || s || ': got ' || coalesce(pg_temp.usage(n, s), 'no row'), pg_temp.usage(n, s) IS NOT DISTINCT FROM want)
  FROM (VALUES
    (1004, 'classifier', 'claude claude-sonnet-5-5 photo 1 1 done own_plan'),
    (1005, 'deep_reading', 'claude claude-sonnet-5-5 photo 1 1 done own_plan 2100 110 0.11'),
    (1005, 'keyed_values', NULL),                                                         -- SQL, no model
    (1006, 'classifier', 'claude claude-sonnet-5-5 photo 1 0 plan_limit own_plan'),
    (1007, 'classifier', 'claude claude-sonnet-5-5 photo 1 0 failed own_plan'),
    (1008, 'classifier', NULL), (1009, 'classifier', NULL), (1011, 'deep_reading', NULL), -- never reached a model
    (1010, 'classifier', 'claude claude-sonnet-5-5 photo 1 0 failed own_plan'),           -- read, then our server refused it
    (1004, 'deep_reading', 'claude claude-sonnet-5-5 photo 1 1 done ? 1 1'),              -- no reader named: payer not claimed
    (1013, 'deep_reading', NULL), (1015, 'deep_reading', NULL), (1017, 'deep_reading', NULL), (1018, 'deep_reading', NULL), -- no read spent
    (1014, 'deep_reading', 'claude claude-sonnet-5-5 photo 1 0 failed ?'),
    (1016, 'deep_reading', 'claude claude-sonnet-5-5 photo 1 0 failed ? 7 3'),
    (1021, 'classifier', 'claude claude-sonnet-5-5 photo 1 1 done ?'),                    -- not an administrator: payer not claimed
    (1022, 'classifier', 'claude photo 1 1 done own_plan'),
    (1023, 'classifier', 'nuke gemini-3-flash photo 1 1 done on_demand'),
    (1025, 'classifier', NULL)) t(n, s, want);                                            -- nobody's photo

-- 3. A usage row that cannot be written never costs the receipt, and the job files it afterwards, with the history.
ALTER TABLE public.api_usage_logs ADD CONSTRAINT broken CHECK (model IS DISTINCT FROM 'claude-broken-1');
SET client_min_messages = error;
INSERT INTO public.image_stage_receipts (image_id, stage, outcome, detail) VALUES
  (pg_temp.u(1012), 'classifier', 'succeeded', '{"reader":"claude-cli claude-broken-1 subscription"}');
SET client_min_messages = warning;
SELECT pg_temp.ok('the receipt is kept', (SELECT count(*) FROM public.image_stage_receipts WHERE image_id = pg_temp.u(1012)) = 1);
SELECT pg_temp.ok('its usage row is missing', pg_temp.usage(1012, 'classifier') IS NULL);
ALTER TABLE public.api_usage_logs DROP CONSTRAINT broken;
-- A statement does not see what a function it calls wrote, so each run is its own statement.
SELECT public.agent_usage_tick(1, 0) ->> 'usage_rows' AS n \gset
SELECT pg_temp.ok('the job files one batch at a time, the missed row first', :'n' = '1' AND pg_temp.usage(1012, 'classifier') = 'claude claude-broken-1 photo 1 1 done own_plan');
SELECT public.agent_usage_tick(100, 0) ->> 'usage_rows' AS n \gset
SELECT pg_temp.ok('then the history', :'n' = '3' AND pg_temp.usage(1001, 'classifier') = 'claude photo 1 1 done own_plan');
SELECT public.agent_usage_tick(100, 0) ->> 'usage_rows' AS n \gset
SELECT pg_temp.ok('then nothing', :'n' = '0');
SELECT pg_temp.ok('a usage row keeps the read''s own time', (SELECT l."timestamp" = r.observed_at FROM public.api_usage_logs l
  JOIN public.image_stage_receipts r ON r.id = l.receipt_id WHERE r.image_id = pg_temp.u(1001)));

-- 4. Facts per car: the agents' own work, not SQL projections of it; only cars of people who use agents.
INSERT INTO public.vehicle_observations (vehicle_id, agent_model, submitted_by_user_id, extraction_method, is_superseded, observer_raw) VALUES
  (pg_temp.u(101), 'claude-opus-4-8', NULL, 'byok_claude_print_read_tool', false, NULL), (pg_temp.u(101), 'claude-opus-4-8', NULL, NULL, NULL, NULL),
  (pg_temp.u(101), 'claude-opus-4-8', NULL, 'cached_byok_property_projection_v1', false, NULL),
  (pg_temp.u(101), 'claude-opus-4-8', NULL, 'image_analysis', true, NULL),
  (pg_temp.u(101), 'codex-cli (requested gpt-6-astra)', NULL, 'image_analysis', false, NULL), (pg_temp.u(101), NULL, NULL, 'manual', false, NULL),
  (pg_temp.u(102), 'claude-sonnet-4-6-cron', NULL, 'vision-gate', false, NULL), (pg_temp.u(102), 'claude-opus-5-5', pg_temp.u(2), NULL, false, NULL),
  (pg_temp.u(102), 'claude-opus-5-5', pg_temp.u(3), NULL, false, NULL), (pg_temp.u(103), 'claude-opus-5-5', NULL, 'x', false, NULL),
  -- What the connector writes: the signed-in caller, and from 20261215143000 the agent that was signed in, which beats
  -- the model a caller names. An agent that is not in the list is not believed.
  (pg_temp.u(102), NULL, NULL, NULL, false, jsonb_build_object('via', 'mcp-connector', 'user_id', pg_temp.u(2))),
  (pg_temp.u(102), NULL, NULL, NULL, false, jsonb_build_object('via', 'mcp-connector', 'user_id', pg_temp.u(2), 'agent', 'hal')),
  (pg_temp.u(102), 'gpt-9', NULL, NULL, false, jsonb_build_object('via', 'mcp-connector', 'user_id', pg_temp.u(2), 'agent', 'claude')),
  (pg_temp.u(102), NULL, NULL, NULL, false, '{"via":"mcp-connector","user_id":"not an id"}'),
  -- What the events API writes from 20261215143000: the same two things, and often no model.
  (pg_temp.u(102), NULL, NULL, 'external_agent_api', false, jsonb_build_object('via', 'api-v1-events', 'user_id', pg_temp.u(2), 'agent', 'grok')),
  -- The account it was filed for is gone: nobody's fact here, and it must not stop the fold.
  (pg_temp.u(102), NULL, NULL, NULL, false, jsonb_build_object('via', 'mcp-connector', 'user_id', pg_temp.u(9), 'agent', 'claude'));
-- Copies of a reading already stored, by what the row says of itself and by its typed source.
INSERT INTO public.vehicle_observations (vehicle_id, agent_model, extraction_method, structured_data) VALUES
  (pg_temp.u(101), 'codex-cli (requested gpt-6-astra)', 'photo_map_harvest_v1', '{"answer_basis":"stored_reading"}');
INSERT INTO public.vehicle_observations (vehicle_id, agent_model, extraction_method, source_observation_id)
SELECT vehicle_id, agent_model, 'rekeyed_v1', id FROM public.vehicle_observations
 WHERE vehicle_id = pg_temp.u(101) AND extraction_method = 'byok_claude_print_read_tool';
SELECT public.agent_usage_tick(0, 10) ->> 'cars' AS n \gset
SELECT pg_temp.ok('two cars folded: their people use agents; the third person does not', :'n' = '2' AND NOT EXISTS (SELECT FROM public.agent_vehicle_fact_folds WHERE vehicle_id = pg_temp.u(103)));
SELECT pg_temp.ok('a projection, a copy and a superseded row are not the agent''s facts',
  (SELECT string_agg(agent || ' ' || facts, ', ' ORDER BY agent) FROM public.agent_vehicle_facts WHERE vehicle_id = pg_temp.u(101)) = 'chatgpt 1, claude 2');
SELECT pg_temp.ok('a fact from a connected assistant belongs to the person who signed it in',
  (SELECT facts FROM public.agent_vehicle_facts WHERE vehicle_id = pg_temp.u(102) AND agent = 'other' AND model IS NULL AND filed_by = pg_temp.u(2)) = 2);
SELECT pg_temp.ok('and to the agent the connector says was signed in',
  (SELECT agent || ' ' || facts FROM public.agent_vehicle_facts WHERE vehicle_id = pg_temp.u(102) AND model = 'gpt-9') = 'claude 1');
SELECT pg_temp.ok('a fact through the events API too, with nobody named as its model',
  (SELECT facts FROM public.agent_vehicle_facts WHERE vehicle_id = pg_temp.u(102) AND agent = 'grok' AND model IS NULL AND filed_by = pg_temp.u(2)) = 1);
INSERT INTO public.vehicle_observations (vehicle_id, agent_model) VALUES (pg_temp.u(101), 'claude-opus-4-8');
INSERT INTO public.vehicle_live_metrics VALUES (pg_temp.u(101), now() + interval '1 second');
SELECT public.agent_usage_tick(0, 10) ->> 'cars' AS n \gset
SELECT pg_temp.ok('a car is refolded at most once an hour', :'n' = '0');
UPDATE public.agent_vehicle_fact_folds SET folded_at = now() - interval '2 hours';
SELECT public.agent_usage_tick(0, 10) ->> 'cars' AS n \gset
SELECT pg_temp.ok('and only when something landed on it', :'n' = '1' AND (SELECT facts FROM public.agent_vehicle_facts WHERE vehicle_id = pg_temp.u(101) AND agent = 'claude') = 3);

-- 5. Connections. Person 1: Claude live (its token has been replaced twice) with an earlier sign-in still valid, Cursor
-- expired, a proxy live and expired, and a sign-in that never finished. Person 2: ChatGPT.
INSERT INTO public.oauth_clients VALUES ('c1', 'Claude'), ('c2', 'Cursor'), ('c3', 'MCP CLI Proxy'), ('c4', 'ChatGPT'), ('c5', 'Claude');
INSERT INTO public.api_keys (id, user_id, name, key_prefix, scopes, is_active, last_used_at, expires_at) VALUES
  (pg_temp.u(501), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', false, NULL, now() - interval '3 hours'),
  (pg_temp.u(502), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', true, now() - interval '5 minutes', now() + interval '1 hour'),
  (pg_temp.u(503), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', true, NULL, now() - interval '40 days'),
  (pg_temp.u(504), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', true, NULL, now()),
  (pg_temp.u(505), pg_temp.u(2), 'OAuth MCP connection', 'oauth', '{read}', true, NULL, now()),
  (pg_temp.u(506), pg_temp.u(1), 'my script', 'abcd1234', '{read}', true, now(), NULL),
  (pg_temp.u(507), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', true, NULL, now() - interval '12 days'),
  (pg_temp.u(508), pg_temp.u(1), 'OAuth MCP connection', 'oauth', '{read}', true, NULL, now() - interval '95 days');
INSERT INTO public.oauth_login_sessions (session_id, client_id, redirect_uri, scope, completed_at, user_id, access_key_id, refresh_token_hash, refresh_expires_at, prev_refresh_rotated_at) VALUES
  ('s-claude', 'c1', 'https://claude.ai/api/mcp/auth_callback', 'read write', now() - interval '20 days', pg_temp.u(1), pg_temp.u(502), 'h1', now() + interval '80 days', now() - interval '2 hours'),
  ('s-cursor', 'c2', 'https://www.cursor.com/agents/mcp/oauth/callback', 'read', now() - interval '99 days', pg_temp.u(1), pg_temp.u(503), 'h2', now() - interval '1 day', NULL),
  ('s-proxy', 'c3', 'http://localhost:1/cb', 'read', now() - interval '9 days', pg_temp.u(1), pg_temp.u(504), 'h3', now() + interval '80 days', NULL),
  ('s-claude-earlier', 'c5', 'https://claude.ai/api/mcp/auth_callback', 'read', now() - interval '30 days', pg_temp.u(1), pg_temp.u(507), 'h5', now() + interval '70 days', now() - interval '12 days'),
  ('s-proxy-earlier', 'c3', 'http://localhost:2/cb', 'read', now() - interval '95 days', pg_temp.u(1), pg_temp.u(508), 'h6', now() - interval '5 days', NULL),
  ('s-unfinished', 'c1', 'https://claude.ai/api/mcp/auth_callback', 'read', NULL, pg_temp.u(1), NULL, NULL, NULL, NULL),
  ('s-other', 'c4', 'https://chatgpt.com/cb', 'read', now() - interval '1 day', pg_temp.u(2), pg_temp.u(505), 'h4', now() + interval '80 days', NULL);
-- What Claude asked the connector for, as 20261215143000 writes it: two observations, one of them refused; a search nobody
-- reported the result of; and the handshake before them, which is a step and counts nothing.
INSERT INTO public.api_usage_logs (user_id, api_key_id, resource, action, agent, unit, units, units_done, outcome, paid_by) VALUES
  (pg_temp.u(1), pg_temp.u(502), 'mcp-connector', 'submit_observation', 'claude', 'call', 1, 1, 'done', 'own_plan'),
  (pg_temp.u(1), pg_temp.u(502), 'mcp-connector', 'submit_observation', 'claude', 'call', 1, 0, 'failed', 'own_plan'),
  (pg_temp.u(1), pg_temp.u(502), 'mcp-connector', 'query_library', 'claude', 'call', 1, NULL, NULL, 'own_plan'),
  (pg_temp.u(1), pg_temp.u(502), 'mcp-connector', 'initialize', 'claude', 'call', 0, 0, 'done', 'own_plan');
-- And a batch their own script sent to the photo API yesterday: one row, 20 photos asked, 18 read.
INSERT INTO public.api_usage_logs (user_id, api_key_id, resource, action, agent, unit, units, units_done, outcome, paid_by, "timestamp") VALUES
  (pg_temp.u(1), pg_temp.u(506), 'vision', 'batch', 'api', 'photo', 20, 18, 'done', 'api', now() - interval '1 day');

SET ROLE authenticated;
SELECT set_config('test.auth_uid', pg_temp.u(1)::text, false);
SELECT pg_temp.ok('one row per sign-in, with its state', (SELECT string_agg(agent || ' ' || status, ', ' ORDER BY agent, status) FROM public.connected_assistants())
  = 'claude connected, claude connected, cursor expired, other connected, other expired');
SELECT pg_temp.ok('the newest sign of life is the last call', (SELECT max(last_seen_at) > now() - interval '6 minutes' FROM public.connected_assistants() WHERE agent = 'claude'));
SELECT pg_temp.ok('no session id, token or hash comes out', (SELECT to_jsonb(array_agg(a))::text !~ 's-claude|"h1"' FROM public.connected_assistants() a));
SELECT pg_temp.ok('the profile strip lists one API key and three assistants, not seven tokens',
  (SELECT string_agg(kind || ' ' || n, ', ' ORDER BY kind) FROM (SELECT kind, count(*) n FROM public.v_user_connections GROUP BY 1) k) = 'api_key 1, assistant 3');
SELECT pg_temp.ok('each agent once, by its newest live sign-in; an unknown one by its own name and where it signs in to',
  (SELECT string_agg(counterparty_name || ' ' || status || ' ' || health, ', ' ORDER BY counterparty_name) FROM public.v_user_connections WHERE kind = 'assistant')
  = 'Claude connected ok, Cursor expired dead, MCP CLI Proxy (localhost) connected ok');
SELECT pg_temp.ok('nothing is written through the strip''s view', NOT has_table_privilege('authenticated', 'public.v_user_connections', 'INSERT, UPDATE, DELETE'));
SELECT pg_temp.ok('another person''s connection cannot be ended', public.disconnect_assistant(encode(sha256(convert_to('assistant-connection:s-other', 'UTF8')), 'hex')) IS FALSE);
SELECT pg_temp.ok('nor an invented one', public.disconnect_assistant('s-claude') IS FALSE);
SELECT pg_temp.ok('a person cannot write usage rows', pg_temp.fails($q$INSERT INTO public.api_usage_logs (user_id, resource, action) VALUES (pg_temp.u(1), 'x', 'y')$q$, '42501'));
SELECT pg_temp.ok('a person cannot read the folds directly', pg_temp.fails('SELECT * FROM public.agent_vehicle_facts', '42501'));
SELECT pg_temp.ok('a person cannot change the agent list', pg_temp.fails($q$UPDATE public.assistant_platforms SET connect_url = 'https://evil.example'$q$, '42501'));
SELECT pg_temp.ok('a person cannot run the writers', pg_temp.fails('SELECT public.agent_usage_tick()', '42501') AND pg_temp.fails('SELECT public.file_stage_receipt_usage(ARRAY[1]::bigint[])', '42501'));

-- 6. What the profile shows person 1.
CREATE TEMP TABLE seen AS SELECT public.my_agent_usage(30, 'America/Halifax') AS j;
CREATE FUNCTION pg_temp.agent(k text) RETURNS jsonb LANGUAGE sql AS $$ SELECT a FROM seen, jsonb_array_elements(j -> 'agents') a WHERE a ->> 'agent' = k $$;
SELECT pg_temp.ok('connected agents first, then those that worked, then those to connect: ' || string_agg(a ->> 'agent', ',' ORDER BY o),
                  string_agg(a ->> 'agent', ',' ORDER BY o) = 'claude,other,chatgpt,api,cursor,grok')
  FROM seen, jsonb_array_elements(j -> 'agents') WITH ORDINALITY t(a, o);
SELECT pg_temp.ok('claude: asked, read, plan limit days, tokens: ' || (u - 'by_day')::text, (u ->> 'reads_asked')::int = 11 AND (u ->> 'reads')::int = 5
    AND (u ->> 'plan_limit_days')::int = 2 AND (u ->> 'input_tokens')::int = 2108 AND (u ->> 'list_cost_usd')::real = 0.11::real
    AND (u ->> 'calls')::int = 3
    AND u -> 'by_payer' = '[{"paid_by":"own_plan","reads":4,"calls":3,"list_cost_usd":0.110000},{"paid_by":null,"reads":1,"calls":0,"list_cost_usd":null}]'
    AND (u ->> 'priced')::int = 1 AND (u ->> 'attempts')::int = 9)
  FROM (SELECT pg_temp.agent('claude') -> 'usage' u) x;
SELECT pg_temp.ok('what it was asked to do, photo stages and tools, without the handshake (reads, calls, failed): ' || did,
    did = 'classifier 3/0/2, deep_reading 2/0/2, submit_observation 0/2/1, query_library 0/1/0' AND dated)
  FROM (SELECT string_agg(format('%s %s/%s/%s', a ->> 'action', a ->> 'reads', a ->> 'calls', a ->> 'failed'), ', ' ORDER BY o) AS did,
               bool_and((a ->> 'last_at') IS NOT NULL) AS dated
          FROM jsonb_array_elements(pg_temp.agent('claude') #> '{usage,by_action}') WITH ORDINALITY t(a, o)) x;
SELECT pg_temp.ok('a batch of photos is its photos, not one row; it put nothing in Nuke, and code is not something to connect: ' || (a - 'connections')::text,
    a #>> '{usage,reads_asked}' = '20' AND a #>> '{usage,reads}' = '18' AND a #>> '{usage,attempts}' = '20' AND a #>> '{usage,priced}' = '0'
    AND a #>> '{usage,by_action,0,action}' = 'batch' AND a #>> '{usage,by_action,0,failed}' = '2' AND a #>> '{outputs,photos_read}' = '0'
    AND a -> 'connect' = 'null' AND a #>> '{usage,by_payer,0,paid_by}' = 'api')
  FROM pg_temp.agent('api') a;
SELECT pg_temp.ok('Claude''s days add up to its total',(SELECT sum((d ->> 'reads')::int) = 5 AND sum((d ->> 'reads_asked')::int) = 11 AND sum((d ->> 'calls')::int) = 3
  FROM jsonb_array_elements(pg_temp.agent('claude') #> '{usage,by_day}') d));
SELECT pg_temp.ok('produced counts work from before the window, and a photo read twice once', (pg_temp.agent('claude') #>> '{outputs,photos_read}')::int = 5
  AND (pg_temp.agent('claude') #>> '{outputs,facts}')::int = 3);
SELECT pg_temp.ok('an agent that only filed facts shows them, and its usage as not seen', pg_temp.agent('chatgpt') -> 'usage' = 'null'
  AND (pg_temp.agent('chatgpt') #>> '{outputs,facts}')::int = 1 AND NOT (pg_temp.agent('chatgpt') ->> 'connected')::boolean);
SELECT pg_temp.ok('an expired connection is offered again', NOT (pg_temp.agent('cursor') ->> 'connected')::boolean AND pg_temp.agent('cursor') -> 'connections' = '[]'
  AND jsonb_array_length(pg_temp.agent('cursor') #> '{connect,steps}') > 0);
SELECT pg_temp.ok('Claude''s link carries the address, and its own usage page is one press away', pg_temp.agent('claude') #>> '{connect,url}' LIKE '%connectorUrl=https\%3A\%2F\%2Fnuke.ag\%2Fmcp'
  AND (pg_temp.agent('claude') #>> '{connect,prefilled}')::boolean AND pg_temp.agent('claude') ->> 'plan_usage_url' = 'https://claude.ai/settings/usage');
SELECT pg_temp.ok('a time zone that does not exist reads as UTC', public.my_agent_usage(7, 'Mars/Base') ->> 'tz' = 'UTC' AND public.my_agent_usage(7, 'UTC+999') ->> 'tz' = 'UTC' AND public.my_agent_usage(NULL, NULL) ->> 'days' = '30');

CREATE TEMP TABLE page1 AS SELECT public.my_agent_outputs('claude', NULL, 4) AS j;
SELECT pg_temp.ok('four newest photo reads, then the rest', jsonb_array_length(j -> 'photos') = 4 AND (j ->> 'next_before') IS NOT NULL
    AND jsonb_array_length(public.my_agent_outputs('claude', (j ->> 'next_before')::bigint, 4) -> 'photos') = 2
    AND public.my_agent_outputs('claude', (j ->> 'next_before')::bigint, 4) -> 'next_before' = 'null'
    AND public.my_agent_outputs('claude', (j ->> 'next_before')::bigint, 4) -> 'cars' = 'null') FROM page1;
SELECT pg_temp.ok('a closed question shows its answers and leaves out what it could not tell',
  EXISTS (SELECT FROM page1, jsonb_array_elements(j -> 'photos') p WHERE p ->> 'stage' = 'deep_reading'
          AND p -> 'answers' = '{"scene_type":"undercarriage","rust_severity":"surface"}' AND p ->> 'vehicle' = '1966 Ford F-100'));
SELECT pg_temp.ok('a first read shows its sentence without the phone''s labels',
  EXISTS (SELECT FROM page1, jsonb_array_elements(j -> 'photos') p WHERE p ->> 'stage' = 'classifier' AND p ->> 'said' = 'Front of a red truck.'));
SELECT pg_temp.ok('facts per car', (SELECT j -> 'cars' -> 0 ->> 'vehicle' = '1966 Ford F-100' AND (j -> 'cars' -> 0 ->> 'facts')::int = 3 FROM page1));
SELECT pg_temp.ok('an agent that does not exist is an error, not an empty page', pg_temp.fails($q$SELECT public.my_agent_outputs('hal')$q$, '22023'));

-- 7. Person 2 sees their own; what Nuke's readers filed on their car is Nuke's, and another account's is nobody's here.
SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
DROP TABLE seen; CREATE TEMP TABLE seen AS SELECT public.my_agent_usage(30, 'UTC') AS j;
SELECT pg_temp.ok('their ChatGPT is connected and Claude filed two facts for them', (pg_temp.agent('chatgpt') ->> 'connected')::boolean
  AND (pg_temp.agent('claude') #>> '{outputs,facts}')::int = 2 AND NOT (pg_temp.agent('claude') ->> 'connected')::boolean);
SELECT pg_temp.ok('a connector fact that names no agent is theirs, under other agents', (pg_temp.agent('other') #>> '{outputs,facts}')::int = 2);
SELECT pg_temp.ok('a connection says where it signs in to', pg_temp.agent('chatgpt') #>> '{connections,0,returns_to}' = 'chatgpt.com');
SELECT pg_temp.ok('Nuke''s own readers are named as Nuke', (pg_temp.agent('nuke') #>> '{outputs,facts}')::int = 2);
SELECT pg_temp.ok('they see none of person 1''s photos or cars', (SELECT public.my_agent_outputs('claude') -> 'photos')::text !~ pg_temp.u(1004)::text
  AND (SELECT public.my_agent_outputs('claude') -> 'cars')::text !~ 'F-100');
SELECT public.disconnect_assistant((SELECT connection_id FROM public.connected_assistants())) AS ended \gset
SELECT pg_temp.ok('ending their own connection stops its token and takes it off the strip', :'ended' = 't' AND (SELECT status FROM public.connected_assistants()) = 'disconnected'
  AND NOT EXISTS (SELECT FROM public.v_user_connections WHERE kind = 'assistant'));

-- 8. Person 3 has nothing yet: every agent they can connect, and no invented work.
SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT pg_temp.ok('a new person sees the agents to connect, in order, and no usage', (SELECT string_agg(a ->> 'agent', ',' ORDER BY o) = 'claude,chatgpt,grok,cursor'
    AND bool_and(a -> 'usage' = 'null' AND a -> 'last_active_at' = 'null')
  FROM jsonb_array_elements(public.my_agent_usage() -> 'agents') WITH ORDINALITY t(a, o)));
RESET ROLE; SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out: no reader, no connections, no strip', pg_temp.fails('SELECT public.my_agent_usage()', '42501') AND pg_temp.fails($q$SELECT public.my_agent_outputs('claude')$q$, '42501')
  AND pg_temp.fails('SELECT * FROM public.connected_assistants()', '42501') AND pg_temp.fails('SELECT * FROM public.v_user_connections', '42501')
  AND pg_temp.fails('SELECT public.disconnect_assistant(NULL)', '42501'));
RESET ROLE; SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('person 2''s token is dead and person 1''s is not', (SELECT NOT is_active FROM public.api_keys WHERE id = pg_temp.u(505))
  AND (SELECT is_active FROM public.api_keys WHERE id = pg_temp.u(502)) AND (SELECT refresh_token_hash IS NULL AND revoked_at IS NOT NULL FROM public.oauth_login_sessions WHERE session_id = 's-other'));

-- 9. Deleting a photo keeps the usage of both its reads and forgets the photo.
SELECT pg_temp.ok('usage rows before', (SELECT count(*) FROM public.api_usage_logs WHERE unit = 'photo') = 16);
DELETE FROM public.vehicle_images WHERE id = pg_temp.u(1004);
SELECT pg_temp.ok('usage rows after', (SELECT count(*) FROM public.api_usage_logs WHERE unit = 'photo') = 16
  AND (SELECT count(*) FROM public.api_usage_logs WHERE agent = 'claude' AND unit = 'photo' AND receipt_id IS NULL) = 2);

-- 10. The revert puts the view back, takes the trigger and the job away, and keeps the rows.
\ir revert_20261215131500_agent_usage.sql
SELECT pg_temp.ok('reverted: the view is the old one, the trigger and the job are gone, the usage rows stay',
  md5(pg_get_viewdef('public.v_user_connections'::regclass)) = 'd7cc43c7b1349a81c2d6c670462e09a2'
  AND NOT EXISTS (SELECT FROM pg_trigger WHERE tgname = 'image_stage_receipts_usage') AND NOT EXISTS (SELECT FROM cron.job)
  AND (SELECT count(*) FROM public.api_usage_logs) = 21);
