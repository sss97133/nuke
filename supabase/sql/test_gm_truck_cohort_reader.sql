-- Contract: gm_truck_cohort_reader (20261213184700). Run from the repository root in an empty PG17 database.
\set ON_ERROR_STOP on
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job(jobid serial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job(jobname, schedule, command) VALUES (n, s, c)
     ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid::bigint $$;
DO $$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), is_public boolean DEFAULT true, deleted_at timestamptz);
CREATE TABLE public.vehicle_nomenclature (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), year int, make text, model text, trim text,
  series text, body_designation text, drive_type text, driven_wheels text, weight_class text, bed_length text, bed_style text, cab_style text,
  is_dually boolean, is_special_edition boolean, special_edition_name text, package_code text, engine_factory text, engine_current text,
  transmission_type text, factory_ac boolean, build_class text, vin_format text, conflicts jsonb, decode_scope text, source text);
CREATE TABLE public.model_groups (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), group_key text NOT NULL UNIQUE, platform_id uuid NOT NULL,
  maker text NOT NULL, axis text NOT NULL, label text NOT NULL, year_from int, year_to int);
-- guardrail-allow(center-key-fk): model_group_members.vehicle_id: stub of the table 20261213163700 creates (it keys it there)
CREATE TABLE public.model_group_members (group_id uuid NOT NULL, vehicle_id uuid NOT NULL, platform_id uuid NOT NULL, axis text NOT NULL,
  PRIMARY KEY (vehicle_id, platform_id, axis));
-- guardrail-allow(center-key-fk): mv_family_sales.vehicle_id: stub of a materialized view
CREATE TABLE public.mv_family_sales(vehicle_id uuid, usd bigint, sale_date date, brand text DEFAULT 'Chevrolet', model text DEFAULT 'K10', year int DEFAULT 1979);
CREATE TABLE public.vehicle_decode_rules(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text, make text, code text, year_min int, year_max int, value jsonb, superseded_at timestamptz);
CREATE TABLE public.gm_truck_decode_state(id boolean PRIMARY KEY DEFAULT true, sales_done boolean NOT NULL DEFAULT false);
INSERT INTO public.gm_truck_decode_state VALUES (true, true);
INSERT INTO public.vehicle_decode_rules(rule_key, code, value, year_min, year_max) VALUES ('truck_candidate', 'model_text', '{"pattern":"k10|c10|silverado|blazer"}', NULL, NULL),
  ('truck_vin_format', 'gm_truck_1972_80', '{}', 1972, 1980), ('truck_text_token', 'se_454', '{"special_edition":"454 SS"}', 1990, 1993);
-- guardrail-allow(center-key-fk): classified_asks_live.vehicle_id: stub of the existing live-asks fold
CREATE TABLE public.classified_asks_live (vehicle_id uuid, current_price numeric, listed_at timestamptz, live_until timestamptz, source_platform text, year int);

\ir ../migrations/20261213184700_gm_truck_cohort_reader.sql
\ir ../migrations/20261213184700_gm_truck_cohort_reader.sql

\ir ../migrations/20261213191900_gm_truck_acceptance_read_only.sql
\ir ../migrations/20261213191900_gm_truck_acceptance_read_only.sql

