-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_contact_points -f this-file.sql (scripts/ci/run-db-contracts.sh test_contact_points.sql)
-- Proves 20261230223700: a phone number or email printed on a public page lands as a typed value with its source, page, row and car; what a user gives us does
-- not; the points follow their row when its text, page or car changes; one label on the type says whether a visitor sees the value; the fill reads what was
-- there before, once, and ends; a writer never fails; the file runs twice; its undo leaves the database as it was.
-- Every name, number and address here is invented. Tables are the live shapes of 2026-12-30, cut to the columns the migration reads.
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable fixture, the migration only reads it
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable fixture; one case needs an observation whose car is not in the table
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
SET TimeZone = 'UTC';
-- As live: a new table in public is open to every role until it is closed, a new function to the service role.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
CREATE SCHEMA auth;
CREATE SCHEMA cron;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TYPE public.observation_kind AS ENUM ('listing', 'comment', 'specification', 'work_record');
CREATE TYPE public.source_category AS ENUM ('auction', 'dealer', 'marketplace', 'classifieds', 'aggregator', 'owner', 'documentation', 'internal', 'agent');
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text NOT NULL UNIQUE, display_name text NOT NULL, category public.source_category NOT NULL);
CREATE TABLE public.observation_properties (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_key text NOT NULL UNIQUE, label text NOT NULL, data_type text NOT NULL, namespace text NOT NULL, category text,
  applies_to_kinds public.observation_kind[], cardinality text NOT NULL, trust_floor numeric(3,2) DEFAULT 0, description text, created_at timestamptz NOT NULL DEFAULT now(), ratified_at timestamptz, verification_scope text, proposed_by_proposal_id uuid, deprecated_at timestamptz);
ALTER TABLE public.observation_properties ENABLE ROW LEVEL SECURITY;
CREATE POLICY observation_properties_read ON public.observation_properties FOR SELECT USING (true);
CREATE POLICY observation_properties_write_curator ON public.observation_properties USING (auth.role() = 'service_role' OR (auth.jwt() -> 'app_metadata' ->> 'curator')::boolean = true);
INSERT INTO public.observation_properties (property_key, label, data_type, namespace, cardinality) VALUES ('engine_code', 'Engine code', 'string', 'core', 'single');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, title text, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid,
  merged_into_vehicle_id uuid, listing_url text, discovery_url text, platform_url text, bat_auction_url text, description text, description_source text, listing_kind text DEFAULT 'vehicle');
CREATE TABLE public.user_vehicle_discoveries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE,
  source_url text, notes text, UNIQUE (user_id, vehicle_id, source_url));
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_read ON public.vehicles FOR SELECT USING (is_public OR user_id = (SELECT auth.uid()));
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, kind public.observation_kind NOT NULL, source_id uuid REFERENCES public.observation_sources (id), source_url text, source_identifier text,
  observed_at timestamptz, ingested_at timestamptz NOT NULL DEFAULT now(), content_text text, structured_data jsonb NOT NULL DEFAULT '{}', extraction_metadata jsonb, note text,
  is_superseded boolean DEFAULT false, submitted_by_user_id uuid, observer_raw jsonb);
CREATE TABLE public.auction_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), platform text, source_url text, posted_at timestamptz, created_at timestamptz DEFAULT now(),
  comment_type text, comment_text text, likes integer);
CREATE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN auth.role() = 'service_role' THEN true WHEN auth.uid() IS NULL THEN false
              ELSE coalesce((SELECT auth.uid() = v.user_id FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END $$;

-- The type registry's gate (20261125133500), with a stand-in that keeps its outline: one agent, open add_property proposals, a word the category asks for in each
-- citation, then the key is registered.
CREATE TABLE public.schema_proposal_quote_rules (category text PRIMARY KEY, term_pattern text NOT NULL, figure_required boolean NOT NULL, min_quote_chars integer NOT NULL, basis text NOT NULL);
CREATE TABLE public.schema_proposals (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), proposed_by_agent_key text NOT NULL, proposal_type text NOT NULL, payload jsonb NOT NULL, evidence jsonb NOT NULL,
  estimated_scope jsonb, status text NOT NULL DEFAULT 'open', promoted_to_id uuid);
CREATE FUNCTION public.schema_proposal_key_gate(p_proposal_ids uuid[]) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r record; BEGIN
  IF (SELECT count(*) FROM public.schema_proposals p JOIN public.schema_proposal_quote_rules q ON q.category = p.payload ->> 'category'
       WHERE p.id = ANY (p_proposal_ids) AND p.status = 'open' AND p.proposal_type = 'add_property'
         AND EXISTS (SELECT 1 FROM jsonb_array_elements(p.evidence) e WHERE e ->> 'role' = 'prototype_row' AND e ->> 'source_table' IN ('auction_comments', 'vehicles') AND (e ->> 'row_id')::uuid IS NOT NULL
                                                                        AND e ->> 'quote' ~* q.term_pattern AND length(e ->> 'quote') >= q.min_quote_chars AND NOT e ->> 'quote' ~ '[0-9]{4}|@')) <> cardinality(p_proposal_ids)
    THEN RETURN '{"decision": "refused", "reasons": ["stand-in"]}'; END IF;
  FOR r IN SELECT * FROM public.schema_proposals WHERE id = ANY (p_proposal_ids) LOOP
    INSERT INTO public.observation_properties (property_key, label, data_type, namespace, category, applies_to_kinds, cardinality, description, verification_scope, proposed_by_proposal_id, ratified_at)
    VALUES (r.payload ->> 'property_key', r.payload ->> 'label', r.payload ->> 'data_type', r.payload ->> 'namespace_request', r.payload ->> 'category',
      ARRAY(SELECT jsonb_array_elements_text(r.payload -> 'applies_to_kinds'))::public.observation_kind[], r.payload ->> 'cardinality', r.payload ->> 'description', r.payload ->> 'verification_scope', r.id, now());
    UPDATE public.schema_proposals SET status = 'approved', promoted_to_id = (SELECT id FROM public.observation_properties WHERE proposed_by_proposal_id = r.id) WHERE id = r.id;
  END LOOP;
  RETURN '{"decision": "ratified"}'; END $$;

-- The register of 20261230031500 and its trigger, with a short stand-in for its detector: the order of the two triggers is what matters here.
CREATE TABLE public.contact_withheld_rows (relation text, row_id uuid, PRIMARY KEY (relation, row_id));
CREATE FUNCTION public.listing_label_keys() RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT ARRAY['make', 'model', 'title', 'location'] $$;
CREATE FUNCTION public.trg_listing_contact_withheld() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$ BEGIN
  IF concat(NEW.structured_data ->> 'title', NEW.structured_data ->> 'location') ~ '\d{3}[-. ]\d{4}' THEN
    INSERT INTO public.contact_withheld_rows VALUES ('vehicle_observations', NEW.id) ON CONFLICT DO NOTHING; END IF;
  RETURN NULL; END $$;
CREATE TRIGGER trg_listing_contact_withheld AFTER INSERT OR UPDATE ON public.vehicle_observations FOR EACH ROW WHEN (NEW.kind = 'listing') EXECUTE FUNCTION public.trg_listing_contact_withheld();

-- The scheduler, the job register, the close guard, the checks and the watch.
CREATE TABLE cron.job (jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3 RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(text) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobname = $1 RETURNING true $$;
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, owner text, purpose text, max_runtime_ms integer, max_runs_per_hour integer, max_daily_db_share numeric, budget_basis text, budget_set_by text, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS public.job_registry
LANGUAGE sql AS $$ INSERT INTO public.job_registry VALUES (p_jobname, p_owner, p_purpose, p_max_runtime_ms, p_max_runs_per_hour, p_max_daily_db_share, p_budget_basis, p_actor, p_defined_in) RETURNING * $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["vehicle-parse-repair"], "minutes_after_end": 15, "minutes_before_end": 30, "soft_close_max_minutes": 60}');
CREATE TABLE public.closing_now (yes boolean);
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT (SELECT config_value -> 'jobs' FROM public.platform_config WHERE config_key = 'auction_close_yield') ? p_job AND EXISTS (SELECT 1 FROM public.closing_now) $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  said_done_in text NOT NULL, stall_days integer NOT NULL CHECK (stall_days BETWEEN 0 AND 30), count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0),
  closed_at timestamptz, closed_reason text CHECK (length(btrim(closed_reason)) >= 20), CHECK ((closed_at IS NULL) = (closed_reason IS NULL)));
