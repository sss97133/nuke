-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_make_model_pages_known_names.sql
-- Proves 20261225090200_make_model_pages_known_names: a visitor's words never become a public make-and-model page, also
-- not by way of search, a visitor changes nothing on a page that exists, and every known car still gets its page.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL OR to_regclass('public.make_model_profiles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon NOLOGIN; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE SCHEMA auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.role', true), '') $$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;

CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text NOT NULL, canonical_model text NOT NULL,
  year_start int, year_end int, aliases text[] NOT NULL DEFAULT '{}');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year int, make text, model text,
  is_public boolean, deleted_at timestamptz, listing_kind text);
CREATE TABLE public.make_model_profiles (
  subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_make text NOT NULL, canonical_model text NOT NULL,
  grain text NOT NULL DEFAULT 'year', year int, year_start int, year_end int,
  canonical_model_id uuid REFERENCES public.canonical_models(id),
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT make_model_profiles_make_model_year_grain_key UNIQUE NULLS NOT DISTINCT (canonical_make, canonical_model, year, grain));

INSERT INTO public.canonical_models (make, canonical_model, year_start, year_end, aliases) VALUES
  ('Chevrolet', 'K5 Blazer', 1969, 1991, '{k5,"blazer k5"}'),
  ('Dodge', 'Challenger', NULL, NULL, '{"challenger r/t"}');
INSERT INTO public.vehicles (year, make, model, is_public, deleted_at, listing_kind) VALUES
  (1994, 'Toyota', 'Pickup SR5', true, NULL, NULL),
  (1994, 'TOYOTA', 'Pickup SR5', true, NULL, 'vehicle'),
  (1994, 'Toyota', 'pickup sr5', true, NULL, NULL),
  (1987, 'Saab', '900 Turbo', false, NULL, NULL),
  (1987, 'Volvo', '240 DL', true, now(), NULL),
  (1987, 'Honda', 'Seat Set', true, NULL, 'non_vehicle_item');

CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
-- Runs the function as PostgREST does for that key: what it returns, how many pages it added, and the page as it is after.
CREATE FUNCTION public.t_call(p_key text, p_args jsonb, OUT id uuid, OUT added int, OUT page public.make_model_profiles) LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM public.make_model_profiles;
  PERFORM set_config('request.jwt.claim.role', coalesce(p_key, ''), true);
  EXECUTE format('SET LOCAL ROLE %I', coalesce(p_key, session_user));
  id := public.register_make_model_subject(p_args->>'make', p_args->>'model', (p_args->>'year')::int,
    p_grain => coalesce(p_args->>'grain', 'year'), p_year_start => (p_args->>'start')::int, p_year_end => (p_args->>'end')::int,
    p_label => p_args->>'label', p_basis => p_args->>'basis');
  RESET ROLE;
  PERFORM set_config('request.jwt.claim.role', '', true);
  SELECT count(*) - n INTO added FROM public.make_model_profiles;
  SELECT p.* INTO page FROM public.make_model_profiles p WHERE p.subject_id = id;
END $$;

-- The function as it runs today, which also opens the four K5 Blazer generation pages with their labels.
CREATE FUNCTION public.register_make_model_subject(text, text, int, text, int, int) RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
\ir ../migrations/20261004010000_cohort_generations_allow_ranges_and_register_k5.sql
SELECT public.t_assert((SELECT md5(prosrc) = 'a1b23918a228cab3884b895c899c95ea' FROM pg_proc WHERE proname = 'register_make_model_subject'),
  'the function under test starts as the one production runs');

-- Before: any text opens a page, by way of search too, and a visitor rewrites a label.
SELECT public.t_assert(r.added = 1 AND (r.page).canonical_model = 'on this number', 'before: a visitor''s words become a page')
  FROM public.t_call('anon', '{"make":"call me","model":"on this number","year":1970}') r;
SELECT public.t_assert(r.added = 1 AND (r.page).canonical_model = 'su', 'before: half a word from search becomes a page')
  FROM public.t_call('service_role', '{"make":"dodge","model":"su","year":1970}') r;
