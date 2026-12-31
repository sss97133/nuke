-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_held_serial -f this-file.sql
-- Contract for 20261223170000_held_serial_files_a_pair.sql. Runs the held-VIN fold contract first (its rows, stand-ins and
-- live function bodies), then the new migration on top. Synthetic rows only; never production.
--   * a stated 11 to 16 character serial another live vehicle holds files one tier 2 pair, by the trigger and by the call;
--   * none for: under 11 characters, words, digits only, another year or make, 1981 or later;
--   * the verdict passes one holder and refuses a serial two vehicles hold; 17-character pairs answer as before;
--   * the reader is handed both kinds, its answer keeps the tier, and the fold merges an approved serial pair.
\ir test_held_vin_fold.sql
ALTER TABLE field_evidence ADD COLUMN created_at timestamptz DEFAULT now();
\ir ../migrations/20261223140000_held_vin_evidence_files_a_pair.sql
CREATE TEMP TABLE old_verdicts AS SELECT k, held_vin_verdict(pg_temp.v(100 + k), pg_temp.v(k)) AS j FROM generate_series(1, 22) k WHERE k <> 20;
\ir ../migrations/20261223170000_held_serial_files_a_pair.sql
RESET statement_timeout;
RESET lock_timeout;

SELECT pg_temp.ok('17-character pairs get the verdict they had', bool_and(j = held_vin_verdict(pg_temp.v(100 + k), pg_temp.v(k)))) FROM old_verdicts;
SELECT pg_temp.ok('the shape', bool_and(held_serial_shape(s) = want)) FROM (VALUES
  ('194677S100001', true), ('7t02c100001', true), ('SOLDONBILLOFSALE', false), ('BILLOFSALEM11', false), ('12345678901', false),
  ('VIN12345', false), ('1ZZZZ00004Z000001', false), ('194677 S100001', false), (NULL, false)) x(s, want);

-- Serial pair k: holder v(300+k) with the serial, blank v(400+k) whose evidence states it.
CREATE TEMP TABLE s (k int, holder_vin text, stated text, year int);
INSERT INTO s VALUES (1, '194677S100001', '194677s100001', 1967), (2, '194677S100002', '194677S100002', 1967), (3, 'S100003', 'S100003', 1967),
  (4, '19467100004', '19467100004', 1967), (5, '194677S100005', '194677S100005', 1967), (6, '194677S100006', '194677S100006', 1967),
  (7, '1G1YY220091', '1G1YY220091', 1990), (8, '194677S100008', '194677S100008', 1967), (9, 'SOLDONBILL', 'SOLDONBILL', 1967);
INSERT INTO vehicles (id, year, make, model, vin) SELECT pg_temp.v(300 + k), year, 'Chevrolet', 'Corvette', holder_vin FROM s;
INSERT INTO vehicles (id, year, make, model) SELECT pg_temp.v(400 + k), year, 'chevrolet', 'Corvette Convertible' FROM s;
UPDATE vehicles SET year = 1966 WHERE id = pg_temp.v(405);
UPDATE vehicles SET make = 'Pontiac' WHERE id = pg_temp.v(406);
CREATE FUNCTION pg_temp.serial_pairs() RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(right(vehicle_a_id::text, 3)::int ORDER BY vehicle_a_id), '{}') FROM merge_proposals
   WHERE detection_source = 'field_evidence_pending_serial' AND match_tier = 2 AND status = 'pending' AND ai_decision = 'REVIEW' $$;
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT pg_temp.v(400 + k), 'vin', stated, 'mecum' FROM s;
SELECT pg_temp.ok('only the matching pre-1981 serials file a pair', pg_temp.serial_pairs() = ARRAY[401, 402, 408]);
INSERT INTO vehicles (id, year, make, model, vin) VALUES (pg_temp.v(391), 2004, 'Ford', 'Mustang', pg_temp.navin(91));
INSERT INTO vehicles (id, year, make, model) VALUES (pg_temp.v(491), 1999, 'Mercury', 'Cougar');
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) VALUES (pg_temp.v(491), 'vin', pg_temp.navin(91), 'mecum');
SELECT pg_temp.ok('a 17-character VIN still files at tier 1, whatever the year and make', (SELECT count(*) = 1 AND bool_and(match_tier = 1
  AND detection_source = 'field_evidence_pending_vin') FROM merge_proposals WHERE vehicle_a_id = pg_temp.v(491)));
