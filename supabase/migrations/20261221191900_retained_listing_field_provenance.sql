-- A current native listing projection can win vehicle_canonical while the
-- profile's field reader only checks BaT for colors and powertrain. Reuse
-- the live source and admission checks. Keep the existing BaT, description,
-- image, column, tied-viewer and private-shape behavior.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '6s';
DO $patch$
DECLARE
  f regprocedure := 'public.get_field_provenance(uuid,text)'::regprocedure;
  body text;
  def text;
  anchor constant text := $a$OR EXISTS (
   SELECT 1 FROM public.vehicle_observations rp
   JOIN public.observation_sources rs ON rs.id=rp.source_id AND rs.slug='bat'$a$;
  term constant text := $t$OR CASE
     -- retained_native_field_provenance_v1. The existing a join resolves the
     -- declared source id. Require the typed edge to point to that same row.
     WHEN p_field IN ('interior_color','exterior_color','engine_configuration',
                      'engine_displacement_l','transmission_type','drivetrain_layout')
       AND o.extraction_method='retained_listing_property_projection_v1'
       AND o.source_observation_id=a.id AND a.vehicle_id=o.vehicle_id
       AND a.is_superseded IS FALSE AND o.is_superseded IS FALSE
       AND public.observation_is_public(a.kind,a.structured_data)
       AND NOT (coalesce(a.structured_data,'{}'::jsonb) @> ANY (ARRAY(
         SELECT ps.structured_match FROM public.vehicle_observation_private_shapes ps WHERE ps.active)))
       AND pg_catalog.pg_input_is_valid(o.structured_data->>'source_recorded_at','timestamptz')
       AND (o.structured_data->>'source_observed_at' IS NULL OR
            pg_catalog.pg_input_is_valid(o.structured_data->>'source_observed_at','timestamptz'))
     THEN public.retained_native_listing_source(a)
          AND public.retained_listing_property_result_matches(a.id,o.property_id,o.id)
     ELSE false
   END
   $t$;
BEGIN
  SELECT p.prosrc, pg_get_functiondef(p.oid) INTO STRICT body,def FROM pg_proc p WHERE p.oid=f;
  IF strpos(body,'retained_native_field_provenance_v1')>0 THEN RETURN; END IF;
  IF md5(body)<>'f8654d6e08eec1b27a6fbb0e33734cd7'
     OR (length(body)-length(replace(body,anchor,'')))<>length(anchor) THEN
    RAISE EXCEPTION 'Profile reader changed since Dec 21. Recheck source and visibility gates.';
  END IF;
  EXECUTE replace(def, anchor, term || anchor);
END
$patch$;
COMMIT;
