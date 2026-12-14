-- Contract: gm_truck_nomenclature_decode_v1 (20261213171300). Run from the repository root in an empty PG17 database.
-- Every VIN below is made up (layout only); no stored vehicle is quoted.
\set ON_ERROR_STOP on
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job(jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job(jobname, schedule, command) VALUES (n, s, c)
     ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid::bigint $$;
DO $$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), is_public boolean DEFAULT true, year int, make text, model text, vin text, title text,
  listing_title text, bat_listing_title text, description text, highlights text, equipment text, modifications text,
  status text, deleted_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_decode_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL, make text, model text, code text,
  year_min integer, year_max integer, qualifiers jsonb NOT NULL DEFAULT '{}'::jsonb, value jsonb NOT NULL,
  citation_url text CHECK (citation_url ~ '^https?://'), citation_title text, citation_locator text, cited_on date,
  created_at timestamptz NOT NULL DEFAULT now(), superseded_by uuid, superseded_at timestamptz,
  citation_class text DEFAULT 'web_reference');
CREATE UNIQUE INDEX vehicle_decode_rules_current_unique ON public.vehicle_decode_rules
  (rule_key, coalesce(make, ''), coalesce(model, ''), coalesce(code, ''), coalesce(year_min, 0), coalesce(year_max, 0), citation_url)
  WHERE superseded_at IS NULL;
CREATE TABLE public.vehicle_nomenclature (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  year integer, make text, model text, trim text, series text, body_designation text, drive_type text, weight_class text,
  wheelbase text, bed_length text, cab_style text, is_dually boolean DEFAULT false, is_diesel boolean DEFAULT false,
  is_hd boolean DEFAULT false, is_special_edition boolean DEFAULT false, special_edition_name text, package_code text,
  interior_trim_code text, exterior_color_code text, paint_code text, oem_model_code text, oem_chassis_code text,
  confidence_score integer DEFAULT 50, source text DEFAULT 'user_input', created_by uuid,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT unique_vehicle_nomenclature UNIQUE (vehicle_id));
-- guardrail-allow(center-key-fk): mv_family_sales.vehicle_id: stub of a materialized view; the test needs a sale whose vehicle row is gone
CREATE TABLE public.mv_family_sales(vehicle_id uuid, brand text, family_key text, model text, year int, source text, usd bigint, sale_date date);

\ir ../migrations/20261213171300_gm_truck_nomenclature_decode.sql
CREATE TABLE public._t_first AS SELECT count(*) AS n FROM public.vehicle_decode_rules;
\ir ../migrations/20261213171300_gm_truck_nomenclature_decode.sql

CREATE FUNCTION pg_temp.f(d jsonb, k text) RETURNS text LANGUAGE sql AS $$ SELECT d #>> ARRAY['facts', k, 'value'] $$;

