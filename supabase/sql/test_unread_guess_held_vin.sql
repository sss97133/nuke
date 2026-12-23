-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_guess_vin -f this-file.sql
-- Contract for 20261223200000_pair_readers_pass_unread_guesses.sql, held-VIN side. Runs the earlier contracts first.
-- Synthetic rows only; never production.
--   * an unread intake guess, in either order, is handed to the reader and never changes;
--   * the reading takes the free order and preferred_primary names the vehicle that holds the VIN;
--   * the fold keeps the VIN holder for 'A' and 'B' rows, and merges nothing when preferred_primary names the other one;
--   * a reviewed guess, another source's row and a pair with both orders taken are left alone.
\ir test_held_serial_files_a_pair.sql
-- The chain above loads an older fold than the live one (20261223100000 redefined it), and the migration refuses to
-- replace a body it was not built on. Drop the old one, and add the columns the live body reads.
DROP FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid);
ALTER TABLE public.vehicle_observations ADD COLUMN IF NOT EXISTS property_id uuid;
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS listing_kind text;
ALTER TABLE public.merge_proposals ADD COLUMN IF NOT EXISTS executed_at timestamptz;
-- The live fold marks its own approved row executed; any other change to a proposal still fails.
CREATE OR REPLACE FUNCTION public.refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  IF TG_OP = 'UPDATE' AND OLD.detection_source = 'held_vin_v1' AND OLD.status = 'approved' AND NEW.status = 'executed'
     AND to_jsonb(NEW) - 'status' - 'executed_at' = to_jsonb(OLD) - 'status' - 'executed_at' THEN RETURN NEW; END IF;
  RAISE EXCEPTION 'merge_proposals is append-only here'; END $$;
\ir ../migrations/20261223200000_pair_readers_pass_unread_guesses.sql
RESET statement_timeout;
RESET lock_timeout;

-- Pair k: holder v(500+k) with the VIN, blank v(600+k) whose evidence states it.
-- 1 guess holder first, 2 guess blank first, 3 guess a person verified, 4 another source, 5 guesses in both orders,
-- 6 read as SKIP, 7 a B row naming the blank vehicle, 8 no guess at all.
CREATE TEMP TABLE g AS SELECT k, pg_temp.v(500 + k) AS holder, pg_temp.v(600 + k) AS blank, pg_temp.navin(200 + k) AS vin FROM generate_series(1, 8) k;
INSERT INTO vehicles (id, year, make, model, vin) SELECT holder, y.year, y.make, y.model, g.vin FROM g, (SELECT year, make, model FROM vehicles WHERE id = pg_temp.v(1)) y;
INSERT INTO vehicles (id, year, make, model) SELECT blank, y.year, y.make, y.model FROM g, (SELECT year, make, model FROM vehicles WHERE id = pg_temp.v(1)) y;
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, match_tier, ai_confidence, human_verified)
  SELECT holder, blank, CASE WHEN k = 4 THEN 'another_detector' ELSE 'ingest-entity-resolution' END, 'REVIEW', 3, 0.7, k = 3 FROM g WHERE k IN (1, 3, 4, 5, 6)
  UNION ALL SELECT blank, holder, 'ingest-entity-resolution', 'REVIEW', 3, 0.7, false FROM g WHERE k IN (2, 5);
CREATE TEMP TABLE guess_before AS SELECT id, md5(m::text) AS h FROM merge_proposals m;
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT blank, 'vin', vin, 'mecum' FROM g WHERE k <> 7;

SELECT pg_temp.ok('only the unread guesses with a free order are named', (SELECT array_agg(g.k ORDER BY g.k) FROM merge_guess_vin_basis b
  JOIN merge_proposals m ON m.id = b.proposal_id JOIN g ON g.blank IN (m.vehicle_a_id, m.vehicle_b_id)) = ARRAY[1, 2, 6]);
SELECT pg_temp.ok('no pair is filed beside a guess', (SELECT array_agg(g.k) FROM g JOIN merge_proposals m
  ON m.vehicle_a_id = g.blank AND m.detection_source = 'field_evidence_pending_vin') = ARRAY[8]);
SELECT pg_temp.ok('the call names nothing twice', file_held_vin_pairs((SELECT array_agg(blank) FROM g)) = 0);

CREATE TEMP TABLE batch AS SELECT (x ->> 'pair_id')::uuid AS pair_id FROM jsonb_array_elements(held_vin_read_batch(50) -> 'pairs') x;
SELECT pg_temp.ok('the reader is handed the guesses and the filed pair', (SELECT array_agg(g.k ORDER BY g.k) FROM batch JOIN merge_proposals m ON m.id = pair_id
  JOIN g ON g.blank IN (m.vehicle_a_id, m.vehicle_b_id)) = ARRAY[1, 2, 6, 8]);
