-- Contract for 20261213010100_model_name_fold_key in a fresh dm_refinement_* database: the 20261210093100 contract first
-- (its stubs and rows), then this migration, then the fold key, the one label per key and the new tokens.
\set ON_ERROR_STOP on
\ir test_model_text_decode.sql

INSERT INTO public.canonical_models (make, canonical_model, canonical_series) VALUES
  ('Mercedes-Benz', 'SL', 'SL-Class'), ('Mercedes-Benz', '300 SL', '300 SL'), ('FORD', 'F-150', 'F-Series');
INSERT INTO public.mv_family_market VALUES
  ('Mercedes-Benz', 'sl', 'SL', '280sl', '280SL', 9, 900000),
  ('Mercedes-Benz', 'sl', 'SL', '280 sl', '280 SL', 2, 200000),
  ('Mercedes-Benz', 'sl', 'SL', '280sl lower', '280sl roadster', 1, 100000),
  ('Mercedes-Benz', 'sl', 'SL', '300sl', '300SL', 5, 5000000),
  ('Mercedes-Benz', 'sl', 'SL', '500sl', '500SL', 3, 60000),
  ('Mercedes-Benz', 'sl', 'SL', 'sl500', 'SL500', 8, 90000),
  ('Toyota', 'land cruiser', 'Land Cruiser', 'land cruiser fj40', 'Land Cruiser FJ40', 9, 500000),
  ('Toyota', 'land cruiser', 'Land Cruiser', 'fj-40 land cruiser', 'FJ-40 Land Cruiser', 2, 90000),
  ('Toyota', 'land cruiser', 'Land Cruiser', 'fj-40', 'FJ-40', 1, 40000),
  ('Toyota', 'land cruiser', 'Land Cruiser', 'land cruiser fj-40 suv', 'LAND CRUISER FJ-40 SUV', 1, 30000),
  ('Toyota', 'land cruiser', 'Land Cruiser', 'land cruiser fj60', 'Land Cruiser FJ60', 4, 100000),
  ('Ford', 'f-150', 'F-150', 'f150', 'F150', 9, 200000),
  ('Ford', 'f-150', 'F-150', 'f 150', 'F 150', 2, 30000),
  ('Ford', 'f-150', 'F-150', 'f-150 4×4', 'F-150 4×4', 3, 60000),
  ('Ford', 'f-150', 'F-150', 'f-150 supercrew 4x4 pickup', 'F-150 SuperCrew 4x4 Pickup', 1, 20000),
  ('Ford', 'f-150', 'F-150', 'f-150 raptor', 'F-150 Raptor', 5, 300000),
  ('Ford', 'f-150', 'F-150', 'raptor', 'Raptor', 1, 50000),
  ('BMW', 'z8', 'Z8', 'z8 vin', 'z8 vin. wbaej13451ah60489', 1, 200000),
  ('BMW', 'z8', 'Z8', 'z8', 'Z8', 6, 1200000),
  ('Ford', 'other', NULL, 'other thing 4x4', 'Other Thing 4x4', 1, 100),
  ('Bentley', 'derby', 'Derby', '4¼ litre', '4¼ Litre', 6, 1200000),
  ('Bentley', 'derby', 'Derby', '4 1/4 litre', '4 1/4 litre', 1, 100000),
  ('Bentley', 'derby', 'Derby', '4½ litre', '4½ Litre', 4, 900000);

\ir ../migrations/20261213010100_model_name_fold_key.sql

