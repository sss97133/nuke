-- vehicle_canonical returns a row only to a caller who may read that observation.
--
-- Defect, measured 2026-12-22 signed out with the public key: the view runs as its owner, so the read policies on
-- vehicle_observations never applied to it. Its only public test (spv.is_public, spv.deleted_at) is on the SOURCE
-- parent, never on the row's own vehicle. For five private cars the view returned 1, 4, 1, 0 and 0 rows where
-- vehicle_observations returned 0 for each. In a 0.2% sample of candidate rows, 85 of 4,044 belonged to private cars.
-- For 50 public cars (1,161 rows) the view and the table already agreed row for row, so public pages lose nothing.
--
-- Change:
--   * vehicle_observation_readable(uuid), SECURITY INVOKER: true when the caller can read that observation under the
--     table's own row policies and its vehicle is not deleted. A function in a view runs as the caller even when the
--     view runs as its owner, so the policies stay the one place that decides who reads what.
--   * vehicle_canonical takes only candidates that pass it, before ranking: a visitor gets the best row they may read.
--     A caller the policies do not bind (the owner role, which SECURITY DEFINER readers run as, and service_role) skips
--     the test, once per query. get_vehicle_specs and treemap_family_models state their own is_public/deleted_at test.
--   * anon and authenticated lose INSERT, UPDATE and DELETE on the view (it is not updatable, so nothing used them).
--   * security_invoker is not used: anon holds no SELECT on observation_sources, which the view joins.
-- Views built on this one (v_k5_wire_dossier) inherit the test. No table row changes; reads vehicle_observations and
-- vehicles. Columns, order, types, owner, options and comment stay as they were.
-- The guard refuses any definition other than the live one this was written from (md5 9c03d1352e59bb231f334194adf0cdb6)
-- or this file's own result (a replay).
-- Contract: supabase/sql/test_vehicle_canonical_row_visibility.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SET LOCAL search_path = public;

DO $guard$
DECLARE v_def text := pg_get_viewdef('public.vehicle_canonical'::regclass);
BEGIN
  IF md5(v_def) <> '9c03d1352e59bb231f334194adf0cdb6' AND position('vehicle_observation_readable(o.id)' IN v_def) = 0 THEN
    RAISE EXCEPTION 'public.vehicle_canonical is not the definition this migration was written from (md5 %)', md5(v_def);
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.vehicle_observation_readable(p_observation_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.vehicle_observations x
     WHERE x.id = p_observation_id
       AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.deleted_at IS NOT NULL))
$$;
COMMENT ON FUNCTION public.vehicle_observation_readable(uuid) IS
  'True when the CALLER can read this observation under the row policies of vehicle_observations and its vehicle is not deleted. SECURITY INVOKER on purpose: for owner-run views, where the policies would otherwise not apply.';
