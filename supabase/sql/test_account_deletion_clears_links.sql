-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- PG17, empty disposable dm_refinement_* database only. Proves 20261225090500_account_deletion_clears_links.sql: after
-- Delete Account a visitor reads no link and no business name of that person, the person's St Barth requests and quotes
-- stay without the account, and nobody else's row, no vehicle and no photo changes.
-- Run: scripts/ci/run-db-contracts.sh test_account_deletion_clears_links.sql
\set ON_ERROR_STOP on
SET client_min_messages = notice;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace) THEN
    RAISE EXCEPTION 'empty disposable PG17 dm_refinement database required';
  END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
CREATE FUNCTION public.t_id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(n::text, 8, '0') || '-0000-4000-8000-000000000000')::uuid $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;

CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE TABLE public.profiles (id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE, email text, phone text, full_name text,
  username text, username_lower text GENERATED ALWAYS AS (lower(username)) STORED, avatar_url text, bio text, city text, state text,
  location text, website text, website_url text, github_url text, linkedin_url text, business_name text, is_public boolean DEFAULT true);
CREATE TABLE public.concierge_inquiries (id uuid PRIMARY KEY, user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL, client_id uuid,
  message text, contact text, status text DEFAULT 'requested');
CREATE TABLE public.concierge_quotes (id uuid PRIMARY KEY, guest_name text, guest_email text, guest_phone text, status text, line_items jsonb,
  deposit_paid boolean, brief jsonb);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, uploaded_by uuid REFERENCES auth.users(id) ON DELETE CASCADE, year int, model text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  image_url text);
-- As on production: a visitor reads these columns of every public profile, and nothing else of it.
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public profiles are viewable by everyone" ON public.profiles FOR SELECT USING (is_public = true);
GRANT SELECT (id, full_name, username, avatar_url, bio, location, website, website_url, github_url, linkedin_url, business_name) ON public.profiles TO anon, authenticated;

-- 1 deletes the account, 2 stays, 3 has nothing but a profile. Every quote below carries the same email.
INSERT INTO auth.users SELECT public.t_id(n) FROM generate_series(1, 4) n;
INSERT INTO public.profiles (id, email, phone, full_name, username, avatar_url, bio, city, state, location, website, website_url, github_url, linkedin_url, business_name)
SELECT public.t_id(n), 'person' || n || '@example.com', '555010' || n, 'Person ' || n, 'Person' || n, 'https://example.com/' || n || '.jpg', 'Bio ' || n, 'City ' || n, 'State ' || n,
       'Place ' || n, 'https://site' || n || '.example', 'https://page' || n || '.example', 'https://code' || n || '.example', 'https://work' || n || '.example', 'Shop ' || n
  FROM generate_series(1, 2) n;
INSERT INTO public.profiles (id, full_name, username) VALUES (public.t_id(3), 'Person 3', 'person3');
INSERT INTO public.concierge_inquiries (id, user_id, client_id, message, contact) VALUES
  (public.t_id(11), public.t_id(1), public.t_id(91), 'A villa in March', 'person1@example.com'),
  (public.t_id(12), public.t_id(1), public.t_id(91), 'A boat for a day', NULL),
  (public.t_id(13), public.t_id(2), public.t_id(92), 'A table for four', 'person2@example.com'),
  (public.t_id(14), NULL,           public.t_id(91), 'Sent signed out from the same phone', 'person1@example.com');
INSERT INTO public.concierge_quotes (id, guest_name, guest_email, guest_phone, status, line_items, deposit_paid, brief)
SELECT public.t_id(q.n), 'Guest', 'person1@example.com', '5550101', q.status, '[{"title":"Villa"}]', q.paid, q.brief
  FROM (VALUES
    (21, 'assembling', false, jsonb_build_object('needs', '["villa"]'::jsonb, 'notes', 'sea view', 'client_user_id', public.t_id(1))),
    (22, 'confirmed',  true,  jsonb_build_object('client_user_id', public.t_id(1))),
    (23, 'assembling', false, jsonb_build_object('needs', '["villa"]'::jsonb, 'client_user_id', public.t_id(2))),
    (24, 'assembling', false, '{"needs": ["villa"]}'::jsonb),
    (25, 'draft',      false, NULL),
    (26, 'draft',      false, jsonb_build_object('notes', public.t_id(1))),
    (27, 'draft',      false, jsonb_build_array('client_user_id', public.t_id(1)))) q(n, status, paid, brief);
