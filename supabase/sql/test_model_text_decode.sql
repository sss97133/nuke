-- Contract for 20261210093100_model_text_decode in a fresh dm_refinement_* database: stub the tables and writers the
-- migration touches, apply it, then check the decoder on fixed model strings and the tick's fold.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_model_text_decode: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE TABLE public.vehicle_decode_rules (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL,
  make text, model text, code text, year_min int, year_max int, qualifiers jsonb NOT NULL DEFAULT '{}', value jsonb NOT NULL DEFAULT '{}',
  citation_url text, citation_title text, citation_locator text, cited_on date, created_at timestamptz NOT NULL DEFAULT now(),
  superseded_by uuid, superseded_at timestamptz, citation_class text NOT NULL DEFAULT 'web_reference',
  citation_document_id uuid, citation_chunk_id uuid, citation_page int);
CREATE UNIQUE INDEX vehicle_decode_rules_current_unique ON public.vehicle_decode_rules (rule_key, COALESCE(make, ''), COALESCE(model, ''),
  COALESCE(code, ''), COALESCE(year_min, 0), COALESCE(year_max, 0), COALESCE(citation_url, citation_chunk_id::text)) WHERE superseded_at IS NULL;
INSERT INTO public.vehicle_decode_rules (rule_key, make, code, citation_url) VALUES ('engine_stamp_code', 'Pontiac', 'WS', 'https://example.com/x');
CREATE TABLE public.platform_config (config_key text, config_value jsonb);
CREATE FUNCTION public.model_fold_config() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"decoder":"text_code_decode_v2"}'::jsonb $$;
CREATE TABLE public.vehicle_facet_claim_roles (role text, field text, item_key text);
CREATE TABLE public.data_set_item_kinds (item_key text);
CREATE TABLE public.code_reading_polarity_rules (rule_key text);
CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text, model text, sold bigint, usd bigint);
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY);
INSERT INTO public.canonical_makes VALUES ('19005c04-1102-42a2-ae10-d8c37d456b91');
CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, canonical_model text, year_start int,
  canonical_series text);
INSERT INTO public.canonical_models (make, canonical_model) VALUES ('Chevrolet', 'Corvette');
CREATE TABLE public.canonical_make_model_rules (id bigserial PRIMARY KEY, make_text text, model_pattern text, canonical_make_id uuid,
  year_min int, year_max int, rule text, source_url text, run_id text);
CREATE TABLE public.listing_kind_rules (id serial PRIMARY KEY, match_pattern text, exclude_pattern text, target_kind text,
  require_no_full_vin boolean, rationale text, evidence jsonb, created_by text, active boolean NOT NULL DEFAULT true);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, model text, year int, vin text, listing_kind text,
  deleted_at timestamptz);
CREATE TABLE public.mv_treemap_outcomes (id uuid, model text);
CREATE TABLE public.writer_calls (writer text, args jsonb);
CREATE FUNCTION public.canonical_make_model_rule_match(p_make text, p_model text, p_year int)
  RETURNS TABLE(rule_id bigint, canonical_make_id uuid) LANGUAGE sql STABLE AS $$
  SELECT r.id, r.canonical_make_id FROM public.canonical_make_model_rules r
   WHERE lower(p_make) = lower(r.make_text) AND lower(p_model) ~ r.model_pattern AND (r.year_max IS NULL OR p_year <= r.year_max) $$;
CREATE FUNCTION public.resync_vehicle_canonical_make(p_ids uuid[], p_apply boolean) RETURNS jsonb LANGUAGE sql AS $$
  INSERT INTO public.writer_calls VALUES ('resync_vehicle_canonical_make', to_jsonb(p_ids)) RETURNING '{}'::jsonb $$;
CREATE FUNCTION public.classify_listing_kind(p_model text, p_vin text) RETURNS integer LANGUAGE sql STABLE AS $$
  SELECT r.id FROM public.listing_kind_rules r WHERE r.active AND p_model ~* r.match_pattern
     AND (r.exclude_pattern IS NULL OR p_model !~* r.exclude_pattern) ORDER BY r.id LIMIT 1 $$;
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_actor text, p_reason text) RETURNS jsonb LANGUAGE sql AS $$
  INSERT INTO public.writer_calls VALUES ('correct_vehicle_sale_provenance_batch', p_rows) RETURNING '{}'::jsonb $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;

