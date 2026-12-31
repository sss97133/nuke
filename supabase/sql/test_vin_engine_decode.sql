-- Run: scripts/ci/run-db-contracts.sh test_vin_engine_decode.sql
-- Contract for 20261216053000_vin_engine_codes_pre1981.sql: pre-1981 VIN engine codes are cited rows in vehicle_decode_rules and
-- vin_engine_decode_v1() applies them. A code decodes only inside its layout and model year, a nameplate rule outranks a division
-- rule, rules that disagree are flagged instead of guessed, gross and net ratings cannot be mixed, and every new row carries a quote.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

-- Fixture: the production table's columns and citation checks, one older Firebird row (position from the make's vin_format row),
-- that vin_format row, and one GM truck engine rule with its format.
CREATE TABLE public.vehicle_decode_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL, make text, model text, code text, year_min integer, year_max integer,
  qualifiers jsonb NOT NULL DEFAULT '{}', value jsonb NOT NULL, citation_url text, citation_title text, citation_locator text, cited_on date,
  created_at timestamptz NOT NULL DEFAULT now(), superseded_by uuid, superseded_at timestamptz,
  citation_class text NOT NULL DEFAULT 'web_reference', source_kind text,
  CHECK (citation_class <> 'web_reference' OR citation_url IS NOT NULL), CHECK (citation_url ~ '^https?://'),
  CHECK (source_kind IN ('primary', 'registry', 'secondary')));
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, year_min, year_max, value, citation_url) VALUES
  ('vin_engine_char', 'Pontiac', 'Firebird', 'Y', 1973, 1973, '{"heads":"D-port","displacement_ci":455}', 'https://example.org/firebird-1973'),
  ('vin_format', 'Pontiac', NULL, 'gm_1972_1980_car_vin_v1', 1972, 1980,
   '{"regex":"^2[A-Z][0-9]{2}[A-Z][2-9A][A-Z][0-9]{6}$","positions":{"body":[3,2],"year":[6,1],"plant":[7,1],"engine":[5,1],"series":[2,1]},"year_chars":{"2":1972,"3":1973,"4":1974,"5":1975,"6":1976,"7":1977,"8":1978,"9":1979,"A":1980}}',
   'https://example.org/pontiac-vin'),
  ('truck_vin_format', NULL, NULL, 'gm_truck_1972_80', 1972, 1980,
   '{"regex":"^[CT][CK][A-Z][1-4][2-9][2-9A][A-Z0-9][0-9]{6}$","positions":{"body":[5,1],"year":[6,1],"plant":[7,1],"engine":[3,1],"weight":[4,1],"chassis":[2,1],"division":[1,1]},"year_chars":{"2":1972,"3":1973,"4":1974,"5":1975,"6":1976,"7":1977,"8":1978,"9":1979,"A":1980}}',
   'https://example.org/gm-truck-vin');
INSERT INTO public.vehicle_decode_rules (rule_key, code, year_min, year_max, qualifiers, value, citation_url) VALUES
  ('truck_vin_char', 'engine:L:1976', 1976, 1980, '{"char":"L","formats":["gm_truck_1972_80"],"position":"engine"}',
   '{"engine_factory":"350 V8 4-barrel","engine_factory_ci":350,"engine_factory_family":"small_block"}', 'https://example.org/gm-truck-1976');

\ir ../migrations/20261216053000_vin_engine_codes_pre1981.sql
\ir ../migrations/20261216053000_vin_engine_codes_pre1981.sql

CREATE FUNCTION pg_temp.d(vin text, yr int, mk text, ml text DEFAULT NULL) RETURNS SETOF record LANGUAGE sql AS $$
  SELECT displacement_ci, hp_rated, hp_basis, rule_scope, conflict, citation_url FROM public.vin_engine_decode_v1(vin, yr, mk, ml) $$;
CREATE FUNCTION pg_temp.ci(vin text, yr int, mk text, ml text DEFAULT NULL) RETURNS int LANGUAGE sql AS $$
  SELECT displacement_ci FROM public.vin_engine_decode_v1(vin, yr, mk, ml) $$;

-- 1. The rows: loaded once (the second run added nothing), each with a quote and a page, and the shape holds.
SELECT pg_temp.ok('379 engine-code rows and 2 rating-basis rows, once',
  (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'vin_engine_char' AND cited_on = DATE '2026-12-16') = 379
  AND (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'hp_rating_basis') = 2);
