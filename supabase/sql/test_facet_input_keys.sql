-- Disposable PG17, public id helper in isolation. Unrelated observations remain in their sources.
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicle_observations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable contract database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('test.viewer',true),'')::uuid
$$;
CREATE FUNCTION public.vehicle_user_has_access(uuid,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE VIEW public.vehicles AS
  SELECT md5(n)::uuid id, n='public' is_public,
    CASE WHEN n='deleted' THEN now() END deleted_at,
    md5('owner')::uuid owner_id, NULL::uuid user_id,NULL::uuid uploaded_by
  FROM unnest(ARRAY['public','private','deleted']) n;
CREATE VIEW public.observation_properties AS
  SELECT md5(k)::uuid id, k property_key FROM unnest(ARRAY['body_tag_line5','wire_length_in']) k;

CREATE VIEW public.vehicle_observations AS
  SELECT md5(id::text || k)::uuid id,id vehicle_id,md5(pk)::uuid property_id,
         sd::jsonb structured_data, method extraction_method, k='withdrawn' is_superseded,
         CASE WHEN k='replaced' THEN md5('replacement')::uuid END superseded_by
  FROM public.vehicles CROSS JOIN (VALUES
    ('raw',NULL,'{"property_key":"engine_code"}', NULL),
    ('registry','body_tag_line5','{}',NULL),
    ('fallback','wire_length_in','{"property_key":"tire_size"}',NULL),
    ('role',NULL,'{"claim_role":"engine_block_casting"}',NULL),
    ('examined',NULL,'{"claim_role":"cowl_tag_option_codes"}',NULL),
    ('decode',NULL,'{"decode_rule":"test"}','vin_decode_test'),
    ('factory','wire_length_in','{"claim_role":"transmission_custom"}',NULL),
    ('removed',NULL,'{"claim_role":"transmission_custom"}',NULL),
    ('noise','wire_length_in','{"property_key":"wire_length_in"}',NULL),
    ('photo',NULL,'{"property_key":"image_visible_paint_stage","claim_role":"condition"}',NULL),
    ('withdrawn',NULL,'{"property_key":"model"}',NULL),
    ('replaced',NULL,'{"property_key":"year"}',NULL)
  ) d(k,pk,sd,method);

CREATE OR REPLACE FUNCTION public.vehicle_facet_observation_ids(p_vehicle_id uuid)
RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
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
    AND (o.property_id IS NOT NULL OR o.structured_data ? 'property_key'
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
REVOKE ALL ON FUNCTION public.vehicle_facet_observation_ids(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_facet_observation_ids(uuid) TO anon,authenticated;
CREATE TEMP TABLE pre AS SELECT public.vehicle_facet_observation_ids(md5('public')::uuid) ids;
\ir ../migrations/20261213050910_facet_input_keys.sql
\ir ../migrations/20261213050910_facet_input_keys.sql
DO $$ BEGIN
  ASSERT (SELECT cardinality(ids) FROM pre) = 9;
  ASSERT (SELECT public.vehicle_facet_observation_ids(md5('public')::uuid) <@ ids FROM pre);
  ASSERT NOT EXISTS (SELECT FROM pg_proc p, LATERAL aclexplode(p.proacl) a
    WHERE p.oid='public.vehicle_facet_observation_ids(uuid)'::regprocedure AND a.grantee=0);
END $$;

SET ROLE anon;
DO $$
DECLARE v uuid := md5('public')::uuid;
  found_ids uuid[] := public.vehicle_facet_observation_ids(v);
BEGIN
  ASSERT cardinality(found_ids)=7;
  ASSERT found_ids @> ARRAY(SELECT md5(v::text||n)::uuid FROM unnest(ARRAY[
    'raw','registry','fallback','role','examined','decode','factory']) n);
  ASSERT cardinality(public.vehicle_facet_observation_ids(md5('private')::uuid))=0;
  ASSERT cardinality(public.vehicle_facet_observation_ids(md5('deleted')::uuid))=0;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('test.viewer',md5('owner')::uuid::text,false);
DO $$ BEGIN
  ASSERT cardinality(public.vehicle_facet_observation_ids(md5('private')::uuid))=7;
  ASSERT cardinality(public.vehicle_facet_observation_ids(md5('deleted')::uuid))=0;
END $$;
RESET ROLE;