INSERT INTO public.vehicles (id, make, model, year, vin) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Ford', 'Mustang Pony', 1960, NULL),
  ('00000000-0000-0000-0000-000000000002', 'Ford', 'Mustang Coupe', 1965, NULL),
  ('00000000-0000-0000-0000-000000000003', 'Ford', 'Mustang 1 Specification Sheet', 1962, NULL);
INSERT INTO public.mv_treemap_outcomes VALUES ('00000000-0000-0000-0000-000000000003', 'Mustang 1 Specification Sheet'),
  ('00000000-0000-0000-0000-000000000002', 'Mustang Coupe');
INSERT INTO public.mv_family_market VALUES
  ('Ford', 'mustang', 'Mustang', 'shelby gt500', 'Shelby GT500', 3, 300000),
  ('Ford', 'mustang', 'Mustang', 'mustang shelby gt500 coupe', 'Mustang Shelby GT500 Coupe', 2, 200000),
  ('Ford', 'mustang', 'Mustang', 'mustang gt fastback 4-speed', 'Mustang GT Fastback 4-Speed', 1, 50000),
  ('Ford', 'mustang', 'Mustang', 'mustang coupe', 'Mustang Coupe', 4, 80000),
  ('Ford', 'mustang', 'Mustang', 'mustang convertible 3-speed', 'Mustang Convertible 3-Speed', 2, 40000),
  ('Chevrolet', 'bel air', 'Bel Air', 'bel air 2-door hardtop', 'Bel Air 2-Door Hardtop', 1, 30000),
  ('Ford', 'other', NULL, 'other thing', 'Other Thing', 1, 100);

\ir ../migrations/20261210093100_model_text_decode.sql

DO $applied$
DECLARE v_n int;
BEGIN
  SELECT count(*) INTO v_n FROM public.vehicle_decode_rules WHERE rule_key = 'model_text_token' AND superseded_at IS NULL;
  IF v_n < 100 THEN RAISE EXCEPTION 'model_text_token rules: % rows', v_n; END IF;
  IF (SELECT count(*) FROM public.model_name_decodes) <> 6 THEN
    RAISE EXCEPTION 'seed tick decoded % names, expected 6 (family "other" is left out)', (SELECT count(*) FROM public.model_name_decodes);
  END IF;
  -- the fold: three Mustang strings, two keyed names
  IF (SELECT count(DISTINCT sub_model_key) FROM public.model_name_decodes WHERE family_key = 'mustang') <> 3 THEN
    RAISE EXCEPTION 'Mustang names fold to % sub-models, expected 3 (Shelby GT500, GT, Mustang)',
      (SELECT string_agg(DISTINCT sub_model, ', ') FROM public.model_name_decodes WHERE family_key = 'mustang');
  END IF;
  IF (SELECT year_start FROM public.canonical_models WHERE canonical_model = 'Corvette') IS DISTINCT FROM 1953 THEN
    RAISE EXCEPTION 'Corvette window not set';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.writer_calls WHERE writer = 'resync_vehicle_canonical_make'
                  AND args = '["00000000-0000-0000-0000-000000000001"]'::jsonb) THEN
    RAISE EXCEPTION 'the 1960 Mustang Pony did not go to resync_vehicle_canonical_make: %', (SELECT jsonb_agg(w) FROM public.writer_calls w);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.writer_calls WHERE writer = 'correct_vehicle_sale_provenance_batch'
                  AND args @> '[{"vehicle_id":"00000000-0000-0000-0000-000000000003"}]'::jsonb
                  AND NOT args @> '[{"vehicle_id":"00000000-0000-0000-0000-000000000002"}]'::jsonb) THEN
    RAISE EXCEPTION 'the spec sheet did not go to correct_vehicle_sale_provenance_batch alone';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'model-name-decode' AND command LIKE 'SET client_min_messages = error;%') THEN
    RAISE EXCEPTION 'cron model-name-decode not scheduled with the notice prefix';
  END IF;
  -- re-running the tick is a no-op until a name or the rules change
  IF (public.model_name_decode_tick_v1(100)->>'decoded')::int <> 0 THEN RAISE EXCEPTION 'second tick re-decoded unchanged names'; END IF;
  UPDATE public.mv_family_market SET model = 'Mustang Coupe 4-Speed' WHERE model_key = 'mustang coupe';
  IF (public.model_name_decode_tick_v1(100)->>'decoded')::int <> 1 THEN RAISE EXCEPTION 'a changed model string was not re-decoded'; END IF;
END $applied$;

