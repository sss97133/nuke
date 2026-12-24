-- Undo 20261225004700: puts back the definition read from production on 2026-12-24. Refuses any other definition.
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
  IF md5(d) = was THEN RETURN; END IF;  -- a replay
  IF md5(d) <> now_ THEN RAISE EXCEPTION 'vehicle_canonical is not the definition 20261225004700 left'; END IF;

  a := position(E',\n            array_agg(o.id ORDER BY' IN d);
  b := position(' AS ranked_ids' IN d);
  d := left(d, a - 1) || substr(d, b + length(' AS ranked_ids'));

  a := position('                   FROM ((unnest(g.ranked_ids)' IN d);
  b := position('                 OFFSET 0) o' IN d);
  d := left(d, a - 1) || $old$                   FROM (vehicle_observations o_1
                     JOIN observation_properties op ON ((op.id = o_1.property_id)))
                  WHERE ((o_1.vehicle_id = g.vehicle_id) AND (o_1.property_id = g.property_id) AND (NOT (
                        CASE
                            WHEN (op.discriminator_key IS NOT NULL) THEN (o_1.structured_data ->> op.discriminator_key)
                            ELSE '__single__'::text
                        END IS DISTINCT FROM g.discriminator_value)) AND (o_1.is_superseded = false) AND (( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o_1.id)) AND ((o_1.rank)::text <> 'deprecated'::text) AND (o_1.extraction_method IS DISTINCT FROM 'garage_owner_correction_v1'::text) AND (o_1.agent_tier IS DISTINCT FROM 'subscription automatic'::text))
                  ORDER BY
                        CASE (o_1.rank)::text
                            WHEN 'preferred'::text THEN 0
                            WHEN 'normal'::text THEN 1
                            WHEN 'deprecated'::text THEN 2
                            ELSE 3
                        END, COALESCE(o_1.confidence_score, (0)::numeric) DESC, o_1.observed_at DESC
$old$ || substr(d, b);

  EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_canonical AS ' || d;
  IF md5(pg_get_viewdef('public.vehicle_canonical'::regclass)) <> was THEN
    RAISE EXCEPTION 'vehicle_canonical did not return to its earlier definition';
  END IF;
END $mig$;

COMMIT;
