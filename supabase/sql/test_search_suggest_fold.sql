-- Contract for 20261213101100_search_suggest_fold + 20261213120900_search_suggest_table in a fresh database:
-- search_autocomplete answers from search_suggest (canonical makes, folded families and sub-models), never from a
-- vehicles count, and the fold survives its sources being dropped and recreated.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job (jobid bigserial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$
  DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;

CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  aliases text[], is_active boolean);
CREATE TABLE public.non_auto_makes_excluded (make text, category text, created_at timestamptz DEFAULT now());
CREATE TABLE public.mv_vehicle_name_dictionary (make_l text, model_l text, name_l text, vehicles bigint);
CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text, model text, sold bigint, usd bigint);
CREATE TABLE public.model_name_decodes (brand text, family_key text, model_key text, family text, sub_model text, sub_model_key text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year int, make text, model text, is_public boolean,
  canonical_vehicle_type text, search_vector tsvector, heat_score numeric, deleted_at timestamptz, listing_kind text);
CREATE TABLE public.hero_make_heat (make text PRIMARY KEY, total_heat numeric, vehicle_count integer, computed_at timestamptz);

INSERT INTO public.canonical_makes (canonical_name, display_name, aliases, is_active) VALUES
  ('CHEVROLET', 'Chevrolet', '{chevy,chev,Chevy}', true),
  ('CHEVRON CARS', 'Chevron Cars', '{}', true),
  ('MERCEDES-BENZ', 'Mercedes-Benz', '{mercedes,"mercedes benz"}', true),
  ('PORSCHE', 'Porsche', NULL, true),
  ('FORD', 'Ford', '{}', true),
  ('WINNEBAGO', 'Winnebago', '{}', true),
  ('WINTON', 'Winton', '{}', true);
INSERT INTO public.non_auto_makes_excluded (make, category) VALUES ('WINNEBAGO', 'rv');
INSERT INTO public.mv_vehicle_name_dictionary VALUES
  ('winnebago', 'revel', 'winnebago revel', 541), ('winton', 'six', 'winton six', 31),
  ('chevrolet', 'camaro', 'chevrolet camaro', 900), ('chevrolet', 'corvette', 'chevrolet corvette', 1100),
  ('chevelle', 'ss', 'chevelle ss', 160), ('cheverolet', 'c10', 'cheverolet c10', 25), ('chevy', 'c10', 'chevy c10', 19),
  ('mercedes-benz', '280sl', 'mercedes-benz 280sl', 500), ('mercedes benz', '280sl', 'mercedes benz 280sl', 55), ('porsche', '911', 'porsche 911', 700), ('ford', 'f-150', 'ford f-150', 300);
INSERT INTO public.mv_family_market VALUES
  ('Winnebago', 'revel', 'Revel', 'revel', 'Revel', 37, 1), ('Winton', 'six', 'Six', 'six', 'Six', 13, 1),
  ('Porsche', '911', '911', '911', '911', 50, 1), ('Porsche', '911', '911', '911 carrera coupe', '911 Carrera Coupe', 30, 1),
  ('Porsche', '911', '911', '911 carrera cabriolet', '911 Carrera Cabriolet', 12, 1), ('Porsche', '911', '911', '911 one-off', '911 One-Off', 1, 1),
  ('Mercedes-Benz', 'sl', 'SL', '280sl', '280SL', 40, 1), ('Mercedes-Benz', 'sl', 'SL', '280 sl roadster', '280 SL Roadster', 6, 1),
  ('Ford', 'f-150', 'F-150', 'f-150 raptor', 'F-150 Raptor', 9, 1), ('Ford', 'f-150', 'F-150', 'f-150', 'F-150', 20, 1),
  ('Ford', 'f-1', 'F-1', 'f-1', 'F-1', 7, 1),
  ('Chevrolet', 'camaro', 'Camaro', 'camaro', 'Camaro', 25, 1),
  ('Chevrolet', 'other', NULL, 'chevy thing', 'Chevy Thing', 99, 1);
