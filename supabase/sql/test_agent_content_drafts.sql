-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_agent_content_drafts.sql
-- Contract for 20261217170000_agent_content_drafts.sql: a connected agent's draft is owned by its key's person, never
-- by anything the caller sends; a number without a source, a non-public source, a revoked, expired, userless or
-- unscoped key and a key over its daily cap are refused by the database; nobody but the owner reads a draft before
-- it is approved, and nobody but the owner's own session approves it.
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
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.auth_uid', true), '')::uuid $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','dm_contract_deployer'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role, dm_contract_deployer;
GRANT CREATE ON SCHEMA public TO dm_contract_deployer;
GRANT SELECT, REFERENCES ON auth.users TO dm_contract_deployer;
INSERT INTO auth.users (id) SELECT ('20000000-0000-4000-8000-00000000000' || n)::uuid FROM generate_series(1, 3) n;
-- Supabase grants the API roles everything by default; the migration must take that back itself.
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES FOR ROLE dm_contract_deployer IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
SET ROLE dm_contract_deployer;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN
  IF SQLSTATE <> p_state THEN RAISE WARNING 'expected %, got %: %', p_state, SQLSTATE, SQLERRM; END IF;
  RETURN SQLSTATE = p_state;
END $$;
CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE TEMP TABLE ids (label text PRIMARY KEY, id uuid);
-- Calls the writer with one cited source unless the test passes its own.
CREATE FUNCTION pg_temp.submit(k uuid, p text, b jsonb, m text DEFAULT NULL, v uuid DEFAULT NULL, i uuid[] DEFAULT NULL,
  s jsonb DEFAULT '[{"label":"Comparable sales","url":null,"source":"get_comps_combined","n":288,"date_from":"2019-01-01","date_to":"2026-12-01"}]')
RETURNS uuid LANGUAGE plpgsql AS $$ BEGIN RETURN public.submit_agent_content_draft(k, p, b, m, v, i, s); END $$;
GRANT ALL ON ids TO PUBLIC;

-- Only the columns the migration reads, with production's types (information_schema, 2026-12-17).
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid,
  is_superseded boolean DEFAULT false, is_sensitive boolean DEFAULT false);
-- The owner photo intake's signal, body copied from 20261217160000_guest_owner_photo_intake.sql (PR 5147): the person's
-- own pick is a reattribution_audit row with signal=owner_pick.
CREATE TABLE public.reattribution_audit (observation_type text, old_observation_id uuid REFERENCES public.vehicle_images (id),
  old_vehicle_id uuid REFERENCES public.vehicles (id), new_observation_id uuid REFERENCES public.vehicle_images (id),
  new_vehicle_id uuid REFERENCES public.vehicles (id), reason text, actor_user_id uuid);
CREATE FUNCTION public.owner_confirmed_photo(p_image_id uuid, p_vehicle_id uuid, p_user_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_images i JOIN public.reattribution_audit a
      ON a.old_observation_id = i.id AND a.new_observation_id = i.id AND a.new_vehicle_id = i.vehicle_id AND a.actor_user_id = i.user_id
   WHERE i.id = p_image_id AND i.vehicle_id = p_vehicle_id AND i.user_id = p_user_id
     AND i.is_sensitive IS NOT TRUE AND i.is_superseded IS NOT TRUE
     AND a.observation_type = 'image' AND a.reason LIKE '%; signal=owner_pick')
$$;
REVOKE ALL ON FUNCTION public.owner_confirmed_photo(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
-- Live user_can_edit_vehicle also admits active editing contributors and approved roles; the stub keeps the owner columns.
CREATE FUNCTION public.user_can_edit_vehicle(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by)) $$;
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.api_keys (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid REFERENCES auth.users (id), name text NOT NULL,
  key_hash text NOT NULL, key_prefix text NOT NULL, scopes text[], is_active boolean DEFAULT true, expires_at timestamptz);
