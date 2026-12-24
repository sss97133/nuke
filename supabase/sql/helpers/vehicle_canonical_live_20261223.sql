-- Fixture for disposable PG17 contracts: public.vehicle_canonical exactly as production defines it on 2026-12-23
-- (pg_get_viewdef read-only; md5 a5c81bab86cc227e50ad641b6cc83d39). No migration in this repository holds this text: it was
-- applied to production directly, over 20261223010000. Include after helpers/vehicle_canonical_live_20261222.sql and that
-- migration; it may read columns the earlier fixture tables do not carry, added here with their live types.
ALTER TABLE public.vehicle_observations
  ADD COLUMN IF NOT EXISTS source_identifier text, ADD COLUMN IF NOT EXISTS raw_source_ref text,
  ADD COLUMN IF NOT EXISTS agent_cost_cents numeric(10,4), ADD COLUMN IF NOT EXISTS agent_model text,
  ADD COLUMN IF NOT EXISTS content_hash text;
CREATE OR REPLACE VIEW public.vehicle_canonical AS
 WITH candidates AS (
         SELECT o.vehicle_id,
            o.property_id,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END AS discriminator_value
           FROM (vehicle_observations o
             JOIN observation_properties op ON ((op.id = o.property_id)))
          WHERE ((o.property_id IS NOT NULL) AND (o.is_superseded = false) AND (( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id)) AND ((o.rank)::text <> 'deprecated'::text) AND (o.extraction_method IS DISTINCT FROM 'garage_owner_correction_v1'::text) AND (o.agent_tier IS DISTINCT FROM 'subscription automatic'::text))
          GROUP BY o.vehicle_id, o.property_id,
                CASE
                    WHEN (op.discriminator_key IS NOT NULL) THEN (o.structured_data ->> op.discriminator_key)
                    ELSE '__single__'::text
                END
        )
 SELECT g.vehicle_id,
    g.property_id,
    w.observation_id,
    w.structured_data,
    w.content_text,
    w.confidence_score,
    w.observed_at,
    w.source_id,
    w.kind,
    w.rank,
    w.changeset_id,
    g.discriminator_value
   FROM (candidates g
     CROSS JOIN LATERAL ( SELECT o.vehicle_id,
            o.property_id,
            o.id AS observation_id,
            o.structured_data,
            o.content_text,
            o.confidence_score,
            o.observed_at,
            o.source_id,
            o.kind,
            o.rank,
            o.changeset_id,
            g.discriminator_value
           FROM (((( SELECT o_1.id,
                    o_1.vehicle_id,
                    o_1.property_id,
                    o_1.structured_data,
                    o_1.content_text,
                    o_1.confidence_score,
                    o_1.observed_at,
                    o_1.source_id,
                    o_1.kind,
                    o_1.rank,
                    o_1.changeset_id,
                    o_1.source_observation_id,
                    o_1.extraction_method,
                    o_1.source_url,
                    o_1.is_superseded,
                    o_1.subject_type,
                    o_1.subject_id,
                    o_1.source_identifier,
                    o_1.raw_source_ref,
                    o_1.agent_cost_cents,
                    o_1.agent_model,
                    o_1.content_hash,
                    o_1.ingested_at,
                    o_1.agent_tier,
                    o_1.*::vehicle_observations AS o_row,
                    op.property_key,
                    op.namespace,
                    op.deprecated_at,
                    op.applies_to_kinds,
                    op.ratified_at,
                    op.unit,
                    op.data_type,
                    op.label
                   FROM (vehicle_observations o_1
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
                 OFFSET 0) o
             LEFT JOIN vehicle_observations sp ON ((sp.id =
                CASE
                    WHEN ((o.source_observation_id IS NOT NULL) AND (NOT ((o.extraction_method = 'cached_byok_property_projection_v1'::text) AND ((o.structured_data ->> 'source_observation_id'::text) = (o.source_observation_id)::text)))) THEN o.source_observation_id
                    ELSE NULL::uuid
                END)))
             LEFT JOIN observation_sources sps ON ((sps.id = sp.source_id)))
             LEFT JOIN vehicles spv ON (((spv.id = sp.vehicle_id) AND (spv.is_public IS TRUE) AND (spv.deleted_at IS NULL) AND (spv.listing_kind IS DISTINCT FROM 'non_vehicle_item'::text))))
          WHERE ((o.source_observation_id IS NULL) OR ((o.extraction_method = 'cached_byok_property_projection_v1'::text) AND ((o.structured_data ->> 'source_observation_id'::text) = (o.source_observation_id)::text)) OR ((spv.id IS NOT NULL) AND (sps.id IS NOT NULL) AND (o.namespace = 'core'::text) AND (o.deprecated_at IS NULL) AND (
                CASE
                    WHEN ((o.extraction_method = 'retained_listing_property_projection_v1'::text) AND ((o.kind)::text = 'specification'::text) AND (o.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text, 'engine_configuration'::text, 'engine_displacement_l'::text, 'transmission_type'::text, 'drivetrain_layout'::text])) AND (sp.id <> o.id) AND (sp.vehicle_id = o.vehicle_id) AND (sp.source_id = o.source_id) AND (sp.source_url = o.source_url) AND (sp.is_superseded IS FALSE) AND (sp.property_id IS NULL) AND (sp.subject_type = 'vehicle'::text) AND (sp.subject_id IS NULL) AND (sp.confidence_score >= 0.6) AND (sp.confidence_score <= (1)::numeric) AND isfinite(sp.ingested_at) AND ((o.structured_data ->> 'source_observation_id'::text) = (sp.id)::text) AND ((o.structured_data ->> 'claim_role'::text) = 'listing_claim'::text) AND ((o.structured_data ->> 'observed_at_basis'::text) = 'source_testimony_recorded_at'::text) AND (o.observed_at = sp.ingested_at) AND (o.confidence_score >= (0)::numeric) AND (o.confidence_score <= 0.6) AND (((sps.slug = 'bat'::text) AND ((sp.kind)::text = 'listing'::text) AND (sp.extraction_method = 'html_match'::text) AND (sp.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'::text)) OR retained_native_listing_source(sp.*))) THEN (((o.structured_data -> o.property_key) =
                    CASE
                        WHEN (o.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text])) THEN (sp.structured_data ->
                        CASE o.property_key
                            WHEN 'exterior_color'::text THEN 'color'::text
                            ELSE 'interior_color'::text
                        END)
                        ELSE retained_powertrain_value(o.property_key, (sp.structured_data ->
                        CASE o.property_key
                            WHEN 'transmission_type'::text THEN 'transmission'::text
                            WHEN 'drivetrain_layout'::text THEN 'drivetrain'::text
                            ELSE 'engine_size'::text
                        END))
                    END) AND ((o.property_key = ANY (ARRAY['interior_color'::text, 'exterior_color'::text])) OR (((o.structured_data -> 'source_value'::text) = (sp.structured_data ->
                    CASE o.property_key
                        WHEN 'transmission_type'::text THEN 'transmission'::text
                        WHEN 'drivetrain_layout'::text THEN 'drivetrain'::text
                        ELSE 'engine_size'::text
                    END)) AND ((o.structured_data ->> 'normalization_version'::text) = 'retained_powertrain_v1'::text))))
                    ELSE false
                END OR
                CASE
                    WHEN ((o.property_key = (o.structured_data ->> 'property_key'::text)) AND ((sps.slug = 'bat'::text) OR ((sps.slug = 'mecum'::text) AND (sp.extraction_method = 'public_lot_index'::text)) OR retained_native_listing_source(sp.*))) THEN ((((o.kind)::text = ANY ((sps.supported_observations)::text[])) AND ((o.kind)::text = ANY ((o.applies_to_kinds)::text[])) AND retained_description_property_value_matches(sp.*, o.o_row)) OR (('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (o.applies_to_kinds)) AND (o.ratified_at IS NOT NULL) AND (o.unit IS NULL) AND (o.data_type =
                    CASE
                        WHEN (o.property_key = 'year'::text) THEN 'integer'::text
                        ELSE 'string'::text
                    END) AND (o.label =
                    CASE o.property_key
                        WHEN 'year'::text THEN 'Model Year'::text
                        WHEN 'make'::text THEN 'Make'::text
                        WHEN 'model'::text THEN 'Model'::text
                        ELSE 'VIN'::text
                    END) AND retained_listing_identity_value_matches(sp.*, o.o_row)))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'bat'::text) AND (o.property_key = ANY (ARRAY['make'::text, 'model'::text])) AND (o.property_key = (o.structured_data ->> 'property_key'::text)) AND (o.label =
                    CASE o.property_key
                        WHEN 'make'::text THEN 'Make'::text
                        ELSE 'Model'::text
                    END) AND (o.data_type = 'string'::text) AND (o.unit IS NULL) AND (o.ratified_at IS NOT NULL) AND ('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (o.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_description_identity_value_matches(sp.*, o.o_row))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'bat'::text) AND (o.property_key = 'year'::text) AND (o.label = 'Model Year'::text) AND (o.data_type = 'integer'::text) AND (o.unit IS NULL) AND (o.ratified_at IS NOT NULL) AND ('specification'::observation_kind = ANY (sps.supported_observations)) AND ('specification'::observation_kind = ANY (o.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_description_year_value_matches(sp.*, o.o_row))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'craigslist'::text) AND (o.property_key = 'year'::text) AND (o.label = 'Model Year'::text) AND (o.data_type = 'integer'::text) AND (o.unit IS NULL) AND (o.ratified_at IS NOT NULL) AND ('listing'::observation_kind = ANY (sps.supported_observations)) AND ('listing'::observation_kind = ANY (o.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_craigslist_year_value_matches(sp.*, o.o_row))
                    ELSE false
                END OR
                CASE
                    WHEN ((sps.slug = 'craigslist'::text) AND (o.property_key = 'mileage_miles'::text) AND (o.label = 'Odometer Reading (mi)'::text) AND (o.unit = 'miles'::text) AND (o.data_type = 'integer'::text) AND (o.ratified_at IS NOT NULL) AND ('listing'::observation_kind = ANY (sps.supported_observations)) AND ('listing'::observation_kind = ANY (o.applies_to_kinds))) THEN (observation_is_public(sp.kind, sp.structured_data) AND retained_craigslist_odometer_value_matches(sp.*, o.o_row))
                    ELSE false
                END)))
         LIMIT 1) w);
