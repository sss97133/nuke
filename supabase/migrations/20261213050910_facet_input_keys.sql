-- Restrict witness preparation to keys the existing profile reader can use.
-- The public id helper still admits a subset of the same visible vehicles and
-- current observations. No changes to the invoker, gallery gates or grants.
-- Rollback: restore only the preimage function in test_facet_input_keys.sql.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc WHERE oid='public.vehicle_facet_observation_ids(uuid)'::regprocedure
    AND prosecdef AND provolatile='s'
    AND md5(prosrc) IN ('b269d9727da8a5a186f7fd10baa7aab2','c751a6d26e968050b5df129f7c610266')
  ) THEN RAISE EXCEPTION 'Profile observation selector changed. Review candidate keys first.'; END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.vehicle_facet_observation_ids(p_vehicle_id uuid)
RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Keep registry keys aligned with the VALUES map in vehicle_facet_items.
  WITH facet_keys(pk) AS (
    SELECT unnest(ARRAY[
    'year', 'make', 'model',
    'body_style', 'trim', 'transmission_type',
    'engine_displacement_l', 'engine_configuration', 'engine_code',
    'drivetrain_layout', 'body_tag_style', 'body_tag_body_number',
    'body_tag_build_date', 'body_tag_trim_code', 'body_tag_paint_code',
    'body_tag_option_codes', 'body_tag_line5', 'exterior_color',
    'transmission_model', 'transmission_id_stamp', 'transmission_case_casting',
    'transmission_tailhousing_casting', 'transmission_side_cover_casting', 'bellhousing_casting',
    'shifter_bracket_marking', 'engine_block_casting', 'engine_code_stamp',
    'rear_axle_ratio', 'tire_size'
    ]::text[])
  )
  SELECT coalesce(array_agg(o.id), '{}'::uuid[])
  FROM public.vehicles v
  JOIN public.vehicle_observations o ON o.vehicle_id = v.id
  WHERE v.id = p_vehicle_id
    AND v.deleted_at IS NULL
    AND (v.is_public IS TRUE
         OR ((SELECT auth.uid()) IS NOT NULL AND ((SELECT auth.uid()) IN (v.user_id, v.owner_id, v.uploaded_by)
             OR public.vehicle_user_has_access(v.id, (SELECT auth.uid())))))
    -- facet_image_currentness_v1
    AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
    AND ((o.property_id IS NOT NULL OR o.structured_data ? 'property_key') AND (
           -- Preserve both keys. The viewer may see a different registry row than
           -- this helper. The invoker still resolves, authorizes and reads it.
           o.property_id IN (SELECT p.id FROM public.observation_properties p
                             JOIN facet_keys k ON k.pk = p.property_key)
           OR o.structured_data->>'property_key' IN (SELECT pk FROM facet_keys)
           -- The factory-configuration branch also reads non-registry roles
           -- if the observation already passed the old property test.
           OR o.structured_data->>'claim_role' LIKE 'engine%'
           OR o.structured_data->>'claim_role' LIKE 'transmission%')
         -- facet_roles_v1: the claim roles vehicle_facet_items maps (its `roles` table), plus the option-code reading
         -- its `examined` item reads.
         OR o.structured_data->>'claim_role' = ANY (ARRAY[
           'cowl_tag_body_number', 'cowl_tag_build_date', 'cowl_tag_option_codes', 'cowl_tag_style',
           'cowl_tag_transcription', 'cowl_tag_trim', 'engine_block_casting', 'engine_block_casting_dossier_fields',
           'engine_code_stamp', 'identified_transmission_housing', 'nominal_engine_displacement',
           'original_transmission_evidence', 'transmission_bellhousing', 'transmission_case_model',
           'transmission_id_stamp', 'transmission_shifter', 'transmission_side_cover', 'transmission_tailhousing',
           'visible_drivetrain_layout'])
         OR (o.extraction_method LIKE 'vin\_decode\_%' AND o.structured_data ? 'decode_rule'))
$function$;
COMMENT ON FUNCTION public.vehicle_facet_observation_ids(uuid) IS
  'Candidate ids for registered profile fields, supported claim roles, factory-configuration checks and VIN decodes. The invoker reads the underlying rows under the viewer policies.';
COMMIT;