CREATE TABLE public.edge_function_caller_caps (function_name text PRIMARY KEY, calls_per_user_per_day integer NOT NULL CHECK (calls_per_user_per_day > 0),
  basis text NOT NULL CHECK (length(basis) > 20), measured_from timestamptz NOT NULL, measured_to timestamptz NOT NULL, set_at timestamptz NOT NULL DEFAULT now(),
  CHECK (measured_to > measured_from));
-- Live api_key_agent names the assistant behind an OAuth key; the stub answers the same shape.
CREATE FUNCTION public.api_key_agent(p_key_id uuid) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN k.key_prefix <> 'oauth' THEN 'api' ELSE 'claude' END FROM public.api_keys k WHERE k.id = p_key_id $$;
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id) VALUES (pg_temp.u(100), true, NULL, NULL), (pg_temp.u(101), true, NULL, NULL),
  (pg_temp.u(102), false, NULL, NULL), (pg_temp.u(103), true, now(), NULL),
  (pg_temp.u(120), false, NULL, pg_temp.u(1)), (pg_temp.u(121), true, NULL, pg_temp.u(2));
-- 130-132 person 1's photos of their car 120 (130 and 131 picked, 132 not); 133 picked but superseded; 134 on
-- person 2's car 121, picked by person 2; 135 person 1's photo picked for 120 but now on 121; 136 person 2's photo on
-- person 1's car 120, picked by person 2.
INSERT INTO public.vehicle_images (id, vehicle_id, user_id) VALUES (pg_temp.u(130), pg_temp.u(120), pg_temp.u(1)),
  (pg_temp.u(131), pg_temp.u(120), pg_temp.u(1)), (pg_temp.u(132), pg_temp.u(120), pg_temp.u(1)), (pg_temp.u(133), pg_temp.u(120), pg_temp.u(1)),
  (pg_temp.u(134), pg_temp.u(121), pg_temp.u(2)), (pg_temp.u(135), pg_temp.u(121), pg_temp.u(1)),
  (pg_temp.u(136), pg_temp.u(120), pg_temp.u(2));
UPDATE public.vehicle_images SET is_superseded = true WHERE id = pg_temp.u(133);
INSERT INTO public.reattribution_audit (observation_type, old_observation_id, old_vehicle_id, new_observation_id, new_vehicle_id, reason, actor_user_id)
SELECT 'image', x.img, NULL, x.img, x.car, 'file_my_photos; signal=owner_pick', x.who FROM (VALUES
  (pg_temp.u(130), pg_temp.u(120), pg_temp.u(1)), (pg_temp.u(131), pg_temp.u(120), pg_temp.u(1)),
  (pg_temp.u(133), pg_temp.u(120), pg_temp.u(1)), (pg_temp.u(134), pg_temp.u(121), pg_temp.u(2)),
  (pg_temp.u(135), pg_temp.u(120), pg_temp.u(1)), (pg_temp.u(136), pg_temp.u(120), pg_temp.u(2))) x(img, car, who);
INSERT INTO public.vehicle_events VALUES (pg_temp.u(110), pg_temp.u(100)), (pg_temp.u(112), pg_temp.u(102));
INSERT INTO public.api_keys (id, user_id, name, key_hash, key_prefix, scopes, is_active, expires_at) VALUES
  (pg_temp.u(301), pg_temp.u(1), 'person 1 agent', 'h301', 'oauth', '{read,draft:content}', true, now() + interval '1 hour'),
  (pg_temp.u(302), pg_temp.u(1), 'person 1 revoked', 'h302', 'abcd1234', '{read,draft:content}', false, NULL),
  (pg_temp.u(303), pg_temp.u(1), 'person 1 expired', 'h303', 'oauth', '{read,draft:content}', true, now() - interval '1 minute'),
  (pg_temp.u(304), NULL, 'self-registered', 'h304', 'abcd1234', '{read,stage_write,draft:content}', true, NULL),
  (pg_temp.u(305), pg_temp.u(2), 'person 2 read only', 'h305', 'abcd1234', '{read,stage_write}', true, NULL),
  (pg_temp.u(306), pg_temp.u(2), 'person 2 agent', 'h306', 'abcd1234', '{draft:content}', true, NULL),
  (pg_temp.u(307), pg_temp.u(1), 'person 1 next OAuth token', 'h307', 'oauth', '{draft:content}', true, now() + interval '1 hour');

