-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vin_reference -f this-file.sql
-- Contract for 20261224150000_same_vin_reference_does_not_hold_a_merge.sql. Runs the held-VIN contracts first.
-- Synthetic rows only; never production.
--   * a VIN reference the survivor already states for itself does not hold the pair; before the migration it did;
--   * with no equal on the survivor (none, superseded, another VIN, clock, receipt or method) it still holds;
--   * a second key on the row, or any other keyed row beside it, still holds;
--   * the fold changes no observation, and a body the migration was not built on is refused.
\ir test_unread_guess_held_vin.sql
-- Pair k: holder v(900+k) with the VIN, blank v(950+k) whose evidence states it, approved.
CREATE TEMP TABLE rp (k int PRIMARY KEY, what text, held boolean, vin text);
INSERT INTO rp (k, what, held) VALUES
  (1, 'equal reference', false), (2, 'none on the survivor', true), (3, 'superseded on the survivor', true),
  (4, 'another VIN', true), (5, 'another receipt', true), (6, 'another clock', true), (7, 'no receipt on either', true),
  (8, 'a snapshot key on the row', true), (9, 'an event key on the row', true), (10, 'a comment key on the row', true),
  (11, 'an observation key on the row', true), (12, 'a sale beside it', true), (13, 'reported work beside it', true),
  (14, 'a second reference with no equal', true), (15, 'another method with a VIN key', true),
  (16, 'the survivor''s receipt names another car', true), (17, 'the duplicate''s receipt names another car', true),
  (18, 'only a superseded reference on the duplicate', false);
UPDATE rp SET vin = pg_temp.navin(300 + k);
INSERT INTO vehicles (id, year, make, model, vin) SELECT pg_temp.v(900 + k), 2004, 'Ford', 'Mustang', vin FROM rp;
INSERT INTO vehicles (id, year, make, model) SELECT pg_temp.v(950 + k), 2004, 'Ford', 'Mustang' FROM rp;
INSERT INTO field_evidence (vehicle_id, field_name, proposed_value, source_type) SELECT pg_temp.v(950 + k), 'vin', vin, 'mecum' FROM rp;
-- Filing the evidence opens its own pair, blank first; the approved reading takes the other order.
INSERT INTO merge_proposals (vehicle_a_id, vehicle_b_id, detection_source, ai_decision, ai_confidence, ai_reasoning, preferred_primary, status, ai_verified, reviewed_by)
  SELECT pg_temp.v(900 + k), pg_temp.v(950 + k), 'held_vin_v1', 'MERGE', 0.97, 'same car, same stated VIN', 'A', 'approved', true, 'claude-sonnet-5-5' FROM rp;

CREATE FUNCTION pg_temp.receipt(p_vehicle uuid, p_vin text, p_hash text DEFAULT 'h1') RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('vin_reference_receipt', jsonb_build_object('vehicle_id', p_vehicle, 'vin', p_vin, 'source_sha256', p_hash)) $$;
-- The duplicate's reference.
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, observed_at, source_vin, source_vin_taxonomy_revision_id, structured_data, is_superseded,
    source_snapshot_id, source_vehicle_event_id, source_comment_id, source_observation_id)
  SELECT pg_temp.v(950 + k), 'specification', CASE WHEN k = 15 THEN 'another_vin_method' ELSE 'protected_retained_vin_reference_v1' END, '2026-12-01', vin, gen_random_uuid(),
    CASE WHEN k <> 7 THEN pg_temp.receipt(pg_temp.v(CASE WHEN k = 17 THEN 999 ELSE 950 + k END), vin) ELSE '{}' END, k = 18,
    CASE WHEN k = 8 THEN gen_random_uuid() END, CASE WHEN k = 9 THEN gen_random_uuid() END,
    CASE WHEN k = 10 THEN gen_random_uuid() END, CASE WHEN k = 11 THEN gen_random_uuid() END FROM rp;
