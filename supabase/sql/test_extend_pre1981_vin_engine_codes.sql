-- Run: scripts/ci/run-db-contracts.sh test_extend_pre1981_vin_engine_codes.sql
-- Contract for 20261216100000_extend_pre1981_vin_engine_codes.sql: cited engine-code rows for Lincoln, Mercury, Cadillac,
-- Oldsmobile, Shelby 1968-70, Bronco 1978-79 and early-1965 Mustang, plus no_engine_char rows where the VIN carries no engine
-- displacement code. New makes decode inside their layout and model year only; a Shelby 1968 S is the 428, not the Mustang 390;
-- earlier rows still decode as before; every new row quotes its page; rollback removes only the new rows.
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
CREATE FUNCTION pg_temp.ci(vin text, yr int, mk text, ml text DEFAULT NULL) RETURNS int LANGUAGE sql AS $$
  SELECT displacement_ci FROM public.vin_engine_decode_v1(vin, yr, mk, ml) $$;

-- Before: the makes this migration adds do not decode yet.
SELECT pg_temp.ok('before: Lincoln, Mercury, Cadillac, Oldsmobile and Shelby decode nothing',
  pg_temp.ci('8Y82G805595', 1968, 'Lincoln') IS NULL AND pg_temp.ci('8F93W537983', 1968, 'Mercury') IS NULL
  AND pg_temp.ci('6D47R2Q216557', 1972, 'Cadillac') IS NULL AND pg_temp.ci('8T02S182204', 1968, 'Shelby') IS NULL);

\ir ../migrations/20261216100000_extend_pre1981_vin_engine_codes.sql
\ir ../migrations/20261216100000_extend_pre1981_vin_engine_codes.sql

SELECT pg_temp.ok('rows loaded once: 625 engine-code rows and 7 no_engine_char rows',
  (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'vin_engine_char' AND qualifiers ->> 'gb27' = 'true') = 625
  AND (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'no_engine_char') = 7);
SELECT pg_temp.ok('every new row quotes the page it cites',
  NOT EXISTS (SELECT FROM public.vehicle_decode_rules WHERE qualifiers ->> 'gb27' = 'true'
              AND (length(btrim(qualifiers ->> 'quote')) < 5 OR citation_url IS NULL OR source_kind <> 'secondary')));
SELECT pg_temp.ok('the #5055 rows are unchanged: 379 engine-code rows without the gb27 marker',
  (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'vin_engine_char' AND cited_on = DATE '2026-12-16'
     AND NOT (qualifiers ? 'gb27')) = 379);

-- New makes decode.
SELECT pg_temp.ok('1968 Lincoln G: 462', pg_temp.ci('8Y82G805595', 1968, 'Lincoln') = 462);
SELECT pg_temp.ok('1968 Mercury W: 427 high performance', pg_temp.ci('8F93W537983', 1968, 'Mercury') = 427);
SELECT pg_temp.ok('1977 Lincoln A: 460', pg_temp.ci('7Y81A800001', 1977, 'Lincoln') = 460);
SELECT pg_temp.ok('1980 Lincoln A: 140 (2.3), not the 460 of earlier years', pg_temp.ci('0Y81A800001', 1980, 'Lincoln') = 140);
SELECT pg_temp.ok('1972 Cadillac R: 472', pg_temp.ci('6D47R2Q216557', 1972, 'Cadillac') = 472);
SELECT pg_temp.ok('1980 Cadillac 6: 368', pg_temp.ci('6D47R2Q216557', 1972, 'Cadillac') = 472
  AND pg_temp.ci('6L479AQ900001', 1980, 'Cadillac') = 368);
SELECT pg_temp.ok('1971 Cadillac decodes nothing: position 5 is not an engine code before 1972',
  NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('681471Q100001', 1971, 'Cadillac'))
  AND NOT EXISTS (SELECT FROM public.vin_engine_decode_v1('683471R100001', 1971, 'Oldsmobile')));
SELECT pg_temp.ok('1972 Oldsmobile T: 455', pg_temp.ci('3J57T2M100001', 1972, 'Oldsmobile') = 455);
SELECT pg_temp.ok('1978 Oldsmobile N: 350 diesel', pg_temp.ci('3K57N8M100001', 1978, 'Oldsmobile') = 350);
SELECT pg_temp.ok('1978 Bronco H: 351, S: 400', pg_temp.ci('U15HLEG3379', 1978, 'Ford', 'Bronco') = 351
  AND pg_temp.ci('U15SLEE1168', 1979, 'Ford', 'Bronco') = 400);