CREATE TEMP TABLE walk (pair_id uuid);
DO $$ DECLARE v_after uuid; b jsonb; BEGIN
  LOOP
    b := held_vin_read_batch(1, v_after);
    EXIT WHEN (b ->> 'seen')::int = 0;
    INSERT INTO walk SELECT (x ->> 'pair_id')::uuid FROM jsonb_array_elements(b -> 'pairs') x;
    v_after := (b ->> 'last')::uuid;
  END LOOP; END $$;
SELECT pg_temp.ok('walking one at a time hands out the same pairs once each', (SELECT array_agg(pair_id ORDER BY pair_id) FROM walk)
  = (SELECT array_agg(pair_id ORDER BY pair_id) FROM batch));

CREATE TEMP TABLE answers AS SELECT g.k, m.id, record_held_vin_reading(m.id, CASE WHEN g.k = 6 THEN 'SKIP' ELSE 'MERGE' END, 0.97, 'same car, same stated VIN', 'claude-sonnet-5-5') AS a
  FROM batch JOIN merge_proposals m ON m.id = pair_id JOIN g ON g.blank IN (m.vehicle_a_id, m.vehicle_b_id);
SELECT pg_temp.ok('its answers file', (SELECT array_agg(a ORDER BY k) FROM answers) = ARRAY['approved', 'approved', 'rejected', 'approved']);
SELECT pg_temp.ok('preferred_primary names the VIN holder in either order', (SELECT count(*) = 4 AND
  bool_and(CASE m.preferred_primary WHEN 'A' THEN m.vehicle_a_id ELSE m.vehicle_b_id END = g.holder)
  AND array_agg(m.preferred_primary ORDER BY g.k) = ARRAY['B', 'A', 'B', 'A']
  FROM g JOIN merge_proposals m ON m.detection_source = 'held_vin_v1' AND g.blank IN (m.vehicle_a_id, m.vehicle_b_id)));
SELECT pg_temp.ok('a second reading files nothing', (SELECT bool_and(record_held_vin_reading(id, 'MERGE', 0.99, 'a later opinion', 'claude-sonnet-5-5') = 'already_proposed') FROM answers));
SELECT pg_temp.ok('a read pair is not handed out again', held_vin_read_batch(50) -> 'pairs' = '[]');
DO $$ BEGIN
  PERFORM record_held_vin_reading((SELECT m.id FROM merge_proposals m JOIN g ON g.k = 3 AND m.vehicle_b_id = g.blank), 'MERGE', 0.99, 'a reviewed guess', 'claude-sonnet-5-5');
  RAISE EXCEPTION 'Contract failed: a reviewed guess was read';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'PASS a reviewed guess cannot be read'; END $$;

-- 7: an approved row whose preferred_primary names the vehicle without the VIN.
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT blank, 'vin', vin, 'mecum' FROM g WHERE k = 7;
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary, status, ai_verified, reviewed_by)
  SELECT holder, blank, 'held_vin_v1', 'MERGE', 0.97, 'same car, same stated VIN', 'B', 'approved', true, 'claude-sonnet-5-5' FROM g WHERE k = 7;
CREATE TEMP TABLE fold AS SELECT fold_held_vin_pairs(true, 50) AS j;
SELECT pg_temp.ok('the fold merges the blank vehicle into the VIN holder', (SELECT array_agg(g.k ORDER BY g.k) FROM g JOIN vehicles v
  ON v.id = g.blank AND v.merged_into_vehicle_id = g.holder) = ARRAY[1, 2, 8]);
SELECT pg_temp.ok('no VIN holder is merged away', NOT EXISTS (SELECT 1 FROM g JOIN vehicles v ON v.id = g.holder
  WHERE v.merged_into_vehicle_id IS NOT NULL OR v.status = 'merged'));
SELECT pg_temp.ok('a row naming the wrong survivor is skipped', (SELECT count(*) = 1 FROM fold, jsonb_array_elements(j -> 'skipped') x, g
  WHERE g.k = 7 AND x::text LIKE '%' || g.holder || '%' AND x ->> 'why' LIKE 'verdict%'));
SELECT pg_temp.ok('the guesses are as they were', NOT EXISTS (SELECT 1 FROM guess_before b LEFT JOIN merge_proposals m USING (id)
  WHERE md5(m::text) IS DISTINCT FROM b.h AND m.detection_source IN ('ingest-entity-resolution', 'another_detector')));

SELECT pg_temp.ok('service_role only', count(*) = 6 AND bool_and(has_function_privilege('service_role', oid, 'EXECUTE')
  AND NOT has_function_privilege('anon', oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')))
  FROM pg_proc WHERE proname IN ('file_held_vin_pairs', 'held_vin_read_batch', 'record_held_vin_reading', 'fold_held_vin_pairs', 'merge_guess_is_unread', 'merge_pair_free_order');
SELECT pg_temp.ok('the list is closed to visitors', NOT has_table_privilege('anon', 'merge_guess_vin_basis', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'merge_guess_vin_basis', 'SELECT'));
