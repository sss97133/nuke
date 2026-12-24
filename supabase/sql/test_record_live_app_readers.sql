-- Contract for 20261224235630_record_live_app_readers and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- The starting state is each function's last migrated definition, taken from the undo file. Checked: a changed function
-- stops the migration and nothing is written; the migration leaves exactly the recorded definitions; a second run writes
-- no catalog row; the undo restores the start; and the rewritten functions that need no production tables give the same
-- answers as the migrated ones. The bodies that read production tables are only created here, not run.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
SET check_function_bodies = off;

DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition',
  'media', 'splice', 'ownership', 'work_record');
CREATE TABLE public.vehicle_identity_marks (id uuid);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  kind public.observation_kind NOT NULL, structured_data jsonb, source_id uuid, extraction_method text, submitted_by_user_id uuid);

-- The two files as text, and the definitions inside them.
\set migration_text `cat supabase/migrations/20261224235630_record_live_app_readers.sql`
\set undo_text `cat supabase/sql/revert_20261224235630_record_live_app_readers.sql`
CREATE TABLE public.t_live AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'migration_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$live\$\n(.*?)\n\$live\$\);', 'g') m;
CREATE TABLE public.t_main AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'undo_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$main\$\n(.*?)\n\$main\$\);', 'g') m;
DO $start$
DECLARE r record;
BEGIN
  IF (SELECT count(*) FROM public.t_live) <> 45 OR (SELECT count(*) FROM public.t_main) <> 44 THEN
    RAISE EXCEPTION 'expected 45 recorded and 44 earlier definitions, read % and %',
      (SELECT count(*) FROM public.t_live), (SELECT count(*) FROM public.t_main);
  END IF;
  FOR r IN SELECT def FROM public.t_main LOOP EXECUTE r.def; END LOOP;
END $start$;

CREATE VIEW public.t_now AS
  SELECT l.fn, to_regprocedure(l.fn) AS oid, rtrim(pg_get_functiondef(to_regprocedure(l.fn)), E'\n') AS def,
         (SELECT p.xmin::text FROM pg_proc p WHERE p.oid = to_regprocedure(l.fn)) AS written_by
    FROM public.t_live l;
CREATE TABLE public.t_start AS SELECT * FROM public.t_now;

-- 1. A function that is on neither definition stops the file, and nothing is written.
ALTER FUNCTION public.vehicle_user_has_access(uuid, uuid) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir ../migrations/20261224235630_record_live_app_readers.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn)
              WHERE n.def IS DISTINCT FROM s.def AND fn <> 'public.vehicle_user_has_access(uuid,uuid)')
     OR (SELECT def FROM public.t_now WHERE fn = 'public.vehicle_user_has_access(uuid,uuid)') NOT LIKE '%work_mem%' THEN
    RAISE EXCEPTION 'the migration wrote over a changed function, or wrote others before it stopped';
  END IF;
END $check$;
ALTER FUNCTION public.vehicle_user_has_access(uuid, uuid) RESET work_mem;

-- 2. From the migrated definitions it reaches exactly the recorded ones.
\ir ../migrations/20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_live l USING (fn) WHERE n.def IS DISTINCT FROM l.def) THEN
    RAISE EXCEPTION 'a definition differs from the recorded text';
  END IF;
  IF has_function_privilege('anon', 'public.vehicle_sale_price_untrusted_read_batch(uuid[])', 'EXECUTE') IS NOT TRUE THEN
    RAISE EXCEPTION 'the new reader is missing its grants';
  END IF;
END $check$;

-- 3. On the recorded definitions (production) it writes nothing.
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;
\ir ../migrations/20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_recorded r USING (fn)
              WHERE n.written_by IS DISTINCT FROM r.written_by OR n.def IS DISTINCT FROM r.def) THEN
    RAISE EXCEPTION 'a second run wrote to pg_proc';
  END IF;
END $check$;

-- 4. Same answers. The migrated versions are loaded beside the live ones, in schema before.
CREATE SCHEMA before;
DO $before$
DECLARE r record;
BEGIN
  FOR r IN SELECT def FROM public.t_main WHERE fn ~ '^public\.(listing_plan_|job_reader_viewer|text_redact_contact|vehicle_facet_|vehicle_profile_|observation_is_public|retained_projection_body_key|retained_description_presentation_witness)' LOOP
    EXECUTE regexp_replace(r.def, 'public\.(listing_plan_\w+|vehicle_profile_\w+|observation_is_public|job_reader_viewer|text_redact_contact|vehicle_facet_\w+|retained_\w+)\(', 'before.\1(', 'g');
  END LOOP;