DO $test$
DECLARE d jsonb; r jsonb; a uuid; b uuid; c uuid; o uuid; pv uuid; n int; v1 text;
BEGIN
  -- applying twice adds no rule and no second job; every rule row carries its citation
  ASSERT (SELECT count(*) FROM public.vehicle_decode_rules) = (SELECT t.n FROM public._t_first t), 're-apply added rules';
  ASSERT (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key LIKE 'truck\_%') > 300;
  ASSERT NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules WHERE rule_key LIKE 'truck\_%'
                        AND (citation_url IS NULL OR citation_title IS NULL OR cited_on IS NULL)), 'rule without citation';
  ASSERT (SELECT count(*) FROM cron.job WHERE jobname = 'gm-truck-nomenclature-decode') = 1;
  ASSERT (SELECT schedule !~ '^(\*|0|\*/15|0,15,30,45) ' FROM cron.job WHERE jobname = 'gm-truck-nomenclature-decode'), 'job on the quarter-hour';
  ASSERT NOT has_function_privilege('anon', 'public.gm_truck_nomenclature_tick_v1(integer,integer)', 'EXECUTE');
  ASSERT NOT has_function_privilege('authenticated', 'public.gm_truck_nomenclature_tick_v1(integer,integer)', 'EXECUTE');
  ASSERT has_function_privilege('service_role', 'public.gm_truck_nomenclature_tick_v1(integer,integer)', 'EXECUTE');

  -- series, drive and body come from the VIN; trim and options from the words; each value names its source and rule
  d := public.gm_truck_decode_v1(1978, 'GMC', 'TKL148Z500001', '1978 GMC K1500 Sierra Classic 4x4',
                                 'short-bed Wideside with a TH400 and factory air conditioning');
  ASSERT d ->> 'scope' = 'in' AND d ->> 'vin_format' = 'gm_truck_1972_80', d::text;
  ASSERT pg_temp.f(d, 'series') = 'K1500' AND pg_temp.f(d, 'driven_wheels') = '4WD' AND pg_temp.f(d, 'weight_class') = '1500';
  ASSERT pg_temp.f(d, 'body_designation') = 'pickup' AND pg_temp.f(d, 'trim') = 'Sierra Classic';
  ASSERT pg_temp.f(d, 'bed_length') = 'short' AND pg_temp.f(d, 'bed_style') = 'Wideside' AND pg_temp.f(d, 'factory_ac') = 'true';
  ASSERT pg_temp.f(d, 'transmission_stated') LIKE 'TH400%' AND pg_temp.f(d, 'engine_factory') LIKE '350%';
  ASSERT d #>> '{facts,drive_type,source}' = 'vin' AND d #>> '{facts,trim,source}' = 'title'
     AND d #>> '{facts,bed_length,source}' = 'description' AND (d #>> '{facts,bed_length,confidence}')::int < (d #>> '{facts,drive_type,confidence}')::int;
  ASSERT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x WHERE x.id = (d #>> '{facts,trim,rule_id}')::uuid AND x.rule_key = 'truck_text_token');

  -- a 1979 "Silverado" is a C10 with Silverado trim, not a model
  d := public.gm_truck_decode_v1(1979, 'Chevrolet', 'CCD149F100001', '1979 Chevrolet Silverado', NULL);
  ASSERT pg_temp.f(d, 'series') = 'C10' AND pg_temp.f(d, 'trim') = 'Silverado' AND pg_temp.f(d, 'model') = 'Pickup', d::text;
  -- and after 1998 Silverado is not a trim
  d := public.gm_truck_decode_v1(2004, 'Chevrolet', NULL, '2004 Chevrolet Silverado 2500HD LS Extended Cab 4x4', NULL);
  ASSERT pg_temp.f(d, 'trim') = 'LS' AND pg_temp.f(d, 'weight_class') = '2500' AND pg_temp.f(d, 'cab_style') = 'extended', d::text;

  -- the title says C10, the VIN says four-wheel drive: no value, one conflict; the VIN does not win silently
  d := public.gm_truck_decode_v1(1979, 'Chevrolet', 'CKL149F100001', '1979 Chevrolet C10 Pickup', NULL);
  ASSERT d -> 'facts' -> 'driven_wheels' IS NULL AND d -> 'facts' -> 'series' IS NULL, d::text;
  ASSERT d #>> '{conflicts,driven_wheels,vin}' = '4WD' AND d #>> '{conflicts,driven_wheels,title}' = '2WD', d::text;
  -- stored year against the VIN's year character
  d := public.gm_truck_decode_v1(1979, 'Chevrolet', 'CCL148F100001', '1979 Chevrolet C10', NULL);
  ASSERT d #>> '{conflicts,year,vin}' = '1978', d::text;

  -- no evidence, no value
  d := public.gm_truck_decode_v1(1975, 'Chevrolet', NULL, '1975 Chevrolet Pickup', NULL);
  ASSERT d ->> 'scope' = 'in' AND d -> 'facts' -> 'series' IS NULL AND d -> 'facts' -> 'driven_wheels' IS NULL
     AND d -> 'facts' -> 'trim' IS NULL AND d -> 'facts' -> 'bed_length' IS NULL, d::text;
  -- bare "Custom" is neither a trim nor a modification
  d := public.gm_truck_decode_v1(1968, 'Chevrolet', NULL, '1968 Chevrolet C10 Custom Pickup', NULL);
  ASSERT d -> 'facts' -> 'trim' IS NULL AND d ->> 'build_class' IS NULL AND pg_temp.f(d, 'series') = 'C10', d::text;

  -- bodies on the platform stay distinct; the Blazer top follows the year
  d := public.gm_truck_decode_v1(1972, 'Chevrolet', 'CKE182S100001', '1972 Chevrolet K5 Blazer CST', NULL);
  ASSERT pg_temp.f(d, 'body_designation') = 'utility' AND pg_temp.f(d, 'model') = 'Blazer' AND pg_temp.f(d, 'top_style') = 'full_convertible', d::text;
  d := public.gm_truck_decode_v1(1978, 'Chevrolet', 'CKL188F100001', '1978 Chevrolet K5 Blazer Cheyenne', 'LS swap and a 4-inch suspension lift');
  ASSERT pg_temp.f(d, 'top_style') = 'half_cab' AND d ->> 'build_class' = 'modified' AND d -> 'mods' ?& ARRAY['ls_swap', 'lifted'], d::text;
  d := public.gm_truck_decode_v1(1984, 'Chevrolet', '1GCHC33J5ES100001', '1984 Chevrolet C30 Silverado Crew Cab Diesel', 'numbers-matching and all original');
  ASSERT pg_temp.f(d, 'series') = 'C30' AND pg_temp.f(d, 'cab_style') = 'crew' AND d ->> 'build_class' = 'stock_claimed' AND d -> 'conflicts' = '{}', d::text;

  -- special editions; series digit 4 of 1977-80 is the Big 10
  d := public.gm_truck_decode_v1(1990, 'Chevrolet', NULL, '1990 Chevrolet 454 SS', NULL);
  ASSERT d ->> 'scope' = 'in' AND d -> 'special_editions' ? '454 SS', d::text;
  d := public.gm_truck_decode_v1(1977, 'Chevrolet', 'CCL447F100001', '1977 Chevrolet C10 Bonanza', NULL);
  ASSERT pg_temp.f(d, 'series') = 'C10' AND (d -> 'special_editions' ->> 0) LIKE 'Big 10%', d::text;

  -- not this population: compact line, another truck line (even with a full-size VIN), a later year, a title naming a car
  ASSERT public.gm_truck_decode_v1(1985, 'Chevrolet', NULL, '1985 Chevrolet S-10 Blazer', NULL) ->> 'scope_reason' = 's_series';
  ASSERT public.gm_truck_decode_v1(2003, 'Chevrolet', '1GNEK13T03J100001', '2003 Chevrolet Avalanche 1500 Z71', NULL) ->> 'scope' = 'excluded';
  ASSERT public.gm_truck_decode_v1(2010, 'Chevrolet', NULL, '2010 Chevrolet Silverado', NULL) ->> 'scope_reason' = 'year_outside_1947_2006';
  ASSERT public.gm_truck_decode_v1(1967, 'Chevrolet', 'CE147S100001', '1967 Chevrolet Corvette Convertible C10 Pickup', NULL) ->> 'scope' = 'unclassified';
  ASSERT public.gm_truck_decode_v1(1970, 'Ford', NULL, '1970 Ford F100', NULL) ->> 'scope' = 'unclassified';

  -- the tick: sold trucks first, then the walk; an owner's row is never written
  INSERT INTO public.vehicles(year, make, model, vin, listing_title, created_at)
    VALUES (1978, 'GMC', 'K1500', 'TKL148Z500001', '1978 GMC K1500 Sierra Classic 4x4', now() - interval '3 days') RETURNING id INTO a;
  INSERT INTO public.vehicles(year, make, model, vin, listing_title, created_at)
    VALUES (1979, 'Chevrolet', 'C10', 'CKL149F100001', '1979 Chevrolet C10 Pickup', now() - interval '2 days') RETURNING id INTO b;
  INSERT INTO public.vehicles(year, make, model, listing_title, created_at)
    VALUES (1985, 'Chevrolet', 'S-10 Blazer', '1985 Chevrolet S-10 Blazer', now() - interval '1 day') RETURNING id INTO c;
  INSERT INTO public.vehicles(year, make, model, vin, listing_title, created_at)
    VALUES (1977, 'Chevrolet', 'K5 Blazer', 'CKL187F100001', '1977 Chevrolet K5 Blazer', now() - interval '4 days') RETURNING id INTO o;
  -- vehicle_nomenclature is readable by everyone: a private vehicle gets no row, sold or walked
  INSERT INTO public.vehicles(year, make, model, vin, listing_title, is_public, created_at)
    VALUES (1980, 'Chevrolet', 'K10', 'CKL14AF100001', '1980 Chevrolet K10 Silverado', false, now() - interval '6 hours') RETURNING id INTO pv;
  INSERT INTO public.vehicles(year, make, model, created_at) SELECT 1999, 'Porsche', '911', now() - interval '5 days' FROM generate_series(1, 20);
  INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, model, series, source) VALUES (o, 1977, 'Chevrolet', 'Blazer', 'K5 owner words', 'user_input');
  INSERT INTO public.mv_family_sales VALUES (a, 'GMC', 'k1500', 'K1500', 1978, 'x', 10000, current_date - 5),
                                            (gen_random_uuid(), 'GMC', 'k1500', 'K1500', 1978, 'x', 10000, current_date - 5),
                                            (pv, 'Chevrolet', 'k10', 'K10', 1980, 'x', 10000, current_date - 9);
  r := public.gm_truck_nomenclature_tick_v1(300, 4000);
  ASSERT r ->> 'phase' = 'sold' AND (r ->> 'picked')::int = 3 AND (r ->> 'in_scope')::int = 1, r::text;
  r := public.gm_truck_nomenclature_tick_v1(300, 4000);   -- sold drained (the sale with no vehicle row does not hold it open)
  r := public.gm_truck_nomenclature_tick_v1(300, 4000);
  ASSERT r ->> 'phase' = 'walk', r::text;
  ASSERT (SELECT series = 'K1500' AND driven_wheels = '4WD' AND trim = 'Sierra Classic' AND decode_scope = 'in' AND source = 'gm_truck_decode_v1'
                 AND facts #>> '{series,value}' = 'K1500' AND rules_version = public.gm_truck_rules_version_v1()
            FROM public.vehicle_nomenclature WHERE vehicle_id = a), 'sold truck row';
  ASSERT (SELECT driven_wheels IS NULL AND series IS NULL AND conflicts ? 'driven_wheels' AND weight_class = '1500'
            FROM public.vehicle_nomenclature WHERE vehicle_id = b), 'conflict row';
  ASSERT (SELECT decode_scope = 'excluded' AND scope_reason = 's_series' AND series IS NULL AND facts IS NULL
            FROM public.vehicle_nomenclature WHERE vehicle_id = c), 'excluded row';
  ASSERT (SELECT series = 'K5 owner words' AND source = 'user_input' AND rules_version IS NULL
            FROM public.vehicle_nomenclature WHERE vehicle_id = o), 'owner row was written';
  ASSERT (SELECT count(*) FROM public.vehicle_nomenclature) = 4;
  ASSERT NOT EXISTS (SELECT 1 FROM public.vehicle_nomenclature WHERE vehicle_id = pv), 'private vehicle published';
  ASSERT (SELECT walked = 25 AND sales_done AND errors = 0 AND walk_completed_at IS NOT NULL FROM public.gm_truck_decode_state), 'walk state';

  -- a caught-up tick writes nothing; a changed rule set starts the fold again
  SELECT count(*) INTO n FROM public.vehicle_nomenclature WHERE decoded_at < now() + interval '1 hour';
  r := public.gm_truck_nomenclature_tick_v1(300, 4000);
  ASSERT (r ->> 'picked')::int = 0 AND (r ->> 'walked')::int = 0, r::text;
  v1 := public.gm_truck_rules_version_v1();
  UPDATE public.vehicle_decode_rules SET value = value || '{"trim":"Sierra Classic (test)"}'
   WHERE rule_key = 'truck_text_token' AND make = 'GMC' AND code = 'trim_sierra_classic';
  ASSERT public.gm_truck_rules_version_v1() <> v1;
  r := public.gm_truck_nomenclature_tick_v1(300, 4000);
  ASSERT (SELECT trim = 'Sierra Classic (test)' FROM public.vehicle_nomenclature WHERE vehicle_id = a), 'rule change not folded';
  RAISE NOTICE 'gm_truck_nomenclature_decode contract: ok';
