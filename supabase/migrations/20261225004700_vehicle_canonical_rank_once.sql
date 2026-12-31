-- vehicle_canonical ranks each property's readings once, instead of rereading all of them for every photo.
--
-- Defect, read 2026-12-24: get_vehicle_specs(uuid[], boolean, jsonb) never finishes on a car with thousands of photos.
--   The view groups readings by (vehicle, property, discriminator), then for each group rescans every reading of that
--   (vehicle, property) and drops the other groups' rows. The photo properties use image_id as discriminator, so each
--   photo is its own group: 1,215 readings of one property on one car cost 1,215 x 1,215 = 1,476,225 row reads, 7.1 s.
--
-- Change: the grouping step also collects its reading ids in the order the view already ranks them (rank, confidence,
--   newest), and the pick step reads those ids by primary key. Work is one read per reading.
--   The row tests are the same ones and still run in the grouping step, which is where the ids come from, so a caller
--   gets no reading they could not get before. The source tests that accept or reject a pick are not touched.
--   One addition: id is the last sort key. Two readings equal on rank, confidence and time had no fixed winner before.
--   So a tied pick can change once, then stays put. Compared on 455 cars, 43,817 rows, old against new, 2026-12-24: every
--   row the same but one, transmission_id_stamp on car 20d21fb0, where two tied readings hold the same value and the other
--   one is now picked. Accepted: the value shown does not change. Cars outside that comparison may hold ties too.
-- Columns, order, owner, options, grants and comment stay. No table, index or function changes.
-- Undo: supabase/rollbacks/20261225004700_vehicle_canonical_rank_once_down.sql
-- Contract: supabase/sql/test_vehicle_canonical_rank_once.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $mig$
DECLARE
  was  constant text := '67717086c75029049ffd87680d0b9fdc';
  now_ constant text := '99cf2fb611f2995f06d08a898c5a0f8b';
  d    text := pg_get_viewdef('public.vehicle_canonical'::regclass);
  a    int;
  b    int;
BEGIN
  IF md5(d) = now_ THEN RETURN; END IF;  -- a replay
  IF md5(d) <> was THEN RAISE EXCEPTION 'vehicle_canonical is not the definition this migration was written from'; END IF;

  -- The pick step: from its FROM line to its fence.
  a := position(E'                   FROM (vehicle_observations o_1\n' IN d);
  b := position('                 OFFSET 0) o' IN d);
  IF a = 0 OR b < a THEN RAISE EXCEPTION 'vehicle_canonical: pick step not found'; END IF;
  d := left(d, a - 1) || $new$                   FROM unnest(g.ranked_ids) WITH ORDINALITY ranked(id, ord)
                     JOIN vehicle_observations o_1 ON o_1.id = ranked.id
                     JOIN observation_properties op ON op.id = g.property_id
                  ORDER BY ranked.ord
$new$ || substr(d, b);

  -- The grouping step: its first discriminator_value is the last column it returns.
  a := position('END AS discriminator_value' IN d);
  IF a = 0 THEN RAISE EXCEPTION 'vehicle_canonical: grouping step not found'; END IF;
  d := overlay(d PLACING $new$END AS discriminator_value,
            array_agg(o.id ORDER BY
                CASE o.rank::text
                    WHEN 'preferred' THEN 0
                    WHEN 'normal' THEN 1
                    WHEN 'deprecated' THEN 2
                    ELSE 3
                END, COALESCE(o.confidence_score, 0::numeric) DESC, o.observed_at DESC, o.id) AS ranked_ids$new$
    FROM a FOR length('END AS discriminator_value'));

  -- The view runs as its owner, so this test is what keeps private cars from signed-out visitors (20261223010000). The
  -- grouping step is the only place ids come from, so it has to be there.
  IF position('vehicle_observation_readable(o.id)' IN split_part(d, 'GROUP BY', 1)) = 0 THEN
    RAISE EXCEPTION 'vehicle_canonical: the grouping step lost its row visibility test';
  END IF;

  EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_canonical AS ' || d;
  IF md5(pg_get_viewdef('public.vehicle_canonical'::regclass)) <> now_ THEN
    RAISE EXCEPTION 'vehicle_canonical did not become the tested definition';
  END IF;
END $mig$;

COMMIT;