END $before$;

CREATE FUNCTION public.t_same(p_what text, p_sql text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n bigint; bad bigint; answered bigint;
BEGIN
  EXECUTE format('SELECT count(*), count(*) FILTER (WHERE a IS DISTINCT FROM b), count(*) FILTER (WHERE a IS NOT NULL) FROM (%s) x(a, b)', p_sql)
    INTO n, bad, answered;
  IF bad > 0 OR answered = 0 THEN RAISE EXCEPTION '%: % of % inputs differ, % gave an answer', p_what, bad, n, answered; END IF;
  RAISE WARNING 'same: % (% inputs, % with an answer)', p_what, n, answered;
END $$;

SELECT setseed(0.42);
-- Sentences made from the words the functions look for, and words they do not.
CREATE TABLE public.t_words AS
  SELECT string_agg((ARRAY['V8','eight','8','6','-','cylinder','cyl.','cyl head','or','four','12','listing','bat','photo','owner','title','agent',
           'model','receipt','rust','corroded bolts','leaks','needs','miles','stored','salt','towed','?','would','not','these','552 555 0142',
           '(555) 555-0142','someone@example.com','VIN 5550142555','"email":','invoice','$ 40','payment','clutch','frame','','NULL','1977'])
           [1 + floor(random() * 44)::int], CASE WHEN random() < 0.8 THEN ' ' ELSE '' END ORDER BY w) AS t
    FROM generate_series(1, 4000) g, generate_series(1, 7) w WHERE w <= 1 + g % 7 GROUP BY g
  UNION ALL SELECT NULL UNION ALL SELECT ''
  UNION ALL SELECT unnest(ARRAY['8 cyl', 'V8, 8-cylinder', 'six cylinder', '4 or 6 cyl', '7 cyl', '8 cylinder heads', 'vehicle_record',
    'system_update', 'bat', 'combat', 'EXIF', 'receipt', 'owner_input', 'gpt', 'image', 'document', 'listing', 'model', 'other']);

SELECT public.t_same('vehicle_facet_cylinder_count', 'SELECT public.vehicle_facet_cylinder_count(t), before.vehicle_facet_cylinder_count(t) FROM public.t_words');
SELECT public.t_same('vehicle_profile_source_kind', 'SELECT public.vehicle_profile_source_kind(t), before.vehicle_profile_source_kind(t) FROM public.t_words');
SELECT public.t_same('vehicle_profile_kind_trust', 'SELECT public.vehicle_profile_kind_trust(t), before.vehicle_profile_kind_trust(t) FROM public.t_words');
SELECT public.t_same('vehicle_profile_claim', $q$
  SELECT public.vehicle_profile_claim(v, u, t, c, o), before.vehicle_profile_claim(v, u, t, c, o)
    FROM public.t_words, (VALUES (NULL::jsonb), ('"x"')) a(v), (VALUES (NULL), ('mi')) b(u), (VALUES (NULL::int), (-5), (47), (300)) d(c),
         (VALUES (NULL::timestamptz), ('2026-12-24 01:02:03+00')) e(o) $q$);
SELECT public.t_same('text_redact_contact', 'SELECT public.text_redact_contact(t), before.text_redact_contact(t) FROM public.t_words');
SELECT public.t_same('listing_plan_review_flags', 'SELECT public.listing_plan_review_flags(t), before.listing_plan_review_flags(t) FROM public.t_words');
SELECT public.t_same('listing_plan_facets', 'SELECT public.listing_plan_facets(t), before.listing_plan_facets(t) FROM public.t_words');
SELECT public.t_same('listing_plan_re', 'SELECT public.listing_plan_re(t), before.listing_plan_re(t) FROM public.t_words');
SELECT public.t_same('listing_plan_empty_finding', 'SELECT public.listing_plan_empty_finding(t), before.listing_plan_empty_finding(t) FROM public.t_words');
SELECT public.t_same('listing_plan_question', $q$ SELECT public.listing_plan_question(k, t), before.listing_plan_question(k, t) FROM public.t_words,
  unnest(ARRAY['listing_statement','defect_or_condition','condition_summary','reported_completed_work','modification','document_or_title','odometer','x',NULL]) k $q$);
SELECT public.t_same('listing_plan_keyword_table', $q$ SELECT (SELECT jsonb_agg(to_jsonb(a)) FROM public.listing_plan_keyword_table() a), (SELECT jsonb_agg(to_jsonb(a)) FROM before.listing_plan_keyword_table() a) $q$);
SELECT public.t_same('listing_plan_discovery_items', $q$
  SELECT (SELECT jsonb_agg(i) FROM public.listing_plan_discovery_items(d) i), (SELECT jsonb_agg(i) FROM before.listing_plan_discovery_items(d) i)
    FROM (SELECT jsonb_build_object('flags', jsonb_build_array(jsonb_build_object('f', t, 'sev', 'high'), 3), 'cond_note', t, 'cond', t,
            'work', jsonb_build_array(jsonb_build_object('w', t, 'd', '2020', 's', 'shop')), 'mods', jsonb_build_array(t, 4),
            'docs', jsonb_build_array(t), 'title', t, 'miles', 1000) AS d FROM public.t_words UNION ALL SELECT NULL UNION ALL SELECT '{"flags": "x"}') x $q$);
SELECT public.t_same('job_reader_viewer', $q$ SELECT public.job_reader_viewer(t, s, b, m), before.job_reader_viewer(t, s, b, m)
  FROM (SELECT t FROM public.t_words LIMIT 50) w, (VALUES (NULL::text[]), ('{a,b}')) x(s), (VALUES (NULL::jsonb), ('{"state":"on"}')) y(b), (VALUES (NULL::boolean), (true)) z(m) $q$);
SELECT public.t_same('observation_is_public', $q$ SELECT public.observation_is_public(k, d), before.observation_is_public(k, d)
  FROM unnest(enum_range(NULL::public.observation_kind)) k,
       (SELECT NULL::jsonb UNION ALL SELECT jsonb_build_object('note', t) FROM public.t_words
        UNION ALL SELECT jsonb_build_object(f, 1) FROM unnest(ARRAY['email','Phone','invoice_number','tax','taxes','total_paid','totalpaid','owner_name','ownername',
          'client','clients','full name','price_usd','price','order','orders','file_url']) f) x(d) $q$);
SELECT public.t_same('vehicle_facet_containment_map', $q$
  SELECT (SELECT jsonb_agg(to_jsonb(m) ORDER BY m::text) FROM public.vehicle_facet_containment_map(v) m),
         (SELECT jsonb_agg(to_jsonb(m) ORDER BY m::text) FROM before.vehicle_facet_containment_map(v) m)
    FROM (SELECT array_agg((ARRAY['red','dark red','dark red metallic','blue','light blue','blue metallic','','--',NULL,'350','350 v8','v8'])[1 + floor(random() * 12)::int]) AS v
            FROM generate_series(1, 1500) g, generate_series(1, 5) w WHERE w <= 1 + g % 5 GROUP BY g
          UNION ALL SELECT NULL UNION ALL SELECT '{}') x $q$);
SELECT public.t_same('vehicle_facet_grade_overlay', $q$
  SELECT public.vehicle_facet_grade_overlay(d, f), before.vehicle_facet_grade_overlay(d, f)
    FROM (SELECT jsonb_build_object('status', s, 'value', v, 'sources', c) FROM unnest(ARRAY['missing','conflict','claim','reading','established']) s,
            (VALUES ('a'), (NULL)) a(v), (VALUES ('[]'::jsonb), ('[{"class":"record"},{"class":"claim"}]')) b(c) UNION ALL SELECT NULL) x(d),
         (SELECT jsonb_build_object('n', n, 'status', s, 'publishable', p, 'may_raise', r, 'value', 'a', 'normalized', z) FROM generate_series(0, 3) n,
            unnest(ARRAY['conflict','claim','established']) s, (VALUES (true), (false)) p(p), (VALUES (true), (false)) r(r), (VALUES ('a'), ('b')) z(z)) y(f) $q$);
SELECT public.t_same('retained_projection_body_key', $q$ SELECT public.retained_projection_body_key(f), before.retained_projection_body_key(f)
  FROM (VALUES (NULL::oid[]), ('{}'), ('{0}'), (ARRAY['public.listing_plan_re(text)'::regprocedure::oid, 'public.text_redact_contact(text)'::regprocedure::oid])) x(f) $q$);
SELECT public.t_same('retained_description_presentation_witness', $q$
  SELECT public.retained_description_presentation_witness(k, d), before.retained_description_presentation_witness(k, d)
    FROM unnest(ARRAY['interior_color','exterior_color','drivetrain_layout','mileage_miles']) k,
         (SELECT string_agg((ARRAY['Finished in Silver over red leather.','The cabin is trimmed in black vinyl.','The seats are upholstered in tan and brown cloth.',
            'It is refinished in dark green over tan cloth, not original.','Power is sent to the rear wheels.','Power is sent to the transaxle.','The 5.7-liter V8 sends power to the rear or all four wheels through a two-speed transfer case.',
            'The 350ci V8 routes power to the front wheels.','Power is delivered to the rear wheels, or the front.','The interior is finished in red leather.','The car was stored indoors for a long time and driven little.'])
            [1 + floor(random() * 11)::int], ' ' ORDER BY w) || ' The sale includes manuals, tools and a clean title in the name of the seller, with records.'
            FROM generate_series(1, 4000) g, generate_series(1, 4) w WHERE w <= 1 + g % 4 GROUP BY g
          UNION ALL SELECT NULL UNION ALL SELECT 'short') x(d) $q$);

-- The description reader, for a stranger, the owner and nobody, on public, private and deleted cars.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
INSERT INTO public.vehicles SELECT ('00000000-0000-0000-0000-00000000000' || g)::uuid, (ARRAY[true, false, NULL])[1 + g % 3],
    CASE WHEN g = 9 THEN now() END, CASE WHEN g > 4 THEN 'aaaaaaaa-0000-0000-0000-000000000001'::uuid END FROM generate_series(1, 9) g;
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data, source_id, extraction_method, submitted_by_user_id)
  SELECT v.id, k, d, s::uuid, m, u::uuid FROM public.vehicles v, unnest(ARRAY['listing', 'comment']::public.observation_kind[]) k,
    (VALUES (NULL::jsonb), ('{"description_capture": true}'), ('{"description_capture": true, "email": "x"}'), ('{"a": 1}')) a(d),
    (VALUES (NULL::uuid), ('e980c7bd-404f-41f6-8a17-1c7cabd1d8a4')) b(s),
    (VALUES (NULL), ('gateway_jsonld_v1'), ('garage_owner_correction_v1'), ('work_order_payment_witness_sign_v1')) c(m),
    (VALUES (NULL::uuid), ('aaaaaaaa-0000-0000-0000-000000000001')) e(u);