DO $test$
DECLARE p uuid := gen_random_uuid(); g3 uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); r jsonb; v uuid; i int; priv uuid;
BEGIN
  INSERT INTO public.model_groups VALUES (p, 'gm_ck', p, 'General Motors', 'platform', 'GM C/K', 1947, 2006),
    (g3, 'gm_ck_gen3', p, 'General Motors', 'generation', 'C/K 1973-87 (R/V to 1991)', 1973, 1991),
    (g2, 'gm_ck_gen2', p, 'General Motors', 'generation', 'C/K 1967-72', 1967, 1972);
  -- 24 K10 short 4WD of 1973-87: 12 sold in the last year at 30,000..41,000, 12 the year before at 20,000..31,000
  FOR i IN 1..24 LOOP
    INSERT INTO public.vehicles DEFAULT VALUES RETURNING id INTO v;
    INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, model, series, drive_type, weight_class, driven_wheels, bed_length, body_designation, decode_scope, source, conflicts)
      VALUES (v, 1979, CASE WHEN i % 4 = 0 THEN 'GMC' ELSE 'Chevrolet' END, 'Pickup', CASE WHEN i % 4 = 0 THEN 'K1500' ELSE 'K10' END, 'K', '1500', '4WD', 'short', 'pickup', 'in', 'gm_truck_decode_v1', '{}');
    INSERT INTO public.model_group_members VALUES (g3, v, p, 'generation');
    INSERT INTO public.mv_family_sales(vehicle_id, usd, sale_date) VALUES (v, CASE WHEN i <= 12 THEN 29000 + i * 1000 ELSE 7000 + i * 1000 END,
                                               CASE WHEN i <= 12 THEN current_date - 30 * i + 20 ELSE current_date - 365 - 20 * (i - 12) END);
  END LOOP;
  -- unsold trucks of the cohort with live asks: two under the median, one over, one on a private vehicle, one expired
  FOR i IN 1..5 LOOP
    INSERT INTO public.vehicles(is_public) VALUES (i <> 4) RETURNING id INTO v;
    IF i = 4 THEN priv := v; END IF;
    INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, model, series, drive_type, weight_class, driven_wheels, bed_length, body_designation, decode_scope, source, conflicts)
      VALUES (v, 1980, 'Chevrolet', 'Pickup', 'K10', 'K', '1500', '4WD', 'short', 'pickup', 'in', 'gm_truck_decode_v1', '{}');
    INSERT INTO public.model_group_members VALUES (g3, v, p, 'generation');
    INSERT INTO public.classified_asks_live VALUES (v, (ARRAY[15000, 22000, 90000, 9000, 8000])[i], now() - i * interval '1 day',
                                                    CASE WHEN i = 5 THEN now() - interval '1 hour' ELSE now() + interval '2 days' END, 'craigslist', 1980);
  END LOOP;
  -- same generation, a Blazer on the K10 series with no bed read; a year conflict; another generation; an owner's row: none of them in the K10 short row
  INSERT INTO public.vehicles DEFAULT VALUES RETURNING id INTO v;
  INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, series, drive_type, weight_class, driven_wheels, body_designation, decode_scope, source, conflicts) VALUES (v, 1985, 'Chevrolet', 'K10', 'K', '1500', '4WD', 'utility', 'in', 'gm_truck_decode_v1', '{}');
  INSERT INTO public.model_group_members VALUES (g3, v, p, 'generation'); INSERT INTO public.mv_family_sales(vehicle_id, usd, sale_date) VALUES (v, 500000, current_date - 10);
  INSERT INTO public.vehicles DEFAULT VALUES RETURNING id INTO v;
  INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, series, drive_type, weight_class, driven_wheels, bed_length, body_designation, decode_scope, source, conflicts) VALUES (v, 1985, 'Chevrolet', 'K10', 'K', '1500', '4WD', 'short', 'pickup', 'in', 'gm_truck_decode_v1', '{"year":{"vin":1971,"stored":1985}}');
  INSERT INTO public.model_group_members VALUES (g3, v, p, 'generation'); INSERT INTO public.mv_family_sales(vehicle_id, usd, sale_date) VALUES (v, 500000, current_date - 10);
  INSERT INTO public.vehicles DEFAULT VALUES RETURNING id INTO v;
  INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, series, drive_type, weight_class, driven_wheels, bed_length, body_designation, decode_scope, source, conflicts) VALUES (v, 1970, 'Chevrolet', 'K10', 'K', '1500', '4WD', 'short', 'pickup', 'in', 'gm_truck_decode_v1', '{}');
  INSERT INTO public.model_group_members VALUES (g2, v, p, 'generation'); INSERT INTO public.mv_family_sales(vehicle_id, usd, sale_date) VALUES (v, 500000, current_date - 10);
  INSERT INTO public.vehicles DEFAULT VALUES RETURNING id INTO v;
  INSERT INTO public.vehicle_nomenclature(vehicle_id, year, make, series, drive_type, weight_class, driven_wheels, bed_length, body_designation, decode_scope, source) VALUES (v, 1979, 'Chevrolet', 'K10', 'K', '1500', '4WD', 'short', 'pickup', NULL, 'user_input');
  INSERT INTO public.model_group_members VALUES (g3, v, p, 'generation'); INSERT INTO public.mv_family_sales(vehicle_id, usd, sale_date) VALUES (v, 500000, current_date - 10);

  r := public.gm_truck_cohort_refresh();
  ASSERT (r ->> 'cohorts')::int > 0, r::text;
  -- the Chevrolet K10 and the GMC K1500 are one cohort, asked for in either spelling; make splits it
  r := public.gm_truck_cohort('gm_ck_gen3', 'K10', 'Short', '4x4', 'pickup');
  ASSERT r - 'cohort' = public.gm_truck_cohort('gm_ck_gen3', 'k-1500', 'short', '4WD', 'Pickup') - 'cohort' AND (r ->> 'found')::boolean, 'series spelling';
  ASSERT (public.gm_truck_cohort('gm_ck_gen3', 'K10', 'short', '4WD', 'pickup', 'GMC') ->> 'sold')::int = 6;
  ASSERT (r ->> 'found')::boolean AND (r ->> 'sold')::int = 24 AND (r ->> 'vehicles')::int = 29, r::text;
  ASSERT (r ->> 'median_usd')::numeric = 30500, r::text;                       -- 20,000..41,000 in steps of 1,000
  ASSERT (r #>> '{last_12_months,sold}')::int = 12 AND (r #>> '{last_12_months,median_usd}')::numeric = 35500
     AND (r #>> '{prior_12_months,sold}')::int = 12 AND (r #>> '{prior_12_months,median_usd}')::numeric = 25500, r::text;
  -- 12 sales a year is too few for a trend: no number
  ASSERT r ->> 'change_12m' IS NULL AND r ->> 'change_12m_basis' LIKE 'too few%', r::text;
  -- live asks: public and unexpired only; under the median, newest first
  ASSERT (r ->> 'live_asks')::int = 3 AND (r ->> 'asks_below_median')::int = 2, r::text;
  ASSERT (r #>> '{asks_below_median_newest,0,ask_usd}')::numeric = 15000 AND (r #>> '{asks_below_median_newest,1,ask_usd}')::numeric = 22000, r::text;
  ASSERT r::text NOT LIKE '%' || priv::text || '%', 'private vehicle in a public answer';
  -- any body: the Blazer on the same series joins; it is never in the pickup rows. The conflict row, the other
  -- generation and the owner row are in none.
  ASSERT (public.gm_truck_cohort('gm_ck_gen3', 'K10', NULL, '4WD', 'pickup') ->> 'sold')::int = 24;
  ASSERT (public.gm_truck_cohort('gm_ck_gen3', 'K10', NULL, '4WD', 'utility') ->> 'sold')::int = 1;
  r := public.gm_truck_cohort('gm_ck_gen3', 'K10', NULL, '4WD');
  ASSERT (r ->> 'sold')::int = 25 AND (r ->> 'vehicles')::int = 30, r::text;
  ASSERT (public.gm_truck_cohort('gm_ck_gen3') ->> 'sold')::int = 25;
  ASSERT (public.gm_truck_cohort('gm_ck_gen2', 'K10', 'short', '4WD') ->> 'sold')::int = 1;
  ASSERT NOT (public.gm_truck_cohort('gm_ck_gen3', 'C10', 'short', '2WD') ->> 'found')::boolean;
  -- a cohort that empties leaves the snapshot
  DELETE FROM public.model_group_members WHERE group_id = g2;
  r := public.gm_truck_cohort_refresh();
  ASSERT (r ->> 'removed')::int > 0 AND NOT (public.gm_truck_cohort('gm_ck_gen2') ->> 'found')::boolean, r::text;

  -- the acceptance check: nine items, stored once a day
  ASSERT (SELECT count(*) = 9 AND count(DISTINCT item) = 9 FROM public.gm_truck_collector_acceptance());
  ASSERT (SELECT pass AND n = 24 FROM public.gm_truck_collector_acceptance() WHERE item = 9), 'item 9';
  ASSERT (SELECT NOT pass FROM public.gm_truck_collector_acceptance() WHERE item = 1), 'item 1 passes with one generation empty';
  ASSERT (SELECT NOT pass AND n = 1 AND of_n = 15 FROM public.gm_truck_collector_acceptance() WHERE item = 6), 'item 6 counts listed editions with a rule';
  ASSERT (SELECT NOT pass AND n = 18 AND of_n = 120 FROM public.gm_truck_collector_acceptance() WHERE item = 7), 'item 7 counts make-years with a layout';
  -- nothing that measures the fold passes while the sold fold is unfinished
  UPDATE public.gm_truck_decode_state SET sales_done = false;
  ASSERT (SELECT bool_and(NOT pass) FROM public.gm_truck_collector_acceptance() WHERE item IN (1, 2, 3, 4, 5, 8)), 'pass on a half-done fold';
  ASSERT public.gm_truck_acceptance_record() = 9 AND public.gm_truck_acceptance_record() = 9;
  ASSERT (SELECT count(*) FROM public.gm_truck_acceptance_runs) = 9;

  ASSERT has_function_privilege('anon', 'public.gm_truck_cohort(text,text,text,text,text,text)', 'EXECUTE');
  ASSERT NOT has_function_privilege('anon', 'public.gm_truck_cohort_refresh()', 'EXECUTE');
  ASSERT NOT has_function_privilege('anon', 'public.gm_truck_collector_acceptance()', 'EXECUTE');
  ASSERT NOT has_table_privilege('anon', 'public.gm_truck_cohort_snapshot', 'SELECT');
  ASSERT (SELECT count(*) FROM cron.job WHERE jobname IN ('gm-truck-cohort-refresh', 'gm-truck-acceptance')) = 2;
  RAISE NOTICE 'gm_truck_cohort_reader contract: ok';
END $test$;

-- the check is readable from a read-only transaction (scripts/data/q.sh runs one)
BEGIN READ ONLY;
DO $ro$ BEGIN ASSERT (SELECT count(*) = 9 FROM public.gm_truck_collector_acceptance()), 'nine items, read only'; END $ro$;
COMMIT;