DO $t$
DECLARE r record; got record; n int := 0;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('Ford','Mustang','Mustang GT Coupe 5-Speed','Mustang GT','GT','COUPE','5-Speed',false),
    ('Ford','Mustang','Mustang Shelby GT500 Carbon Fiber Track Pack','Mustang Shelby GT500','SHELBY_GT500',NULL,NULL,false),
    ('Ford','Mustang','Shelby GT500','Mustang Shelby GT500','SHELBY_GT500',NULL,NULL,false),
    ('Ford','Mustang','Mustang Fastback 5-Speed','Mustang',NULL,'FASTBACK','5-Speed',false),
    ('Ford','Mustang','Mustang Boss 302 Laguna Seca','Mustang Boss 302','BOSS_302',NULL,NULL,false),
    ('Ford','Mustang','Mustang Fastback Shelby Tribute 4-Speed','Mustang · Tribute / clone',NULL,'FASTBACK','4-Speed',true),
    ('Ford','Mustang','Mustang Mach 1 Fastback','Mustang Mach 1','MACH_1','FASTBACK',NULL,false),
    ('Ford','Mustang','Mustang SVT Cobra R','Mustang SVT Cobra R','SVT_COBRA_R',NULL,NULL,false),
    ('Ford','Mustang','Mustang 428 Cobra Jet','Mustang',NULL,NULL,NULL,false),
    ('Porsche','911','911 Carrera 4S Cabriolet 6-Speed','911 Carrera 4S','CARRERA_4S','CONVERTIBLE','6-Speed',false),
    ('Porsche','911','911 Turbo S Coupe','911 Turbo S','TURBO_S','COUPE',NULL,false),
    ('Porsche','911','911SC Targa','911 SC','SC','TARGA',NULL,false),
    ('Porsche','911','911 Carrera 3.2 Coupe','911 Carrera','CARRERA','COUPE',NULL,false),
    ('Porsche','911','911 GT3 RS Weissach','911 GT3 RS','GT3_RS',NULL,NULL,false),
    ('Porsche','911','911 2.4 S','911 S','S',NULL,NULL,false),
    ('Chevrolet','Corvette','Corvette Z06 Coupe 3LZ Z07 7-Speed','Corvette Z06','Z06','COUPE','7-Speed',false),
    ('Chevrolet','Corvette','Corvette Convertible L79 327/350 4-Speed','Corvette',NULL,'CONVERTIBLE','4-Speed',false),
    ('Chevrolet','Camaro','CAMARO Z/28 2 DOOR COUPE','Camaro Z/28','Z28','COUPE',NULL,false),
    ('Chevrolet','Camaro','Camaro RS/SS Convertible','Camaro RS/SS','RS_SS','CONVERTIBLE',NULL,false),
    ('Chevrolet','Camaro','Camaro Z28 IROC-Z','Camaro IROC-Z','IROC_Z',NULL,NULL,false),
    ('Chevrolet','Bel Air','Bel Air 2-Door Hardtop','Bel Air',NULL,'HARDTOP',NULL,false),
    ('Ford','Custom','Custom','Custom',NULL,NULL,NULL,false)
  ) AS v(brand, family, model, sub_model, trim_code, body_code, trans_label, held) LOOP
    SELECT x.sub_model, x.slots #>> '{trim,code}' AS trim_code, x.slots #>> '{body,code}' AS body_code,
           x.slots #>> '{transmission,label}' AS trans_label, x.badge_held_by IS NOT NULL AS held
      INTO got FROM public.model_text_decode_v1(ARRAY[r.brand], ARRAY[r.family], ARRAY[r.model]) x;
    IF got.sub_model IS DISTINCT FROM r.sub_model
       OR (CASE WHEN got.held THEN NULL ELSE got.trim_code END) IS DISTINCT FROM r.trim_code
       OR got.body_code IS DISTINCT FROM r.body_code
       OR (r.trans_label IS NOT NULL AND got.trans_label IS DISTINCT FROM r.trans_label)
       OR got.held IS DISTINCT FROM r.held THEN
      RAISE EXCEPTION 'model_text_decode_v1: % / % / "%" gave sub_model=% trim=% body=% trans=% held=%; expected % % % % %',
        r.brand, r.family, r.model, got.sub_model, got.trim_code, got.body_code, got.trans_label, got.held,
        r.sub_model, r.trim_code, r.body_code, r.trans_label, r.held;
    END IF;
    n := n + 1;
  END LOOP;
  RAISE NOTICE 'model_text_decode_v1: % cases pass', n;
END $t$;
