-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_guess_relist -f this-file.sql
-- Contract for 20261223200000_pair_readers_pass_unread_guesses.sql, eBay relist side. Runs the first relist contract, whose
-- rule was "a pair another detector proposed is left to that proposal"; from here an unread intake guess is the exception.
-- Synthetic rows only; never production.
\ir test_ebay_relist_fold.sql
-- The live bodies moved on after that migration, and the new one refuses a body it was not built on. Drop the old ones here.
DROP FUNCTION public.ebay_relist_read_batch(integer);
DROP FUNCTION public.record_ebay_relist_reading(uuid, text, numeric, text, text);
DROP FUNCTION public.fold_ebay_relists(boolean, integer);

-- Pair k: holder v(500+k), listed v(600+k), queue row v(700+k). 1 guess holder first, 2 guess listed first,
-- 3 a guess a person verified, 4 another source, 5 guesses in both orders, 6 no guess.
CREATE TEMP TABLE g AS SELECT k, pg_temp.v(500 + k) AS holder, pg_temp.v(600 + k) AS listed, pg_temp.v(700 + k) AS queue,
  'TESTVNMBR' || lpad((500 + k)::text, 8, '0') AS vin FROM generate_series(1, 6) k;
INSERT INTO vehicles (id, year, make, model, vin) SELECT holder, 2004, 'Ford', 'Mustang', vin FROM g;
INSERT INTO vehicles (id, year, make, model) SELECT listed, 2004, 'Ford', 'Mustang GT' FROM g;
INSERT INTO vehicle_events (vehicle_id, source_platform, source_listing_id, metadata)
  SELECT listed, 'ebay_motors', (9500 + k)::text, jsonb_build_object('listing_vin', vin) FROM g;
INSERT INTO vehicle_images (vehicle_id, image_url)
  SELECT x.id, 'https://i.ebayimg.com/images/g/G' || k || 'n' || n || '/s-l1600.jpg' FROM g, generate_series(1, 4) n, LATERAL (VALUES (holder), (listed)) x(id);
INSERT INTO import_queue (id, vehicle_id, status, next_action, revision_source, revision_reason, revision_detail, next_attempt_at)
  SELECT queue, listed, 'revision', 'relink', 'extract-ebay-motors', 'duplicate_key', jsonb_build_object('holders', jsonb_build_array(holder),
         'relist_verdict', jsonb_build_object('class', 'undecided', 'failed', jsonb_build_array(CASE WHEN k = 6 THEN 'photos' ELSE 'proposed_elsewhere' END))),
         now() + interval '29 days' FROM g;
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, match_tier, human_verified)
  SELECT holder, listed, CASE WHEN k = 4 THEN 'another_detector' ELSE 'ingest-entity-resolution' END, 'REVIEW', 3, k = 3 FROM g WHERE k IN (1, 3, 4, 5)
  UNION ALL SELECT listed, holder, 'ingest-entity-resolution', 'REVIEW', 3, false FROM g WHERE k IN (2, 5);
CREATE TEMP TABLE guess_before AS SELECT id, md5(m::text) AS h FROM merge_proposals m;

\ir ../migrations/20261223200000_pair_readers_pass_unread_guesses.sql
RESET statement_timeout;
RESET lock_timeout;

SELECT pg_temp.ok('only the items put off for a guess become due', (SELECT array_agg(g.k ORDER BY g.k) FROM import_queue i JOIN g ON g.queue = i.id
  WHERE i.next_attempt_at <= now()) = ARRAY[1, 2, 3, 4, 5]);
UPDATE import_queue SET next_attempt_at = now() WHERE id = pg_temp.v(706);
CREATE TEMP TABLE guess_out AS SELECT ebay_relist_read_batch(50) AS j;
SELECT pg_temp.ok('the reader is handed the pairs with a free order', (SELECT array_agg(g.k ORDER BY g.k) FROM guess_out, jsonb_array_elements(j -> 'pairs') x
  JOIN g ON g.queue = (x ->> 'queue_id')::uuid) = ARRAY[1, 2, 6]);
SELECT pg_temp.ok('the others still wait for their proposal', (SELECT (j #>> '{undecided,proposed_elsewhere}')::int FROM guess_out) >= 3
  AND (SELECT bool_and(next_attempt_at > now() + interval '29 days') FROM import_queue WHERE id IN (pg_temp.v(703), pg_temp.v(704), pg_temp.v(705))));
CREATE TEMP TABLE answers AS SELECT k, record_ebay_relist_reading(queue, 'MERGE', 0.97, 'same car in both listings', 'claude-sonnet-5-5') AS a FROM g;
SELECT pg_temp.ok('readings file where an order is free', (SELECT array_agg(a ORDER BY k) FROM answers)
  = ARRAY['approved', 'approved', 'already_proposed', 'already_proposed', 'already_proposed', 'approved']);
SELECT pg_temp.ok('preferred_primary names the VIN holder in either order', (SELECT array_agg(m.preferred_primary ORDER BY g.k) = ARRAY['B', 'A', 'A']
  AND bool_and(CASE m.preferred_primary WHEN 'A' THEN m.vehicle_a_id ELSE m.vehicle_b_id END = g.holder)
  FROM g JOIN merge_proposals m ON m.detection_source = 'ebay_relist_v1' AND g.listed IN (m.vehicle_a_id, m.vehicle_b_id)));
SELECT pg_temp.ok('a second reading files nothing', record_ebay_relist_reading(pg_temp.v(701), 'SKIP', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'already_proposed');
SELECT fold_ebay_relists(true, 50);
SELECT pg_temp.ok('the fold merges the listed vehicle into the VIN holder', (SELECT array_agg(g.k ORDER BY g.k) FROM g JOIN vehicles v
  ON v.id = g.listed AND v.merged_into_vehicle_id = g.holder) = ARRAY[1, 2, 6]);
SELECT pg_temp.ok('no VIN holder is merged away', NOT EXISTS (SELECT 1 FROM g JOIN vehicles v ON v.id = g.holder
  WHERE v.merged_into_vehicle_id IS NOT NULL OR v.status = 'merged'));
SELECT pg_temp.ok('the guesses are as they were', NOT EXISTS (SELECT 1 FROM guess_before b LEFT JOIN merge_proposals m USING (id)
  WHERE md5(m::text) IS DISTINCT FROM b.h AND m.detection_source <> 'ebay_relist_v1'));