INSERT INTO public.model_name_decodes VALUES
  ('Winnebago', 'revel', 'revel', 'Revel', 'Revel', 'revel'), ('Winton', 'six', 'six', 'Six', 'Six', 'six'),
  ('Porsche', '911', '911', '911', '911', '911'), ('Porsche', '911', '911 carrera coupe', '911', '911 Carrera', '911 carrera'),
  ('Porsche', '911', '911 carrera cabriolet', '911', '911 Carrera', '911 carrera'), ('Porsche', '911', '911 one-off', '911', '911 One-Off', '911 one off'),
  ('Mercedes-Benz', 'sl', '280sl', 'SL', '280SL', '280sl'), ('Mercedes-Benz', 'sl', '280 sl roadster', 'SL', '280SL', '280sl'),
  ('Ford', 'f-150', 'f-150 raptor', 'F-150', 'F-150 Raptor', 'f 150 raptor'), ('Ford', 'f-150', 'f-150', 'F-150', 'F-150', 'f 150'),
  ('Ford', 'f-1', 'f-1', 'F-1', 'F-1', 'f 1'), ('Chevrolet', 'camaro', 'camaro', 'Camaro', 'Camaro', 'camaro'),
  ('Chevrolet', 'other', 'chevy thing', NULL, 'Chevy Thing', 'chevy thing');
INSERT INTO public.vehicles (year, make, model, is_public, canonical_vehicle_type, search_vector) VALUES
  (1967, 'Ford', 'Mustang', true, 'CAR', to_tsvector('english', '1967 Ford Mustang')),
  (1967, 'Ford', 'Mustang RV', true, 'RV', to_tsvector('english', '1967 Ford Mustang RV')),
  (1968, 'Ford', 'Mustang', true, NULL, to_tsvector('english', '1968 Ford Mustang'));

\ir ../migrations/20261213101100_search_suggest_fold.sql
\ir ../migrations/20261213120900_search_suggest_table.sql

-- Before the auto-only rule the RV make and its family are offered.
DO $before$
BEGIN
  IF (SELECT count(*) FROM public.search_autocomplete('win', 8) WHERE label ILIKE 'Winnebago%') <> 2 THEN
    RAISE EXCEPTION 'fixture: Winnebago rows expected before the rule';
  END IF;
END
$before$;

\ir ../migrations/20261213130300_search_suggest_auto_only.sql

-- Before 20261213141100 the make count is the canonical spelling alone.
DO $before2$
BEGIN
  IF (SELECT count FROM public.search_autocomplete('merc', 8) WHERE category = 'make') <> 500 THEN
    RAISE EXCEPTION 'fixture: Mercedes-Benz 500 expected before the spelling fold';
  END IF;
END
$before2$;

-- canonical_make_labels comes with the readers migration; its other function bodies are not exercised here.
SET check_function_bodies = off;
\ir ../migrations/20261213133300_readers_canonical_make_labels.sql
SET check_function_bodies = on;
\ir ../migrations/20261213141100_search_suggest_make_count_all_spellings.sql

