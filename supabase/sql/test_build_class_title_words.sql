-- Disposable PG17 only (database name dm_refinement_*), run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_title_words -f supabase/sql/test_build_class_title_words.sql
-- Contract for 20261231061500_build_class_title_words.sql on the BaT board fixture, over the body live before it: titles
-- that name a race car, replica, style build or engine swap are read, look-alikes are not; the rule's own answer is
-- unchanged; the board says what ordinary cars bring and what differs, and keeps the value's numbers in the row; a visitor can read it; a second run
-- changes nothing; the undo restores the body.
\set ON_ERROR_STOP on
\ir test_live_board_make_names.sql
\ir ../migrations/20261230230100_live_lot_title_and_value.sql
\ir ../migrations/20261231001600_live_board_make_names.sql

-- The four-argument rule as a stand-in: this file proves its answer passes through, not what it says.
CREATE FUNCTION public.nuke_build_class_rule(p_receipts numeric, p_sessions integer, p_text text, p_year integer) RETURNS jsonb
  LANGUAGE sql IMMUTABLE AS $f$ SELECT jsonb_build_object('build_class', coalesce(p_text, 'unknown'), 'build_score', p_sessions, 'year', p_year) $f$;
CREATE TEMP TABLE words_body AS SELECT oid, md5(prosrc) body, proacl FROM pg_proc
  WHERE oid IN ('market_pulse_live()'::regprocedure, 'nuke_build_class_rule(numeric,integer,text,integer)'::regprocedure);
CREATE TEMP TABLE words_before AS SELECT public.market_pulse_live() j;

\ir ../migrations/20261231061500_build_class_title_words.sql
CREATE TEMP TABLE words_once AS SELECT oid, md5(prosrc) body FROM pg_proc WHERE oid IN (SELECT oid FROM words_body);
\ir ../migrations/20261231061500_build_class_title_words.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(o.body = md5(p.prosrc)) FROM words_once o JOIN pg_proc p USING (oid)), 'a second run changes nothing';
  ASSERT (SELECT bool_and(b.proacl IS NOT DISTINCT FROM p.proacl) FROM words_body b JOIN pg_proc p USING (oid)), 'grants unchanged';
  ASSERT (SELECT array_agg(b.oid::regprocedure::text) FROM words_body b JOIN pg_proc p USING (oid) WHERE b.body <> md5(p.prosrc))
    = ARRAY['market_pulse_live()'], 'only the board changed; the rule without a title did not';
  ASSERT public.nuke_build_class_rule(1, 2, 'x', 1970, 'A title') - 'title_says' = public.nuke_build_class_rule(1, 2, 'x', 1970), 'the same answer, plus the title';
  ASSERT public.nuke_build_class_rule(1, 2, 'x', 1970, NULL)->'title_says' = 'null', 'no title is not a title that says nothing';
END $$;

DO $$ DECLARE r record; v jsonb; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('LS1-Powered 1953 Chevrolet 3100 Pickup', '["engine swap"]'),
    ('383 Stroker–Powered 1979 International Harvester Scout II', '["engine swap"]'),
    ('Coyote&#8211;Powered 1966 Ford Bronco', '["engine swap"]'),
    ('2010 Jeep Wrangler - 5.7L Hemi V8 Engine Swap', '["engine swap"]'),
    ('1995 BMW M3 Coupe - LS2 6.0-Liter V8 and 6-Speed Manual Swap', '["engine swap"]'),
    ('S4-Swapped 2012 Audi A4 Avant', '["engine swap"]'),
    ('1998 Suzuki Every JoyPop EV Conversion', '["engine swap"]'),
    ('1995 BMW M3 Coupe 5-Speed Track Car', '["race car"]'),
    ('2022 Porsche 911 GT3 Cup', '["race car"]'),
    ('1965 Shelby Cobra Replica', '["kit or replica"]'),
    ('GT350-Style 1965 Ford Mustang Fastback', '["style build"]'),
    ('Carrera GT-Style, 1.8T-Powered 1987 Porsche 924S 5-Speed Track Car', '["race car", "style build", "engine swap"]'),
    -- the look-alikes
    ('1998 Freightliner Race Car Transporter', '[]'), ('1969 Chevrolet Camaro Z11 Pace Car', '[]'), ('2018 Jeep Grand Cherokee Trackhawk', '[]'),
    ('Racing Green 1967 Jaguar XKE', '[]'), ('2008 Lotus Exige S Club Racer', '[]'),
    ('1961 Mercedes-Benz 190SL w/Tool Kit & Luggage Kit', '[]'), ('1981 Porsche 911 SC Coupe, Turbo-Style Body Kit', '[]'),
    ('1972 Datsun 240Z w/5-Speed Manual Swap', '[]'), ('Manual-Swapped 2005 BMW M5', '[]'), ('1966 Ford Mustang 4-Speed Conversion', '[]'),
    ('Gas-Powered 1955 Eshelman Sport Car', '[]'), ('88cc-Powered 1970 Honda CT70H Trail', '[]'), ('1970 Porsche 911T Coupe', '[]')
  ) x(title, says) LOOP
    v := public.nuke_build_class_rule(0, 0, NULL, NULL, r.title)->'title_says';
    ASSERT v = r.says::jsonb, r.title || ' reads as ' || v;
  END LOOP;
  ASSERT public.nuke_build_class_titles(ARRAY['LS1-Powered 1953 Chevrolet 3100', '1970 Porsche 911T', NULL, '2022 Porsche 911 GT3 Cup'])
    = '[["engine swap"], [], null, ["race car"]]', 'many titles, in order';
  ASSERT public.nuke_build_class_titles(ARRAY[]::text[]) = '[]', 'no titles';
  ASSERT NOT has_function_privilege('anon', 'public.nuke_build_class_titles(text[])', 'EXECUTE'), 'the batch call is the writer''s';