SELECT pg_temp.ok('every new row quotes the page it cites',
  NOT EXISTS (SELECT FROM public.vehicle_decode_rules WHERE cited_on = DATE '2026-12-16'
              AND (length(btrim(qualifiers ->> 'quote')) < 5 OR citation_url IS NULL OR source_kind <> 'secondary')));
SELECT pg_temp.ok('every stated rating is gross through 1971 and net from 1972, as the hp_rating_basis rows say',
  NOT EXISTS (SELECT FROM public.vehicle_decode_rules r JOIN public.vehicle_decode_rules b ON b.rule_key = 'hp_rating_basis'
              AND r.year_min BETWEEN b.year_min AND b.year_max
              WHERE r.rule_key = 'vin_engine_char' AND r.value ? 'hp_rated' AND r.value ->> 'hp_basis' <> b.value ->> 'hp_basis'));

-- 2. Decodes, one per layout.
SELECT pg_temp.ok('1972 Corvette K: 350 from the Corvette rule', pg_temp.ci('1Z67K2S510336', 1972, 'Chevrolet', 'Corvette') = 350
  AND (SELECT rule_scope FROM public.vin_engine_decode_v1('1Z67K2S510336', 1972, 'Chevrolet', 'Corvette')) = 'model_line');
SELECT pg_temp.ok('1972 Chevelle W: 454 from the division rule', pg_temp.ci('1D37W2B541797', 1972, 'Chevrolet', 'Chevelle') = 454);
SELECT pg_temp.ok('1969 Mustang R: 428 Cobra Jet Ram Air, 335 gross',
  (SELECT (displacement_ci, hp_rated, hp_basis, variant) = (428, 335, 'gross', 'Cobra Jet Ram Air')
     FROM public.vin_engine_decode_v1('9F02R183266', 1969, 'Ford', 'Mustang')));
SELECT pg_temp.ok('1972 Mustang Q: 351 Cobra Jet, 266 net',
  (SELECT (displacement_ci, hp_rated, hp_basis) = (351, 266, 'net') FROM public.vin_engine_decode_v1('2F02Q100001', 1972, 'Ford', 'Mustang')));
SELECT pg_temp.ok('1969 F-250 H (4th character): 390', pg_temp.ci('F25HKE15985', 1969, 'Ford') = 390);
SELECT pg_temp.ok('1970 Bronco G: 302', pg_temp.ci('U15GLG90132', 1970, 'Ford', 'Bronco') = 302);
SELECT pg_temp.ok('1969 GTX L: 440, 375 gross', (SELECT (displacement_ci, hp_rated) = (440, 375) FROM public.vin_engine_decode_v1('RS27L9G137479', 1969, 'Plymouth')));
SELECT pg_temp.ok('1966 Chrysler G: 383', pg_temp.ci('CL23G66230851', 1966, 'Chrysler') = 383);
SELECT pg_temp.ok('1972 Buick U: 455', pg_temp.ci('4G37U2Z104427', 1972, 'Buick') = 455);
SELECT pg_temp.ok('1977 Can Am Z: 400 from the Pontiac division rule', pg_temp.ci('2F37Z7P289120', 1977, 'Pontiac', 'Can Am') = 400);
SELECT pg_temp.ok('1973 Firebird Y: the older Firebird rule, its position read from the vin_format row',
  (SELECT (displacement_ci, rule_scope, citation_url) = (455, 'model_line', 'https://example.org/firebird-1973')
     FROM public.vin_engine_decode_v1('2U87Y3N102799', 1973, 'Pontiac', 'Firebird')));
SELECT pg_temp.ok('1979 K20 L (GM truck, 3rd character) through truck_vin_char', pg_temp.ci('CKL249J133133', 1979, 'Chevrolet') = 350);
SELECT pg_temp.ok('1980 Corvette 8: L48 350, its displacement backed by a second cited page',
  pg_temp.ci('1Z878AS413227', 1980, 'Chevrolet', 'Corvette') = 350
  AND (SELECT jsonb_array_length(qualifiers -> 'supporting_citations') FROM public.vehicle_decode_rules
       WHERE rule_key = 'vin_engine_char' AND model = 'Corvette' AND code = '8' AND year_min = 1980) >= 1);

-- 3. What does not decode.
SELECT pg_temp.ok('a model year the VIN does not carry decodes nothing', pg_temp.ci('9F02R183266', 1970, 'Ford', 'Mustang') IS NULL
  AND NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('9F02R183266', 1970, 'Ford', 'Mustang')));
SELECT pg_temp.ok('a Mustang code table does not decode another Ford nameplate',
  NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('9F02R183266', 1969, 'Ford', 'Galaxie')));