DO $t$
DECLARE r record; v_n int; v_txt text;
BEGIN
  -- chev: one Chevrolet make row (aliases chev / chevy fold into it; Chevelle and Cheverolet are not makes), its
  -- count is the public vehicles under the canonical spelling.
  SELECT count(*), string_agg(label || '=' || count, ',' ORDER BY label) INTO v_n, v_txt
    FROM public.search_autocomplete('chev', 8) WHERE category = 'make';
  IF v_txt <> 'Chevrolet=2019' THEN RAISE EXCEPTION 'chev makes: %', v_txt; END IF;
  IF EXISTS (SELECT 1 FROM public.search_autocomplete('Chevy', 8) WHERE category = 'make' AND label <> 'Chevrolet')
     OR NOT EXISTS (SELECT 1 FROM public.search_autocomplete('Chevy', 8) WHERE category = 'make') THEN
    RAISE EXCEPTION 'chevy does not fold to Chevrolet';
  END IF;
  -- chev also offers Chevrolet's families (keyed "brand family"); a name with no family is not offered.
  IF NOT EXISTS (SELECT 1 FROM public.search_autocomplete('chev', 8) WHERE category = 'model' AND label = 'Chevrolet Camaro'
                    AND value = E'Chevrolet\tCamaro' AND count = 25) THEN RAISE EXCEPTION 'chev: no Chevrolet Camaro'; END IF;
  IF EXISTS (SELECT 1 FROM public.search_autocomplete('chev', 50) WHERE label ILIKE '%thing%') THEN RAISE EXCEPTION 'unfamilied name offered'; END IF;

  -- win: a make in non_auto_makes_excluded is not offered, nor its families; Winton stays.
  SELECT string_agg(category || ':' || label, '|' ORDER BY category, label) INTO v_txt FROM public.search_autocomplete('Win', 10);
  IF v_txt IS DISTINCT FROM 'make:Winton|model:Winton Six' THEN RAISE EXCEPTION 'win: %', v_txt; END IF;

  -- merc: one Mercedes-Benz row counting both spellings (500 + 55); chev counts chevrolet + chevy (2000 + 19).
  SELECT string_agg(label || '=' || count, ',') INTO v_txt FROM public.search_autocomplete('merc', 8) WHERE category = 'make';
  IF v_txt IS DISTINCT FROM 'Mercedes-Benz=555' THEN RAISE EXCEPTION 'merc: %', v_txt; END IF;
  SELECT string_agg(label || '=' || count, ',') INTO v_txt FROM public.search_autocomplete('mercedes b', 8) WHERE category = 'make';
  IF v_txt IS DISTINCT FROM 'Mercedes-Benz=555' THEN RAISE EXCEPTION 'mercedes b: %', v_txt; END IF;

  -- 911: the family first with its sales, then the folded sub-model once (two names, 42 sales); a one-sale label is out.
  SELECT string_agg(label || '=' || count || '=' || replace(value, E'\t', '>'), ' | ' ORDER BY count DESC) INTO v_txt
    FROM public.search_autocomplete('911', 8);
  IF v_txt <> 'Porsche 911=93=Porsche>911 | Porsche 911 Carrera=42=Porsche>911>911 Carrera' THEN RAISE EXCEPTION '911: %', v_txt; END IF;
  SELECT string_agg(label, '|' ORDER BY count DESC) INTO v_txt FROM public.search_autocomplete('porsche 911 c', 8);
  IF v_txt <> 'Porsche 911 Carrera' THEN RAISE EXCEPTION 'porsche 911 c: %', v_txt; END IF;

  -- 280sl / 280 SL / mercedes 280: the folded label with both names' sales.
  FOR r IN SELECT * FROM unnest(ARRAY['280sl', '280SL', '  mercedes-benz   280s', 'mercedesbenz280']) q LOOP
    SELECT string_agg(label || '=' || count, '|') INTO v_txt FROM public.search_autocomplete(r.q, 8) WHERE category = 'model';
    IF v_txt <> 'Mercedes-Benz 280SL=46' THEN RAISE EXCEPTION '%: %', r.q, v_txt; END IF;
  END LOOP;

  -- f-1 and f1 both reach F-150, F-1 and the Raptor.
  FOR r IN SELECT * FROM unnest(ARRAY['f-1', 'f1', 'F 1']) q LOOP
    SELECT string_agg(label || '=' || count, '|' ORDER BY count DESC) INTO v_txt FROM public.search_autocomplete(r.q, 8);
    IF v_txt IS DISTINCT FROM 'Ford F-150=29|Ford F-150 Raptor=9|Ford F-1=7' THEN RAISE EXCEPTION '%: %', r.q, v_txt; END IF;
  END LOOP;

  -- The limit applies to each section; empty input and LIKE wildcards return nothing.
  IF (SELECT count(*) FROM public.search_autocomplete('f-1', 1)) <> 1 THEN RAISE EXCEPTION 'limit not applied'; END IF;
  FOR r IN SELECT * FROM unnest(ARRAY['', '   ', '%', '_', '%or', NULL]) q LOOP
    IF EXISTS (SELECT 1 FROM public.search_autocomplete(r.q, 8)) THEN RAISE EXCEPTION 'input [%] returned rows', r.q; END IF;
  END LOOP;

  -- Vehicles: only for a year plus a word, public auto rows, newest first.
  IF EXISTS (SELECT 1 FROM public.search_autocomplete('mustang', 8) WHERE category = 'vehicle') THEN RAISE EXCEPTION 'vehicle rows without a year'; END IF;
  SELECT string_agg(label, '|') INTO v_txt FROM public.search_autocomplete('1967 mustang', 8) WHERE category = 'vehicle';
  IF v_txt IS DISTINCT FROM '1967 Ford Mustang' THEN RAISE EXCEPTION '1967 mustang: %', v_txt; END IF;

  -- anon can call the function and cannot read the relation; the refresh is one daily job calling the function; the
  -- materialized view is gone, so nothing depends on mv_family_market.
  IF NOT has_function_privilege('anon', 'public.search_autocomplete(text, integer)', 'EXECUTE')
     OR has_table_privilege('anon', 'public.search_suggest', 'SELECT')
     OR has_function_privilege('anon', 'public.search_suggest_refresh()', 'EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname = 'refresh-search-suggest' AND schedule = '20 10 * * *'
         AND command LIKE 'SET client_min_messages = error;%SELECT public.search_suggest_refresh();') <> 1 THEN
    RAISE EXCEPTION 'refresh job missing';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_matviews WHERE matviewname = 'mv_search_suggest') THEN RAISE EXCEPTION 'view still there'; END IF;

  -- A second refresh changes nothing; a new sale moves one count; a removed family leaves.
  IF (public.search_suggest_refresh() - 'rows' - 'before') <> '{"deleted":0,"inserted_or_changed":0}'::jsonb THEN
    RAISE EXCEPTION 'idle refresh wrote rows';
  END IF;
  UPDATE public.mv_family_market SET sold = 26 WHERE brand = 'Chevrolet' AND family_key = 'camaro';
  DELETE FROM public.mv_family_market WHERE brand = 'Ford' AND family_key = 'f-1';
  DELETE FROM public.model_name_decodes WHERE brand = 'Ford' AND family_key = 'f-1';
  PERFORM public.search_suggest_refresh();
  IF (SELECT count FROM public.search_autocomplete('camaro', 3) WHERE category = 'model') <> 26 THEN RAISE EXCEPTION 'count not refreshed'; END IF;
  SELECT string_agg(label, '|' ORDER BY count DESC) INTO v_txt FROM public.search_autocomplete('f-1', 8);
  IF v_txt IS DISTINCT FROM 'Ford F-150|Ford F-150 Raptor' THEN RAISE EXCEPTION 'removed family still offered: %', v_txt; END IF;

  -- mv_family_market dropped and recreated empty (as its own migrations do): the drop is not blocked, the refresh
  -- refuses, and the stored suggestions keep answering.
  SELECT count(*) INTO v_n FROM public.search_suggest;
  DROP TABLE public.mv_family_market;
  CREATE TABLE public.mv_family_market (brand text, family_key text, family text, model_key text, model text, sold bigint, usd bigint);
  BEGIN
    PERFORM public.search_suggest_refresh();
    RAISE EXCEPTION 'refresh replaced the fold from an empty source';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'search_suggest_refresh: new set has%' THEN RAISE; END IF;
  END;
  IF (SELECT count(*) FROM public.search_suggest) <> v_n
     OR NOT EXISTS (SELECT 1 FROM public.search_autocomplete('911', 8)) THEN RAISE EXCEPTION 'suggestions lost'; END IF;
END
$t$;

-- Re-applying the migration is a no-op apart from the guarded refresh, which refuses on the emptied source.
SELECT 'search_suggest_fold contract ok' AS result;