SELECT pg_temp.ok('early-1965 Mustang U: 170 six, F: 260', pg_temp.ci('5F07U193960', 1965, 'Ford', 'Mustang') = 170
  AND pg_temp.ci('5F07F100001', 1965, 'Ford', 'Mustang') = 260);
SELECT pg_temp.ok('1965 Mustang A still 289 from the existing row', pg_temp.ci('5F07A100001', 1965, 'Ford', 'Mustang') = 289);

-- Shelby.
SELECT pg_temp.ok('1968 Shelby S: 428 GT500, not the Mustang 390',
  (SELECT (displacement_ci, variant) = (428, 'GT500') FROM public.vin_engine_decode_v1('8T02S182204', 1968, 'Shelby')));
SELECT pg_temp.ok('1968 Shelby VIN with the Shelby unit number appended (16 characters): J 302',
  pg_temp.ci('8T02J12678900334', 1968, 'Shelby') = 302);
SELECT pg_temp.ok('1968 Shelby R: 428 GT500KR', pg_temp.ci('8T03R20484203353', 1968, 'Shelby') = 428);
SELECT pg_temp.ok('1969 Shelby M: 351, R: 428', pg_temp.ci('9F02M480001', 1969, 'Shelby') = 351 AND pg_temp.ci('0F02R480001', 1970, 'Shelby') = 428);
SELECT pg_temp.ok('1968 Mustang S is still 390', pg_temp.ci('8T02S100001', 1968, 'Ford', 'Mustang') = 390);

-- Layout and year guards.
SELECT pg_temp.ok('a Lincoln VIN whose year character disagrees decodes nothing', pg_temp.ci('8Y82G805595', 1969, 'Lincoln') IS NULL);
SELECT pg_temp.ok('a GM-format VIN stored as Lincoln decodes nothing', pg_temp.ci('684871G100001', 1968, 'Lincoln') IS NULL);

-- Earlier decodes unchanged.
SELECT pg_temp.ok('1969 Mustang R: 428', pg_temp.ci('9F02R183266', 1969, 'Ford', 'Mustang') = 428);
SELECT pg_temp.ok('1972 Corvette K: 350', pg_temp.ci('1Z67K2S510336', 1972, 'Chevrolet', 'Corvette') = 350);
SELECT pg_temp.ok('1969 GTX L: 440', pg_temp.ci('RS27L9G137479', 1969, 'Plymouth') = 440);
SELECT pg_temp.ok('1972 Chevelle W: 454', pg_temp.ci('1D37W2B541797', 1972, 'Chevrolet', 'Chevelle') = 454);

-- no_engine_char rows are rules, never decodes.
SELECT pg_temp.ok('no_engine_char rows name the makes whose VIN carries no engine displacement code',
  (SELECT array_agg(make || ':' || year_min || '-' || year_max ORDER BY make, year_min) FROM public.vehicle_decode_rules WHERE rule_key = 'no_engine_char')
  = ARRAY['Buick:1965-1971','Cadillac:1965-1971','Chevrolet:1965-1971','Chevrolet:1967-1972','GMC:1967-1972','Oldsmobile:1965-1971','Pontiac:1965-1971']);
SELECT pg_temp.ok('no GM car engine-code row exists before 1972',
  NOT EXISTS (SELECT FROM public.vehicle_decode_rules WHERE rule_key = 'vin_engine_char' AND superseded_at IS NULL
              AND make IN ('Chevrolet', 'Pontiac', 'Buick', 'Oldsmobile', 'Cadillac') AND year_min < 1972));

-- Rollback, then forward again.
\ir ../rollbacks/20261216100000_extend_pre1981_vin_engine_codes_down.sql
SELECT pg_temp.ok('rollback removes only the new rows',
  NOT EXISTS (SELECT FROM public.vehicle_decode_rules WHERE qualifiers ? 'gb27' OR rule_key = 'no_engine_char')
  AND (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'vin_engine_char' AND cited_on = DATE '2026-12-16') = 379
  AND pg_temp.ci('9F02R183266', 1969, 'Ford', 'Mustang') = 428);
\ir ../migrations/20261216100000_extend_pre1981_vin_engine_codes.sql
SELECT pg_temp.ok('re-applied after rollback', pg_temp.ci('8Y82G805595', 1968, 'Lincoln') = 462);
