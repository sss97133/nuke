-- Contract for 20261224235630_record_live_app_readers and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- The starting state is each function's last migrated definition, taken from the undo file. Checked: a changed function
-- stops the migration and nothing is written; the migration leaves exactly the recorded definitions; a second run writes
-- no catalog row; the undo restores the start; and the rewritten functions that need no production tables give the same
-- answers as the migrated ones. From production's own state it rewrites one function, to restore a comment. Of the bodies that
-- read production tables, only the axle reader is run here, on made-up rows; the rest are only created, and 12 of them are
-- checked to hold the migrated query word for word.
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
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.role', true), '') $$;
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition',
  'media', 'splice', 'ownership', 'work_record');
CREATE TABLE public.vehicle_identity_marks (id uuid);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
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
  IF (SELECT count(*) FROM public.t_live) <> 56 OR (SELECT count(*) FROM public.t_main) <> 55 THEN
    RAISE EXCEPTION 'expected 56 recorded and 55 earlier definitions, read % and %',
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

-- 3b. From production's state on 2026-12-24 (every function recorded but the axle reader, which lacks one comment) it
-- rewrites the axle reader and nothing else, and only comment lines are added to it.
DO $live$
DECLARE d text := (SELECT def FROM public.t_live WHERE fn = 'public.vehicle_axle_type_evidence(uuid)');
BEGIN
  d := regexp_replace(d, '  -- definer_readers_scan_rules_v1[^\n]*\n(  --[^\n]*\n)*', '');
  EXECUTE d;
  IF md5(pg_get_functiondef('public.vehicle_axle_type_evidence(uuid)'::regprocedure)) <> 'ffeda59f44187f0842d3f0beeb635ace' THEN
    RAISE EXCEPTION 'without its restored comment the axle reader is not production''s definition';
  END IF;
END $live$;
DROP TABLE public.t_recorded;
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;
\ir ../migrations/20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF (SELECT array_agg(fn) FROM public.t_now n JOIN public.t_recorded r USING (fn) WHERE n.written_by IS DISTINCT FROM r.written_by)
       IS DISTINCT FROM ARRAY['public.vehicle_axle_type_evidence(uuid)']
     OR EXISTS (SELECT FROM public.t_now n JOIN public.t_live l USING (fn) WHERE n.def IS DISTINCT FROM l.def) THEN
    RAISE EXCEPTION 'on production''s state it should rewrite the axle reader only';
  END IF;
END $check$;
DROP TABLE public.t_recorded;
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;

-- 3c. These read production tables, so they are not run here. Their migrated query is inside the recorded body word for
-- word: only the plpgsql wrapper and the plan setting are new.
DO $check$
DECLARE r record; n int := 0;
BEGIN
  FOR r IN
    SELECT fn, btrim(regexp_replace(split_part(m.def, '$function$', 2), '\s+', ' ', 'g'), ' ;') AS query,
           regexp_replace(split_part(l.def, '$function$', 2), '\s+', ' ', 'g') AS body
      FROM public.t_main m JOIN public.t_live l USING (fn)
     WHERE fn ~ '^public\.(accounting_activity_runs|get_first_image_batch|held_assets_read|identity_vehicle_relation|image_stage_coverage|keyed_claims_by_part|market_day_over_day|read_vehicle_taxonomy_fold|vehicle_hold|vehicle_profile_evidence|vehicle_tie_first_hand_evidence|verify_vehicle_claim)\('
  LOOP
    n := n + 1;
    IF position(r.query IN r.body) = 0 OR length(r.body) - length(r.query) > 120 THEN
      RAISE EXCEPTION '% changed more than its wrapper', r.fn;
    END IF;
  END LOOP;
  IF n <> 12 THEN RAISE EXCEPTION 'expected 12 wrapped readers, read %', n; END IF;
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

-- The axle reader, old and new, over made-up receipts and photo readings. The two word functions are the migrated ones;
-- the line kind, line system and photo rules are stand-ins that keep every branch reachable.
\set axle_words `sed -n '/^CREATE OR REPLACE FUNCTION public.axle_type_from_words/,/^\$\$;/p' supabase/migrations/20261120090000_facet_axle_type_from_evidence.sql`
\set axle_printed `sed -n '/^CREATE OR REPLACE FUNCTION public.axle_printed_words/,/^\$\$;/p' supabase/migrations/20261120090000_facet_axle_type_from_evidence.sql`
:axle_words
:axle_printed
CREATE TABLE public.receipts (id int PRIMARY KEY, vendor_name text, receipt_date date, is_superseded boolean, duplicate_of int);
CREATE TABLE public.receipt_vehicle_links (vehicle_id uuid REFERENCES public.vehicles(id), receipt_id int REFERENCES public.receipts(id), status text, retired_at timestamptz, page_date date);
CREATE TABLE public.receipt_items (id uuid DEFAULT gen_random_uuid(), receipt_id int REFERENCES public.receipts(id), description text, part_number text,
  total_price numeric, hours numeric, line_date date, performer text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, user_id uuid);