\ir ../migrations/20261217170000_agent_content_drafts.sql
SELECT pg_temp.ok('the cap rule row is there', (SELECT calls_per_user_per_day = 50 FROM public.edge_function_caller_caps WHERE function_name = 'agent-content-drafts'));

-- Patterns are rule rows; a template and its typed blanks must agree.
RESET ROLE; SET ROLE service_role;
INSERT INTO public.content_patterns (pattern_key, family, name, hook_template, blanks) VALUES
  ('split.one-difference', 'Split', 'One difference', 'Same car. {feature} costs you {pct}.', '{"feature":"label","pct":"number"}');
SELECT pg_temp.ok('a blank the template does not use is refused', pg_temp.fails($q$INSERT INTO public.content_patterns (pattern_key, family, name, hook_template, blanks)
  VALUES ('x.bad', 'X', 'Bad', 'Only {a}', '{"a":"number","b":"label"}')$q$, '23514'));
SELECT pg_temp.ok('a blank type other than number or label is refused', pg_temp.fails($q$INSERT INTO public.content_patterns (pattern_key, family, name, hook_template, blanks)
  VALUES ('x.bad2', 'X', 'Bad', 'Only {a}', '{"a":"sql"}')$q$, '23514'));

-- 1. The happy path: the owner, key and agent come from the key row.
INSERT INTO ids SELECT 'd1', pg_temp.submit(pg_temp.u(301), 'split.one-difference',
  '{"feature":{"value":"A manual gearbox"},"pct":{"value":23,"unit":"percent","source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000100","20000000-0000-4000-8000-000000000101"],"sample_size":2}}',
  'claude-opus');
SELECT pg_temp.ok('the draft belongs to the key''s person, names its key, agent and model, and starts as a draft',
  (SELECT owner_user_id = pg_temp.u(1) AND api_key_id = pg_temp.u(301) AND agent = 'claude' AND model = 'claude-opus' AND status = 'draft'
     FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd1')));
SELECT pg_temp.ok('each blank keeps its value, reader, row ids and sample size',
  (SELECT count(*) = 2 AND bool_and(CASE blank_key WHEN 'pct' THEN value_number = 23 AND source_reader = 'vehicles'
        AND cardinality(source_row_ids) = 2 AND sample_size = 2 ELSE value_label = 'A manual gearbox' AND value_number IS NULL END)
     FROM public.agent_content_blanks WHERE draft_id = (SELECT id FROM ids WHERE label = 'd1')));
INSERT INTO ids SELECT 'd2', pg_temp.submit(pg_temp.u(301), 'split.one-difference',
  '{"feature":{"value":"Yellow paint"},"pct":{"value":12,"source_reader":"get_comps_combined","reader_args":{"p_make":"Porsche","p_model":"911"},"sample_size":288}}');
SELECT pg_temp.ok('a number may cite a function reader by its arguments', (SELECT id IS NOT NULL FROM ids WHERE label = 'd2'));


-- 1b. A post about the person's own car, with photos they confirmed on it, in their order.
INSERT INTO ids SELECT 'd4', pg_temp.submit(pg_temp.u(301), 'split.one-difference',
  '{"feature":{"value":"Its own paint"},"pct":{"value":5,"source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000100"],"sample_size":1}}',
  NULL, pg_temp.u(120), ARRAY[pg_temp.u(131), pg_temp.u(130)]);
SELECT pg_temp.ok('the draft names its car and keeps its photos in the order given',
  (SELECT vehicle_id = pg_temp.u(120) FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd4'))
  AND (SELECT array_agg(vehicle_image_id ORDER BY position) = ARRAY[pg_temp.u(131), pg_temp.u(130)]
         FROM public.agent_content_photos WHERE draft_id = (SELECT id FROM ids WHERE label = 'd4')));
SELECT pg_temp.ok('wrong owner: a post about someone else''s car is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000121')$q$, '42501'));
SELECT pg_temp.ok('a photo the person never confirmed is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000120', ARRAY['20000000-0000-4000-8000-000000000132']::uuid[])$q$, '42501'));
SELECT pg_temp.ok('a superseded photo does not count', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000120', ARRAY['20000000-0000-4000-8000-000000000133']::uuid[])$q$, '42501'));
SELECT pg_temp.ok('a photo of another car is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000120', ARRAY['20000000-0000-4000-8000-000000000134']::uuid[])$q$, '42501'));
SELECT pg_temp.ok('a photo confirmed on the car but since moved off it is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000120', ARRAY['20000000-0000-4000-8000-000000000135']::uuid[])$q$, '42501'));
-- A market post that cites the person's own private car.
INSERT INTO ids SELECT 'd5', pg_temp.submit(pg_temp.u(301), 'split.one-difference',
  '{"feature":{"value":"My car"},"pct":{"value":7,"source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000100","20000000-0000-4000-8000-000000000120"],"sample_size":2}}');