SELECT public.t_assert(r.added = 0 AND (r.page).cohort_label = 'mine now', 'before: a visitor rewrites a page''s label')
  FROM public.t_call('anon', '{"make":"chevrolet","model":"k5","grain":"generation","start":1969,"end":1972,"label":"mine now"}') r;
UPDATE public.make_model_profiles SET cohort_label = '1969-72' WHERE cohort_label = 'mine now';

\ir ../migrations/20261225090200_make_model_pages_known_names.sql
RESET lock_timeout; RESET statement_timeout;
CREATE TABLE public.t_kept AS SELECT * FROM public.make_model_profiles;

-- Words nobody knows.
SELECT public.t_assert(r.id IS NULL AND r.added = 0, 'no page for ' || k.key || ': ' || (a.args->>'make') || ' ' || (a.args->>'model'))
  FROM (VALUES ('anon'), ('authenticated'), ('service_role')) k(key),
       (VALUES ('{"make":"write","model":"anything here","year":1970}'::jsonb), ('{"make":"dodge","model":"cha","year":1970}'),
               ('{"make":"dodge","model":"chall%","year":1970}'), ('{"make":"toyota","model":"pickup sr5","year":1995}'),
               ('{"make":"saab","model":"900 turbo","year":1987}'), ('{"make":"volvo","model":"240 dl","year":1987}'),
               ('{"make":"honda","model":"seat set","year":1987}')) a(args),
       LATERAL public.t_call(k.key, a.args) r;

-- Known cars get their page under the name on record.
SELECT public.t_assert(r.added = 1 AND (r.page).canonical_make = 'DODGE' AND (r.page).canonical_model = 'Challenger' AND (r.page).canonical_model_id IS NOT NULL
    AND (r.page).cohort_label IS NULL AND (r.page).basis IS NULL, 'a visitor opens a catalogue model under its catalogue name, without a label or basis')
  FROM public.t_call('anon', '{"make":"dodge","model":"CHALLENGER R/T","year":1970,"label":"mine","basis":"mine"}') r;
SELECT public.t_assert(r.added = 1 AND (r.page).canonical_make = 'TOYOTA' AND (r.page).canonical_model = 'Pickup SR5' AND (r.page).canonical_model_id IS NULL,
    'a visitor opens the page of a public car outside the catalogue, as most of those cars spell it')
  FROM public.t_call('anon', '{"make":"toyota","model":"PICKUP sr5","year":1994}') r;
SELECT public.t_assert(r.added = 1, 'search opens a known model''s page') FROM public.t_call('service_role', '{"make":"dodge","model":"challenger","year":1971}') r;
SELECT public.t_assert(r.added = 0 AND r.id IS NOT NULL AND (r.page).canonical_model = a.page, coalesce(k.key, 'a job') || ' gets the page that exists, however it is typed: ' || a.page)
  FROM (VALUES ('anon'), ('service_role'), (NULL)) k(key),
       (VALUES ('{"make":"Dodge","model":"challenger r/t","year":1970}'::jsonb, 'Challenger'), ('{"make":"TOYOTA","model":"pickup sr5","year":1994}', 'Pickup SR5'),
               ('{"make":"call me","model":"ON THIS number","year":1970}', 'on this number')) a(args, page),
       LATERAL public.t_call(k.key, a.args) r;

-- A visitor or a member opens no other kind of page.
SELECT public.t_assert(r.id IS NULL AND r.added = 0, k.key || ' opens no ' || (a.args->>'grain') || ' page: ' || (a.args->>'model'))
  FROM (VALUES ('anon'), ('authenticated')) k(key),
       (VALUES ('{"make":"chevrolet","model":"k5","grain":"generation","start":1970,"end":1971}'::jsonb), ('{"make":"chevrolet","model":"k5","grain":"model"}'),
               ('{"make":"write","model":"anything","grain":"model"}')) a(args),
       LATERAL public.t_call(k.key, a.args) r;

