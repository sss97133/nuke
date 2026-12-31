-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_production_evidence(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, production_row_id uuid, source_revision text, reported_count integer, scope_status text, scope_kind text, period_kind text, geography text, uncertainty text, scope_label text, source_url text, tier text)
 LANGUAGE sql
 STABLE
BEGIN ATOMIC
 WITH cars AS MATERIALIZED (
          SELECT v.id,
             v.year,
             lower(btrim(v.make)) AS raw_make,
             v.canonical_make_id,
             lower(btrim(v.model)) AS raw_model,
             NULLIF(lower(btrim(v.normalized_model)), ''::text) AS normalized_model,
             NULLIF(lower(btrim(v."trim")), ''::text) AS trim_key,
             NULLIF(lower(btrim(v.series)), ''::text) AS series_key,
             upper(NULLIF(btrim(v.canonical_body_style), ''::text)) AS body_key,
                 CASE
                     WHEN ((d.provider = 'nhtsa'::text) AND (btrim((d.raw_response ->> 'ErrorCode'::text)) = '0'::text) AND (upper((d.raw_response ->> 'VIN'::text)) = d.vin) AND (d.vin ~ '^[A-HJ-NPR-Z0-9]{17}$'::text) AND (d.decoded_at <= statement_timestamp()) AND (upper(btrim((d.raw_response ->> 'PlantCountry'::text))) = upper(btrim(d.plant_country))) AND (d.year = v.year) AND (lower(btrim(d.make)) = lower(btrim(v.make)))) THEN upper(btrim(d.plant_country))
                     ELSE NULL::text
                 END AS assembly_country
            FROM ((( SELECT DISTINCT unnest((vehicle_card_production_evidence.p_vehicle_ids)[1:200]) AS id) ids
              JOIN vehicles v ON ((v.id = ids.id)))
              LEFT JOIN vin_decoded_data d ON ((d.vin = upper(v.vin))))
           WHERE ((v.is_public IS TRUE) AND (v.deleted_at IS NULL) AND (v.merged_into_vehicle_id IS NULL) AND (v.listing_kind IS DISTINCT FROM 'non_vehicle_item'::text))
         ), candidates AS (
          SELECT v.id,
             p.id AS source_id,
             p.total_produced,
             p.source_url,
             p.rarity_reason,
             r.source_revision,
             r.measure,
             r.period_kind,
             r.geography,
             r.geographic_gate,
             r.scope_kind,
             r.disposition,
             r.uncertainty,
             r.required_body,
             r.variant_labels,
             r.model_key,
             v.raw_model,
             v.normalized_model,
             v.body_key,
             v.assembly_country,
             array_remove(ARRAY[v.trim_key, v.series_key,
                 CASE
                     WHEN starts_with(v.raw_model, (r.model_key || ' '::text)) THEN substr(v.raw_model, (length(r.model_key) + 2))
                     ELSE NULL::text
                 END], NULL::text) AS identity_parts
            FROM (((cars v
              JOIN canonical_makes m ON ((m.is_active AND (lower(m.canonical_name) = v.raw_make) AND ((v.canonical_make_id IS NULL) OR (v.canonical_make_id = m.id)))))
              JOIN private.card_production_scope_reviews r ON (((r.make_id = m.id) AND (r.model_year = v.year) AND ((v.raw_model = r.model_key) OR (v.normalized_model = r.model_key) OR starts_with(v.raw_model, (r.model_key || ' '::text))))))
              JOIN vehicle_production_data p ON (((p.id = r.production_row_id) AND (private.card_production_revision(p.*) = r.source_revision) AND (p.total_produced > 0) AND (NOT COALESCE(p.quarantined, false)) AND (NULLIF(btrim(p.source_url), ''::text) IS NOT NULL))))
         ), evidence AS (
          SELECT c.id,
             c.source_id,
             c.total_produced,
             c.source_url,
             c.rarity_reason,
             c.source_revision,
             c.measure,
             c.period_kind,
             c.geography,
             c.geographic_gate,
             c.scope_kind,
             c.disposition,
             c.uncertainty,
             c.required_body,
             c.variant_labels,
             c.model_key,
             c.raw_model,
             c.normalized_model,
             c.body_key,
             c.assembly_country,
             c.identity_parts,
                 CASE
                     WHEN (c.disposition = 'reference'::text) THEN 'reference_only'::text
                     WHEN ((c.normalized_model IS NOT NULL) AND (c.normalized_model <> c.model_key)) THEN 'family_unconfirmed'::text
                     WHEN ((c.raw_model <> c.model_key) AND (NOT starts_with(c.raw_model, (c.model_key || ' '::text)))) THEN 'family_unconfirmed'::text
                     WHEN ((c.raw_model <> c.model_key) AND (c.normalized_model IS NULL) AND (NOT ((c.scope_kind = 'variant'::text) AND (c.raw_model = ANY (ARRAY( SELECT ((c.model_key || ' '::text) || a.a)
                        FROM unnest(c.variant_labels) a(a))))))) THEN 'family_unconfirmed'::text
                     WHEN ((c.scope_kind = 'variant'::text) AND ((cardinality(c.identity_parts) = 0) OR (NOT (c.identity_parts <@ c.variant_labels)))) THEN 'variant_unconfirmed'::text
                     WHEN ((c.required_body IS NOT NULL) AND (c.required_body IS DISTINCT FROM c.body_key)) THEN 'body_unconfirmed'::text
                     WHEN ((c.geographic_gate = 'us_scope_unresolved'::text) OR (c.geographic_gate = 'market_unverified'::text)) THEN 'region_unconfirmed'::text
                     WHEN ((c.geographic_gate = 'assembly_us'::text) AND (COALESCE(c.assembly_country, ''::text) <> ALL (ARRAY['UNITED STATES'::text, 'UNITED STATES (USA)'::text, 'USA'::text, 'US'::text]))) THEN 'region_unconfirmed'::text
                     WHEN ((c.geographic_gate = 'assembly_mx'::text) AND (COALESCE(c.assembly_country, ''::text) <> 'MEXICO'::text)) THEN 'region_unconfirmed'::text
                     ELSE 'eligible'::text
                 END AS admission,
             (
                 CASE c.scope_kind
                     WHEN 'variant'::text THEN 30
                     WHEN 'body'::text THEN 20
                     ELSE 10
                 END +
                 CASE
                     WHEN (c.required_body IS NOT NULL) THEN 1
                     ELSE 0
                 END) AS specificity
            FROM candidates c
         ), ranked AS (
          SELECT e.id,
             e.source_id,
             e.total_produced,
             e.source_url,
             e.rarity_reason,
             e.source_revision,
             e.measure,
             e.period_kind,
             e.geography,
             e.geographic_gate,
             e.scope_kind,
             e.disposition,
             e.uncertainty,
             e.required_body,
             e.variant_labels,
             e.model_key,
             e.raw_model,
             e.normalized_model,
             e.body_key,
             e.assembly_country,
             e.identity_parts,
             e.admission,
             e.specificity,
             max(e.specificity) FILTER (WHERE (e.admission = 'eligible'::text)) OVER (PARTITION BY e.id) AS best_rank
            FROM evidence e
         ), decisions AS (
          SELECT ranked.id,
             count(DISTINCT ranked.total_produced) AS count_versions,
             (array_agg(ranked.source_id ORDER BY (ranked.geographic_gate = 'as_reported'::text) DESC, ranked.source_id))[1] AS selected_id
            FROM ranked
           WHERE ((ranked.admission = 'eligible'::text) AND (ranked.specificity = ranked.best_rank))
           GROUP BY ranked.id
         ), result AS (
          SELECT r.id,
             r.source_id,
             r.total_produced,
             r.source_url,
             r.rarity_reason,
             r.source_revision,
             r.measure,
             r.period_kind,
             r.geography,
             r.geographic_gate,
             r.scope_kind,
             r.disposition,
             r.uncertainty,
             r.required_body,
             r.variant_labels,
             r.model_key,
             r.raw_model,
             r.normalized_model,
             r.body_key,
             r.assembly_country,
             r.identity_parts,
             r.admission,
             r.specificity,
             r.best_rank,
                 CASE
                     WHEN (r.admission <> 'eligible'::text) THEN r.admission
                     WHEN (r.specificity < r.best_rank) THEN 'broader_reference'::text
                     WHEN (d.count_versions > 1) THEN 'conflicting_sources'::text
                     WHEN (r.source_id = d.selected_id) THEN 'selected'::text
                     ELSE 'corroborating_source'::text
                 END AS decision
            FROM (ranked r
              LEFT JOIN decisions d USING (id))
         ), receipts AS (
          SELECT result.id,
             result.source_id,
             result.source_revision,
             result.total_produced,
                 CASE
                     WHEN ((result.decision = 'selected'::text) AND (mark.tier IS NULL)) THEN 'unrated_range'::text
                     ELSE result.decision
                 END AS decision,
             result.scope_kind,
             result.period_kind,
             result.geography,
             result.uncertainty,
             result.rarity_reason,
             result.source_url,
             result.specificity,
             mark.tier
            FROM (result
              LEFT JOIN card_production_rarity_scale mark ON (((result.decision = 'selected'::text) AND (mark.production_range @> (result.total_produced)::bigint))))
         UNION ALL
          SELECT v.id,
             p.id,
             revision.sha,
             p.total_produced,
             'unreviewed'::text,
             'unreviewed'::text,
             'unknown'::text,
             'not_assessed'::text,
             'unreviewed'::text,
             p.rarity_reason,
             p.source_url,
             0,
             NULL::text
            FROM ((cars v
              JOIN vehicle_production_data p ON (((p.year = v.year) AND (lower(btrim(p.make)) = v.raw_make) AND (((lower(NULLIF(btrim(p.model), ''::text)) = v.raw_model) OR (lower(NULLIF(btrim(p.model), ''::text)) = v.normalized_model)) OR starts_with(v.raw_model, (lower(NULLIF(btrim(p.model), ''::text)) || ' '::text))))))
              CROSS JOIN LATERAL ( SELECT private.card_production_revision(p.*) AS sha) revision)
           WHERE ((p.total_produced > 0) AND (NOT COALESCE(p.quarantined, false)) AND (NULLIF(btrim(p.source_url), ''::text) IS NOT NULL) AND (NOT (EXISTS ( SELECT
                    FROM private.card_production_scope_reviews r
                   WHERE ((r.production_row_id = p.id) AND (r.source_revision = revision.sha))))))
         )
  SELECT receipts.id,
     receipts.source_id,
     receipts.source_revision,
     receipts.total_produced,
     receipts.decision,
     receipts.scope_kind,
     receipts.period_kind,
     receipts.geography,
     receipts.uncertainty,
     receipts.rarity_reason,
     receipts.source_url,
     receipts.tier
    FROM receipts
   ORDER BY receipts.id, (receipts.decision = 'selected'::text) DESC, receipts.specificity DESC, receipts.source_id;
END