SELECT pg_temp.ok('an owner may cite their own private car', (SELECT id IS NOT NULL FROM ids WHERE label = 'd5'));
SELECT pg_temp.ok('another person''s pick of their photo on this car does not count', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, '20000000-0000-4000-8000-000000000120', ARRAY['20000000-0000-4000-8000-000000000136']::uuid[])$q$, '42501'));
SELECT pg_temp.ok('someone else''s private car cannot be cited', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000306',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000120"],"sample_size":1}}')$q$, '42501'));
SELECT pg_temp.ok('photos without a car are refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  NULL, NULL, ARRAY['20000000-0000-4000-8000-000000000130']::uuid[])$q$, '22023'));

-- 2. Missing source: refused whatever writes it.
SELECT pg_temp.ok('a number with no reader is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"sample_size":10}}')$q$, '22023'));
SELECT pg_temp.ok('a number citing a row reader without row ids is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicles","sample_size":10}}')$q$, '23514'));
SELECT pg_temp.ok('a number citing a function reader without arguments is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","sample_size":10}}')$q$, '23514'));
SELECT pg_temp.ok('a number without a sample size is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"}}}')$q$, '23514'));
SELECT pg_temp.ok('a function reader with empty arguments is no source', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{},"sample_size":10}}')$q$, '23514'));
SELECT pg_temp.ok('a reader off the list is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"select * from api_keys","reader_args":{"p_make":"Ford"},"sample_size":1}}')$q$, '22023'));
SELECT pg_temp.ok('an amount hidden in a label is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"$40,000 of paint"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '23514'));
SELECT pg_temp.ok('a draft missing a blank is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"}}')$q$, '23514'));
SELECT pg_temp.ok('a blank the pattern does not have is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3},"owner_user_id":{"value":"x"}}')$q$, '22023'));
RESET ROLE; SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('the table itself refuses an uncited number, even from its owner', pg_temp.fails($q$INSERT INTO public.agent_content_blanks
  (draft_id, blank_key, value_number) SELECT id, 'extra', 5 FROM ids WHERE label = 'd1'$q$, '23514'));

-- 2b. Sources for the comments: required whenever the post shows a number, and well formed.
RESET ROLE; SET ROLE service_role;
INSERT INTO public.content_patterns (pattern_key, family, name, hook_template, blanks) VALUES
  ('x.words', 'Split', 'Words only', 'Same car. {feature}.', '{"feature":"label"}'),
  ('x.decade', 'Rank', 'Decade', 'The {feature} of the 1960s.', '{"feature":"label"}');
SELECT pg_temp.ok('a digit in the pattern''s own words needs a source', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000306',
  'x.decade', '{"feature":{"value":"Best paint"}}', s => '[]')$q$, '23514'));
