-- Contract for 20261224235830_record_more_live_app_readers and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- The starting state is each function's last migrated definition, taken from the undo file. Checked: a changed function
-- stops the migration and nothing is written; the migration leaves exactly the recorded definitions; a second run, which
-- is production's case, writes no catalog row; 24 bodies hold the migrated query word for word; the undo restores the
-- start and keeps two later patches; and vehicle_facet_norm and image_scan_metadata_for_viewer answer the same;
-- and get_make_model_terminal opens the cohort that was asked for, a 1969 Malibu, where the older text opens Chevelle.
-- Not run here: the 29 bodies that read production tables. They are created with check_function_bodies off, so this
-- proves neither that their SQL runs nor that the 7 other rewritten ones answer the same.
-- get_make_model_terminal_by_subject runs only as far as the stored page a visitor gets.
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
CREATE TYPE public.image_scan_rule AS (kind text, path text[], keys text[], parent integer, match_key text, match_value text, min_alnum integer);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, license_plate text);
CREATE FUNCTION public.vehicle_viewer_tied(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT current_setting('test.tied', true) = 'yes' $$;

CREATE FUNCTION public.axle_type_from_words(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT substring($1 FROM '(front|rear|4x4)') $$;

-- The two files as text, and the definitions inside them.
\set migration_text `cat supabase/migrations/20261224235830_record_more_live_app_readers.sql`
\set undo_text `cat supabase/sql/revert_20261224235830_record_more_live_app_readers.sql`
CREATE TABLE public.t_live AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'migration_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$live\$\n(.*?)\n\$live\$\);', 'g') m;
CREATE TABLE public.t_main AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'undo_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$main\$\n(.*?)\n\$main\$\);', 'g') m;
DO $start$
DECLARE r record;
BEGIN
  IF (SELECT count(*) FROM public.t_live) <> 33 OR (SELECT count(*) FROM public.t_main) <> 33
     OR EXISTS (SELECT fn FROM public.t_live EXCEPT SELECT fn FROM public.t_main) THEN
    RAISE EXCEPTION 'expected 33 recorded and the same 33 earlier definitions, read % and %',
      (SELECT count(*) FROM public.t_live), (SELECT count(*) FROM public.t_main);
  END IF;
  FOR r IN SELECT def FROM public.t_main LOOP EXECUTE r.def; END LOOP;
END $start$;

CREATE VIEW public.t_now AS
  SELECT l.fn, rtrim(pg_get_functiondef(to_regprocedure(l.fn)), E'\n') AS def,
         (SELECT p.xmin::text FROM pg_proc p WHERE p.oid = to_regprocedure(l.fn)) AS written_by
    FROM public.t_live l;
CREATE TABLE public.t_start AS SELECT * FROM public.t_now;

-- 1. A function that is on neither definition stops the file, and nothing is written.
ALTER FUNCTION public.vehicle_work_orders_read(uuid, uuid, integer) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir ../migrations/20261224235830_record_more_live_app_readers.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn)
              WHERE n.def IS DISTINCT FROM s.def AND fn <> 'public.vehicle_work_orders_read(uuid,uuid,integer)')
     OR (SELECT def FROM public.t_now WHERE fn = 'public.vehicle_work_orders_read(uuid,uuid,integer)') NOT LIKE '%work_mem%' THEN
    RAISE EXCEPTION 'the migration wrote over a changed function, or wrote others before it stopped';
  END IF;
END $check$;
ALTER FUNCTION public.vehicle_work_orders_read(uuid, uuid, integer) RESET work_mem;

-- 2. From the migrated definitions it reaches exactly the recorded ones.
\ir ../migrations/20261224235830_record_more_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_live l USING (fn) WHERE n.def IS DISTINCT FROM l.def) THEN
    RAISE EXCEPTION 'a definition differs from the recorded text';
  END IF;
END $check$;

-- 3. On the recorded definitions (production) it writes nothing.
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;
\ir ../migrations/20261224235830_record_more_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_recorded r USING (fn)
              WHERE n.written_by IS DISTINCT FROM r.written_by OR n.def IS DISTINCT FROM r.def) THEN
    RAISE EXCEPTION 'a second run wrote to pg_proc';
  END IF;