DO $fold$
DECLARE r record; v text; n int := 0;
BEGIN
  -- the migration's own tick keyed and labelled the rows that were there; the rest fold now
  IF EXISTS (SELECT 1 FROM public.model_name_decodes WHERE fold_key IS NULL OR sub_model_decoded IS NULL) THEN
    RAISE EXCEPTION 'rows without a fold key after the migration';
  END IF;
  PERFORM public.model_name_decode_tick_v1(1000);
  IF EXISTS (SELECT 1 FROM public.model_name_decodes d WHERE d.rules_version <> public.model_text_rules_version_v1()) THEN
    RAISE EXCEPTION 'names left on an old rules version';
  END IF;
  -- sub_model_key is always the reader formula of the label
  IF EXISTS (SELECT 1 FROM public.model_name_decodes
              WHERE sub_model_key <> btrim(regexp_replace(lower(sub_model), '[^[:alnum:]]+', ' ', 'g'))) THEN
    RAISE EXCEPTION 'sub_model_key is not the reader key of its label';
  END IF;
  FOR r IN SELECT * FROM (VALUES
    -- family_key, model_key, label
    ('sl', '280sl', '280SL'), ('sl', '280 sl', '280SL'), ('sl', '280sl lower', '280SL'),
    ('sl', '300sl', '300 SL'),                       -- the canonical_models spelling
    ('sl', '500sl', '500SL'), ('sl', 'sl500', 'SL500'),   -- a short family name stays in the key: two cars
    ('land cruiser', 'land cruiser fj40', 'Land Cruiser FJ40'), ('land cruiser', 'fj-40 land cruiser', 'Land Cruiser FJ40'),
    ('land cruiser', 'fj-40', 'Land Cruiser FJ40'), ('land cruiser', 'land cruiser fj-40 suv', 'Land Cruiser FJ40'),
    ('land cruiser', 'land cruiser fj60', 'Land Cruiser FJ60'),
    ('f-150', 'f150', 'F-150'), ('f-150', 'f 150', 'F-150'), ('f-150', 'f-150 4×4', 'F-150'),
    ('f-150', 'f-150 supercrew 4x4 pickup', 'F-150'),
    ('f-150', 'f-150 raptor', 'F-150 Raptor'), ('f-150', 'raptor', 'F-150 Raptor'),
    ('z8', 'z8 vin', 'Z8'), ('z8', 'z8', 'Z8'),
    ('derby', '4¼ litre', '4¼ Litre'), ('derby', '4 1/4 litre', '4¼ Litre'), ('derby', '4½ litre', '4½ Litre'),  -- fractions are not dropped
    ('bel air', 'bel air 2-door hardtop', 'Bel Air'),
    ('other', 'other thing', 'Other Thing'), ('other', 'other thing 4x4', 'Other Thing'),   -- no family: folded by its own text
    ('mustang', 'shelby gt500', 'Mustang Shelby GT500'), ('mustang', 'mustang shelby gt500 coupe', 'Mustang Shelby GT500')
  ) AS v(family_key, model_key, label) LOOP
    SELECT d.sub_model INTO v FROM public.model_name_decodes d WHERE d.family_key = r.family_key AND d.model_key = r.model_key;
    IF v IS DISTINCT FROM r.label THEN
      RAISE EXCEPTION 'fold: % / "%" is labelled "%", expected "%"', r.family_key, r.model_key, v, r.label;
    END IF;
    n := n + 1;
  END LOOP;
  -- a second tick changes nothing
  IF (public.model_name_decode_tick_v1(1000)->>'decoded')::int <> 0 OR (public.model_name_decode_tick_v1(1000)->>'relabeled')::int <> 0 THEN
    RAISE EXCEPTION 'an unchanged table was re-decoded or re-labelled';
  END IF;
  -- a new spelling with more sales takes the label of its key, on every name of the key
  INSERT INTO public.mv_family_market VALUES ('Toyota', 'land cruiser', 'Land Cruiser', 'fj60', 'FJ60', 50, 900000);
  PERFORM public.model_name_decode_tick_v1(1000);
  IF (SELECT count(DISTINCT sub_model) FROM public.model_name_decodes WHERE family_key = 'land cruiser' AND fold_key = 'fj60') <> 1
     OR (SELECT min(sub_model) FROM public.model_name_decodes WHERE family_key = 'land cruiser' AND fold_key = 'fj60') <> 'FJ60' THEN
    RAISE EXCEPTION 'the FJ60 key did not take one label';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'model-name-decode' AND command LIKE 'SET client_min_messages = error;%4000%') THEN
    RAISE EXCEPTION 'cron model-name-decode not rescheduled';
  END IF;
  RAISE NOTICE 'model name fold key: % labels pass', n;
END $fold$;

DO $tok$
DECLARE r record; got text; n int := 0;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('Chevrolet','K10','K10 Silverado 4×4 Short Bed','K10 Silverado'),
    ('Toyota','T100','T100 Xtracab SR5 4×4 for Charity','T100 SR5'),
    ('Jaguar','Mk2','Mk2 3.8-litre saloon','Mk2'),
    ('Mack','C95','C95FD Fire Truck','C95FD Fire Truck'),
    ('Audi','A5','A5 Premium Plus Cabriolet','A5'),
    ('MG','MGB','MGB Roadster w/Trailer','MGB'),
    ('Mercedes-Benz','G-Class','G63 AMG 6x6','G63 AMG 6x6')
  ) AS v(brand, family, model, sub_model) LOOP
    SELECT x.sub_model INTO got FROM public.model_text_decode_v1(ARRAY[r.brand], ARRAY[r.family], ARRAY[r.model]) x;
    IF got IS DISTINCT FROM r.sub_model THEN
      RAISE EXCEPTION 'model_text_decode_v1: % "%" gave "%", expected "%"', r.brand, r.model, got, r.sub_model;
    END IF;
    n := n + 1;
  END LOOP;
  RAISE NOTICE 'generic tokens: % cases pass', n;
END $tok$;