SELECT pg_temp.ok('a number with no cited source is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[]')$q$, '23514'));
SELECT pg_temp.ok('a digit in the words needs a source too', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000306',
  'x.words', '{"feature":{"value":"A 911 Turbo"}}', s => '[]')$q$, '23514'));
SELECT pg_temp.ok('a source without dates is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[{"label":"Sales","source":"get_market_trends"}]')$q$, '23514'));
SELECT pg_temp.ok('a source with dates backwards is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[{"label":"Sales","source":"get_market_trends","date_from":"2026-12-01","date_to":"2026-01-01"}]')$q$, '23514'));
SELECT pg_temp.ok('a source with a non-web url is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[{"label":"Sales","url":"javascript:alert(1)","source":"get_market_trends","date_from":"2026-01-01","date_to":"2026-12-01"}]')$q$, '23514'));
SELECT pg_temp.ok('a source with a fractional or zero n is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[{"label":"Sales","source":"get_market_trends","n":0,"date_from":"2026-01-01","date_to":"2026-12-01"}]')$q$, '23514'));
SELECT pg_temp.ok('a source with a field off the list is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '[{"label":"Sales","source":"get_market_trends","date_from":"2026-01-01","date_to":"2026-12-01","confidence":0.9}]')$q$, '23514'));
SELECT pg_temp.ok('sources that are not an array are refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}',
  s => '{"label":"Sales"}')$q$, '23514'));
INSERT INTO ids SELECT 'd6', pg_temp.submit(pg_temp.u(306), 'x.words', '{"feature":{"value":"Same paint"}}', s => '[]');
SELECT pg_temp.ok('a post with no number needs no source', (SELECT id IS NOT NULL FROM ids WHERE label = 'd6'));
SELECT pg_temp.ok('the draft keeps its sources as given',
  (SELECT sources = '[{"label":"Comparable sales","url":null,"source":"get_comps_combined","n":288,"date_from":"2019-01-01","date_to":"2026-12-01"}]'::jsonb
     FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd1')));

-- 3. Public data only.
RESET ROLE; SET ROLE service_role;
SELECT pg_temp.ok('citing a private vehicle is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000102"],"sample_size":1}}')$q$, '42501'));
SELECT pg_temp.ok('citing a deleted vehicle is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicles","source_row_ids":["20000000-0000-4000-8000-000000000103"],"sample_size":1}}')$q$, '42501'));
SELECT pg_temp.ok('citing an event of a private vehicle is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicle_events","source_row_ids":["20000000-0000-4000-8000-000000000112"],"sample_size":1}}')$q$, '42501'));
SELECT pg_temp.ok('citing an id that does not exist is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"vehicle_events","source_row_ids":["20000000-0000-4000-8000-000000000999"],"sample_size":1}}')$q$, '42501'));

-- 4. The key decides who may draft.
SELECT pg_temp.ok('a revoked key is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000302',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '42501'));
SELECT pg_temp.ok('an expired key is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000303',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '42501'));
SELECT pg_temp.ok('a key that belongs to no person is refused, whatever its scopes', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000304',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '42501'));
SELECT pg_temp.ok('a key without draft:content is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000305',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '42501'));
SELECT pg_temp.ok('an unknown key is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000399',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, '42501'));
SELECT pg_temp.ok('the service role cannot write drafts or blanks directly', pg_temp.fails($q$INSERT INTO public.agent_content_drafts
  (owner_user_id, agent, pattern_key) VALUES ('20000000-0000-4000-8000-000000000002', 'api', 'split.one-difference')$q$, '42501')
  AND pg_temp.fails($q$UPDATE public.agent_content_drafts SET status = 'approved', approved_at = now()$q$, '42501'));