END $check$;

-- 4. Every function but the 9 rewritten ones holds its migrated query word for word: only a wrapper and the plan
-- setting are new.
DO $check$
DECLARE r record; n int := 0;
BEGIN
  FOR r IN
    SELECT fn, btrim(regexp_replace(split_part(m.def, '$function$', 2), '\s+', ' ', 'g'), ' ;') AS query,
           regexp_replace(split_part(l.def, '$function$', 2), '\s+', ' ', 'g') AS body,
           regexp_replace(split_part(m.def, '$function$', 1), 'LANGUAGE \w+', 'LANGUAGE x') AS head_was,
           regexp_replace(replace(split_part(l.def, '$function$', 1), E' SET plan_cache_mode TO ''force_generic_plan''\n', ''),
                          'LANGUAGE \w+', 'LANGUAGE x') AS head_is
      FROM public.t_main m JOIN public.t_live l USING (fn)
  LOOP
    IF r.head_is <> r.head_was THEN RAISE EXCEPTION '% changed a setting or its signature', r.fn; END IF;
    CONTINUE WHEN r.fn IN (
      'public.get_vehicle_specs(uuid[],boolean,jsonb)',
      'public.image_scan_metadata_for_viewer(jsonb,uuid,uuid,image_scan_rule[])',
      'public.receipt_work_judgment_qualification(uuid)',
      'public.receipt_work_lines(uuid,integer,integer)',
      'public.vehicle_card_face_live(uuid[])',
      'public.vehicle_facet_items(uuid,text)',
      'public.vehicle_facet_observation_ids(uuid)',
      'public.vehicle_machine_shop_lines(uuid)',
      'public.get_make_model_terminal(text,text,integer,text)');
    n := n + 1;
    IF position(r.query IN r.body) = 0 OR length(r.body) - length(r.query) > 130 THEN
      RAISE EXCEPTION '% changed more than its wrapper', r.fn;
    END IF;
  END LOOP;
  IF n <> 24 THEN RAISE EXCEPTION 'expected 24 wrapped readers, read %', n; END IF;
END $check$;

-- 5. Same answers. The migrated versions are loaded beside the live ones, in schema before.
CREATE SCHEMA before;
DO $before$
DECLARE r record;
BEGIN
  FOR r IN SELECT def FROM public.t_main WHERE fn ~ '^public\.(vehicle_facet_norm|image_scan_metadata_for_viewer)\(' LOOP
    EXECUTE regexp_replace(r.def, 'FUNCTION public\.', 'FUNCTION before.');
  END LOOP;