-- The service key keeps what it could do, and a visitor changes none of it.
SELECT public.t_assert(r.added = 1, 'the service key opens a model page') FROM public.t_call('service_role', '{"make":"chevrolet","model":"k5","grain":"model"}') r;
SELECT public.t_assert(r.added = 1 AND (r.page).cohort_label = '1970-74', 'a job opens a generation page with its label')
  FROM public.t_call(NULL, '{"make":"dodge","model":"challenger","grain":"generation","start":1970,"end":1974,"label":"1970-74"}') r;
SELECT public.t_assert(r.added = 0 AND (r.page).cohort_label = 'First year' AND (r.page).basis = 'measured', 'the service key sets a label and a basis')
  FROM public.t_call('service_role', '{"make":"dodge","model":"challenger","year":1970,"label":"First year","basis":"measured"}') r;
SELECT public.t_assert(r.added = 0 AND (r.page).cohort_label = 'First year', 'a job without a label keeps it') FROM public.t_call(NULL, '{"make":"dodge","model":"challenger","year":1970}') r;
CREATE TABLE public.t_labelled AS SELECT * FROM public.make_model_profiles;
SELECT public.t_assert(r.added = 0 AND to_jsonb(r.page) = to_jsonb(l), k.key || ' gets a labelled page back and changes nothing on it: ' || l.cohort_label)
  FROM (VALUES ('anon'), ('authenticated')) k(key), public.t_labelled l,
       LATERAL public.t_call(k.key, jsonb_build_object('make', l.canonical_make, 'model', l.canonical_model, 'grain', l.grain, 'year', l.year, 'start', l.year_start, 'end', l.year_end,
         'label', 'mine now', 'basis', 'mine now')) r
 WHERE l.cohort_label IS NOT NULL;
SELECT public.t_assert(count(*) = 4, 'the four generation pages are as they were')
  FROM public.t_kept k JOIN public.make_model_profiles p USING (subject_id) WHERE k.grain = 'generation' AND to_jsonb(p) = to_jsonb(k);

-- Two pages that differ only in capitals: the exact spelling answers.
INSERT INTO public.make_model_profiles (canonical_make, canonical_model, year) VALUES ('CHEVROLET', 'Corvette ZR-1', 1990), ('CHEVROLET', 'Corvette Zr-1', 1990);
SELECT public.t_assert(r.id = p.subject_id AND r.added = 0, 'the exact spelling answers ' || k.key || ': ' || p.canonical_model)
  FROM (VALUES ('anon'), ('service_role')) k(key), public.make_model_profiles p,
       LATERAL public.t_call(k.key, jsonb_build_object('make', 'chevrolet', 'model', p.canonical_model, 'year', 1990)) r
 WHERE p.year = 1990;
SELECT public.t_assert(r.id IS NULL AND r.added = 0, 'still nothing for ' || a.args::text)
  FROM (VALUES ('{"make":" ","model":"challenger","year":1970}'::jsonb), ('{"make":"dodge","year":1970}'), ('{"make":"dodge","model":"challenger"}'),
               ('{"make":"dodge","model":"challenger","year":1700}'), ('{"make":"dodge","model":"challenger","year":1970,"grain":"decade"}')) a(args),
       LATERAL public.t_call('service_role', a.args) r;

-- Applying it twice changes nothing; on a function changed since, it refuses.
\ir ../migrations/20261225090200_make_model_pages_known_names.sql
CREATE OR REPLACE FUNCTION public.register_make_model_subject(p_make text, p_model text, p_year int DEFAULT NULL, p_grain text DEFAULT 'year', p_year_start int DEFAULT NULL,
  p_year_end int DEFAULT NULL, p_label text DEFAULT NULL, p_basis text DEFAULT NULL) RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
\set ON_ERROR_STOP off
\ir ../migrations/20261225090200_make_model_pages_known_names.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT prosrc = 'SELECT NULL::uuid' FROM pg_proc WHERE proname = 'register_make_model_subject'), 'it refuses to replace a version it was not written from');