SELECT pg_temp.ok('another make''s VIN does not decode', NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('9F02R183266', 1969, 'Chevrolet', 'Mustang')));
SELECT pg_temp.ok('a VIN outside the layout decodes nothing', NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('S78L6N587068', 1976, 'Chevrolet', 'Camaro')));
SELECT pg_temp.ok('1981+ 17-character VINs are not this function''s', NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('1G1AY8764BS400001', 1981, 'Chevrolet', 'Corvette')));
SELECT pg_temp.ok('a code a page marks disputed was left out (Pontiac Y 1977)', NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('2F37Y7P289120', 1977, 'Pontiac')));

-- 4. Disagreeing rules are flagged, not guessed.
INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url) VALUES
  ('vin_engine_char', 'Pontiac', 'Q', 1973, 1973, '{"vin_position":5,"vin_regex":"^2[A-Z][0-9]{2}[A-Z][2-9A][A-Z][0-9]{6}$","year_position":6}', '{"displacement_ci":400}', 'https://example.org/a'),
  ('vin_engine_char', 'Pontiac', 'Q', 1973, 1973, '{"vin_position":5,"vin_regex":"^2[A-Z][0-9]{2}[A-Z][2-9A][A-Z][0-9]{6}$","year_position":6}', '{"displacement_ci":455}', 'https://example.org/b');
SELECT pg_temp.ok('two division rules that disagree: conflict, no displacement',
  (SELECT conflict AND displacement_ci IS NULL AND n_rules = 2 FROM public.vin_engine_decode_v1('2F37Q3P289120', 1973, 'Pontiac')));
DELETE FROM public.vehicle_decode_rules WHERE citation_url IN ('https://example.org/a', 'https://example.org/b');

-- 5. The shape check.
SELECT pg_temp.ok('a rating with no basis is refused', pg_temp.fails($q$INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url)
  VALUES ('vin_engine_char', 'Ford', 'Z', 1970, 1970, '{"displacement_ci":429,"hp_rated":375}', 'https://example.org/x')$q$, '23514'));
SELECT pg_temp.ok('a 1972 rating called gross is refused', pg_temp.fails($q$INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url)
  VALUES ('vin_engine_char', 'Ford', 'Z', 1972, 1972, '{"displacement_ci":429,"hp_rated":375,"hp_basis":"gross"}', 'https://example.org/x')$q$, '23514'));
SELECT pg_temp.ok('a range that spans 1971 and 1972 cannot carry one rating', pg_temp.fails($q$INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url)
  VALUES ('vin_engine_char', 'Ford', 'Z', 1971, 1972, '{"displacement_ci":429,"hp_rated":375,"hp_basis":"net"}', 'https://example.org/x')$q$, '23514'));
SELECT pg_temp.ok('a row with no displacement is refused', pg_temp.fails($q$INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url)
  VALUES ('vin_engine_char', 'Ford', 'Z', 1970, 1970, '{"application":"Boss"}', 'https://example.org/x')$q$, '23514'));
SELECT pg_temp.ok('a position past 17 is refused', pg_temp.fails($q$INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url)
  VALUES ('vin_engine_char', 'Ford', 'Z', 1970, 1970, '{"vin_position":18}', '{"displacement_ci":429}', 'https://example.org/x')$q$, '23514'));
SELECT pg_temp.ok('API roles cannot run the decode unless granted: anon cannot', NOT has_function_privilege('anon', 'public.vin_engine_decode_v1(text,integer,text,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.vin_engine_decode_v1(text,integer,text,text)', 'EXECUTE'));

-- 6. Rollback, then forward again.
\ir ../rollbacks/20261216053000_vin_engine_codes_pre1981_down.sql
SELECT pg_temp.ok('reverted: function, new rows and check gone; the older rows stay',
  to_regprocedure('public.vin_engine_decode_v1(text,integer,text,text)') IS NULL
  AND NOT EXISTS (SELECT FROM public.vehicle_decode_rules WHERE cited_on = DATE '2026-12-16')
  AND NOT EXISTS (SELECT FROM pg_constraint WHERE conname = 'vehicle_decode_rules_vin_engine_char_shape')
  AND (SELECT count(*) FROM public.vehicle_decode_rules) = 4);
\ir ../migrations/20261216053000_vin_engine_codes_pre1981.sql
SELECT pg_temp.ok('re-applied after rollback', pg_temp.ci('9F02R183266', 1969, 'Ford', 'Mustang') = 428);