END $before$;
CREATE FUNCTION public.t_same(p_what text, p_sql text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n bigint; bad bigint; answered bigint;
BEGIN
  EXECUTE format('SELECT count(*), count(*) FILTER (WHERE a IS DISTINCT FROM b), count(DISTINCT a) FROM (%s) x(a, b)', p_sql)
    INTO n, bad, answered;
  IF bad > 0 OR answered < 2 THEN RAISE EXCEPTION '%: % of % inputs differ, % distinct answers', p_what, bad, n, answered; END IF;
  RAISE WARNING 'same: % (% inputs, % distinct answers)', p_what, n, answered;
END $$;

SELECT setseed(0.42);
CREATE TABLE public.t_values AS
  SELECT string_agg((ARRAY['5.7','350','350ci','5,7 liter','1/2','ton','2wd','4x4','awd','turbo','hydra','th400','4','four','-speed','speed','manual',
           'automatic','pdk','dual-clutch','cvt','blue','dark','metallic','1969','1,234','miles','v8','built','red over tan','coupe','convertible',
           'rwd','front','rear','3.73:1','4.10','255/60r15','15 inch','mid-engine','','N/A','unknown'])[1 + floor(random() * 43)::int],
           (ARRAY[' ','-',''])[1 + floor(random() * 3)::int]) AS v
    FROM generate_series(1, 6000) g, generate_series(1, 1 + g % 4) GROUP BY g;
INSERT INTO public.t_values VALUES (NULL), (''), (' '), ('15'), ('15 inch'), ('17"'), ('16-inch'), ('255/60R15'), ('235/45ZR17'), ('31x10.50R15'), ('1970'), ('built 1985 usa');
SELECT public.t_same('vehicle_facet_norm ' || k, format('SELECT public.vehicle_facet_norm(%1$L, v), before.vehicle_facet_norm(%1$L, v) FROM public.t_values', k))
  FROM unnest(ARRAY['axle_type', 'configuration', 'displacement', 'layout', 'number', 'ratio', 'text', 'tire_diameter_in', 'transmission_type', 'year']) k;

INSERT INTO public.vehicles VALUES ('00000000-0000-4000-8000-000000000001', 'ABC 1234'), ('00000000-0000-4000-8000-000000000002', NULL);
CREATE TABLE public.t_meta AS
  SELECT g, (CASE WHEN g % 40 = 0 THEN '["x"]'::jsonb ELSE
           jsonb_strip_nulls(jsonb_build_object('scene', 'shop', 'n', g,
             'secret', CASE WHEN g % 3 = 0 THEN 'hide' END,
             'deep', CASE WHEN g % 2 = 0 THEN jsonb_build_object('gps', g, 'text', CASE WHEN g % 5 = 0 THEN 'plate abc-1234 seen' ELSE 'none' END) END,
             'items', CASE WHEN g % 4 = 0 THEN jsonb_build_array(jsonb_build_object('type', 'plate', 'v', 'A'), jsonb_build_object('type', 'wheel')) END,
             'other', CASE WHEN g % 7 = 0 THEN 'x' END)) END) AS meta,
         ('00000000-0000-4000-8000-00000000000' || (1 + g % 2))::uuid AS vehicle_id
    FROM generate_series(1, 400) g;
CREATE TABLE public.t_rules AS SELECT ARRAY[
  ('node', '{}', '{secret}', NULL, NULL, NULL, NULL), ('node', '{deep}', '{gps}', 1, NULL, NULL, NULL),
  ('served', NULL, '{scene,n,deep,items}', NULL, NULL, NULL, NULL),
  ('array_element', '{items}', NULL, NULL, 'type', 'plate', NULL),
  ('vehicle_value', NULL, NULL, NULL, 'license_plate', NULL, 4)]::public.image_scan_rule[] AS rules;
DO $viewers$
DECLARE v record;
BEGIN
  FOR v IN SELECT * FROM (VALUES ('anon', '', 'no'), ('authenticated', '00000000-0000-4000-8000-0000000000aa', 'no'),
                                 ('authenticated', '00000000-0000-4000-8000-0000000000aa', 'yes'),
                                 ('authenticated', '00000000-0000-4000-8000-0000000000bb', 'no'), ('service_role', '', 'no')) x(role, uid, tied) LOOP
    PERFORM set_config('test.role', v.role, false), set_config('test.uid', v.uid, false), set_config('test.tied', v.tied, false);
    PERFORM public.t_same(format('image_scan_metadata_for_viewer as %s, tied %s', v.role, v.tied),
      $q$SELECT public.image_scan_metadata_for_viewer(meta, '00000000-0000-4000-8000-0000000000bb', vehicle_id, rules),
                before.image_scan_metadata_for_viewer(meta, '00000000-0000-4000-8000-0000000000bb', vehicle_id, rules)
           FROM public.t_meta, public.t_rules$q$);
  END LOOP;
  PERFORM set_config('test.role', 'anon', false), set_config('test.uid', '', false), set_config('test.tied', 'no', false);
  IF EXISTS (SELECT FROM public.t_meta, public.t_rules
              WHERE public.image_scan_metadata_for_viewer(meta, NULL, vehicle_id, rules)::text ~* 'secret|gps|"plate"|other'
                 OR (vehicle_id = '00000000-0000-4000-8000-000000000001'
                     AND public.image_scan_metadata_for_viewer(meta, NULL, vehicle_id, rules)::text ~* 'abc-1234')) THEN
    RAISE EXCEPTION 'a signed-out viewer was served a withheld value';
  END IF;
END $viewers$;

-- 6. get_make_model_terminal opens the cohort that was asked for. Chevelle lists malibu as an alias and comes first.
CREATE TABLE public.canonical_models (make text, canonical_model text, aliases text[]);
CREATE TABLE public.make_model_profiles (subject_id uuid PRIMARY KEY, canonical_make text, canonical_model text, grain text,
  year integer, year_start integer);
CREATE TABLE public.make_model_terminal_snapshot (subject_id uuid PRIMARY KEY REFERENCES public.make_model_profiles(subject_id),
  payload jsonb, computed_at timestamptz);
INSERT INTO public.canonical_models VALUES ('Chevrolet', 'Chevelle', ARRAY['chevelle malibu', 'malibu']), ('Chevrolet', 'Malibu', ARRAY['malibu']);
INSERT INTO public.make_model_profiles VALUES
  ('00000000-0000-4000-8000-0000000000c1', 'CHEVROLET', 'Chevelle', 'year', 1969, NULL),
  ('00000000-0000-4000-8000-0000000000c2', 'CHEVROLET', 'Malibu', 'year', 1969, NULL),
  ('00000000-0000-4000-8000-0000000000c3', 'CHEVROLET', 'Chevelle', 'year', 1970, NULL);
INSERT INTO public.make_model_terminal_snapshot
  SELECT subject_id, jsonb_build_object('resolved', true, 'page', canonical_model || ' ' || year), now() FROM public.make_model_profiles;
DO $before$ BEGIN
  EXECUTE regexp_replace((SELECT def FROM public.t_main WHERE fn LIKE 'public.get_make_model_terminal(%'), 'FUNCTION public\.', 'FUNCTION before.');
END $before$;
DO $cohort$
DECLARE r record; v_now jsonb; v_was jsonb;
BEGIN
  PERFORM set_config('test.role', 'anon', false);
  FOR r IN SELECT * FROM (VALUES
    ('Malibu', 1969, 'Malibu 1969', 'Chevelle 1969'),          -- the case the rewrite is for
    ('malibu', 1969, 'Malibu 1969', 'Chevelle 1969'),
    ('Chevelle', 1969, 'Chevelle 1969', 'Chevelle 1969'),
    ('Chevelle Malibu', 1969, 'Chevelle 1969', 'Chevelle 1969'), -- an alias still opens its model
    ('Malibu', 1970, 'Chevelle 1970', 'Chevelle 1970'),        -- no Malibu cohort that year: the alias answers
    ('Malibu', 1971, NULL, NULL), ('Nova', 1969, NULL, NULL)) x(model, year, page, page_was) LOOP
    v_now := public.get_make_model_terminal('Chevrolet', r.model, r.year);
    v_was := before.get_make_model_terminal('Chevrolet', r.model, r.year);
    IF v_now ->> 'page' IS DISTINCT FROM r.page OR v_was ->> 'page' IS DISTINCT FROM r.page_was
       OR (v_now ->> 'resolved')::boolean IS DISTINCT FROM (r.page IS NOT NULL)
       OR v_now #>> '{cohort,model}' IS DISTINCT FROM (CASE WHEN r.page IS NOT NULL AND lower(r.model) = 'malibu' AND r.year = 1969 THEN 'Malibu'
                                                          WHEN r.page IS NOT NULL THEN 'Chevelle' END) THEN
      RAISE EXCEPTION '% %: opens %, the older text %', r.year, r.model, v_now, v_was;
    END IF;
  END LOOP;
END $cohort$;

-- 7. The undo restores the start, and keeps what two later migrations patched into the live bodies.
\ir revert_20261224235830_record_more_live_app_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn) WHERE n.def IS DISTINCT FROM s.def) THEN
    RAISE EXCEPTION 'the undo did not restore the migrated definitions';
  END IF;
  IF (SELECT def FROM public.t_now WHERE fn = 'public.get_vehicle_specs(uuid)') NOT LIKE '%public_prose_redaction_v1%jsonb_redact_contact%'
     OR (SELECT def FROM public.t_now WHERE fn = 'public.vehicle_card_face_live(uuid[])') NOT LIKE '%viewer_text.vehicle_description(v.id)%' THEN
    RAISE EXCEPTION 'the undo dropped a later patch';
  END IF;
END $check$;
\echo 'record_more_live_app_readers: passed'