END $test$;

-- gm_truck_tick_skip_record (20261213204100): a yield is written down, work clears the count
\ir ../migrations/20261213204100_gm_truck_tick_skip_record.sql
\ir ../migrations/20261213204100_gm_truck_tick_skip_record.sql
DO $$
DECLARE r jsonb; s public.gm_truck_decode_state%ROWTYPE;
BEGIN
  ASSERT (SELECT command ~ 'gm_truck_nomenclature_tick_run_v1\(300, 4000\)' AND schedule = '2-59/5 * * * *'
            FROM cron.job WHERE jobname = 'gm-truck-nomenclature-decode'), 'job runs the recording tick on the same minutes';
  ASSERT (SELECT count(*) FROM cron.job WHERE jobname = 'gm-truck-nomenclature-decode') = 1;
  ASSERT NOT has_function_privilege('anon', 'public.gm_truck_nomenclature_tick_run_v1(integer,integer)', 'EXECUTE');
  ASSERT NOT has_function_privilege('authenticated', 'public.gm_truck_tick_record_v1(jsonb)', 'EXECUTE');
  ASSERT has_function_privilege('service_role', 'public.gm_truck_nomenclature_tick_run_v1(integer,integer)', 'EXECUTE');
  r := public.gm_truck_tick_record_v1('{"skipped": "disk busy"}');
  r := public.gm_truck_tick_record_v1('{"skipped": "disk busy"}');
  SELECT * INTO s FROM public.gm_truck_decode_state WHERE id;
  ASSERT s.skips_since_work = 2 AND s.skips_total = 2 AND s.last_skip_reason = 'disk busy' AND s.last_skip_at IS NOT NULL, 'two yields counted';
  ASSERT (r ->> 'skips_since_work')::int = 2 AND r ->> 'skipped' = 'disk busy', 'the result still says skipped';
  r := public.gm_truck_nomenclature_tick_run_v1(300, 4000);
  SELECT * INTO s FROM public.gm_truck_decode_state WHERE id;
  ASSERT NOT r ? 'skipped' AND s.skips_since_work = 0 AND s.skips_total = 2 AND s.last_work_at IS NOT NULL AND s.last_tick_at IS NOT NULL,
    'a working tick clears the run of yields and keeps the total';
  BEGIN
    PERFORM public.gm_truck_tick_record_v1(NULL);
    RAISE EXCEPTION 'a null result was recorded';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'a null result was recorded' THEN RAISE; END IF;
  END;
END $$;