INSERT INTO public.vehicles VALUES (public.t_id(31), public.t_id(1), 1973, 'Test'), (public.t_id(32), public.t_id(2), 1974, 'Test');
INSERT INTO public.vehicle_images VALUES (public.t_id(41), public.t_id(31), public.t_id(1), 'https://example.com/car.jpg'),
  (public.t_id(42), public.t_id(32), public.t_id(1), 'https://example.com/other.jpg');

-- The queue and the function as they run today.
\ir ../migrations/20260611030000_request_account_deletion.sql
GRANT SELECT ON public.account_deletion_requests TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_account_deletion() TO service_role;

-- Every row of every table, by its short number, and what differs between two moments.
CREATE VIEW public.t_rows AS
  SELECT tbl || ' ' || left(r ->> 'id', 8)::int AS what, r FROM (
    SELECT 'profile' AS tbl, to_jsonb(x) AS r FROM public.profiles x UNION ALL SELECT 'request', to_jsonb(x) FROM public.concierge_inquiries x
    UNION ALL SELECT 'quote', to_jsonb(x) FROM public.concierge_quotes x UNION ALL SELECT 'vehicle', to_jsonb(x) FROM public.vehicles x
    UNION ALL SELECT 'photo', to_jsonb(x) FROM public.vehicle_images x) s;
CREATE TABLE public.t_before AS SELECT * FROM public.t_rows;
CREATE FUNCTION public.t_changes() RETURNS jsonb LANGUAGE sql AS $$
  SELECT coalesce(jsonb_object_agg(what, (SELECT jsonb_object_agg(key, a.r -> key) FROM jsonb_object_keys(a.r || b.r) key WHERE a.r -> key IS DISTINCT FROM b.r -> key)), '{}')
    FROM public.t_before b FULL JOIN public.t_rows a USING (what) WHERE a.r IS DISTINCT FROM b.r $$;
CREATE FUNCTION public.t_delete_as(p_role text, p_who int) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_who IS NULL THEN '' ELSE jsonb_build_object('sub', public.t_id(p_who))::text END, true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  BEGIN v := public.request_account_deletion(); EXCEPTION WHEN OTHERS THEN v := sqlstate; END;
  RESET ROLE;
  RETURN v;
END $$;
-- What a visitor reads of a profile beyond its name.
CREATE FUNCTION public.t_visitor_reads(p_who int) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  SET LOCAL ROLE anon;
  SELECT concat_ws(' ', website, website_url, github_url, linkedin_url, business_name, bio, location, avatar_url) INTO v FROM public.profiles WHERE id = public.t_id(p_who);
  RESET ROLE;
  RETURN v;
END $$;
CREATE VIEW public.t_facts AS
  SELECT pg_get_function_identity_arguments(oid) args, pg_get_function_result(oid) result, prosecdef, provolatile, proisstrict, proconfig, proowner, prolang,
         proacl::text acl FROM pg_proc WHERE oid = 'public.request_account_deletion()'::regprocedure;
CREATE TABLE public.t_facts_before AS SELECT * FROM public.t_facts;

-- Before.
CREATE TABLE public.t_answer (at text, answer text);
BEGIN;
SELECT public.t_delete_as('authenticated', 1) AS answer \gset
SELECT public.t_assert(public.t_visitor_reads(1) = 'https://site1.example https://page1.example https://code1.example https://work1.example Shop 1',
  'before, a visitor still reads the links and the business name of a deleted account');
SELECT public.t_assert(public.t_changes() - 'profile 1' = '{}', 'before, the requests and quotes keep the account');
ROLLBACK;
INSERT INTO public.t_answer VALUES ('before', :'answer');

\ir ../migrations/20261225090500_account_deletion_clears_links.sql
-- A second application passes its own guard and changes nothing.
\ir ../migrations/20261225090500_account_deletion_clears_links.sql
SELECT public.t_assert(public.t_changes() = '{}', 'the migration itself changes no row');