END $$;

-- One lot valued before titles were read (its title is read now), one stored as naming nothing (the stored answer stands),
-- one engine swap, and two relisted lots: one value
-- is filed under the car's id, the other under the board's id for the lot.
DO $$ BEGIN
  ASSERT (SELECT public.market_pulse_live() - 'band_notes' = j FROM words_before), 'nothing else in the board moved';
  ASSERT public.market_pulse_live()->'band_notes' = '{}', 'the fixture''s own titles name none of these';
END $$;
DELETE FROM public.hammer_predictions;
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at, title_says)
SELECT (a->>0)::uuid, 31, 100, 200, 300, 'b', 9, (a->>5)::timestamptz - interval '7 days', s.says
FROM words_before, jsonb_array_elements(j->'auctions') a
JOIN (VALUES ('current-1', ARRAY['engine swap']), ('current-14', '{}'::text[]), ('current-16', NULL), ('relisted-200', ARRAY['race car', 'engine swap'])) s(slug, says)
  ON rtrim(a->>10, '/') = 'https://bringatrailer.com/listing/' || s.slug;
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at, title_says)
SELECT (l->>'locator_vehicle_id')::uuid, 31, 100, 200, 300, 'b', 9, now(), ARRAY['style build']
FROM words_before, LATERAL (SELECT j#>'{identity_links,https://bringatrailer.com/listing/relisted-217}' l) x WHERE l->>'locator_vehicle_id' <> l->>'canonical_vehicle_id';
-- An older auction of the same car said something else.
INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count, predicted_at, title_says)
SELECT vehicle_id, 31, 1, 2, 3, 'a', 5, predicted_at - interval '60 days', ARRAY['kit or replica'] FROM public.hammer_predictions;
UPDATE public.vehicles_before_units SET title = 'LS1-Powered 1953 Chevrolet 3100 Pickup'
WHERE id = (SELECT (a->>0)::uuid FROM words_before, jsonb_array_elements(j->'auctions') a WHERE rtrim(a->>10, '/') = 'https://bringatrailer.com/listing/current-16')
   OR id = (SELECT (a->>0)::uuid FROM words_before, jsonb_array_elements(j->'auctions') a WHERE rtrim(a->>10, '/') = 'https://bringatrailer.com/listing/current-14');
SELECT public.refresh_market_pulse_live_snapshot();
GRANT SELECT (vehicle_id, model_version, predicted_at, predicted_low, predicted_hammer, predicted_high, price_tier, comp_count) ON public.hammer_predictions TO anon;
DO $$ DECLARE j jsonb := public.market_pulse_live(); BEGIN
  ASSERT (SELECT count(*) FROM public.hammer_predictions) = 10, 'the fixture has the five lots';
  ASSERT j->'band_notes' = '{"https://bringatrailer.com/listing/current-1": {"basis": "ordinary cars", "reason": "engine swap", "middle": 200},
    "https://bringatrailer.com/listing/current-16": {"basis": "ordinary cars", "reason": "engine swap", "middle": 200},
    "https://bringatrailer.com/listing/relisted-200": {"basis": "ordinary cars", "reason": "race car, engine swap", "middle": 200},
    "https://bringatrailer.com/listing/relisted-217": {"basis": "ordinary cars", "reason": "style build", "middle": 200}}', 'notes: ' || (j->'band_notes');
  ASSERT (SELECT jsonb_agg(v ORDER BY n) FROM jsonb_array_elements(j->'auctions') a, jsonb_array_elements(a) WITH ORDINALITY x(v, n)
    WHERE rtrim(a->>10, '/') = 'https://bringatrailer.com/listing/current-1' AND n BETWEEN 13 AND 17) = '[100, 200, 300, "b", 9]', 'the value keeps its numbers';
  ASSERT has_column_privilege('anon', 'public.hammer_predictions', 'title_says', 'SELECT')
    AND has_column_privilege('authenticated', 'public.hammer_predictions', 'title_says', 'SELECT'), 'a visitor can read what the board reads';
END $$;

\ir ../rollbacks/20261231061500_build_class_title_words_down.sql
DO $$ BEGIN
  ASSERT (SELECT bool_and(b.body = md5(p.prosrc)) FROM words_body b JOIN pg_proc p USING (oid)), 'the undo restores the board';
  ASSERT to_regprocedure('public.nuke_build_class_titles(text[])') IS NULL
    AND to_regprocedure('public.nuke_build_class_rule(numeric,integer,text,integer,text)') IS NULL
    AND NOT EXISTS (SELECT FROM pg_attribute WHERE attrelid = 'public.hammer_predictions'::regclass AND attname = 'title_says' AND NOT attisdropped), 'and removes the rest';
END $$;
\echo build class title words: pass