CREATE FUNCTION public.t_sorted(uuid[]) RETURNS uuid[] LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(array_agg(x ORDER BY x), '{}') FROM unnest($1) x $$;
SET test.uid = '';
SELECT public.t_same('vehicle_profile_observation_ids, signed out', 'SELECT public.t_sorted(public.vehicle_profile_observation_ids(id)), public.t_sorted(before.vehicle_profile_observation_ids(id)) FROM public.vehicles');
SET test.uid = 'aaaaaaaa-0000-0000-0000-000000000001';
SELECT public.t_same('vehicle_profile_observation_ids, owner', 'SELECT public.t_sorted(public.vehicle_profile_observation_ids(id)), public.t_sorted(before.vehicle_profile_observation_ids(id)) FROM public.vehicles');
SET test.uid = 'aaaaaaaa-0000-0000-0000-000000000002';
SELECT public.t_same('vehicle_profile_observation_ids, stranger', 'SELECT public.t_sorted(public.vehicle_profile_observation_ids(id)), public.t_sorted(before.vehicle_profile_observation_ids(id)) FROM public.vehicles');
DO $check$ BEGIN
  IF (SELECT count(*) FROM public.vehicles WHERE cardinality(public.vehicle_profile_observation_ids(id)) > 0) = 0 THEN
    RAISE EXCEPTION 'the description reader returned nothing, so the comparison proves nothing';
  END IF;
END $check$;

-- 5. The undo restores the start, and refuses a changed function.
ALTER FUNCTION public.vehicle_price_facts(uuid[]) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir revert_20261224235630_record_live_app_readers.sql
\set ON_ERROR_STOP on
ROLLBACK;
ALTER FUNCTION public.vehicle_price_facts(uuid[]) RESET work_mem;
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_recorded r USING (fn) WHERE n.def IS DISTINCT FROM r.def) THEN
    RAISE EXCEPTION 'the undo wrote before it stopped';
  END IF;
END $check$;
\ir revert_20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn) WHERE n.def IS DISTINCT FROM s.def) THEN
    RAISE EXCEPTION 'the undo did not restore the earlier definitions';
  END IF;
END $check$;
\echo 'record_live_app_readers contract passed'