CREATE TABLE public.private_row_probes (rank smallint, relation text, row_key text, subject_kind text, subject_column text, owner_lane text, note text CHECK (length(btrim(note)) >= 12), sample_size integer,
  sample_filter text, reader text NOT NULL DEFAULT '', PRIMARY KEY (relation, subject_kind, subject_column, reader));

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label; END $$;
CREATE FUNCTION pg_temp.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n got: %\nwant: %', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label; END $$;
-- Reads a statement's one value as a role and, when given, a signed-in person; a refusal is its SQLSTATE.
CREATE FUNCTION pg_temp.as_role(p_role text, p_user uuid, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', p_role, 'sub', p_user))::text, true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  BEGIN EXECUTE p_sql INTO v; EXCEPTION WHEN OTHERS THEN v := SQLSTATE; END;
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
CREATE FUNCTION pg_temp.car(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(to_hex(n * 268435456::bigint), 8, '0') || '-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.row_id(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('aaaaaaaa-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.src(p text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM public.observation_sources WHERE slug = p $$;
-- What stands for one row: type, value, field, car number. Its table comes with the migration.
SET check_function_bodies = off;
CREATE FUNCTION pg_temp.points(p_row integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg(concat_ws(' ', replace(p.property_key, 'contact_', ''), c.value, c.found_field, coalesce('car ' || ltrim(right(c.vehicle_id::text, 12), '0'), 'no car')), ', ' ORDER BY p.property_key DESC, c.value)
    FROM public.contact_points c JOIN public.observation_properties p ON p.id = c.property_id WHERE pg_temp.row_id(p_row) IN (c.observation_id, c.comment_id) $$;

RESET check_function_bodies;

INSERT INTO public.observation_sources VALUES
  ('10000000-0000-4000-8000-000000000001', 'craigslist', 'Craigslist', 'classifieds'), ('10000000-0000-4000-8000-000000000008', 'classiccars-com', 'ClassicCars.com', 'aggregator'), ('10000000-0000-4000-8000-000000000009', 'ebay_motors', 'eBay Motors', 'marketplace'), ('10000000-0000-4000-8000-000000000002', 'bat', 'Bring a Trailer', 'auction'),
  ('10000000-0000-4000-8000-000000000003', 'sbx-cars', 'SBX Cars', 'auction'), ('10000000-0000-4000-8000-000000000004', 'user-submission', 'User submission', 'owner'),
  ('10000000-0000-4000-8000-000000000005', 'shop-papers', 'Shop papers', 'documentation'), ('10000000-0000-4000-8000-000000000006', 'nuke-notes', 'Nuke notes', 'internal'),
  ('10000000-0000-4000-8000-000000000007', 'chat-agent', 'Chat agent', 'agent');
-- 1 to 6 public; 7 private, belongs to a person; 8 deleted; 9 public, belongs to the same person.
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id)
SELECT pg_temp.car(n), n <> 7, CASE WHEN n = 8 THEN now() END, CASE WHEN n IN (7, 9) THEN 'eeeeeeee-0000-4000-8000-000000000001'::uuid END FROM generate_series(1, 9) n;

-- What was there before the migration: the fill has to find it.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, ingested_at, content_text, structured_data) VALUES
  (pg_temp.row_id(1), pg_temp.car(1), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/1.html', '2026-01-01', '2026-01-01', 'Runs great. Call Pat 702-555-0101 or pat@example.com', '{}'),
  (pg_temp.row_id(2), pg_temp.car(2), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/2.html', '2026-02-01', '2026-02-01', 'Also for sale, (702) 555-0101', '{}'),
  (pg_temp.row_id(3), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/3.html', '2026-02-02', '2026-02-02', 'Post id 7025550101, no phone', '{}'),
  (pg_temp.row_id(4), pg_temp.car(4), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/4.html', '2026-02-03', '2026-02-03', NULL, '{"title": "1970 Chevelle 702-555-0104"}');
UPDATE public.vehicle_observations SET source_identifier = '1000' || right(id::text, 1) WHERE id <> pg_temp.row_id(4);
-- An ad kept on the car's own row: its listing row has the page and no text.
UPDATE public.vehicles SET listing_url = 'https://classiccars.com/listings/view/6', description = 'Call the dealer (702) 555-0106' WHERE id = pg_temp.car(6);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, source_identifier, observed_at, ingested_at) VALUES
  (pg_temp.row_id(6), pg_temp.car(6), 'listing', pg_temp.src('classiccars-com'), 'https://classiccars.com/listings/view/6', '6', '2026-02-04', '2026-02-04');
INSERT INTO public.auction_comments (id, vehicle_id, platform, source_url, posted_at, created_at, comment_type, comment_text) VALUES
  (pg_temp.row_id(11), pg_temp.car(1), 'bat', 'https://bringatrailer.com/listing/a/#comment-1', '2026-03-01', '2026-03-01', 'observation', 'I can ship it, 702-555-0111'),
  (pg_temp.row_id(12), pg_temp.car(5), 'bat', 'https://bringatrailer.com/listing/b/#comment-2', '2026-03-02', '2026-03-02', 'bid', 'bid 702-555-0112'),
  (pg_temp.row_id(13), pg_temp.car(5), 'bat', 'https://bringatrailer.com/listing/b/#comment-3', '2026-03-03', '2026-03-03', 'observation', 'My chassis is 930.770.0113, @bob');
CREATE TEMP TABLE before_rows AS SELECT 'o' AS t, id, to_jsonb(o) AS j FROM public.vehicle_observations o UNION ALL SELECT 'c', id, to_jsonb(c) FROM public.auction_comments c;
CREATE TEMP TABLE before_shape AS
  SELECT 'col' AS k, attrelid::regclass::text || '.' || attname AS n FROM pg_attribute WHERE attrelid IN ('public.observation_properties'::regclass, 'public.vehicles'::regclass, 'public.vehicle_observations'::regclass, 'public.auction_comments'::regclass) AND attnum > 0 AND NOT attisdropped
  UNION ALL SELECT 'trg', tgrelid::regclass::text || '.' || tgname FROM pg_trigger UNION ALL SELECT 'fn', oid::regprocedure::text FROM pg_proc WHERE pronamespace = 'public'::regnamespace
  UNION ALL SELECT 'rel', oid::regclass::text FROM pg_class WHERE relnamespace = 'public'::regnamespace UNION ALL SELECT 'type', property_key FROM public.observation_properties
  UNION ALL SELECT 'cfg', config_value::text FROM public.platform_config UNION ALL SELECT 'rule', category FROM public.schema_proposal_quote_rules UNION ALL SELECT 'prop', id::text FROM public.schema_proposals;

\ir ../migrations/20261230223700_contact_points.sql

SELECT pg_temp.is('two types, taken by the registry''s gate, masked', (SELECT string_agg(concat_ws(' ', p.property_key, p.category, p.namespace, p.cardinality, p.visibility, r.status), ', ' ORDER BY p.property_key)
  FROM public.observation_properties p JOIN public.schema_proposals r ON r.id = p.proposed_by_proposal_id AND r.promoted_to_id = p.id), 'contact_email contact core multi masked approved, contact_phone contact core multi masked approved');

-- 1. The reader of a text.
CREATE TEMP TABLE texts (t text, want text);
INSERT INTO texts VALUES
  ('Call 702-555-0101', '+17025550101'), ('(702) 555-0101', '+17025550101'), ('(702)555-0101', '+17025550101'), ('(702)-555-0101', '+17025550101'), ('call us at 1-702-555-0101.', '+17025550101'),
  ('+1 702 555 0101', '+17025550101'), ('+17025550101', '+17025550101'), ('702*555*0101**Experience', '+17025550101'), (U&'702\2011555\20110101', '+17025550101'), ('702 - 555 -0101 ALL CARS', '+17025550101'),
  ('Text me at 702.555.0101 today', '+17025550101'), ('PHONE:  702 555 0101', '+17025550101'), ('Call 702.555.0101 or 702.555.0102', '+17025550101 +17025550102'),
  ('702-555-0101/702-555-0102', '+17025550101 +17025550102'), ('Methuen MA 01844' || E'\n' || '702-555-0101' || E'\n' || 'BatchID: X', '+17025550101'), ('702-555-0101 and (702) 555-0101', '+17025550101'),
  ('+49 (0) 171 5550101', '+491715550101'), ('+44 20 7946 0958', '+442079460958'), ('Bob.Smith@Example.com', 'bob.smith@example.com'), ('mail bob@example.co.uk, thanks', 'bob@example.co.uk'),
  ('chassis 930.770.0101', NULL), ('930.770.0101', NULL), ('VIN 930 770 0101', NULL), ('305 350 1987', NULL), ('E 320 500 300 500 6000', NULL), ('phone 300 500 6000 7000', NULL),
  ('S 210 1702 555 0101 200', NULL), ('1 702 555 0101', NULL), ('Call 1 702 555 0101', '+17025550101'), ('1(702) 555-0101', '+17025550101'), ('call 1702-555-0101', '+17025550101'),
  ('https://www.flickr.com/photos/somebody/7025550101/', NULL), ('see photos, engine no. 7025550101', NULL), ('Fits $250-350 1965 Ford', NULL), ('https://x.org/d/text-only/7025550101.html', NULL),
  ('ph 7025550101', '+17025550101'), ('call 702.555.0101/702.555.0102', '+17025550101 +17025550102'), ('Phone:' || E'\n' || '7025550101', '+17025550101'),
  ('you can reach me at' || E'\r\n' || '702 555 0101', '+17025550101'), ('no photos' || E'\n' || '7025550101', NULL), ('Call' || E'\n\n' || 'VIN 7025550101', NULL),
  ('911-555-0101', NULL), ('993-555-0101', NULL), ('2.702-555-0101', NULL), ('702-555-01011', NULL), ('702-555-0101-4', NULL), ('?id=702-555-0101', NULL), ('post id: 7025550101', NULL),
  ('Call 7025550101', '+17025550101'), ('call or text 7025550101 ted', '+17025550101'), ('Phone: 7025550101', '+17025550101'), ('call 702-5550101', '+17025550101'), ('CALL US AT 17025550101!', '+17025550101'),
  ('Call 702.555.0101 24/7', '+17025550101'), ('Call 7025550101 24/7', '+17025550101'), ('call 702-555-0101 9 to 5', '+17025550101'), ('call 70255501012', NULL), ('stock 7025550101', NULL),
  ('702-555' || E'\n' || '0101', NULL), ('A' || E'\n' || 'B 702-555-0101' || E'\n' || 'C bob@example.com' || E'\n' || 'D', '+17025550101 bob@example.com'),
  ('photo@2x.png', NULL), ('thanks @bob', NULL), ('$25,000', NULL), ('', NULL), (NULL, NULL);
SELECT pg_temp.is(format('in the text %L', t), (SELECT string_agg(k.value, ' ' ORDER BY k.value) FROM public.contact_points_in(t) k), want) FROM texts;
SELECT pg_temp.is('as it was written', (SELECT string_agg(as_written, ' ' ORDER BY as_written) FROM public.contact_points_in('Call (702) 555-0101 or Bob@Example.com')), '(702) 555-0101 Bob@Example.com');

-- 2. A page anyone can open.
SELECT pg_temp.ok(format('page %L', u), public.is_public_page(u) = want) FROM (VALUES ('https://reno.craigslist.org/cto/1.html', true), ('http://example.com', true), ('https://bringatrailer.com/listing/a/#comment-1', true),
  ('https://nuke.ag/vehicle/1', false), ('https://www.nuke.ag/vehicle/1', false), ('https://abc.supabase.co/storage/v1/object/public/x.pdf', false), ('mailto:pat@example.com', false), ('file:///tmp/x', false),
  ('https://localhost/x', false), ('https://mail.google.com/mail/u/0/#inbox/1', false), ('https://drive.google.com/file/d/1', false), ('https://www.facebook.com/groups/1/posts/2', false),
  ('https://www.facebook.com/marketplace/item/1', true), ('https://facebook.com/messages/t/1', false), ('', false), (NULL, false), ('https://notnuke.agency.com/x', true)) x (u, want);

-- 3. A new ad or comment lands with its contact points; what a user gives us does not.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text, structured_data) VALUES
  (pg_temp.row_id(20), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/20.html', '2026-04-01', 'Call 702-555-0120, again 702 555 0120, pat@example.com', '{}'),
  (pg_temp.row_id(21), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), NULL, '2026-04-01', 'no page 702-555-0121', '{}'),
  (pg_temp.row_id(22), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://abc.supabase.co/storage/v1/object/x.html', '2026-04-01', 'our own storage 702-555-0122', '{}'),
  (pg_temp.row_id(23), pg_temp.car(3), 'listing', pg_temp.src('user-submission'), 'https://reno.craigslist.org/cto/23.html', '2026-04-01', 'given by a user 702-555-0123', '{}'),
  (pg_temp.row_id(24), pg_temp.car(3), 'listing', pg_temp.src('shop-papers'), 'https://example.com/24', '2026-04-01', 'a paper 702-555-0124', '{}'),
  (pg_temp.row_id(25), pg_temp.car(3), 'listing', pg_temp.src('nuke-notes'), 'https://example.com/25', '2026-04-01', 'a note 702-555-0125', '{}'),
  (pg_temp.row_id(26), pg_temp.car(3), 'listing', pg_temp.src('chat-agent'), 'https://example.com/26', '2026-04-01', 'an agent 702-555-0126', '{}'),
  (pg_temp.row_id(27), pg_temp.car(3), 'work_record', pg_temp.src('craigslist'), 'https://example.com/27', '2026-04-01', 'not a listing 702-555-0127', '{}'),
  (pg_temp.row_id(28), NULL, 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/28.html', '2026-04-01', 'no car yet 702-555-0128', '{}'),
  (pg_temp.row_id(29), pg_temp.car(99), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/29.html', '2026-04-01', 'its car is not in the table 702-555-0129', '{}'),
  (pg_temp.row_id(30), pg_temp.car(4), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/30.html', '2026-04-01', 'nothing here', '{"title": "Chevelle call 702-555-0130"}'),
  (pg_temp.row_id(31), pg_temp.car(4), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/31.html', '2026-04-01', 'also here 702-555-0131', '{"title": "Chevelle 702-555-0131"}');
INSERT INTO public.auction_comments (id, vehicle_id, platform, source_url, posted_at, comment_type, comment_text) VALUES
  (pg_temp.row_id(40), pg_temp.car(5), 'sbx_cars', 'https://sbxcars.com/listing/1', '2026-04-02', 'question', 'write me: kim@example.com'),
  (pg_temp.row_id(41), pg_temp.car(5), 'bat', 'https://bringatrailer.com/listing/b/#comment-41', '2026-04-02', 'bid', '702-555-0141'),
  (pg_temp.row_id(42), pg_temp.car(5), 'nobody', 'https://example.com/42', '2026-04-02', 'observation', 'a platform we do not list 702-555-0142'),
  (pg_temp.row_id(43), pg_temp.car(5), 'bat', NULL, '2026-04-02', 'observation', 'no page 702-555-0143');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text, submitted_by_user_id, observer_raw, is_superseded) VALUES
  (pg_temp.row_id(32), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/32.html', '2026-04-01', 'filed by a signed-in user 702-555-0132', 'eeeeeeee-0000-4000-8000-000000000001', NULL, false),
  (pg_temp.row_id(33), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/33.html', '2026-04-01', 'through the connector 702-555-0133', NULL, '{"via": "mcp-connector", "user_id": "eeeeeeee-0000-4000-8000-000000000001"}', false),
  (pg_temp.row_id(34), pg_temp.car(3), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/34.html', '2026-04-01', 'already replaced 702-555-0134', NULL, '{"via": "poller"}', true);
-- As redact_ebay_deleted_member leaves it: the text is cleaned and marked, the title is not.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text, structured_data) VALUES
  (pg_temp.row_id(36), pg_temp.car(3), 'listing', pg_temp.src('ebay_motors'), 'https://www.ebay.com/itm/36', '2026-04-01', 'call 702-555-0136', '{"title": "Chevelle 702-555-0136"}');
SELECT pg_temp.is('an eBay ad', pg_temp.points(36), 'phone +17025550136 content_text car 3');
UPDATE public.vehicle_observations SET content_text = 'call [phone removed]', extraction_metadata = '{"privacy_redactions": [{"reason": "ebay_marketplace_account_deletion", "at": "2026-04-02"}]}' WHERE id = pg_temp.row_id(36);
SELECT pg_temp.is('an account eBay asked to erase leaves none, though its title still holds one', concat(pg_temp.points(36), ' ', (SELECT count(*) FROM public.contact_withheld_rows WHERE row_id = pg_temp.row_id(36))), ' 1');
SELECT pg_temp.is('an ad: each value once, typed, with its car', pg_temp.points(20), 'phone +17025550120 content_text car 3, email pat@example.com content_text car 3');
SELECT pg_temp.ok('its source, page and time', (SELECT bool_and(c.source_id = pg_temp.src('craigslist') AND c.source_url = 'https://reno.craigslist.org/cto/20.html' AND c.seen_at = '2026-04-01') FROM public.contact_points c WHERE c.observation_id = pg_temp.row_id(20)));
SELECT pg_temp.is(what, pg_temp.points(n), NULL) FROM (VALUES (21, 'without a page there is no row'), (22, 'our own storage is not a public page'), (23, 'what a user gives us is not a public contact'),
  (24, 'nor a paper'), (25, 'nor our own note'), (26, 'nor what an agent says'), (27, 'nor a row that is not a listing'), (32, 'nor a row that carries a user''s key'), (33, 'nor one the connector filed for a user'), (34, 'a superseded row holds none'), (41, 'a bid is not read'), (42, 'a platform without a source has no row'), (43, 'a comment without a page has no row')) x (n, what);
SELECT pg_temp.is('an ad without a car keeps its page', pg_temp.points(28), 'phone +17025550128 content_text no car');
SELECT pg_temp.is('an ad whose car is gone lands without one', pg_temp.points(29), 'phone +17025550129 content_text no car');
SELECT pg_temp.is('a number that stands only in a label', pg_temp.points(30), 'phone +17025550130 label car 4');
SELECT pg_temp.is('in both, the text is cited', pg_temp.points(31), 'phone +17025550131 content_text car 4');
SELECT pg_temp.is('a comment, its platform spelled the other way', pg_temp.points(40), 'email kim@example.com comment_text car 5');

-- 4. A contact point follows its row.
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(5) WHERE id = pg_temp.row_id(20);
SELECT pg_temp.is('a car is merged', pg_temp.points(20), 'phone +17025550120 content_text car 5, email pat@example.com content_text car 5');
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(5) WHERE id = pg_temp.row_id(28);
SELECT pg_temp.is('an ad gets its car', pg_temp.points(28), 'phone +17025550128 content_text car 5');
ALTER FUNCTION public.contact_points_in(text) RENAME TO contact_points_in_away;
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(4) WHERE id = pg_temp.row_id(28);
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(98) WHERE id = pg_temp.row_id(29);
SELECT pg_temp.is('a row that only changes cars is not read again: what was read goes along', concat_ws(' | ', pg_temp.points(28), pg_temp.points(29)), 'phone +17025550128 content_text car 4 | phone +17025550129 content_text no car');
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(5) WHERE id = pg_temp.row_id(28);
ALTER FUNCTION public.contact_points_in_away(text) RENAME TO contact_points_in;
CREATE TEMP TABLE kept AS SELECT id, value FROM public.contact_points WHERE observation_id = pg_temp.row_id(20);
UPDATE public.vehicle_observations SET content_text = 'Call 702-555-0199, pat@example.com' WHERE id = pg_temp.row_id(20);
SELECT pg_temp.is('the text is corrected', pg_temp.points(20), 'phone +17025550199 content_text car 5, email pat@example.com content_text car 5');
SELECT pg_temp.ok('what still stands keeps its row', EXISTS (SELECT 1 FROM kept k JOIN public.contact_points c USING (id, value) WHERE k.value = 'pat@example.com'));
UPDATE public.vehicle_observations SET content_text = '[removed]', structured_data = '{}' WHERE id IN (pg_temp.row_id(20), pg_temp.row_id(30), pg_temp.row_id(31));
SELECT pg_temp.is('a text that is erased takes its contact points with it', concat(pg_temp.points(20), pg_temp.points(30), pg_temp.points(31)), '');
-- As reattribute_observation does it: the row is copied to the right car, then the old one is superseded where it stands.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text)
SELECT pg_temp.row_id(35), pg_temp.car(4), kind, source_id, source_url, observed_at, content_text FROM public.vehicle_observations WHERE id = pg_temp.row_id(28);
UPDATE public.vehicle_observations SET is_superseded = true WHERE id = pg_temp.row_id(28);
SELECT pg_temp.is('an ad filed on the wrong car is corrected: the number leaves that car', concat(pg_temp.points(28), ' > ', pg_temp.points(35)), ' > phone +17025550128 content_text car 4');
UPDATE public.vehicle_observations SET is_superseded = false WHERE id = pg_temp.row_id(28);
SELECT pg_temp.is('and comes back with it', pg_temp.points(28), 'phone +17025550128 content_text car 5');
UPDATE public.vehicle_observations SET submitted_by_user_id = 'eeeeeeee-0000-4000-8000-000000000001' WHERE id = pg_temp.row_id(35);
SELECT pg_temp.is('a user''s key set later takes it out', pg_temp.points(35), NULL);
UPDATE public.vehicle_observations SET kind = 'work_record' WHERE id = pg_temp.row_id(28);
SELECT pg_temp.is('a row that is no longer a listing has none', pg_temp.points(28), NULL);
UPDATE public.vehicle_observations SET source_url = 'https://reno.craigslist.org/cto/29b.html' WHERE id = pg_temp.row_id(29);
SELECT pg_temp.is('its page moves', (SELECT source_url FROM public.contact_points WHERE observation_id = pg_temp.row_id(29)), 'https://reno.craigslist.org/cto/29b.html');
UPDATE public.auction_comments SET comment_text = 'write me' WHERE id = pg_temp.row_id(40);
SELECT pg_temp.is('a comment is corrected', pg_temp.points(40), NULL);
UPDATE public.auction_comments SET comment_text = 'call 702-555-0140' WHERE id = pg_temp.row_id(40);
UPDATE public.auction_comments SET vehicle_id = pg_temp.car(4) WHERE id = pg_temp.row_id(40);
SELECT pg_temp.is('and its car is merged', pg_temp.points(40), 'phone +17025550140 comment_text car 4');

-- 4b. An ad kept on the car's own row. Cars 10 to 14: the page's own car; a car someone's account stands on; words a user or a model wrote; another page; a car merged away.
INSERT INTO public.vehicles (id, listing_url, discovery_url, description, description_source, uploaded_by, merged_into_vehicle_id) VALUES
  (pg_temp.car(10), 'https://classiccars.com/listings/view/21', NULL, 'Dealer 702-555-0121', 'source_imported', NULL, NULL),
  (pg_temp.car(11), 'https://classiccars.com/listings/view/22', NULL, 'mine, 702-555-0122', NULL, 'eeeeeeee-0000-4000-8000-000000000001', NULL),
  (pg_temp.car(12), 'https://classiccars.com/listings/view/23', NULL, 'call 702-555-0123', 'user_input', NULL, NULL),
  (pg_temp.car(13), 'https://classiccars.com/listings/view/other', NULL, 'call 702-555-0124', NULL, NULL, NULL),
  (pg_temp.car(14), NULL, 'https://classiccars.com/listings/view/25', 'call 702-555-0125', NULL, NULL, pg_temp.car(13));
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at)
SELECT pg_temp.row_id(n + 100), pg_temp.car(c), 'listing', pg_temp.src('classiccars-com'), 'https://classiccars.com/listings/view/' || n, '2026-04-03' FROM (VALUES (21, 10), (22, 11), (23, 12), (24, 13), (25, 13)) x (n, c);
SELECT pg_temp.is('the page''s own car: cited to its listing row', pg_temp.points(121), 'phone +17025550121 description car 10');
SELECT pg_temp.is(what, pg_temp.points(n), NULL) FROM (VALUES (122, 'a car someone''s account stands on is not read'), (123, 'nor words a user or a model wrote'), (124, 'nor a description of another page')) x (n, what);
SELECT pg_temp.is('the words of a car merged away stay with its page', pg_temp.points(125), 'phone +17025550125 description car 13');
INSERT INTO public.vehicles (id, listing_url, bat_auction_url, description) VALUES (pg_temp.car(17), 'https://classiccars.com/listings/view/40', 'https://bringatrailer.com/listing/two-sites/', 'Dealer 702-555-0141'),
  (pg_temp.car(18), 'https://www.classiccars.com/listings/view/41', 'https://classiccars.com/listings/view/41', 'Dealer 702-555-0142'), (pg_temp.car(19), 'https://reno.craigslist.org/cto/42.html', NULL, 'my friend has one, 702-555-0143');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at)
SELECT pg_temp.row_id(n + 100), pg_temp.car(c), 'listing', pg_temp.src(s), u, '2026-04-03' FROM (VALUES (40, 17, 'classiccars-com', 'https://classiccars.com/listings/view/40'), (41, 17, 'bat', 'https://bringatrailer.com/listing/two-sites/'),
  (42, 18, 'classiccars-com', 'https://classiccars.com/listings/view/41'), (43, 19, 'craigslist', 'https://reno.craigslist.org/cto/42.html')) x (n, c, s, u);
SELECT pg_temp.is('a car with pages on two sites: nothing says whose words they are, so neither page is cited', concat(pg_temp.points(140), pg_temp.points(141)), '');
SELECT pg_temp.is('two addresses on one site are one page''s words', pg_temp.points(142), 'phone +17025550142 description car 18');
CREATE FUNCTION pg_temp.car_says(p_set text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE format('UPDATE public.vehicles SET %s WHERE id = pg_temp.car(18)', p_set);
  RETURN coalesce(pg_temp.points(142), 'nothing');
END $$;
SELECT pg_temp.is(c || ' puts an account on the car and takes it off again', concat_ws(', then ', pg_temp.car_says(c || ' = ''eeeeeeee-0000-4000-8000-000000000001'''), pg_temp.car_says(c || ' = NULL')),
  'nothing, then phone +17025550142 description car 18') FROM unnest(ARRAY['user_id', 'owner_id', 'uploaded_by', 'created_by_user_id']) c;
SELECT pg_temp.is('the car leaves its page and gets it back in ' || c, concat_ws(', then ', pg_temp.car_says('listing_url = NULL, discovery_url = NULL, platform_url = NULL, bat_auction_url = NULL'),
  pg_temp.car_says(c || ' = ''https://classiccars.com/listings/view/41''')), 'nothing, then phone +17025550142 description car 18') FROM unnest(ARRAY['listing_url', 'discovery_url', 'platform_url', 'bat_auction_url']) c;
SELECT pg_temp.is('the words turn out to be a person''s, then the page''s', concat_ws(', then ', pg_temp.car_says('description_source = ''user_input'''), pg_temp.car_says('description_source = ''source_imported''')),
  'nothing, then phone +17025550142 description car 18');
SELECT pg_temp.is('until someone files the car, its words are the ad''s', pg_temp.points(143), 'phone +17025550143 description car 19');
INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, notes) VALUES ('eeeeeeee-0000-4000-8000-000000000001', pg_temp.car(19), 'my friend has one, 702-555-0143');
SELECT pg_temp.is('a signed-in person filed it: the words can be theirs, and are taken out', pg_temp.points(143), NULL);
UPDATE public.vehicles SET description = 'my friend has one, 702-555-0144' WHERE id = pg_temp.car(19);
SELECT pg_temp.is('and stay out', concat(pg_temp.points(143), public.contact_points_land('vehicle_observations', ARRAY[pg_temp.row_id(143)])), '0');
DELETE FROM public.vehicle_observations WHERE id IN (SELECT pg_temp.row_id(n) FROM generate_series(140, 143) n);
DELETE FROM public.user_vehicle_discoveries; DELETE FROM public.vehicles WHERE id IN (pg_temp.car(17), pg_temp.car(18), pg_temp.car(19));
-- As merge_into_primary does it: the listing row moves first, then the emptied car is marked.
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(13) WHERE id = pg_temp.row_id(121);
UPDATE public.vehicles SET merged_into_vehicle_id = pg_temp.car(13) WHERE id = pg_temp.car(10);
SELECT pg_temp.is('a car merged now, too', pg_temp.points(121), 'phone +17025550121 description car 13');
UPDATE public.vehicles SET merged_into_vehicle_id = NULL WHERE id = pg_temp.car(10);
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(10) WHERE id = pg_temp.row_id(121);
UPDATE public.vehicles SET description = 'Dealer 702-555-0126' WHERE id = pg_temp.car(10);
SELECT pg_temp.is('the description is corrected', pg_temp.points(121), 'phone +17025550126 description car 10');
UPDATE public.vehicles SET description = NULL WHERE id = pg_temp.car(10);
SELECT pg_temp.is('and erased', pg_temp.points(121), NULL);
UPDATE public.vehicles SET description = 'Dealer 702-555-0127' WHERE id = pg_temp.car(10);
UPDATE public.vehicles SET description = 'mine now, 702-555-0128', user_id = 'eeeeeeee-0000-4000-8000-000000000001' WHERE id = pg_temp.car(10);
SELECT pg_temp.is('a person takes the car and writes: theirs, not a public contact', pg_temp.points(121), NULL);
ALTER FUNCTION public.contact_points_land(text, uuid[]) RENAME TO contact_points_land_away;
SET client_min_messages = error;
UPDATE public.vehicles SET description = 'call 702-555-0129' WHERE id = pg_temp.car(13);
RESET client_min_messages;
ALTER FUNCTION public.contact_points_land_away(text, uuid[]) RENAME TO contact_points_land;
SELECT pg_temp.is('and saving a car never fails', (SELECT description FROM public.vehicles WHERE id = pg_temp.car(13)), 'call 702-555-0129');
DELETE FROM public.vehicle_observations WHERE id IN (pg_temp.row_id(121), pg_temp.row_id(122), pg_temp.row_id(123), pg_temp.row_id(124), pg_temp.row_id(125));
UPDATE public.vehicles SET merged_into_vehicle_id = NULL WHERE id = pg_temp.car(14);
DELETE FROM public.vehicles WHERE id IN (SELECT pg_temp.car(n) FROM generate_series(10, 14) n);

-- 4c. A page that landed again and again: the words kept on the car are filed once, on one landing. Landings 133 to 135 also print a number of their own.
CREATE FUNCTION pg_temp.landings_with(p text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(n || ' car ' || (SELECT k FROM generate_series(1, 20) k WHERE pg_temp.car(k) = c.vehicle_id), ', ' ORDER BY n) FROM generate_series(131, 135) n JOIN public.contact_points c ON c.observation_id = pg_temp.row_id(n) WHERE c.value = p $$;
INSERT INTO public.vehicles (id, listing_url, bat_auction_url, description) VALUES (pg_temp.car(15), 'https://classiccars.com/listings/view/30', 'https://classiccars.com/listings/view/30', 'Dealer 702-555-0161'), (pg_temp.car(16), NULL, NULL, NULL);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, ingested_at, content_text)
SELECT pg_temp.row_id(n), pg_temp.car(15), 'listing', pg_temp.src('classiccars-com'), 'https://classiccars.com/listings/view/30', '2026-04-05', now() + n * interval '1 ms', CASE WHEN n > 132 THEN 'seen again, 702-555-0162' END FROM generate_series(131, 135) n;
SELECT pg_temp.is('landed five times, the car''s words are filed once', pg_temp.landings_with('+17025550161'), '131 car 15');
SELECT pg_temp.is('and each landing''s own words with it', pg_temp.landings_with('+17025550162'), '133 car 15, 134 car 15, 135 car 15');
UPDATE public.vehicle_observations SET is_superseded = true WHERE id = pg_temp.row_id(131);
SELECT pg_temp.ok('the landing that held them is superseded: one other holds them', pg_temp.landings_with('+17025550161') ~ '^13[2-5] car 15$');
UPDATE public.vehicle_observations SET is_superseded = false WHERE id = pg_temp.row_id(131);
SELECT pg_temp.ok('it comes back, and does not hold them too', pg_temp.landings_with('+17025550161') ~ '^13[2-5] car 15$');
CREATE TEMP TABLE held AS SELECT pg_temp.landings_with('+17025550161') AS by, array_agg(pg_temp.row_id(n)) AS ids FROM generate_series(131, 135) n;
SELECT pg_temp.is('all five read again: nothing moves', (SELECT public.contact_points_land('vehicle_observations', h.ids || NULL::uuid) || ' ' || (pg_temp.landings_with('+17025550161') = h.by) FROM held h), '0 true');
SELECT pg_temp.is('those that do not hold them read again: nothing moves', (SELECT public.contact_points_land('vehicle_observations', ARRAY[pg_temp.row_id(131)]) || ' ' || (pg_temp.landings_with('+17025550161') = h.by) FROM held h), '0 true');
DELETE FROM public.contact_points WHERE value = '+17025550162';
UPDATE public.vehicles SET description = 'Dealer 702-555-0163' WHERE id = pg_temp.car(15);
SELECT pg_temp.is('saving the car reads the landing that holds them again', concat(pg_temp.landings_with('+17025550161'), (SELECT pg_temp.landings_with('+17025550163') = h.by FROM held h)), 't');
SELECT pg_temp.ok('and not every landing of the page', (SELECT count(*) < 2 FROM public.contact_points WHERE value = '+17025550162'));
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(16) WHERE id = (SELECT observation_id FROM public.contact_points WHERE value = '+17025550163');
SELECT pg_temp.ok('the landing that held them goes to another car: one that stayed holds them', pg_temp.landings_with('+17025550163') ~ '^13[1-5] car 15$');
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(16) WHERE vehicle_id = pg_temp.car(15);
UPDATE public.vehicles SET merged_into_vehicle_id = pg_temp.car(16) WHERE id = pg_temp.car(15);
SELECT pg_temp.ok('the car is merged: one landing holds them there', pg_temp.landings_with('+17025550163') ~ '^13[1-5] car 16$');
UPDATE public.vehicles SET merged_into_vehicle_id = NULL WHERE id = pg_temp.car(15);
SELECT pg_temp.is('taken apart again, they are not that car''s words', pg_temp.landings_with('+17025550163'), NULL);
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.car(15) WHERE vehicle_id = pg_temp.car(16);
SELECT pg_temp.ok('and are filed once where they belong', pg_temp.landings_with('+17025550163') ~ '^13[1-5] car 15$');
DELETE FROM public.vehicle_observations WHERE vehicle_id = pg_temp.car(15);
DELETE FROM public.vehicles WHERE id IN (pg_temp.car(15), pg_temp.car(16));

-- 5. A writer never fails.
ALTER FUNCTION public.contact_points_in(text) RENAME TO contact_points_in_away;
SET client_min_messages = error;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text) VALUES (pg_temp.row_id(50), pg_temp.car(5), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/50.html', '2026-04-04', '702-555-0150');
INSERT INTO public.auction_comments (id, vehicle_id, platform, source_url, comment_type, comment_text) VALUES (pg_temp.row_id(51), pg_temp.car(5), 'bat', 'https://bringatrailer.com/listing/b/#comment-51', 'question', '702-555-0151');
RESET client_min_messages;
ALTER FUNCTION public.contact_points_in_away(text) RENAME TO contact_points_in;
SELECT pg_temp.is('both rows landed while the reader was broken', (SELECT count(*)::text FROM public.vehicle_observations WHERE id = pg_temp.row_id(50)) || (SELECT count(*)::text FROM public.auction_comments WHERE id = pg_temp.row_id(51)), '11');
SELECT pg_temp.is('without contact points', concat(pg_temp.points(50), pg_temp.points(51)), '');

-- 6. The fill reads what was there before, ads first, and ends.
CREATE FUNCTION pg_temp.left_to_read() RETURNS text LANGUAGE plpgsql AS $$ DECLARE a bigint; b bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'ads-and-comments-read-for-contacts') INTO a, b; RETURN a || ' of ' || b; END $$;
-- The job's command, sent as one string the way pg_cron sends it.
\set run_job 'SELECT command FROM cron.job WHERE jobname = ''contact-points-fill'''
ANALYZE public.vehicles;
SELECT pg_temp.is('nothing of the earlier rows is read by the migration itself', concat(pg_temp.points(1), pg_temp.points(2), pg_temp.points(4), pg_temp.points(6), pg_temp.points(11)), '');
SELECT pg_temp.is('both tables are still to read', pg_temp.left_to_read(), '2 of 2');
INSERT INTO public.closing_now VALUES (true);
:run_job \gexec
RESET client_min_messages; RESET lock_timeout;
SELECT pg_temp.ok('while auctions close the job stands still', (SELECT sum(read_n) = 0 FROM public.contact_points_fill));
DELETE FROM public.closing_now;
-- Many ads landed in one statement, so at one moment: a batch of nine ends among them.
SELECT pg_temp.is('nine ads', public.contact_points_fill_tick('vehicle_observations', 0, 9)::text, '{"done": false, "read": 9, "found": 1, "relation": "vehicle_observations"}');
SELECT pg_temp.ok('the newest first, those of one moment by id', (SELECT (f.landed_before, f.after_id) = (x.ingested_at, x.id) AND x.same > 1 FROM public.contact_points_fill f,
  (SELECT o.ingested_at, o.id, (SELECT count(*) FROM public.vehicle_observations n WHERE n.ingested_at = o.ingested_at AND n.id > o.id) AS same FROM public.vehicle_observations o WHERE o.kind = 'listing' ORDER BY o.ingested_at DESC, o.id OFFSET 8 LIMIT 1) x
  WHERE f.relation = 'vehicle_observations'));
SELECT pg_temp.is('one that a trigger could not read is among them, the old ones wait', concat_ws(' | ', pg_temp.points(50), pg_temp.points(1), pg_temp.points(2), pg_temp.points(11)), 'phone +17025550150 content_text car 5');
SELECT pg_temp.is('the comments are another count', public.contact_points_fill_tick('auction_comments', 0, 2) ->> 'read', '2');
SELECT pg_temp.ok('every minute until both are read', (SELECT schedule = '* * * * *' FROM cron.job WHERE jobname = 'contact-points-fill'));
CREATE TEMP TABLE walk AS SELECT clock_timestamp() AS began;
:run_job \gexec
RESET client_min_messages; RESET lock_timeout;
SELECT pg_temp.is('the first ad', pg_temp.points(1), 'phone +17025550101 content_text car 1, email pat@example.com content_text car 1');
SELECT pg_temp.is('the second: the same number, another car', pg_temp.points(2), 'phone +17025550101 content_text car 2');
SELECT pg_temp.is('a post id, a listed label, words kept on the car', concat_ws(' | ', pg_temp.points(3), pg_temp.points(4), pg_temp.points(6)), 'phone +17025550104 label car 4 | phone +17025550106 description car 6');
SELECT pg_temp.is('the comments, not the bid nor the chassis', concat_ws(' | ', pg_temp.points(11), pg_temp.points(12), pg_temp.points(13), pg_temp.points(51)), 'phone +17025550111 comment_text car 1 | phone +17025550151 comment_text car 5');
SELECT pg_temp.is('every row once', (SELECT string_agg(relation || ' ' || read_n, ', ' ORDER BY relation) FROM public.contact_points_fill),
  format('auction_comments %s, vehicle_observations %s', (SELECT count(*) FROM public.auction_comments), (SELECT count(*) FROM public.vehicle_observations WHERE kind = 'listing')));
SELECT pg_temp.is('nothing is left', pg_temp.left_to_read(), '0 of 2');
SELECT pg_temp.is('and the job goes to one run every ten minutes', (SELECT string_agg(schedule || ' ' || (command ~ 'auction_close_yield')::text, ',') FROM cron.job WHERE jobname = 'contact-points-fill'), '*/10 * * * * true');
-- What landed a while ago is not read again; what landed since is, and with it what a trigger could not read.
UPDATE public.vehicle_observations SET ingested_at = now() - interval '3 hours' WHERE kind = 'listing' AND ingested_at > now() - interval '1 hour';
UPDATE public.auction_comments SET created_at = now() - interval '3 hours' WHERE created_at > now() - interval '1 hour';
CREATE TEMP TABLE read_before AS SELECT relation, read_n, done_at FROM public.contact_points_fill;
ALTER FUNCTION public.contact_points_in(text) RENAME TO contact_points_in_away;
SET client_min_messages = error;
UPDATE public.vehicles SET listing_url = 'https://classiccars.com/listings/view/54', description = 'call 702-555-0154' WHERE id = pg_temp.car(3);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, content_text) VALUES (pg_temp.row_id(52), pg_temp.car(5), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/52.html', '702-555-0152'),
  (pg_temp.row_id(54), pg_temp.car(3), 'listing', pg_temp.src('classiccars-com'), 'https://classiccars.com/listings/view/54', NULL);
INSERT INTO public.auction_comments (id, vehicle_id, platform, source_url, comment_type, comment_text) VALUES (pg_temp.row_id(53), pg_temp.car(5), 'bat', 'https://bringatrailer.com/listing/b/#comment-53', 'question', '702-555-0153');
RESET client_min_messages;
ALTER FUNCTION public.contact_points_in_away(text) RENAME TO contact_points_in;
SELECT pg_temp.is('a trigger that failed left nothing', concat(pg_temp.points(52), pg_temp.points(53), pg_temp.points(54)), '');
:run_job \gexec
RESET client_min_messages; RESET lock_timeout;
SELECT pg_temp.is('the next run reads them', concat_ws(' | ', pg_temp.points(52), pg_temp.points(53), pg_temp.points(54)), 'phone +17025550152 content_text car 5 | phone +17025550153 comment_text car 5 | phone +17025550154 description car 3');
SELECT pg_temp.is('and only what landed since', (SELECT string_agg(f.relation || ' ' || f.read_n - b.read_n, ', ' ORDER BY f.relation) FROM public.contact_points_fill f JOIN read_before b USING (relation)), 'auction_comments 1, vehicle_observations 2');
SELECT pg_temp.ok('the first pass keeps its date, and the next begins at the top', (SELECT bool_and(f.done_at = b.done_at AND f.landed_before = 'infinity' AND f.after_id IS NULL AND f.down_to > (SELECT began FROM walk) - interval '11 minutes' AND f.down_to < now() - interval '9 minutes')
  FROM public.contact_points_fill f JOIN read_before b USING (relation)));
CREATE TEMP TABLE touched AS SELECT relation, touched_at FROM public.contact_points_fill;
ALTER TABLE public.contact_points_fill ADD CONSTRAINT comments_fail CHECK (relation <> 'auction_comments') NOT VALID;
\set ON_ERROR_STOP off
:run_job \gexec
\set ON_ERROR_STOP on
RESET client_min_messages; RESET lock_timeout;
ALTER TABLE public.contact_points_fill DROP CONSTRAINT comments_fail;
SELECT pg_temp.is('when the call for one table fails, the other keeps its work', (SELECT string_agg(f.relation || ' ' || (f.touched_at > t.touched_at), ', ' ORDER BY f.relation) FROM public.contact_points_fill f JOIN touched t USING (relation)), 'auction_comments false, vehicle_observations true');
SELECT pg_temp.ok('the job is registered with a budget and yields to closes', (SELECT max_runs_per_hour = 60 AND max_daily_db_share = 0.16 AND budget_basis ~ '1,000 listings' FROM public.job_registry WHERE jobname = 'contact-points-fill')
  AND (SELECT config_value -> 'jobs' = '["vehicle-parse-repair", "contact-points-fill"]' FROM public.platform_config));

-- 7. The label. Car 1's number also stands on car 2, on a private car (7), a deleted one (8) and the person's public car (9).
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text) VALUES
  (pg_temp.row_id(60), pg_temp.car(7), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/60.html', '2026-05-01', '702-555-0101'), (pg_temp.row_id(61), pg_temp.car(8), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/61.html', '2026-05-01', '702-555-0101'),
  (pg_temp.row_id(62), pg_temp.car(9), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/62.html', '2026-05-01', '702-555-0101'),
  (pg_temp.row_id(63), pg_temp.car(1), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/1b.html', '2026-05-02', 'Price drop! 702-555-0101');
\set person '''eeeeeeee-0000-4000-8000-000000000001'''
\set stranger '''eeeeeeee-0000-4000-8000-000000000002'''
\set read1 '$q$SELECT string_agg(concat_ws(\' \', type, value, visibility, source, source_url, pages, cars, array_length(also_on, 1)), \' | \' ORDER BY type, cars DESC, source_url) FROM public.vehicle_contact_points(\'10000000-0000-4000-8000-000000000001\')$q$'
\set rows_seen '$q$SELECT count(*) || \' \' || count(DISTINCT value) FROM public.contact_points$q$'
SELECT pg_temp.is(who || ': masked, with the page, the pages and the cars', pg_temp.as_role(who, u, :read1),
  'contact_email **** masked Craigslist https://reno.craigslist.org/cto/1.html 1 1 | contact_phone **** masked Craigslist https://reno.craigslist.org/cto/1b.html 2 3 2 | contact_phone **** masked Bring a Trailer https://bringatrailer.com/listing/a/#comment-1 1 1')
  FROM (VALUES ('anon', NULL::uuid), ('authenticated', :stranger::uuid)) x (who, u);
INSERT INTO public.vehicles (id, listing_kind) VALUES (pg_temp.car(21), 'non_vehicle_item');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text) VALUES (pg_temp.row_id(66), pg_temp.car(21), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/pts/66.html', '2026-05-01', 'wheels, 702-555-0101');
SELECT pg_temp.is('a listing of parts under the same number is not one of the cars', pg_temp.as_role('anon', NULL, format('SELECT max(cars) || %L || bool_or(%L = ANY (also_on)) FROM public.vehicle_contact_points(%L)', ' ', pg_temp.car(21), pg_temp.car(1))), '3 false');
INSERT INTO public.vehicles (id, merged_into_vehicle_id, is_public) VALUES (pg_temp.car(22), pg_temp.car(4), true), (pg_temp.car(23), pg_temp.car(4), false), (pg_temp.car(24), pg_temp.car(2), true);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text) VALUES (pg_temp.row_id(67), pg_temp.car(22), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/67', '2026-05-01', 'left behind by a merge, 702-555-0167'),
  (pg_temp.row_id(68), pg_temp.car(23), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/68', '2026-05-01', 'on a private twin, 702-555-0168'), (pg_temp.row_id(69), pg_temp.car(4), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/69', '2026-05-02', 'here too, 702-555-0167'), (pg_temp.row_id(70), pg_temp.car(24), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/70', '2026-05-01', 'and on a car merged into car 2, 702-555-0167');
SELECT pg_temp.is('what a merge left on the emptied car shows on the one it went into; a merged car counts as the one it went into', pg_temp.as_role('anon', NULL, format('SELECT string_agg(concat_ws(%L, source_url, pages, cars, array_length(also_on, 1)), %L) FROM public.vehicle_contact_points(%L) WHERE source_url ~ %L', ' ', ' | ', pg_temp.car(4), 'example.com')), 'https://example.com/69 2 2 1');
SELECT pg_temp.is(who || ' has no way into the table', pg_temp.as_role(who, u, :rows_seen), '42501') FROM (VALUES ('anon', NULL::uuid), ('authenticated', :stranger::uuid), ('authenticated', :person::uuid)) x (who, u);
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, source_id, source_url, observed_at, content_text) VALUES
  (pg_temp.row_id(64), pg_temp.car(3), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/d/call-702-555-0164/64.html', '2026-05-03', '702-555-0164, lee@example.com'), (pg_temp.row_id(65), pg_temp.car(3), 'listing', pg_temp.src('sbx-cars'), 'https://example.com/?m=Kay%40example.com', '2026-05-03', 'kay@example.com');
\set pages3 '$q$SELECT string_agg(concat_ws(\' \', type, value, coalesce(source_url, \'no page\')), \' | \' ORDER BY type, source_url) FROM public.vehicle_contact_points(\'30000000-0000-4000-8000-000000000003\') WHERE source = \'SBX Cars\'$q$'
SELECT pg_temp.is('a page whose address spells the value is not named while it is masked', pg_temp.as_role('anon', NULL, :pages3),
  'contact_email **** https://example.com/d/call-702-555-0164/64.html | contact_email **** no page | contact_phone **** no page');
SELECT pg_temp.is('nothing on a private or a deleted car', pg_temp.as_role('anon', NULL, format('SELECT count(*) FROM (SELECT * FROM public.vehicle_contact_points(%L) UNION ALL SELECT * FROM public.vehicle_contact_points(%L)) x', pg_temp.car(7), pg_temp.car(8))), '0');
SELECT pg_temp.is('the person whose car it is reads it whole', pg_temp.as_role('authenticated', :person, format('SELECT string_agg(value || cars, %L) FROM public.vehicle_contact_points(%L)', ',', pg_temp.car(7))), '+170255501013');
SELECT pg_temp.is('no value reaches a visitor anywhere in the masked answer', pg_temp.as_role('anon', NULL, format('SELECT count(*) FROM public.vehicle_contact_points(%L) r WHERE r::text ~ %L', pg_temp.car(1), '555.?0101|pat@')), '0');
UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key = 'contact_phone';
SELECT pg_temp.is('one row shows the phone numbers, not the addresses', pg_temp.as_role('anon', NULL, :read1),
  'contact_email **** masked Craigslist https://reno.craigslist.org/cto/1.html 1 1 | contact_phone +17025550101 shown Craigslist https://reno.craigslist.org/cto/1b.html 2 3 2 | contact_phone +17025550111 shown Bring a Trailer https://bringatrailer.com/listing/a/#comment-1 1 1');
SELECT pg_temp.is('and their page', pg_temp.as_role('anon', NULL, :pages3), 'contact_email **** https://example.com/d/call-702-555-0164/64.html | contact_email **** no page | contact_phone +17025550164 https://example.com/d/call-702-555-0164/64.html');
SELECT pg_temp.is('the table stays closed', pg_temp.as_role('anon', NULL, :rows_seen) || pg_temp.as_role('anon', NULL, 'EXPLAIN SELECT 1 FROM public.contact_points WHERE value = ''+17025550101'''), '4250142501');
UPDATE public.observation_properties SET visibility = 'hidden' WHERE property_key = 'contact_phone';
SELECT pg_temp.is('hidden: a visitor is not told there is one', pg_temp.as_role('anon', NULL, :read1), 'contact_email **** masked Craigslist https://reno.craigslist.org/cto/1.html 1 1');
UPDATE public.observation_properties SET visibility = NULL WHERE property_key = 'contact_phone';
SELECT pg_temp.is('without a label it is not shown', pg_temp.as_role('anon', NULL, :read1), 'contact_email **** masked Craigslist https://reno.craigslist.org/cto/1.html 1 1');
SELECT pg_temp.is('there are three labels', pg_temp.as_role('service_role', NULL, 'UPDATE public.observation_properties SET visibility = ''open'' WHERE property_key = ''contact_phone'''), '23514');
SELECT pg_temp.as_role(who, u, 'UPDATE public.observation_properties SET visibility = ''shown''') FROM (VALUES ('anon', NULL::uuid), ('authenticated', :person::uuid)) x (who, u);
SELECT pg_temp.ok('no visitor and no account changes a label', NOT EXISTS (SELECT 1 FROM public.observation_properties WHERE visibility = 'shown'));

-- 8. Who may do what.
SELECT pg_temp.is(who || ' cannot ' || what, pg_temp.as_role(who, NULL, q), '42501') FROM (VALUES ('anon'), ('authenticated')) r (who), (VALUES
  ('write', 'DELETE FROM public.contact_points'), ('land', 'SELECT public.contact_points_land(''auction_comments'', ''{}'')'), ('fill', 'SELECT public.contact_points_fill_tick(''auction_comments'')'),
  ('read a text', 'SELECT count(*) FROM public.contact_points_in(''x'')'), ('see the fill', 'SELECT count(*) FROM public.contact_points_fill')) x (what, q);
SELECT pg_temp.is('the service role reads and lands', pg_temp.as_role('service_role', NULL, format('SELECT (SELECT count(*) > 0 FROM public.contact_points) || '' '' || public.contact_points_land(''vehicle_observations'', ARRAY[%L::uuid])', pg_temp.row_id(1))), 'true 0');
SELECT pg_temp.is('and does not write past the writer', pg_temp.as_role('service_role', NULL, 'DELETE FROM public.contact_points'), '42501');
SELECT pg_temp.is('another table is refused', pg_temp.as_role('service_role', NULL, 'SELECT public.contact_points_land(''vehicles'', ARRAY[gen_random_uuid()])'), 'P0001');
SELECT pg_temp.is('the watch samples it, whatever the label says', (SELECT string_agg(concat_ws(' ', rank, row_key, sample_size, sample_filter), ',') FROM public.private_row_probes WHERE relation = 'contact_points'), '58 id 10');

-- 9. Applied again: nothing moves, and the label stays where it was set.
UPDATE public.observation_properties SET visibility = 'shown' WHERE property_key = 'contact_email';
CREATE TEMP TABLE first_points AS SELECT * FROM public.contact_points;
\ir ../migrations/20261230223700_contact_points.sql
SELECT pg_temp.ok('a second apply changes no contact point', NOT EXISTS ((TABLE first_points EXCEPT TABLE public.contact_points) UNION ALL (TABLE public.contact_points EXCEPT TABLE first_points)));
SELECT pg_temp.is('nor a label, the later schedule, the check, the probe or the job', concat_ws(' ', (SELECT visibility FROM public.observation_properties WHERE property_key = 'contact_email'), (SELECT schedule FROM cron.job WHERE jobname = 'contact-points-fill'),
  (SELECT count(*) FROM public.done_checks), (SELECT count(*) FROM public.private_row_probes), (SELECT count(*) FROM public.job_registry), (SELECT jsonb_array_length(config_value -> 'jobs') FROM public.platform_config), (SELECT count(*) FROM public.schema_proposals), (SELECT count(done_at) FROM public.contact_points_fill)), 'shown */10 * * * * 1 1 1 2 2 2');
SELECT pg_temp.is('its triggers', (SELECT string_agg(tgrelid::regclass::text || ' ' || n, ', ' ORDER BY tgrelid::regclass::text) FROM (SELECT tgrelid, count(*) n FROM pg_trigger WHERE tgname LIKE 'trg_zz_contact_points_%' GROUP BY 1) x), 'auction_comments 2, user_vehicle_discoveries 1, vehicle_observations 2, vehicles 1');
SELECT pg_temp.is('three keys into the tables it cites', (SELECT string_agg(conname, ' ' ORDER BY conname) FROM pg_constraint WHERE conrelid = 'public.contact_points'::regclass AND contype = 'f' AND confrelid IN ('public.vehicles'::regclass, 'public.vehicle_observations'::regclass, 'public.auction_comments'::regclass)),
  'contact_points_comment_id_fkey contact_points_observation_id_fkey contact_points_vehicle_id_fkey');

-- 10. The undo.
\ir ../rollbacks/20261230223700_contact_points_down.sql
SELECT pg_temp.is('undone: tables, columns, functions, triggers and the guard''s list as they were, and the two types with their proposals', (SELECT string_agg(k || ' ' || n, ', ' ORDER BY k, n) FROM (
  (SELECT 'col' AS k, attrelid::regclass::text || '.' || attname AS n FROM pg_attribute WHERE attrelid IN ('public.observation_properties'::regclass, 'public.vehicles'::regclass, 'public.vehicle_observations'::regclass, 'public.auction_comments'::regclass) AND attnum > 0 AND NOT attisdropped
   UNION ALL SELECT 'trg', tgrelid::regclass::text || '.' || tgname FROM pg_trigger UNION ALL SELECT 'fn', oid::regprocedure::text FROM pg_proc WHERE pronamespace = 'public'::regnamespace
   UNION ALL SELECT 'rel', oid::regclass::text FROM pg_class WHERE relnamespace = 'public'::regnamespace UNION ALL SELECT 'type', property_key FROM public.observation_properties
   UNION ALL SELECT 'cfg', config_value::text FROM public.platform_config UNION ALL SELECT 'rule', category FROM public.schema_proposal_quote_rules UNION ALL SELECT 'prop', id::text FROM public.schema_proposals) EXCEPT TABLE before_shape) d),
  'prop c0a7ac70-1230-4a11-8c01-70e0c0a7ac71, prop c0a7ac70-1230-4a11-8c01-70e0c0a7ac72, rule contact, type contact_email, type contact_phone');
SELECT pg_temp.is('out of use', (SELECT string_agg(DISTINCT namespace || ' ' || (deprecated_at IS NOT NULL), ' ') FROM public.observation_properties WHERE property_key LIKE 'contact%'), 'deprecated true');
SELECT pg_temp.ok('no job, no probe, the check closed', NOT EXISTS (SELECT 1 FROM cron.job) AND NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND (SELECT closed_at IS NOT NULL FROM public.done_checks));
SELECT pg_temp.ok('and every row that was there reads as it did', NOT EXISTS (SELECT 1 FROM before_rows b WHERE b.j IS DISTINCT FROM
  CASE b.t WHEN 'o' THEN (SELECT to_jsonb(o) FROM public.vehicle_observations o WHERE o.id = b.id) ELSE (SELECT to_jsonb(c) FROM public.auction_comments c WHERE c.id = b.id) END));
\ir ../rollbacks/20261230223700_contact_points_down.sql
INSERT INTO public.vehicle_observations (vehicle_id, kind, source_id, source_url, content_text) VALUES (pg_temp.car(1), 'listing', pg_temp.src('craigslist'), 'https://reno.craigslist.org/cto/70.html', '702-555-0170');

-- 11. Applied after an undo: the types are in use again, the check counts again, and the same contact points are read out of the same rows.
\ir ../migrations/20261230223700_contact_points.sql
SELECT pg_temp.is('the types, the check and the job are back', concat_ws(' ', (SELECT string_agg(concat_ws(' ', namespace, visibility, deprecated_at), ' ') FROM public.observation_properties WHERE property_key LIKE 'contact%'),
  pg_temp.left_to_read(), (SELECT (closed_at IS NULL)::text FROM public.done_checks), (SELECT schedule FROM cron.job), (SELECT count(*) FROM public.schema_proposals)), 'core masked core masked 2 of 2 true * * * * * 2');
:run_job \gexec
RESET client_min_messages; RESET lock_timeout;
SELECT pg_temp.is('read to the end', pg_temp.left_to_read(), '0 of 2');
SELECT pg_temp.ok('the same contact points', NOT EXISTS ((SELECT property_id, value, as_written, source_id, source_url, observation_id, comment_id, found_field, vehicle_id, seen_at FROM first_points
    EXCEPT SELECT property_id, value, as_written, source_id, source_url, observation_id, comment_id, found_field, vehicle_id, seen_at FROM public.contact_points)
  UNION ALL (SELECT property_id, value, as_written, source_id, source_url, observation_id, comment_id, found_field, vehicle_id, seen_at FROM public.contact_points WHERE source_url NOT LIKE '%/70.html'
    EXCEPT SELECT property_id, value, as_written, source_id, source_url, observation_id, comment_id, found_field, vehicle_id, seen_at FROM first_points)));
SELECT pg_temp.is('and the one that landed in between', (SELECT string_agg(value, ' ') FROM public.contact_points WHERE source_url LIKE '%/70.html'), '+17025550170');
SELECT 'contact points contract passed' AS result;