REVOKE ALL ON FUNCTION public.vehicle_observation_readable(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_observation_readable(uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.vehicle_canonical AS
 WITH ranked AS (
         SELECT o.vehicle_id,
            o.property_id,
            o.id AS observation_id,
            o.structured_data,
            o.content_text,
            o.confidence_score,
            o.observed_at,
            o.source_id,
            o.rank,
            o.kind,
            o.changeset_id,
            op.discriminator_key,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END AS discriminator_value,
            row_number() OVER (PARTITION BY o.vehicle_id, o.property_id,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END ORDER BY
                CASE (o.rank)::text
                    WHEN 'preferred'::text THEN 0
                    WHEN 'normal'::text THEN 1
                    WHEN 'deprecated'::text THEN 2
                    ELSE 3
                END, COALESCE(o.confidence_score, (0)::numeric) DESC, o.observed_at DESC) AS rn
           FROM ((((vehicle_observations o
             JOIN observation_properties op ON ((op.id = o.property_id)))
             LEFT JOIN vehicle_observations sp ON ((sp.id =
                CASE
                    WHEN ((o.source_observation_id IS NOT NULL) AND (NOT ((o.extraction_method = 'cached_byok_property_projection_v1'::text) AND ((o.structured_data ->> 'source_observation_id'::text) = (o.source_observation_id)::text)))) THEN o.source_observation_id
                    ELSE NULL::uuid
                END)))
             LEFT JOIN observation_sources sps ON ((sps.id = sp.source_id)))
             LEFT JOIN vehicles spv ON (((spv.id = sp.vehicle_id) AND (spv.is_public IS TRUE) AND (spv.deleted_at IS NULL) AND (spv.listing_kind IS DISTINCT FROM 'non_vehicle_item'::text))))
          WHERE ((o.property_id IS NOT NULL) AND (o.is_superseded = false) AND ((SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id)) AND ((o.rank)::text <> 'deprecated'::text) AND (o.extraction_method IS DISTINCT FROM 'garage_owner_correction_v1'::text) AND (o.agent_tier IS DISTINCT FROM 'subscription automatic'::text) AND ((o.source_observation_id IS NULL) OR ((o.extraction_method = 'cached_byok_property_projection_v1'::text) AND ((o.structured_data ->> 'source_observation_id'::text) = (o.source_observation_id)::text)) OR ((spv.id IS NOT NULL) AND (sps.id IS NOT NULL) AND (op.namespace = 'core'::text) AND (op.deprecated_at IS NULL) AND (
                CASE
                    WHEN ((o.extraction_method = 'retained_listing_property_projection_v1'::text) AND ((o.kind)::text = 'specification'::text) AND (op.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text, 'engine_configuration'::text, 'engine_displacement_l'::text, 'transmission_type'::text, 'drivetrain_layout'::text])) AND (sp.id <> o.id) AND (sp.vehicle_id = o.vehicle_id) AND (sp.source_id = o.source_id) AND (sp.source_url = o.source_url) AND (sp.is_superseded IS FALSE) AND (sp.property_id IS NULL) AND (sp.subject_type = 'vehicle'::text) AND (sp.subject_id IS NULL) AND (sp.confidence_score >= 0.6) AND (sp.confidence_score <= (1)::numeric) AND isfinite(sp.ingested_at) AND ((o.structured_data ->> 'source_observation_id'::text) = (sp.id)::text) AND ((o.structured_data ->> 'claim_role'::text) = 'listing_claim'::text) AND ((o.structured_data ->> 'observed_at_basis'::text) = 'source_testimony_recorded_at'::text) AND (o.observed_at = sp.ingested_at) AND (o.confidence_score >= (0)::numeric) AND (o.confidence_score <= 0.6) AND (((sps.slug = 'bat'::text) AND ((sp.kind)::text = 'listing'::text) AND (sp.extraction_method = 'html_match'::text) AND (sp.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'::text)) OR retained_native_listing_source(sp.*))) THEN (((o.structured_data -> op.property_key) =
                    CASE
                        WHEN (op.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text])) THEN (sp.structured_data ->
                        CASE op.property_key
                            WHEN 'exterior_color'::text THEN 'color'::text
                            ELSE 'interior_color'::text
                        END)
                        ELSE retained_powertrain_value(op.property_key, (sp.structured_data ->
                        CASE op.property_key
                            WHEN 'transmission_type'::text THEN 'transmission'::text
                            WHEN 'drivetrain_layout'::text THEN 'drivetrain'::text
                            ELSE 'engine_size'::text
                        END))
                    END) AND ((op.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text])) OR (((o.structured_data -> 'source_value'::text) = (sp.structured_data ->
                    CASE op.property_key
                        WHEN 'transmission_type'::text THEN 'transmission'::text
                        WHEN 'drivetrain_layout'::text THEN 'drivetrain'::text
                        ELSE 'engine_size'::text
                    END)) AND ((o.structured_data ->> 'normalization_version'::text) = 'retained_powertrain_v1'::text))))
                    ELSE false
                END OR
                CASE
                    WHEN ((op.property_key = (o.structured_data ->> 'property_key'::text)) AND ((sps.slug = 'bat'::text) OR ((sps.slug = 'mecum'::text) AND (sp.extraction_method = 'public_lot_index'::text)) OR retained_native_listing_source(sp.*))) THEN ((((o.kind)::text = ANY ((sps.supported_observations)::text[])) AND ((o.kind)::text = ANY ((op.applies_to_kinds)::text[])) AND retained_description_property_value_matches(sp.*, o.*)) OR (('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (op.applies_to_kinds)) AND (op.ratified_at IS NOT NULL) AND (op.unit IS NULL) AND (op.data_type =
                    CASE
                        WHEN (op.property_key = 'year'::text) THEN 'integer'::text
                        ELSE 'string'::text
                    END) AND (op.label =
                    CASE op.property_key
                        WHEN 'year'::text THEN 'Model Year'::text
                        WHEN 'make'::text THEN 'Make'::text
                        WHEN 'model'::text THEN 'Model'::text
                        ELSE 'VIN'::text
                    END) AND retained_listing_identity_value_matches(sp.*, o.*)))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'bat'::text) AND (op.property_key = ANY (ARRAY['make'::text, 'model'::text])) AND (op.property_key = (o.structured_data ->> 'property_key'::text)) AND (op.label =
                    CASE op.property_key
                        WHEN 'make'::text THEN 'Make'::text
                        ELSE 'Model'::text
                    END) AND (op.data_type = 'string'::text) AND (op.unit IS NULL) AND (op.ratified_at IS NOT NULL) AND ('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (op.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_description_identity_value_matches(sp.*, o.*))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'bat'::text) AND (op.property_key = 'year'::text) AND (op.label = 'Model Year'::text) AND (op.data_type = 'integer'::text) AND (op.unit IS NULL) AND (op.ratified_at IS NOT NULL) AND ('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (op.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_description_year_value_matches(sp.*, o.*))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'craigslist'::text) AND (op.property_key = 'year'::text) AND (op.label = 'Model Year'::text) AND (op.data_type = 'integer'::text) AND (op.unit IS NULL) AND (op.ratified_at IS NOT NULL) AND ('listing'::observation_kind = ANY (sps.supported_observations)) AND ('listing'::observation_kind = ANY (op.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_craigslist_year_value_matches(sp.*, o.*))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'craigslist'::text) AND (op.property_key = 'mileage_miles'::text) AND (op.label = 'Odometer Reading (mi)'::text) AND (op.unit = 'miles'::text) AND (op.data_type = 'integer'::text) AND (op.ratified_at IS NOT NULL) AND ('listing'::observation_kind = ANY (sps.supported_observations)) AND ('listing'::observation_kind = ANY (op.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_craigslist_odometer_value_matches(sp.*, o.*))
                    ELSE false
                END))))
        )
 SELECT vehicle_id,
    property_id,
    observation_id,
    structured_data,
    content_text,
    confidence_score,
    observed_at,
    source_id,
    kind,
    rank,
    changeset_id,
    discriminator_value
   FROM ranked
  WHERE (rn = 1);

REVOKE INSERT, UPDATE, DELETE ON public.vehicle_canonical FROM anon, authenticated;

DO $post$
BEGIN
  IF position('vehicle_observation_readable(o.id)' IN pg_get_viewdef('public.vehicle_canonical'::regclass)) = 0
     OR NOT has_table_privilege('anon', 'public.vehicle_canonical', 'SELECT')
     OR has_table_privilege('anon', 'public.vehicle_canonical', 'INSERT, UPDATE, DELETE')
     OR has_table_privilege('authenticated', 'public.vehicle_canonical', 'INSERT, UPDATE, DELETE') THEN
    RAISE EXCEPTION 'vehicle_canonical did not take the visibility test or its grants';
  END IF;
END $post$;
COMMIT;