-- After.
INSERT INTO public.t_answer VALUES ('after', public.t_delete_as('authenticated', 1));
SELECT public.t_assert(public.t_visitor_reads(1) = '', 'a visitor reads no link, no business name, no picture, no place and no bio of a deleted account');
SELECT public.t_assert(public.t_changes() -> 'profile 1' = '{"username": "deleted-00000001", "username_lower": "deleted-00000001", "full_name": "Deleted User",
  "avatar_url": null, "bio": null, "city": null, "state": null, "location": null, "website": null, "website_url": null, "github_url": null, "linkedin_url": null,
  "business_name": null}', 'the profile keeps only what no visitor can read');
SELECT public.t_assert(public.t_changes() -> 'request 11' = '{"user_id": null}' AND public.t_changes() -> 'request 12' = '{"user_id": null}',
  'the requests stay, without the account');
SELECT public.t_assert(public.t_changes() -> 'quote 21' = '{"guest_email": null, "brief": {"needs": ["villa"], "notes": "sea view"}}'
  AND public.t_changes() -> 'quote 22' = '{"guest_email": null, "brief": {}}', 'the quotes stay, a paid one too, without the email and the account');
SELECT public.t_assert(public.t_changes() - ARRAY['profile 1', 'request 11', 'request 12', 'quote 21', 'quote 22'] = '{}',
  'nobody else''s row changes, not even a quote with the same email, and no vehicle and no photo does');
SELECT public.t_assert(count(DISTINCT answer) = 1 AND min(answer)::jsonb ->> 'status' = 'requested', 'the answer is what it was') FROM public.t_answer;
SELECT public.t_assert(count(*) = 1 AND bool_and(a IS NOT DISTINCT FROM b), 'arguments, result, settings, owner and grants are what they were')
  FROM public.t_facts a, public.t_facts_before b;

-- The person can follow the request, and nobody else sees it.
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', public.t_id(1))::text, false);
SET ROLE authenticated;
SELECT public.t_assert(count(*) = 1 AND min(status) = 'pending', 'the person reads the state of the request') FROM public.account_deletion_requests;
RESET ROLE;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', public.t_id(2))::text, false);
SET ROLE authenticated;
SELECT public.t_assert(count(*) = 0, 'nobody else does') FROM public.account_deletion_requests;
RESET ROLE;
SELECT set_config('request.jwt.claims', '', false);

-- Asking twice changes nothing more, and a finished request stays finished.
UPDATE public.account_deletion_requests SET status = 'processed', processed_at = now();
TRUNCATE public.t_before;
INSERT INTO public.t_before SELECT * FROM public.t_rows;
SELECT public.t_assert(public.t_delete_as('authenticated', 1)::jsonb ->> 'status' = 'requested', 'asking twice is answered the same way');
SELECT public.t_assert(public.t_changes() = '{}' AND (SELECT count(*) = 1 AND bool_and(status = 'processed') FROM public.account_deletion_requests),
  'and changes nothing more');

-- An account without links or requests, and one without a profile, can be deleted too.
SELECT public.t_assert(public.t_delete_as('authenticated', n)::jsonb ->> 'status' = 'requested', 'an account with little or nothing on it: ' || n)
  FROM generate_series(3, 4) n;
SELECT public.t_assert(public.t_changes() = '{"profile 3": {"username": "deleted-00000003", "username_lower": "deleted-00000003", "full_name": "Deleted User"}}',
  'and only its own profile changes');

-- Signed out, nothing happens.
SELECT public.t_assert(public.t_delete_as('anon', NULL) = '42501' AND public.t_delete_as('anon', 2) = '42501' AND public.t_delete_as('authenticated', NULL) = '42501',
  'a visitor can delete nothing');
SELECT public.t_assert(count(*) = 3, 'three requests, one for each account that asked') FROM public.account_deletion_requests;

-- It refuses to replace a version it was not written from.
CREATE OR REPLACE FUNCTION public.request_account_deletion() RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225090500_account_deletion_clears_links.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(prosrc = $$ SELECT '{}'::jsonb $$, 'a version someone changed since is left alone') FROM pg_proc WHERE oid = 'public.request_account_deletion()'::regprocedure;
