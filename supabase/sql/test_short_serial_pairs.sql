-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_short_serial -f this-file.sql
-- Contract for 20261224060000_short_serial_pairs.sql. Runs the held-VIN contracts first. Synthetic rows only; never production.
--   * a short number pairs two records only beside shared eBay photos or one mileage; alone it is 'no_witness';
--   * placeholder numbers and odometers, 1981 and later, two holders, another model, an owner or an earlier decision refuse it;
--   * a reading under 0.90 stays pending, the fold runs the verdict again, and a dry run writes nothing;
--   * a number the held-VIN path already takes is not filed here, and that path's functions are unchanged.
\ir test_unread_guess_held_vin.sql
CREATE TABLE public.vehicle_images (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), image_url text, is_superseded boolean);
CREATE FUNCTION public.extract_platform_image_key(p_url text) RETURNS TABLE(platform text, image_key text)
LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT SET search_path TO 'pg_catalog', 'pg_temp' AS $function$
  SELECT 'ebay'::text, substring(p_url FROM '/g/([^/]+)/')
  WHERE p_url LIKE '%/g/%' AND substring(p_url FROM '/g/([^/]+)/') IS NOT NULL
  UNION ALL
  SELECT 'craigslist'::text, substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)')
  WHERE p_url LIKE '%images.craigslist.org/%'
    AND substring(p_url FROM 'images\.craigslist\.org/([^/_]+_[^/_]+)') IS NOT NULL;
$function$;
CREATE OR REPLACE FUNCTION public.refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  IF TG_OP = 'UPDATE' AND OLD.detection_source IN ('held_vin_v1', 'short_serial_v1') AND OLD.status = 'approved' AND NEW.status = 'executed'
     AND to_jsonb(NEW) - 'status' - 'executed_at' = to_jsonb(OLD) - 'status' - 'executed_at' THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'merge_proposals is append-only here'; END $$;
CREATE TEMP TABLE ss_held_before AS SELECT oid, md5(prosrc) AS h FROM pg_proc
  WHERE proname IN ('held_vin_verdict', 'held_vin_read_batch', 'record_held_vin_reading', 'fold_held_vin_pairs', 'file_held_vin_pairs', 'held_serial_shape');
\ir ../migrations/20261224060000_short_serial_pairs.sql
RESET statement_timeout;
RESET lock_timeout;
SELECT pg_temp.ok('the held-VIN functions are unchanged', count(*) = 6 AND bool_and(md5(p.prosrc) = b.h)) FROM ss_held_before b JOIN pg_proc p USING (oid);

SELECT pg_temp.ok('short numbers that can name a car', bool_and(short_serial_shape(x)))
  FROM unnest(ARRAY['867S1073', '124379N64', '11402710', '9113101234', '0F02G19078']) x;
SELECT pg_temp.ok('placeholders, words, long and rounded numbers cannot', NOT bool_or(short_serial_shape(x)))
  FROM unnest(ARRAY['32A123456', '00000000', '11111234', '8330008', 'UNKNOWN1', '629102345012000', '', '1Z37L3S412345678X', '124379N641234']) x;
SELECT pg_temp.ok('null is not a number', short_serial_shape(NULL) IS FALSE);