CREATE TABLE public.image_scan_rules_compiled (surface text, rules text[]);
ALTER TABLE public.vehicle_observations ADD observed_at timestamptz, ADD is_superseded boolean, ADD superseded_by uuid;
-- Read by vehicle_user_has_access, empty here.
CREATE TABLE public.admin_users (user_id uuid, is_active boolean);
CREATE TABLE public.ownership_verifications (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, status text);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, granted_by uuid, is_active boolean, role text);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, status text, role text);
CREATE TABLE public.organization_vehicles (vehicle_id uuid REFERENCES public.vehicles(id), organization_id uuid, relationship_type text, status text, linked_by_user_id uuid);
CREATE TABLE public.organization_contributors (organization_id uuid, user_id uuid, status text, role text);
CREATE FUNCTION public.image_scan_rules(text) RETURNS text[] LANGUAGE sql STABLE AS $$ SELECT ARRAY['x'] $$;
CREATE FUNCTION public.image_scan_metadata_for_viewer(m jsonb, p_user uuid, p_vehicle uuid, p_rules text[]) RETURNS jsonb LANGUAGE sql STABLE AS
  $$ SELECT CASE WHEN p_user = auth.uid() THEN m ELSE m #- '{byok_deep_analysis,text_regions}' END $$;
CREATE FUNCTION public.receipt_line_system(d text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN d ~* 'rear|axle|diff' THEN 'axle' END $$;
CREATE FUNCTION public.receipt_line_kind(d text, pn text, tp numeric, h numeric, ld date, pf text) RETURNS text LANGUAGE sql IMMUTABLE AS
  $$ SELECT CASE WHEN h > 0 THEN 'labor' WHEN d ~* 'note' THEN 'note' WHEN tp > 0 THEN 'part' END $$;

INSERT INTO public.vehicles (id, is_public, user_id) VALUES
  ('a0000000-0000-0000-0000-000000000001', true, 'aaaaaaaa-0000-0000-0000-000000000009'),
  ('a0000000-0000-0000-0000-000000000002', false, 'aaaaaaaa-0000-0000-0000-000000000009');
INSERT INTO public.receipts SELECT g, 'Shop ' || g, date '2020-01-01' + g, g = 5, CASE WHEN g = 6 THEN 1 END FROM generate_series(1, 8) g;
INSERT INTO public.receipt_vehicle_links
  SELECT v.id, g, CASE WHEN g = 7 THEN 'proposed' ELSE 'linked' END, CASE WHEN g = 8 THEN now() END, CASE WHEN g = 2 THEN date '2021-01-01' END
    FROM generate_series(1, 8) g, public.vehicles v WHERE v.id::text LIKE 'a0000000%';
INSERT INTO public.receipt_items (receipt_id, description, part_number, total_price, hours, line_date)
  SELECT g, d, pn, tp, h, ld
    FROM generate_series(1, 8) g,
         unnest(ARRAY['repair rear end posi', 'rear end locker', 'note: open diff in rear', 'open rear cover', 'non-posi rear axle',
                      'limited slip additive', 'install spool in rear axle', 'posi or open diff rear']) d,
         (VALUES (NULL, 10, NULL, NULL), ('P1', 10, NULL, date '2019-05-05'), (NULL, 10, 2, date '2999-01-01'), (NULL, NULL, NULL, NULL)) x(pn, tp, h, ld);
INSERT INTO public.vehicle_images SELECT ('b0000000-0000-0000-0000-00000000000' || g)::uuid,
  CASE WHEN g % 2 = 0 THEN 'aaaaaaaa-0000-0000-0000-000000000009'::uuid END FROM generate_series(1, 9) g;
INSERT INTO public.vehicle_observations (vehicle_id, kind, extraction_method, observed_at, is_superseded, superseded_by, structured_data) -- ALLOW_RAW_TESTIMONY_WRITE: fixture rows in a disposable database
  SELECT v.id, 'condition', CASE WHEN k = 8 THEN 'other_method' ELSE 'reviewed_image_analysis_v1' END,
         timestamptz '2022-02-02' + g * interval '1 day', k = 7, CASE WHEN k = 9 THEN gen_random_uuid() END, jsonb_strip_nulls(jsonb_build_object(
           'image_id', CASE WHEN g = 9 THEN 'not-an-id' ELSE 'b0000000-0000-0000-0000-00000000000' || (1 + (g + k) % 8) END,
           'components_seen', c, 'text_regions', x))
    FROM public.vehicles v, generate_series(1, 9) g, generate_series(1, 9) k,
         (VALUES ('[{"label": "rear differential"}]'::jsonb), ('[{"label": "diff cover"}]'), ('[{"label": "limited slip differential"}, {"label": "tire"}]'),
                 ('[{"label": "locker"}]'), ('[{"label": "axle locker"}, {"label": "posi rear end"}]'), ('{"label": "axle"}'), (NULL)) cs(c),
         (VALUES ('[{"text": "USE LIMITED SLIP DIFF. LUBE ONLY"}]'::jsonb), ('[{"text": "posi"}, {"text": "locker"}]'), ('[{"text": "gear oil"}]'), ('"posi"'), (NULL)) ts(x)
   WHERE v.id::text LIKE 'a0000000%';
DO $before$ BEGIN
  EXECUTE replace((SELECT def FROM public.t_main WHERE fn = 'public.vehicle_axle_type_evidence(uuid)'),
                  'FUNCTION public.vehicle_axle_type_evidence(', 'FUNCTION before.vehicle_axle_type_evidence(');
END $before$;
\set axle_same 'SELECT (SELECT jsonb_agg(to_jsonb(n) ORDER BY to_jsonb(n)::text) FROM public.vehicle_axle_type_evidence(v.id) n), (SELECT jsonb_agg(to_jsonb(o) ORDER BY to_jsonb(o)::text) FROM before.vehicle_axle_type_evidence(v.id) o) FROM public.vehicles v'
SET test.uid = '';
SELECT public.t_same('vehicle_axle_type_evidence, signed out', :'axle_same');
SET test.role = 'service_role';
SELECT public.t_same('vehicle_axle_type_evidence, service role', :'axle_same');
SET test.role = '';
SET test.uid = 'aaaaaaaa-0000-0000-0000-000000000009';
SELECT public.t_same('vehicle_axle_type_evidence, owner', :'axle_same');
DO $check$ BEGIN
  IF (SELECT count(DISTINCT (origin, axle_type)) FROM public.vehicles v, public.vehicle_axle_type_evidence(v.id)) < 6
     OR (SELECT count(*) FROM public.vehicle_axle_type_evidence('a0000000-0000-0000-0000-000000000002') WHERE printed IS NOT NULL AND origin = 'photo_text') = 0 THEN
    RAISE EXCEPTION 'the axle rows do not reach every kind of evidence, so the comparison proves little';
  END IF;
END $check$;
SELECT v.is_public, origin, axle_type, count(*) FROM public.vehicles v, public.vehicle_axle_type_evidence(v.id) GROUP BY 1, 2, 3 ORDER BY 1, 2, 3;

-- 5. The undo restores the start, and refuses a changed function.
ALTER FUNCTION public.viewer_identity_bridge(uuid) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir revert_20261224235630_record_live_app_readers.sql
\set ON_ERROR_STOP on
ROLLBACK;
ALTER FUNCTION public.viewer_identity_bridge(uuid) RESET work_mem;
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_recorded r USING (fn) WHERE n.def IS DISTINCT FROM r.def) THEN
    RAISE EXCEPTION 'the undo wrote before it stopped';
  END IF;
END $check$;
-- The batch reader stays while another function calls it, as production's vehicle_price_facts does, and goes when none does.
CREATE FUNCTION public.t_caller() RETURNS bigint LANGUAGE sql STABLE AS
  $$ SELECT count(*) FROM public.vehicle_sale_price_untrusted_read_batch(ARRAY[]::uuid[]) $$;
\ir revert_20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn)
              WHERE n.def IS DISTINCT FROM s.def AND fn <> 'public.vehicle_sale_price_untrusted_read_batch(uuid[])') THEN
    RAISE EXCEPTION 'the undo did not restore the earlier definitions';
  END IF;
  IF to_regprocedure('public.vehicle_sale_price_untrusted_read_batch(uuid[])') IS NULL THEN
    RAISE EXCEPTION 'the undo dropped a reader that is still called';
  END IF;
END $check$;
DROP FUNCTION public.t_caller();
\ir revert_20261224235630_record_live_app_readers.sql
DO $check$ BEGIN
  IF to_regprocedure('public.vehicle_sale_price_untrusted_read_batch(uuid[])') IS NOT NULL THEN
    RAISE EXCEPTION 'the undo kept a reader that nothing calls';
  END IF;
END $check$;
\echo 'record_live_app_readers contract passed'