-- The survivor's own, under its own taxonomy revision.
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, observed_at, source_vin, source_vin_taxonomy_revision_id, structured_data, is_superseded)
  SELECT pg_temp.v(900 + k), 'specification', CASE WHEN k = 15 THEN 'another_vin_method' ELSE 'protected_retained_vin_reference_v1' END,
    CASE WHEN k = 6 THEN '2026-12-02' ELSE '2026-12-01' END::timestamptz, CASE WHEN k = 4 THEN pg_temp.navin(399) ELSE vin END, gen_random_uuid(),
    CASE WHEN k <> 7 THEN pg_temp.receipt(pg_temp.v(CASE WHEN k = 16 THEN 999 ELSE 900 + k END), vin, CASE WHEN k = 5 THEN 'h2' ELSE 'h1' END) ELSE '{}' END,
    k = 3 FROM rp WHERE k NOT IN (2, 18);
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, source_snapshot_id)
  VALUES (pg_temp.v(962), 'sale_result', 'protected_archived_sale_observation_v1', gen_random_uuid());
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, source_observation_id)
  VALUES (pg_temp.v(963), 'activity', 'retained_listing_reported_work_v1', gen_random_uuid());
INSERT INTO vehicle_observations (vehicle_id, kind, extraction_method, observed_at, source_vin, structured_data)
  SELECT pg_temp.v(964), 'specification', 'protected_retained_vin_reference_v1', '2026-12-03', vin, pg_temp.receipt(pg_temp.v(964), vin, 'h3') FROM rp WHERE k = 14;

CREATE FUNCTION pg_temp.held(j jsonb) RETURNS int[] LANGUAGE sql AS $$
  SELECT array_agg(k ORDER BY k) FROM rp JOIN jsonb_array_elements(j -> 'skipped') x
    ON x ->> 'listed' = pg_temp.v(950 + k)::text AND x ->> 'why' = 'holds derived claims' $$;
SELECT pg_temp.ok('every pair is the same car', (SELECT bool_and(held_vin_verdict(pg_temp.v(950 + k), pg_temp.v(900 + k)) ->> 'class' = 'same_car') FROM rp));
SELECT pg_temp.ok('before: the equal reference holds too',
  pg_temp.held(fold_held_vin_pairs(false, 50)) = (SELECT array_agg(k ORDER BY k) FROM rp WHERE k <> 18));

\ir ../migrations/20261224150000_same_vin_reference_does_not_hold_a_merge.sql
\ir ../migrations/20261224150000_same_vin_reference_does_not_hold_a_merge.sql
SELECT pg_temp.ok('the plan setting survives', (SELECT proconfig @> ARRAY['plan_cache_mode=force_generic_plan'] FROM pg_proc WHERE proname = 'fold_held_vin_pairs'));

CREATE TEMP TABLE obs_before AS SELECT id, md5(o::text) AS h FROM vehicle_observations o;
CREATE TEMP TABLE rp_fold AS SELECT fold_held_vin_pairs(true, 50) AS j;
SELECT pg_temp.ok(format('%s: %s', what, CASE WHEN held THEN 'still holds' ELSE 'merges' END),
    held = (k = ANY (pg_temp.held(j))) AND held = (v.merged_into_vehicle_id IS DISTINCT FROM pg_temp.v(900 + k)))
  FROM rp CROSS JOIN rp_fold JOIN vehicles v ON v.id = pg_temp.v(950 + k) ORDER BY k;
SELECT pg_temp.ok('no observation changed', (SELECT count(*) FROM obs_before) = (SELECT count(*) FROM vehicle_observations)
  AND NOT EXISTS (SELECT 1 FROM obs_before b LEFT JOIN vehicle_observations o USING (id) WHERE md5(o::text) IS DISTINCT FROM b.h));
SELECT pg_temp.ok('service_role only', has_function_privilege('service_role', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE')
  AND NOT has_function_privilege('authenticated', oid, 'EXECUTE')) FROM pg_proc WHERE proname = 'fold_held_vin_pairs';

-- A definition the migration was not built on is refused and left alone.
ALTER FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir ../migrations/20261224150000_same_vin_reference_does_not_hold_a_merge.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a changed body is refused', (SELECT 'work_mem=5MB' = ANY (proconfig) FROM pg_proc WHERE proname = 'fold_held_vin_pairs'));