-- Pair k: holder v(700+k) with the number, blank v(800+k) whose listing states it. Every pair but the named ones agrees on year, make and model.
CREATE TEMP TABLE ss_pair (k int PRIMARY KEY, what text, vin text, hy int, by int, hmodel text, bmodel text, hm int, bm int);
INSERT INTO ss_pair VALUES
  (1, 'photos',              '867S1071', 1968, 1968, 'Camaro', 'Camaro SS', 42000, 91000),
  (2, 'mileage',             '867S1072', 1968, 1968, 'Camaro', 'Camaro',    42000, 42150),
  (3, 'no witness',          '867S1073', 1968, 1968, 'Camaro', 'Camaro',    42000, 91000),
  (4, 'placeholder miles',   '867S1074', 1968, 1968, 'Camaro', 'Camaro',   100000, 100000),
  (5, 'placeholder number',  '32A123456', 1968, 1968, 'Camaro', 'Camaro',   42000, 42000),
  (6, 'after 1980',          '867S1076', 1985, 1985, 'Camaro', 'Camaro',    42000, 42000),
  (7, 'two holders',         '867S1077', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (8, 'another model',       '867S1078', 1968, 1968, 'Camaro', 'Impala',    42000, 42000),
  (9, 'two photos of four',  '867S1079', 1968, 1968, 'Camaro', 'Camaro',    42000, 91000),
  (10, 'owned',              '867S1070', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (11, 'decided before',     '867S2071', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (12, 'unread guess',       '867S2072', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (13, 'read as SKIP',       '867S2073', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (14, 'read at 0.80',       '867S2074', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (15, 'changed once read',  '867S2075', 1968, 1968, 'Camaro', 'Camaro',    42000, 42000),
  (16, 'another year',       '867S2076', 1968, 1969, 'Camaro', 'Camaro',    42000, 42000),
  (17, 'no mileage',         '867S2077', 1968, 1968, 'Camaro', 'Camaro',     NULL, 42000),
  (18, 'held-VIN shape',     '124378N412345', 1968, 1968, 'Camaro', 'Camaro', 42000, 42000);
INSERT INTO vehicles (id, year, make, model, vin, mileage) SELECT pg_temp.v(700 + k), hy, 'Chevrolet', hmodel, vin, hm FROM ss_pair s;
INSERT INTO vehicles (id, year, make, model, mileage) SELECT pg_temp.v(800 + k), by, 'Chevrolet', bmodel, bm FROM ss_pair s;
INSERT INTO vehicles (id, year, make, model, vin) VALUES (pg_temp.v(790), 1968, 'Pontiac', 'Firebird', '867S1077');
UPDATE vehicles SET owner_id = pg_temp.v(999) WHERE id = pg_temp.v(710);
INSERT INTO vehicle_images (vehicle_id, image_url)
  SELECT pg_temp.v(h + k), format('https://i.ebayimg.com/images/g/K%sn%s/s-l1600.jpg', k, n + CASE WHEN h = 800 AND k = 9 THEN 2 ELSE 0 END)
    FROM (VALUES (1), (9)) a(k), (VALUES (700), (800)) b(h), generate_series(1, 4) n;
INSERT INTO vehicle_merge_proposals (primary_vehicle_id, duplicate_vehicle_id, status) VALUES (pg_temp.v(711), pg_temp.v(811), 'unmerged');
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, match_tier, ai_confidence)
  VALUES (pg_temp.v(712), pg_temp.v(812), 'ingest-entity-resolution', 'REVIEW', 3, 0.7);
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT pg_temp.v(800 + k), 'vin', vin, 'ebay' FROM ss_pair s;

SELECT pg_temp.ok('no short number files itself', NOT EXISTS (SELECT 1 FROM merge_proposals WHERE detection_source = 'field_evidence_pending_short_serial'));
SELECT pg_temp.ok('the call files the pairs and names the guess', file_short_serial_pairs((SELECT array_agg(pg_temp.v(800 + k)) FROM ss_pair s)) = 14);
SELECT pg_temp.ok('a placeholder, a late car, another year and a held-VIN number are not filed',
  (SELECT array_agg(k ORDER BY k) FROM ss_pair s JOIN merge_proposals m ON m.vehicle_a_id = pg_temp.v(800 + k) AND m.detection_source = 'field_evidence_pending_short_serial')
    = ARRAY[1, 2, 3, 4, 7, 8, 9, 10, 11, 13, 14, 15, 17]);
SELECT pg_temp.ok('a second call files nothing', file_short_serial_pairs((SELECT array_agg(pg_temp.v(800 + k)) FROM ss_pair s)) = 0);

SELECT pg_temp.ok(format('pair %s (%s) fails on %s', s.k, s.what, e.why),
    short_serial_verdict(pg_temp.v(800 + s.k), pg_temp.v(700 + s.k)) -> 'failed' = to_jsonb(ARRAY[e.why]))
  FROM (VALUES (3, 'no_witness'), (4, 'no_witness'), (5, 'serial_shape'), (6, 'serial_year'), (7, 'serial_shared'), (8, 'model'), (9, 'no_witness'),
               (10, 'owned'), (11, 'decided_before'), (16, 'year'), (17, 'no_witness'), (18, 'serial_shape')) e(k, why) JOIN ss_pair s USING (k) ORDER BY s.k;
SELECT pg_temp.ok('photos are the witness', short_serial_verdict(pg_temp.v(801), pg_temp.v(701)) -> 'witnesses' = '["photos"]');
SELECT pg_temp.ok('mileage is the witness', short_serial_verdict(pg_temp.v(802), pg_temp.v(702)) -> 'witnesses' = '["mileage"]');

CREATE TEMP TABLE ss_batch AS SELECT short_serial_read_batch(50) AS b;
CREATE TEMP TABLE ss_read AS SELECT (x ->> 'pair_id')::uuid AS pair_id, x -> 'witnesses' AS w, s.k FROM ss_batch sb, jsonb_array_elements(b -> 'pairs') x
  JOIN merge_proposals m ON m.id = (x ->> 'pair_id')::uuid JOIN ss_pair s ON pg_temp.v(800 + s.k) IN (m.vehicle_a_id, m.vehicle_b_id);
SELECT pg_temp.ok('the reader is handed the witnessed pairs only', (SELECT array_agg(k ORDER BY k) FROM ss_read sp) = ARRAY[1, 2, 12, 13, 14, 15]);
SELECT pg_temp.ok('and is told the witness', (SELECT bool_and(jsonb_array_length(w) > 0) FROM ss_read sp));
SELECT pg_temp.ok('the rest are counted by reason', (SELECT (b -> 'undecided' ->> 'no_witness')::int = 4 AND (b ->> 'seen')::int = 14 FROM ss_batch sb));
SELECT pg_temp.ok('the held-VIN reader is handed none of them', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(held_vin_read_batch(50) -> 'pairs') x JOIN ss_read sp ON sp.pair_id = (x ->> 'pair_id')::uuid));

CREATE TEMP TABLE ss_answer AS SELECT k, record_short_serial_reading(pair_id, CASE WHEN k = 13 THEN 'SKIP' ELSE 'MERGE' END, CASE WHEN k = 14 THEN 0.80 ELSE 0.96 END,
  'same number, same photos or mileage', 'claude-sonnet-5-5') AS a FROM ss_read sp;
SELECT pg_temp.ok('answers file by the 0.90 gate', (SELECT array_agg(a ORDER BY k) FROM ss_answer sa) = ARRAY['approved', 'approved', 'approved', 'rejected', 'pending', 'approved']);
SELECT pg_temp.ok('a pair is read once', (SELECT record_short_serial_reading(pair_id, 'MERGE', 0.99, 'same car once more', 'claude-sonnet-5-5') FROM ss_read sp WHERE k = 1) = 'already_proposed');
SELECT pg_temp.ok('an unwitnessed pair cannot be recorded', (SELECT record_short_serial_reading(m.id, 'MERGE', 0.99, 'same car, says the reader', 'claude-sonnet-5-5')
  FROM merge_proposals m WHERE m.vehicle_a_id = pg_temp.v(803)) = 'changed_since_read');
SELECT pg_temp.ok('the holder is preferred in either order', (SELECT count(*) = 6 AND bool_and(CASE preferred_primary WHEN 'A' THEN vehicle_a_id ELSE vehicle_b_id END = pg_temp.v(700 + k))
  FROM merge_proposals JOIN ss_pair s ON pg_temp.v(800 + k) IN (vehicle_a_id, vehicle_b_id) WHERE detection_source = 'short_serial_v1'));

UPDATE vehicles SET mileage = 60000 WHERE id = pg_temp.v(815);
CREATE TEMP TABLE ss_dry AS SELECT fold_short_serial_pairs(false, 50) AS r;
SELECT pg_temp.ok('a dry run counts and merges nothing', (SELECT (r ->> 'approved_seen')::int = 4 FROM ss_dry dry) AND NOT EXISTS (SELECT 1 FROM vehicles JOIN ss_pair s ON id = pg_temp.v(800 + k) WHERE merged_into_vehicle_id IS NOT NULL));
SELECT pg_temp.ok('the held-VIN fold does not take them', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(fold_held_vin_pairs(true, 50) -> 'merged') x JOIN ss_pair s ON (x ->> 'listed')::uuid = pg_temp.v(800 + k)));
CREATE TEMP TABLE ss_wet AS SELECT fold_short_serial_pairs(true, 50) AS r;
SELECT pg_temp.ok('the fold merges the blank into the holder', (SELECT array_agg(k ORDER BY k) FROM ss_pair s JOIN vehicles v ON v.id = pg_temp.v(800 + k) AND v.merged_into_vehicle_id = pg_temp.v(700 + k)) = ARRAY[1, 2, 12]);
SELECT pg_temp.ok('a pair whose witness went away is skipped', (SELECT r -> 'skipped' -> 0 ->> 'why' LIKE '%no_witness%' AND jsonb_array_length(r -> 'skipped') = 1 FROM ss_wet wet));
SELECT pg_temp.ok('a second fold merges nothing', jsonb_array_length(fold_short_serial_pairs(true, 50) -> 'merged') = 0);

SELECT pg_temp.ok('service_role only', bool_and(has_function_privilege('service_role', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE')
  AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')) AND count(*) = 6) FROM pg_proc WHERE proname LIKE '%short_serial%' AND pronamespace = 'public'::regnamespace;
DO $$ BEGIN PERFORM file_short_serial_pairs(ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 501))); RAISE EXCEPTION 'took 501';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