SELECT pg_temp.ok('the call files nothing twice', file_held_vin_pairs(ARRAY[pg_temp.v(401), pg_temp.v(405), pg_temp.v(407)]) = 0);

INSERT INTO vehicles (id, year, make, model, vin) VALUES (pg_temp.v(390), 1967, 'Chevy', 'Corvette', '194677S100002');
SELECT pg_temp.ok('one holder: same car', held_vin_verdict(pg_temp.v(401), pg_temp.v(301)) ->> 'class' = 'same_car');
SELECT pg_temp.ok('and the answer says it rests on a serial', held_vin_verdict(pg_temp.v(401), pg_temp.v(301)) ->> 'basis' = 'serial');
SELECT pg_temp.ok('two live holders: undecided', held_vin_verdict(pg_temp.v(402), pg_temp.v(302)) -> 'failed' = '["serial_shared"]');
UPDATE vehicles SET deleted_at = now() WHERE id = pg_temp.v(390);
SELECT pg_temp.ok('a deleted second holder still counts', held_vin_verdict(pg_temp.v(402), pg_temp.v(302)) -> 'failed' = '["serial_shared"]');
SELECT pg_temp.ok('1981 and later: undecided', held_vin_verdict(pg_temp.v(407), pg_temp.v(307)) -> 'failed' = '["serial_year"]');
SELECT pg_temp.ok('under 11 characters: undecided', held_vin_verdict(pg_temp.v(403), pg_temp.v(303)) -> 'failed' = '["vin_shape"]');

CREATE TEMP TABLE serial_batch AS SELECT x ->> 'pair_id' AS pair_id FROM jsonb_array_elements(held_vin_read_batch(50) -> 'pairs') x;
SELECT pg_temp.ok('the reader is handed the two decided pairs', (SELECT count(*) = 2 AND bool_and(m.vehicle_a_id IN (pg_temp.v(401), pg_temp.v(408)))
  FROM serial_batch b JOIN merge_proposals m ON m.id = b.pair_id::uuid));
SELECT pg_temp.ok('its answers file', (SELECT bool_and(record_held_vin_reading(m.id, CASE WHEN m.vehicle_a_id = pg_temp.v(401) THEN 'MERGE' ELSE 'SKIP' END,
  0.97, 'same serial, year and model', 'claude-sonnet-5-5') = CASE WHEN m.vehicle_a_id = pg_temp.v(401) THEN 'approved' ELSE 'rejected' END)
  FROM serial_batch b JOIN merge_proposals m ON m.id = b.pair_id::uuid));
SELECT pg_temp.ok('as tier 2 chassis readings', (SELECT count(*) = 2 AND bool_and(match_tier = 2 AND identity_basis = 'chassis') FROM merge_proposals
  WHERE detection_source = 'held_vin_v1' AND vehicle_b_id IN (pg_temp.v(401), pg_temp.v(408))));
SELECT fold_held_vin_pairs(true, 50);
SELECT pg_temp.ok('the fold merges the approved one only', (SELECT array_agg(right(id::text, 3)::int) FROM vehicles
  WHERE merged_into_vehicle_id IS NOT NULL AND id >= pg_temp.v(300)) = ARRAY[401]);
SELECT pg_temp.ok('the shape is service_role only', has_function_privilege('service_role', 'public.held_serial_shape(text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.held_serial_shape(text)', 'EXECUTE'));