SELECT pg_temp.ok('the service role cannot approve', pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd1'$q$, '42501'));

-- 5. The per-key daily cap, from the rule row.
RESET ROLE;
UPDATE public.edge_function_caller_caps SET calls_per_user_per_day = 2 WHERE function_name = 'agent-content-drafts';
SET ROLE service_role;
SELECT pg_temp.ok('over the cap is refused', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, 'P0001'));
SELECT pg_temp.ok('the person''s next key is over the same cap (a fresh OAuth token does not reset it)', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000307',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, 'P0001'));
INSERT INTO ids SELECT 'd3', pg_temp.submit(pg_temp.u(306), 'split.one-difference',
  '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}');
SELECT pg_temp.ok('another person''s key is not counted against it, and its draft is its own person''s',
  (SELECT owner_user_id = pg_temp.u(2) AND agent = 'api' FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd3')));
RESET ROLE;
DELETE FROM public.edge_function_caller_caps WHERE function_name = 'agent-content-drafts';
SET ROLE service_role;
SELECT pg_temp.ok('with no cap rule row it fails closed', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000306',
  'split.one-difference', '{"feature":{"value":"Red"},"pct":{"value":9,"source_reader":"get_market_trends","reader_args":{"p_make":"Ford"},"sample_size":3}}')$q$, 'P0001'));

-- 6. Reading and approving: the owner, and only the owner.
RESET ROLE; SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out sees no unapproved draft, blank or photo',
  (SELECT count(*) = 0 FROM public.agent_content_drafts) AND (SELECT count(*) = 0 FROM public.agent_content_blanks)
  AND (SELECT count(*) = 0 FROM public.agent_content_photos));
SELECT pg_temp.ok('signed out cannot submit or approve', pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000301',
  'split.one-difference', '{}')$q$, '42501') AND pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd1'$q$, '42501'));
RESET ROLE; SET ROLE authenticated;
SELECT set_config('test.auth_uid', '20000000-0000-4000-8000-000000000002', false);
SELECT pg_temp.ok('another person sees only their own drafts', (SELECT array_agg(id ORDER BY id) = (SELECT array_agg(id ORDER BY id) FROM ids WHERE label IN ('d3', 'd6'))
  FROM public.agent_content_drafts));
SELECT pg_temp.ok('another person cannot approve or withdraw someone else''s draft',
  pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd1'$q$, '42501')
  AND pg_temp.fails($q$SELECT public.withdraw_agent_content_draft(id) FROM ids WHERE label = 'd1'$q$, '42501'));
SELECT pg_temp.ok('a signed-in person cannot write drafts or call the key writer', pg_temp.fails($q$UPDATE public.agent_content_drafts SET status = 'approved'$q$, '42501')
  AND pg_temp.fails($q$SELECT pg_temp.submit('20000000-0000-4000-8000-000000000306', 'split.one-difference', '{}')$q$, '42501'));
SELECT set_config('test.auth_uid', '20000000-0000-4000-8000-000000000001', false);
SELECT pg_temp.ok('the owner sees their four drafts, their blanks and photos',
  (SELECT count(*) = 4 FROM public.agent_content_drafts) AND (SELECT count(*) = 8 FROM public.agent_content_blanks)
  AND (SELECT count(*) = 2 FROM public.agent_content_photos));
SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd1';
-- The car post: its photos are checked again at approval.
RESET ROLE;
UPDATE public.vehicle_images SET vehicle_id = pg_temp.u(121) WHERE id = pg_temp.u(131);
SET ROLE authenticated;
SELECT pg_temp.ok('a photo moved to another car after the draft was written blocks approval',
  pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd4'$q$, '42501'));
RESET ROLE;
UPDATE public.vehicle_images SET vehicle_id = pg_temp.u(120) WHERE id = pg_temp.u(131);
UPDATE public.vehicle_images SET is_sensitive = true WHERE id = pg_temp.u(130);
SET ROLE authenticated;
SELECT pg_temp.ok('a photo marked sensitive after the draft was written blocks approval',
  pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd4'$q$, '42501'));
RESET ROLE;
UPDATE public.vehicle_images SET is_sensitive = false WHERE id = pg_temp.u(130);
SET ROLE authenticated;
SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd4';
SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd5';
SELECT pg_temp.ok('the owner still reads their approved private-car post and its photos',
  (SELECT status = 'approved' FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd4'))
  AND (SELECT count(*) = 2 FROM public.agent_content_photos));
SELECT pg_temp.ok('an approved draft cannot be approved again', pg_temp.fails($q$SELECT public.approve_agent_content_draft(id) FROM ids WHERE label = 'd1'$q$, '42501'));
RESET ROLE; SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('once approved, everyone reads a market post, its cited sources and its blanks',
  (SELECT array_agg(id) = ARRAY[(SELECT id FROM ids WHERE label = 'd1')] FROM public.agent_content_drafts)
  AND (SELECT jsonb_array_length(sources) = 1 AND sources -> 0 ->> 'source' = 'get_comps_combined' FROM public.agent_content_drafts)
  AND (SELECT count(*) = 2 FROM public.agent_content_blanks));
SELECT pg_temp.ok('signed out, an approved post about a private car shows no car id, photo ids or cited row ids',
  (SELECT count(*) = 0 FROM public.agent_content_drafts WHERE vehicle_id IS NOT NULL)
  AND (SELECT count(*) = 0 FROM public.agent_content_photos)
  AND (SELECT count(*) = 0 FROM public.agent_content_blanks WHERE '20000000-0000-4000-8000-000000000120'::uuid = ANY (source_row_ids))
  AND NOT public.agent_content_draft_shown((SELECT id FROM ids WHERE label = 'd4')));
SELECT pg_temp.ok('signed out, an approved market post citing a private car is not shown',
  NOT public.agent_content_draft_shown((SELECT id FROM ids WHERE label = 'd5'))
  AND (SELECT count(*) = 0 FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd5')));

-- 7. Nothing in a draft changes after it lands; status moves forward only.
RESET ROLE; SET ROLE dm_contract_deployer;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('a blank never changes', pg_temp.fails($q$UPDATE public.agent_content_blanks SET value_number = 99 WHERE blank_key = 'pct'$q$, '42501')
  AND pg_temp.fails($q$DELETE FROM public.agent_content_blanks WHERE blank_key = 'pct'$q$, '42501'));
SELECT pg_temp.ok('a photo never changes or leaves a draft', pg_temp.fails($q$UPDATE public.agent_content_photos SET position = 3$q$, '42501')
  AND pg_temp.fails($q$DELETE FROM public.agent_content_photos$q$, '42501'));
SELECT pg_temp.ok('the cited sources never change', pg_temp.fails($q$UPDATE public.agent_content_drafts SET sources = '[]'$q$, '42501'));
SELECT pg_temp.ok('the owner and pattern never change', pg_temp.fails($q$UPDATE public.agent_content_drafts SET owner_user_id = '20000000-0000-4000-8000-000000000002'$q$, '42501'));
SELECT pg_temp.ok('even the table owner cannot approve without the owner''s session',
  pg_temp.fails($q$UPDATE public.agent_content_drafts SET status = 'approved', approved_at = now() WHERE id = (SELECT id FROM ids WHERE label = 'd2')$q$, '42501'));
RESET ROLE; SET ROLE authenticated;
SELECT set_config('test.auth_uid', '20000000-0000-4000-8000-000000000001', false);
SELECT public.withdraw_agent_content_draft(id) FROM ids WHERE label = 'd1';
RESET ROLE; SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('a withdrawn draft leaves the public view', (SELECT count(*) = 0 FROM public.agent_content_drafts));
RESET ROLE; SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('a withdrawn draft cannot come back', pg_temp.fails($q$UPDATE public.agent_content_drafts SET status = 'draft', withdrawn_at = NULL WHERE id = (SELECT id FROM ids WHERE label = 'd1')$q$, '42501'));
RESET ROLE;
DELETE FROM public.api_keys WHERE id = pg_temp.u(306);
SELECT pg_temp.ok('deleting a key keeps its drafts, with the key link cleared', (SELECT api_key_id IS NULL AND owner_user_id = pg_temp.u(2)
  FROM public.agent_content_drafts WHERE id = (SELECT id FROM ids WHERE label = 'd3')));
\echo 'test_agent_content_drafts: all checks passed'
