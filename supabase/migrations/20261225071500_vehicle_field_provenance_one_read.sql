-- get_vehicle_specs(uuid[], boolean, jsonb) reads a car and its photos once for all its photo properties.
--
-- Defect, read 2026-12-24: it called get_field_provenance once per photo property, and each call read the whole car again.
-- Change: the body of get_field_provenance moves to public.vehicle_field_provenance_read(vehicle, fields, with_observations),
--   which reads the caller, the car, its readings and their cited photos once and answers one row per field.
--   get_field_provenance is that function with one field; get_vehicle_specs is that function with its photo properties and
--   without the 'observations' list, which it never reads. Who may see a car, a photo, a reading or a column, and which
--   cached readings count, is written in that one function only.
-- The new function is internal: no execute for PUBLIC, anon, authenticated or service_role.
-- Same answers, settings, owner, grants and comments on the two public readers. The policy copies recorded for
--   get_field_provenance (private_row_policy_copies) now name the function that holds them.
-- Undo: supabase/rollbacks/20261225071500_vehicle_field_provenance_one_read_down.sql
-- Contract: supabase/sql/test_vehicle_field_provenance_one_read.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE
  f text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_field_provenance(uuid,text)'::regprocedure);
  s text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure);
BEGIN
  -- the pair it was written from, or the pair it leaves behind (a replay)
  IF (f, s) IS DISTINCT FROM ('106f4f01e0848f2d9ff916c6acf3815d', '43b0889e59c8dc0520a87000ed5d5ae9')
     AND (f, s) IS DISTINCT FROM ('a7244c0240cfbc7e8f3297ae9569c59c', '397171c3d8086f2ef9c60fd5100fd393') THEN
    RAISE EXCEPTION 'get_field_provenance or get_vehicle_specs is not the definition this migration was written from';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.vehicle_field_provenance_read(p_vehicle_id uuid, p_fields text[], p_with_observations boolean)
 RETURNS TABLE(field text, provenance jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER ROWS 5
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  -- Wave 20a (2026-12-22): Exclude media (53.8% of vehicle_observations), comment (5.7%),
  -- and bid (4.3%) via Index Cond (vehicle_id, kind = ANY(v_kinds)) on idx_vo_vehicle_source_kind
  -- for all vehicle provenance fields; preserve full-kind scan only if a field matches a key
  -- observed in media/comment/bid structured_data.
  v_wide_fields constant text[] := ARRAY[
    'currency','amount','bid_amount','bid_count','bidder','bid_id','bid_status',
    'author_username','comment_type','is_seller','has_media','has_question',
    'legacy_sentiment','legacy_sentiment_score','post_number','image_count',
    'image_id','image_type','route_handler','confidence','detected_text','extracted_fields',
    'clock','ends','basis','capture_kind','previous_observation_id','auction_id',
    'build_type','vehicle','timeline','parts_installed','vendors','problems','owner_contact','donors'
  ];
  v_kinds public.observation_kind[];
BEGIN
  p_fields := ARRAY(SELECT DISTINCT f FROM unnest(p_fields) f);
  IF cardinality(p_fields) = 0 THEN RETURN; END IF;
  IF p_fields && v_wide_fields THEN
    v_kinds := ARRAY[
      'listing','sale_result','comment','bid','sighting','work_record','ownership',
      'specification','provenance','valuation','condition','media','social_mention',
      'expert_opinion','splice','activity','offer','contributor_answer'
    ]::public.observation_kind[];
  ELSE
    v_kinds := ARRAY[
      'listing','sale_result','sighting','work_record','ownership',
      'specification','provenance','valuation','condition','social_mention',
      'expert_opinion','splice','activity','offer','contributor_answer'
    ]::public.observation_kind[];
  END IF;
  RETURN QUERY
  -- Read once for the car, whatever the number of fields: the caller, the car, its observations, their cited photos.
  -- field_provenance_withheld_columns_v1: a vehicles column's value, and every sibling column that reveals it, is
  -- returned only when the REQUEST role may SELECT that column (read from the grants at call time, so a REVOKE closes
  -- this path with no code change), or the caller is tied to the vehicle, or is the service role. current_user is the
  -- owner here, so the request role is mapped from auth.role() by whitelist; anything else is anon.
  with req as materialized (
    select case auth.role() when 'service_role' then 'service_role'
             when 'authenticated' then 'authenticated' else 'anon' end as role_name
  ), viewer as materialized (
    select r.role_name,
           (r.role_name = 'service_role'
             -- a caller with no user id is never tied; skip the call for anon
             or (auth.uid() is not null and coalesce(public.vehicle_viewer_tied(p_vehicle_id), false))) as privileged
    from req r
  ), gate as (
    -- A caller who is not the vehicle's user, owner or uploader and not the service role sees only a public, undeleted
    -- vehicle. Not widened to every tied viewer: vehicle_images' and vehicle_observations' read policies admit only
    -- these three on a private car.
    select v.* from public.vehicles v
    where v.id = p_vehicle_id
      and ((v.is_public = true and v.deleted_at is null)
           or auth.uid() in (v.user_id, v.owner_id, v.uploaded_by)
           or (select role_name from req) = 'service_role')
  ), wanted as materialized (
    select f.p_field from unnest(p_fields) f(p_field)
  ), visible_images as not materialized (
    select i.id, i.image_url
    from public.vehicle_images i
    where i.vehicle_id = p_vehicle_id and exists (select 1 from gate)
      and nullif(btrim(i.image_url), '') is not null
      and i.is_sensitive is not true and i.is_superseded is not true
      and i.is_duplicate is not true
      and (i.vision_gate_status is null or i.vision_gate_status::text = 'approved')
      and coalesce(i.image_vehicle_match_status, '') not in ('mismatch', 'unrelated')
      and ((select privileged from viewer) or public.vehicle_image_gallery_eligible(i))
    -- A caller who is not tied sees a photo cited as a source only when the gallery would show it to them (documents,
    -- test rows and image_privacy_rules custody readings are not): vehicle_image_gallery_eligible is tested where a
    -- photo is cited, by primary key, so a car with 1,400 photos pays for its cited ones only.
  ), money_viewer as materialized (
    -- field_evidence_money_sources_v1: rows read from the owner's books (quickbooks, invoices, receipts, bank and
    -- card statements) are shown only to a viewer tied to the vehicle (and the service role), as the table's own
    -- read policy has required since 20261116014000.
    select coalesce(public.vehicle_listing_viewer_tied(p_vehicle_id), false) as tied
  ), fo_candidates as materialized (
    -- The whole rows are for the retained listing checks only; structured_data #> '{}' is the same value, opened once.
    select w.p_field, case when o.extraction_method = 'retained_listing_property_projection_v1' then o end as _o_row, o.id, o.source_observation_id, o.extraction_method, o.property_id,
           o.vehicle_id, o.kind, o.is_superseded, o.structured_data, o.confidence_score,
           o.agent_model, o.raw_source_ref, o.source_identifier, o.observed_at,
           o.source_id, o.source_url, o.content_text, o.ingested_at, o.extraction_metadata,
           s.slug as source_slug, s.base_trust_score as source_trust,
           case when o.structured_data->>'image_id'
             ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             then (o.structured_data->>'image_id')::uuid end as legacy_image_id,
           case when o.extraction_method = 'retained_listing_property_projection_v1' then a end as _a_row, a.id as _a_id, a.vehicle_id as _a_vehicle_id, a.kind as _a_kind,
           a.is_superseded as _a_is_superseded, a.structured_data as _a_structured_data,
           a.extraction_method as _a_extraction_method, a.source_id as _a_source_id,
           a.source_url as _a_source_url, a.confidence as _a_confidence,
           a.confidence_score as _a_confidence_score, a.agent_model as _a_agent_model,
           a.ingested_at as _a_ingested_at, a.observed_at as _a_observed_at
    from public.vehicle_observations o
    -- shared_scan_v1: ?| opens structured_data once a row whatever the number of fields; coalesce keeps it a filter (no GIN
    -- index) and keeps the row estimate off 1, which would turn the joins below into row-by-row rescans. The exact key
    -- test is here, on the rows ?| lets through.
    cross join lateral (select f.p_field from wanted f
                        where o.structured_data->f.p_field is not null offset 0) w
    left join public.observation_sources s on s.id = o.source_id
    -- One original-source PK lookup per cached claim. Do not expose an eligible
    -- sanitized child after its full original is restricted, superseded or moved.
    left join public.vehicle_observations a on a.id = case
      when o.structured_data->>'source_observation_id'
        ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then (o.structured_data->>'source_observation_id')::uuid end
    where o.vehicle_id = p_vehicle_id
      and o.kind = any(v_kinds)
      and (o.kind <> all ('{media,comment,bid}'::public.observation_kind[]) or w.p_field = any(v_wide_fields))
      and o.is_superseded is not true
      and o.extraction_method is distinct from 'bat_public_live_v1'
      and coalesce(o.structured_data ?| p_fields, false)
      and (o.source_observation_id IS NULL OR o.structured_data->>'property_key'=w.p_field)
      -- private_shape_rows_v1 (20261126110500): vo_private_shape_read (RESTRICTIVE) hides a row whose structured_data
      -- contains an active vehicle_observation_private_shapes match from a caller not tied to the vehicle.
      and ((select privileged from viewer)
        or not (coalesce(o.structured_data,'{}'::jsonb) @> any (array(select s.structured_match
              from public.vehicle_observation_private_shapes s where s.active))))
      and (public.observation_is_public(o.kind,o.structured_data)
           or exists (select 1 from gate g where auth.uid() in (g.user_id,g.owner_id,g.uploaded_by)))
      -- vehicle_observations' RESTRICTIVE read policies (garage correction, owner statement, vehicle statement, work
      -- order payment witness): only the submitter reads these rows; the service role bypasses RLS.
      and ((select role_name from req) = 'service_role'
        or o.extraction_method is null
        or o.extraction_method not in ('garage_owner_correction_v1','owner_statement_v1','owner_statement_org_link_v1',
             'vehicle_statement_v1','work_order_payment_witness_sign_v1')
        or o.submitted_by_user_id = auth.uid())
  ), rpv as materialized (
    -- W107A: Batch-read pre-graded verdicts (same contract as vehicle_facet_items) so cached projections skip live regex/matcher work.
    select r.projection_id, r.admitted
    from public.retained_projection_verdicts_for(ARRAY(
      select c.id from fo_candidates c
      where c.source_observation_id is not null
        and c.extraction_method = 'retained_listing_property_projection_v1'
    )) r
  ), public_sources as materialized (
    -- Claims read from one photo share one source reading: its public test runs once, not once a claim.
    select a.id
    from (select distinct c._a_id as id from fo_candidates c
          where c.extraction_method = 'cached_byok_property_projection_v1') c
    join public.vehicle_observations a on a.id = c.id
    where public.observation_is_public(a.kind, a.structured_data)
  ), field_observations as materialized (
    select o.p_field, o.id, o.source_observation_id, o.extraction_method, o.vehicle_id, o.kind, o.is_superseded,
           o.structured_data, o.confidence_score, o.agent_model, o.raw_source_ref, o.source_identifier, o.observed_at,
           o.source_id, o.source_url, o.content_text, o.ingested_at, o.extraction_metadata, o.source_slug, o.source_trust, o.legacy_image_id
    from fo_candidates o
    where (
      o.source_observation_id IS NULL
      OR (o.extraction_method='cached_byok_property_projection_v1' AND o.source_observation_id=o._a_id)
      OR (
        o.extraction_method='retained_listing_property_projection_v1'
        AND o.source_observation_id=o._a_id
        AND coalesce(
          (select rpv.admitted from rpv where rpv.projection_id = o.id),
          CASE
            WHEN o._a_extraction_method = 'html_description_capture' THEN
              CASE
                WHEN p_field IN ('interior_color','exterior_color','engine_configuration',
                                 'engine_displacement_l','transmission_type','drivetrain_layout',
                                 'mileage_miles','engine_family_label')
                  THEN public.retained_description_property_matches(o._a_row, o._o_row)
                WHEN p_field = 'year'
                  THEN public.retained_description_year_matches(o._a_row, o._o_row)
                WHEN p_field IN ('make','model')
                  THEN public.retained_description_identity_matches(o._a_row, o._o_row)
                ELSE false
              END
            ELSE
              (
                p_field IN ('interior_color','exterior_color','engine_configuration',
                            'engine_displacement_l','transmission_type','drivetrain_layout')
                AND o._a_vehicle_id=o.vehicle_id
                AND o._a_is_superseded IS FALSE AND o.is_superseded IS FALSE
                AND public.observation_is_public(o._a_kind, o._a_structured_data)
                AND NOT (coalesce(o._a_structured_data,'{}'::jsonb) @> ANY (ARRAY(
                  SELECT ps.structured_match FROM public.vehicle_observation_private_shapes ps WHERE ps.active)))
                AND pg_catalog.pg_input_is_valid(o.structured_data->>'source_recorded_at','timestamptz')
                AND (o.structured_data->>'source_observed_at' IS NULL OR
                     pg_catalog.pg_input_is_valid(o.structured_data->>'source_observed_at','timestamptz'))
                AND (public.retained_native_listing_source(o._a_row) OR (
                      o._a_kind='sale_result' AND o._a_extraction_method='html_match'
                      AND o._a_source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
                      AND o._a_source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'))
                AND public.retained_listing_property_result_matches(o._a_id, o.property_id, o.id)
              )
              OR (
                p_field IN ('interior_color','exterior_color','engine_configuration',
                            'engine_displacement_l','transmission_type','drivetrain_layout')
                AND o._a_id <> o.id AND o._a_vehicle_id = o.vehicle_id
                AND o._a_source_id = (o._o_row).source_id AND o._a_source_url = (o._o_row).source_url
                AND o._a_kind::text = 'listing' AND o._a_is_superseded IS FALSE
                AND (o._a_row).property_id IS NULL AND (o._a_row).subject_type = 'vehicle'
                AND (o._a_row).subject_id IS NULL AND o._a_extraction_method = 'html_match'
                AND o._a_source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
                AND o._a_confidence_score BETWEEN 0.6 AND 1 AND isfinite(o._a_ingested_at)
                AND o.kind::text = 'specification'
                AND o.structured_data->>'source_observation_id' = o._a_id::text
                AND o.structured_data->>'claim_role' = 'listing_claim'
                AND o.structured_data->>'observed_at_basis' = 'source_testimony_recorded_at'
                AND o.observed_at = o._a_ingested_at AND o.confidence_score BETWEEN 0 AND 0.6
                AND EXISTS (SELECT 1 FROM public.observation_sources rs WHERE rs.id = o._a_source_id AND rs.slug = 'bat')
                AND EXISTS (SELECT 1 FROM public.vehicles rv WHERE rv.id = o._a_vehicle_id AND rv.is_public IS TRUE AND rv.deleted_at IS NULL AND rv.listing_kind IS DISTINCT FROM 'non_vehicle_item')
                AND EXISTS (
                  SELECT 1 FROM public.observation_properties rk
                  WHERE rk.id = o.property_id AND rk.property_key = p_field
                    AND rk.namespace = 'core' AND rk.deprecated_at IS NULL
                    AND o.structured_data->rk.property_key = CASE
                      WHEN rk.property_key IN ('interior_color','exterior_color')
                        THEN o._a_structured_data->(CASE rk.property_key WHEN 'exterior_color' THEN 'color' ELSE 'interior_color' END)
                      ELSE public.retained_powertrain_value(rk.property_key, o._a_structured_data->(CASE rk.property_key WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END))
                    END
                    AND (rk.property_key IN ('interior_color','exterior_color') OR (
                      o.structured_data->'source_value' = o._a_structured_data->(CASE rk.property_key WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)
                      AND o.structured_data->>'normalization_version' = 'retained_powertrain_v1'
                    ))
                )
              )
              OR (
                p_field IN ('make','model','year','vin')
                AND (
                  public.retained_listing_identity_matches(o._a_row, o._o_row)
                  OR (p_field = 'year' AND public.retained_craigslist_year_matches(o._a_row, o._o_row))
                )
              )
              OR (
                p_field = 'mileage_miles'
                AND public.retained_craigslist_odometer_matches(o._a_row, o._o_row)
              )
          END
        )
      )
    )
      and (not coalesce((o.extraction_method='cached_byok_property_projection_v1' OR o.structured_data->>'analysis_kind'='image_property_projection' OR o.structured_data->>'projection_version'='byok_image_properties_v1'),false) or coalesce(EXISTS(SELECT 1 FROM gate g WHERE g.is_public IS TRUE
          AND g.deleted_at IS NULL AND coalesce(g.listing_kind,'')<>'non_vehicle_item')
        AND o._a_id IS NOT NULL AND o._a_vehicle_id=o.vehicle_id AND o._a_kind::text='condition'
        AND o._a_is_superseded IS NOT TRUE AND o._a_id IN (SELECT p.id FROM public_sources p)
        AND o._a_structured_data->>'analysis_kind'='image_deep_byok'
        AND o._a_structured_data->>'image_id'=o.structured_data->>'image_id'
        AND o._a_structured_data->>'scene_type' IS DISTINCT FROM 'receipt_document'
        AND o._a_structured_data->'needs_review' IS DISTINCT FROM 'true'::jsonb
        AND o._a_structured_data->'needs_clarification' IS DISTINCT FROM 'true'::jsonb
        AND (NOT o._a_structured_data ? 'attribution_doubt' OR o._a_structured_data->'attribution_doubt' IN ('null'::jsonb,'false'::jsonb,'0'::jsonb,'""'::jsonb))
        AND o._a_confidence::text IS DISTINCT FROM 'low' AND o._a_confidence_score BETWEEN 0.6 AND 1
        AND nullif(btrim(o._a_agent_model),'') IS NOT NULL AND nullif(btrim(o._a_extraction_method),'') IS NOT NULL
        AND isfinite(o._a_ingested_at) AND o.kind::text='condition'
        AND o.extraction_method='cached_byok_property_projection_v1'
        AND o.structured_data->>'analysis_kind'='image_property_projection'
        AND o.structured_data->>'projection_version'='byok_image_properties_v1'
        AND o.structured_data->>'property_key'=p_field
        AND p_field IN ('image_visible_rust_severity','image_visible_paint_stage','image_visible_assembly_state')
        AND o.structured_data->p_field=o._a_structured_data->'state_observations'->
          CASE p_field WHEN 'image_visible_rust_severity' THEN 'rust_severity'
            WHEN 'image_visible_paint_stage' THEN 'paint_state' ELSE 'completeness' END
        AND o.confidence_score BETWEEN 0 AND 0.6
        AND o.structured_data->>'claim_role'='inferred'
        AND o.structured_data->>'source_family'='image:'||(o.structured_data->>'image_id')
        AND o.structured_data->'source_model_confidence'=to_jsonb(o._a_confidence_score)
        AND o.agent_model=o._a_agent_model
        AND o.structured_data->>'source_extraction_method'=o._a_extraction_method
        AND o.raw_source_ref='vehicle_observations:'||o._a_id::text
        AND o.structured_data->>'source_result_hash' ~ '^[0-9a-f]{64}$'
        AND o.source_identifier='byok_image_properties_v1:'||o._a_id::text||':'||
          (o.structured_data->>'source_result_hash')||':'||p_field
        AND o.structured_data->>'observed_at_basis'='source_testimony_recorded_at'
        AND o.structured_data->'capture_at'='null'::jsonb AND o.structured_data->'analyzed_at'='null'::jsonb
        AND o.observed_at=o._a_ingested_at
        AND CASE WHEN pg_catalog.pg_input_is_valid(o.structured_data->>'source_recorded_at','timestamptz')
          AND (o.structured_data->>'source_observed_at' IS NULL OR
            pg_catalog.pg_input_is_valid(o.structured_data->>'source_observed_at','timestamptz'))
          THEN (o.structured_data->>'source_recorded_at')::timestamptz=o._a_ingested_at
            AND (o.structured_data->>'source_observed_at')::timestamptz IS NOT DISTINCT FROM o._a_observed_at
          ELSE false END, false))
  ), fo_derived as materialized (
    -- Drive from field_observations -> observation_witnesses once; 0 work when field_observations is empty.
    select o.p_field, o.id as obs_id, w.id as witness_id, w.witness_role, w.image_id,
           (o.extraction_method is distinct from 'cached_byok_property_projection_v1'
            or w.image_id = o.legacy_image_id) as witness_eligible
    from field_observations o
    join public.observation_witnesses w
      on w.observation_id = o.id and w.witness_role = 'derived'
  ), fo_has_derived as materialized (
    select distinct p_field, obs_id from fo_derived
  ), cited_image_ids as materialized (
    select distinct image_id as id from fo_derived where witness_eligible
    union
    select distinct o.legacy_image_id as id
    from field_observations o
    where o.legacy_image_id is not null
      and not exists (select 1 from fo_has_derived h where h.obs_id = o.id and h.p_field = o.p_field)
  ), cited_visible_images as materialized (
    -- Probe vehicle_images by PK at most once per distinct cited image_id; never scan all vehicle images.
    select vi.id, vi.image_url
    from cited_image_ids c
    join lateral (
      select i.id, i.image_url
      from visible_images i
      where i.id = c.id
    ) vi on true
  ), image_observations as materialized (
    -- Typed derived edges are authoritative when present. Visibility is checked
    -- again at read time; a hidden typed edge must not reopen a JSON fallback.
    select o.*, d.witness_id, d.witness_role,
           i.id as visible_image_id, i.image_url as visible_image_url
    from fo_derived d
    join field_observations o on o.id = d.obs_id and o.p_field = d.p_field
    join cited_visible_images i on i.id = d.image_id
    where d.witness_eligible
    union all
    select o.*, null::uuid as witness_id, null::text as witness_role,
           i.id as visible_image_id, i.image_url as visible_image_url
    from field_observations o
    join cited_visible_images i on i.id = o.legacy_image_id
    where o.legacy_image_id is not null
      and not exists (select 1 from fo_has_derived h where h.obs_id = o.id and h.p_field = o.p_field)
  )
  select w.p_field,
    -- public_prose_redaction_v1: a caller not tied to the vehicle gets prose without contact details.
    case when w.p_field in ('description', 'origin_metadata', 'search_vector', 'title', 'trim') and answer.res is not null
           and not coalesce(public.vehicle_viewer_tied(p_vehicle_id), false)
         then public.jsonb_redact_contact(answer.res) else answer.res end
  from wanted w
  cross join lateral (
  -- One field's answer. p_field is wanted's.
  with column_access as materialized (
    -- One pg_attribute lookup per name; a name that is not a vehicles column has no stored value to withhold.
    select n.k, (vw.privileged or a.attnum is null
             or pg_catalog.has_column_privilege(vw.role_name, 'public.vehicles'::regclass, a.attnum, 'SELECT')) as readable
    from viewer vw
    cross join (values ('value', p_field), ('source', p_field || '_source'),
                       ('confidence', p_field || '_confidence'), ('image', p_field || '_source_image_id')) n(k, name)
    left join pg_catalog.pg_attribute a on a.attrelid = 'public.vehicles'::regclass
      and a.attname = n.name and a.attnum > 0 and not a.attisdropped
  ), field_access as materialized (
    select case when p_field is null or p_field !~ '^[a-z][a-z0-9_]{0,62}$' then 'field_not_recognized'
                when not coalesce((select c.readable from column_access c where c.k = 'value'), false)
                  then 'column_not_public' end as withheld_reason
  ), prov as (
    select primary_source, total_confidence
    from public.vehicle_field_provenance
    where vehicle_id = p_vehicle_id and field_name = p_field
    limit 1
  ), photo_location_fold as materialized (
    -- Photo GPS areas and days come from the one fold the header also reads (vehicle_location_fold,
    -- 20261116007000); only the location field calls it, so every other field pays nothing.
    select case when p_field = 'location' and exists (select 1 from gate)
                then public.vehicle_location_fold(p_vehicle_id) end as f
  ), photo_location_areas as (
    select a.value as area, a.ordinality as ord
    from photo_location_fold pf
    cross join lateral jsonb_array_elements(coalesce(pf.f->'areas', '[]'::jsonb)) with ordinality a
  ), latest_correction as materialized (
    -- Choose the latest exact-field correction first. A newer mismatch or
    -- restored correction must not revive an older matching source.
    select s.id,s.row_data,s.source,s.superseded_at,s.restored_at
    from public.superseded_rows s
    where s.source_table='vehicles' and s.row_id=p_vehicle_id
      and s.row_data->>'field'=p_field and s.row_data ? 'replacement'
      and p_field in ('body_style','series','trim','engine_type','engine_code')
      and exists(select 1 from gate)
    order by s.superseded_at desc,s.id desc limit 1
  ), current_correction as (
    select jsonb_build_object('correction_id',s.id,'value',s.row_data->>'replacement',
      'receipt_id',r.id,'document_id',r.source_document_id,'source_table',r.source_document_table,
      'page_date',l.page_date,'recorded_at',s.superseded_at) as citation
    from latest_correction s
    join public.receipts r on r.id=case when s.source->>'ref' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then (s.source->>'ref')::uuid end
    join public.receipt_vehicle_links l on l.receipt_id=r.id and l.vehicle_id=p_vehicle_id
      and l.status='linked' and l.retired_at is null
    where s.restored_at is null and s.source->>'type'='receipt'
      and jsonb_typeof(s.row_data->'replacement')='string'
      and nullif(btrim(s.row_data->>'replacement'),'') is not null
      and s.row_data->>'replacement'=(select to_jsonb(g)->>p_field from gate g)
      and r.is_superseded is not true and r.duplicate_of is null
      and (r.vehicle_id=p_vehicle_id or (r.vehicle_id is null and r.scope_type='vehicle' and r.scope_id=p_vehicle_id::text))
      and ((r.source_document_table='vehicle_documents' and exists(
        select 1 from public.vehicle_documents d where d.id=r.source_document_id and d.vehicle_id=p_vehicle_id))
        or (r.source_document_table='vehicle_images' and exists(
          select 1 from visible_images i where i.id=r.source_document_id)))
      and l.page_date is not null
    order by l.page_date desc,l.id limit 1
  ), readable_observations as (
    select o.* from field_observations o
    where o.p_field = w.p_field
      and ((not (o.structured_data ? 'image_id')
            and not exists (select 1 from fo_has_derived h where h.obs_id = o.id and h.p_field = o.p_field))
        or exists (select 1 from image_observations i where i.id = o.id and i.p_field = o.p_field))
  ), readable_observation_rows as materialized (
    select o.* from readable_observations o limit 1001
  ), capture_listings as materialized (
    -- retained_capture_group_v1. Only group reports already admitted above.
    -- The snapshot proves the capture, never the identity of the vehicle or
    -- an independent witness. Different values and quotations stay apart.
    select o.id, o.source_id, o.source_url, o.observed_at, o.ingested_at,
           o.structured_data->p_field as reading,
           coalesce(nullif(o.structured_data->'source_value','null'::jsonb),o.structured_data->p_field) as quoted,
           s.html_sha256,
           min(o.id::text) over (partition by s.id,o.source_id,o.structured_data->p_field,
             o.structured_data->'source_value',o.content_text) as group_id
    from readable_observation_rows o
    join lateral (
      select s.id,s.fetched_at,s.created_at,s.platform,s.listing_url,s.html_sha256
      from public.listing_page_snapshots s
      where s.id=case when o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                      then split_part(o.raw_source_ref,':',2)::uuid end
        and s.success is true and s.http_status=200 and s.metadata->'vehicle_matched'='true'::jsonb
      limit 1
    ) s on true
    where p_field in ('year','make','model','trim','body_style','color','interior_color','exterior_color',
                      'engine_size','engine_configuration','engine_displacement_l','transmission','transmission_type','drivetrain_layout')
      and o.kind='listing' and o.extraction_method='retained_native_fields_v1'
      and o.is_superseded is false and o.source_observation_id is null
      and o.structured_data->>'source_observation_id' is null
      and o.structured_data->>'source_profile'='retained_native_fields_v1'
      and o.structured_data->>'extractor'='batch-extract-snapshots'
      and o.structured_data->>'claim_role'='extractor_claim'
      and o.source_identifier in ('retained-native-fields:'||s.id::text||':v1',
                                  'retained-native-fields:'||s.id::text||':publisher-style-v2')
      and o.source_slug in ('barrett-jackson','mecum') and s.platform=o.source_slug
      and o.source_url=s.listing_url and o.source_url<>''
      and s.html_sha256 ~ '^[0-9a-f]{64}$' and s.html_sha256=o.structured_data->>'source_capture_sha256'
      and isfinite(s.fetched_at) and s.fetched_at=o.observed_at
      and s.created_at between s.fetched_at and o.ingested_at and isfinite(o.ingested_at)
      and case when pg_catalog.pg_input_is_valid(o.structured_data->>'source_captured_at','timestamptz')
                and pg_catalog.pg_input_is_valid(o.structured_data->>'source_archive_ingested_at','timestamptz')
               then (o.structured_data->>'source_captured_at')::timestamptz=s.fetched_at
                and (o.structured_data->>'source_archive_ingested_at')::timestamptz=s.created_at end
      and jsonb_typeof(o.structured_data->p_field) in ('string','number')
      and btrim(o.structured_data->>p_field)<>''
  ), capture_members as (
    select a.id,a.group_id,a.observed_at from capture_listings a
    union all
    -- The field gate already checks the typed result. Require its original
    -- in the same readable set. Recording a reading cannot re-date the page.
    select o.id,a.group_id,a.observed_at
    from capture_listings a join readable_observation_rows o on o.source_observation_id=a.id
    where o.kind='specification' and o.extraction_method='retained_listing_property_projection_v1'
      and o.structured_data->>'source_extraction_method'='retained_native_fields_v1'
      and o.structured_data->>'source_observation_id'=a.id::text
      and o.structured_data->'independent_source'='false'::jsonb
      and o.structured_data->>'property_key'=p_field and o.structured_data->>'claim_role'='listing_claim'
      and o.source_id=a.source_id and o.source_url=a.source_url and o.observed_at=a.ingested_at
      and o.ingested_at>=o.observed_at and isfinite(o.ingested_at)
      and o.structured_data->p_field=a.reading
      and coalesce(nullif(o.structured_data->'source_value','null'::jsonb),o.structured_data->p_field)=a.quoted
      and coalesce(o.structured_data->>'source_capture_sha256',a.html_sha256)=a.html_sha256
      and case when pg_catalog.pg_input_is_valid(o.structured_data->>'source_observed_at','timestamptz')
                and pg_catalog.pg_input_is_valid(o.structured_data->>'source_recorded_at','timestamptz')
               then (o.structured_data->>'source_observed_at')::timestamptz=a.observed_at
                and (o.structured_data->>'source_recorded_at')::timestamptz=a.ingested_at end
  ), capture_groups as (
    select m.*,count(*) over (partition by m.group_id) as record_count from capture_members m
  ), readable_image_rows as materialized (
    select o.* from image_observations o where o.p_field = w.p_field limit 1001
  ), current_field_evidence as materialized (
    -- Resolve an explicit source once. A malformed/withdrawn ID must not fall
    -- through to a coincidentally matching URL or become an uncited claim.
    select fe.*,i.id as visible_image_id,i.image_url as visible_image_url
    from public.field_evidence fe
    left join lateral (
      select vi.id, vi.image_url
      from (
        select vi.id, vi.image_url
        from visible_images vi
        where (fe.raw_extraction_data->>'photo_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
               or (fe.raw_extraction_data->>'photo_id' is null
                   and fe.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
          and vi.id = coalesce(
                case when fe.raw_extraction_data->>'photo_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                     then (fe.raw_extraction_data->>'photo_id')::uuid end,
                case when fe.raw_extraction_data->>'photo_id' is null
                      and fe.raw_extraction_data->>'image_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                     then (fe.raw_extraction_data->>'image_id')::uuid end)
        union all
        select vi.id, vi.image_url
        from visible_images vi
        where fe.raw_extraction_data->>'photo_id' is null
          and fe.raw_extraction_data->>'image_id' is null
          and nullif(btrim(fe.raw_extraction_data->>'image_url'), '') is not null
          and vi.image_url = fe.raw_extraction_data->>'image_url'
      ) vi
      order by vi.id limit 1
    ) i on (
      fe.raw_extraction_data->>'photo_id' is not null
      or fe.raw_extraction_data->>'image_id' is not null
      or nullif(btrim(fe.raw_extraction_data->>'image_url'), '') is not null
    )
    where fe.vehicle_id=p_vehicle_id and fe.field_name=p_field
      and coalesce(fe.proposed_value,'')<>'' and fe.status<>'superseded' and fe.status not like 'rejected%'
      and (coalesce(fe.source_type,'') not in ('quickbooks','invoice','email_receipt','receipt','bank_statement','card_statement')
        or (select tied from money_viewer))
      -- field_evidence's read policy "Anyone can view evidence": seller and buyer identity fields only for a signed-in
      -- caller; the service role bypasses RLS.
      and ((select role_name from req) = 'service_role'
        or (coalesce(fe.source_type,'') not in ('quickbooks','invoice','email_receipt','receipt','bank_statement','card_statement')
            and ((select role_name from req) = 'authenticated'
              or coalesce(fe.field_name,'') not in ('seller_name','seller_profile_url','seller_phone','seller_email','buyer_name')))
        or ((select role_name from req) = 'authenticated' and (select tied from money_viewer)))
      and (nullif(btrim(fe.raw_extraction_data->>'image_url'),'') is null
        or fe.raw_extraction_data->>'image_url'=i.image_url)
      and (fe.raw_extraction_data->>'photo_id' is null or fe.raw_extraction_data->>'image_id' is null
        or lower(fe.raw_extraction_data->>'photo_id')=lower(fe.raw_extraction_data->>'image_id'))
      and (not (fe.raw_extraction_data->>'photo_id' is not null or fe.raw_extraction_data->>'image_id' is not null
        or nullif(btrim(fe.raw_extraction_data->>'image_url'),'') is not null) or i.id is not null)
  ), evidence_rows as materialized (
          select jsonb_build_object(
            'source','vehicle_field_sources','value',fs.field_value,
            'source_type',fs.source_type,'confidence',fs.confidence_score,
            'verified',fs.is_verified,'reasoning',fs.ai_reasoning,
            'image_id',i.id,'at',fs.created_at) as e
          from public.vehicle_field_sources fs
          left join visible_images i on i.id = fs.source_image_id
          where fs.vehicle_id = p_vehicle_id and fs.field_name = p_field
            and coalesce(fs.field_value,'') <> ''
            and (fs.source_image_id is null or i.id is not null)
          union all
          select jsonb_build_object(
            'source','field_evidence','value',fe.proposed_value,
            'source_type',fe.source_type,'confidence',fe.source_confidence,
            'verified',(fe.status='accepted'),'reasoning',fe.extraction_context,
            'image_id',fe.visible_image_id,'at',fe.created_at) as e
          from current_field_evidence fe
    limit 1001
  ), coverage as materialized (
    -- Count only the exact collections permitted by the original reader. Raw
    -- private/unrelated rows must not turn public coverage into a size oracle.
    select (select count(*) from readable_observation_rows)<=1000
       and (select count(*) from readable_image_rows)<=1000
       and (select count(*) from evidence_rows)<=1000
       and coalesce(((select f from photo_location_fold)->>'row_count')::int, 0)<=1000 as admitted
  ), coverage_receipt as (
    select jsonb_build_object('contract','field_provenance_aggregate_cap_v1',
      'status',case when admitted then 'complete_current_reader' else 'refused_input_limit' end,
      'collectionRowLimit',1000,'bound','returned_collection_cardinality_only',
      'scanRowsBounded',false,'responseBytesBounded',false) as receipt from coverage
  )
  select case when not exists (select 1 from gate) then null
    -- Withheld before any evidence CTE runs: the same keys as the refused shape, nothing derived from the value.
    when (select withheld_reason from field_access) is not null then jsonb_build_object(
      'field',case when (select withheld_reason from field_access) = 'column_not_public' then p_field end,
      'vehicle_id',p_vehicle_id,'value',null,'withheld',true,
      'withheld_reason',(select withheld_reason from field_access),
      'inline_source',null,'inline_confidence',null,'source_image_url',null,'current_correction',null,
      'evidence','[]'::jsonb,'observations','[]'::jsonb,'image_observations','[]'::jsonb,'coverage',null)
    when not (select admitted from coverage) then jsonb_build_object(
      'field',p_field,'vehicle_id',p_vehicle_id,'value',null,
      'inline_source',null,'inline_confidence',null,'source_image_url',null,
      'evidence','[]'::jsonb,'observations','[]'::jsonb,'image_observations','[]'::jsonb,
      'coverage',(select receipt from coverage_receipt))
    else jsonb_build_object(
    'coverage',(select receipt from coverage_receipt),
    'field', p_field,
    'vehicle_id', p_vehicle_id,
    'value', coalesce(nullif(btrim((select to_jsonb(g)->>p_field from gate g)), ''),
      -- VIN: an empty column is not 'Unknown' when cited claims agree (identifier_consensus_v1)
      case when p_field = 'vin' then public.identifier_consensus(p_vehicle_id, 'vin')->>'canonical_value' end),
    'current_correction',(select citation from current_correction),
    'identifier_consensus', case when p_field = 'vin' then public.identifier_consensus(p_vehicle_id, 'vin') end,
    -- inline source falls back to the consensus primary_source (vehicle_field_provenance)
    'inline_source', coalesce(
        case when (select c.readable from column_access c where c.k = 'source')
          then (select to_jsonb(g)->>(p_field||'_source') from gate g) end,
        (select primary_source from prov)),
    'inline_confidence', coalesce(
        case when (select c.readable from column_access c where c.k = 'confidence')
          then (select to_jsonb(g)->>(p_field||'_confidence') from gate g) end,
        (select total_confidence::text from prov)),
    -- source image falls back to the cited field_evidence row's photo
    'source_image_url', coalesce(
        (select i.image_url from visible_images i
          where (select c.readable from column_access c where c.k = 'image') and i.id = case
            when (select to_jsonb(g)->>(p_field||'_source_image_id') from gate g)
              ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
            then (select to_jsonb(g)->>(p_field||'_source_image_id') from gate g)::uuid end),
        (select fe.visible_image_url from current_field_evidence fe
          where fe.visible_image_id is not null
          order by fe.source_confidence desc nulls last,fe.created_at desc limit 1)),
    -- evidence = vehicle_field_sources ∪ field_evidence (the consensus pipeline), highest confidence first
    'evidence', coalesce((select jsonb_agg(e order by (e->>'confidence')::numeric desc nulls last)
      from evidence_rows), '[]'::jsonb),
    'observations', case when p_with_observations then coalesce((
        select jsonb_agg(jsonb_build_object(
            'id',o.id,'content',left(o.content_text,400),
            'source_field',o.structured_data->>'source_field',
            'source_value',o.structured_data->'source_value',
            'normalization_version',o.structured_data->>'normalization_version',
            'source_witness_version',o.structured_data->>'source_witness_version',
            'source_reading_value',o.structured_data->'source_reading_value',
            'source_reading_unit',o.structured_data->>'source_reading_unit',
            'reported_precision_miles',o.structured_data->'reported_precision_miles',
            'value_is_approximate',o.structured_data->'value_is_approximate',
            'source_year_token',o.structured_data->>'source_year_token','source_subject_label',o.structured_data->>'source_subject_label','year_label_basis',o.structured_data->>'year_label_basis','reading_role',o.structured_data->>'reading_role','source_profile',o.structured_data->>'source_profile','reading_unit_basis',o.structured_data->>'reading_unit_basis','source_native_post_id',o.structured_data->>'source_native_post_id','odometer_broken',o.structured_data->'odometer_broken','odometer_rolled_over',o.structured_data->'odometer_rolled_over',
            'true_mileage_status',o.structured_data->>'true_mileage_status',
            'source_observed_at_basis',o.structured_data->>'source_observed_at_basis',
            'source_event_time_status',o.structured_data->>'source_event_time_status',
            'vin_identifier_namespace',o.structured_data->>'vin_identifier_namespace','vin_format_status',o.structured_data->>'vin_format_status','vin_checksum_status',o.structured_data->>'vin_checksum_status',
            'identity_role',o.structured_data->>'identity_role','identity_resolution_status',o.structured_data->>'identity_resolution_status',
            'source_capture_sha256',o.structured_data->>'source_capture_sha256',
            'claim_role',o.structured_data->>'claim_role',
            'independent_source',o.structured_data->'independent_source',
            'factory_configuration_status',o.structured_data->>'factory_configuration_status',
            'current_configuration_status',o.structured_data->>'current_configuration_status',
            'value',o.structured_data->>p_field,'confidence',o.confidence_score,
            'observed_at',o.observed_at,'ingested_at',o.ingested_at,
            'source_observation_id',o.structured_data->>'source_observation_id',
            'source_extraction_method',o.structured_data->>'source_extraction_method',
            'source_model_confidence',o.structured_data->'source_model_confidence',
            'source_recorded_at',o.structured_data->>'source_recorded_at',
            'source_observed_at',o.structured_data->>'source_observed_at',
            'observed_at_basis',o.structured_data->>'observed_at_basis',
            'capture_at',o.structured_data->'capture_at','analyzed_at',o.structured_data->'analyzed_at',
            'extraction_method',o.extraction_method,'agent_model',o.agent_model,'kind',o.kind::text,
            'source_slug',o.source_slug,'trust',o.source_trust,'source_url',o.source_url) || jsonb_build_object('identity_label_basis',o.structured_data->>'identity_label_basis','source_make_label',o.structured_data->>'source_make_label','model_label_scope',o.structured_data->>'model_label_scope')
            || CASE WHEN p_field='engine_family_label' THEN jsonb_build_object(
              'label_role',o.structured_data->>'label_role','engine_identity_status',o.structured_data->>'engine_identity_status',
              'source_capture_basis',o.structured_data->>'source_capture_basis','source_captured_at',o.structured_data->>'source_captured_at')
             ELSE '{}'::jsonb END
            -- cab_reviewed_field_readings_v1. Keep the original record and clocks.
            -- Only a service-retired parse tied to this exact public observation
            -- can replace a field reading. No contribution or new witness.
            || CASE WHEN p_field IN ('make','model','high_bid')
                     AND o.source_slug='cars-and-bids' AND o.kind='listing'
                     AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
                     AND o.source_observation_id IS NULL
                     AND o.source_identifier ~ '^[A-Za-z0-9]{8}$'
                     AND o.source_url LIKE 'https://carsandbids.com/auctions/'||o.source_identifier||'/%'
               THEN coalesce((
                 SELECT CASE
                   WHEN p.id IS NULL THEN jsonb_build_object('value',NULL,'source_value',NULL)
                   WHEN p_field IN ('make','model') AND c.ref->>'basis'='cab_title_make_boundary_v1'
                     AND c.ref->>'field'=p_field AND c.ref->>'previous_value'=f.proposed_value
                     AND c.ref->>'heading'=o.structured_data->>'title'
                     AND c.ref->>'heading'=(o.structured_data->>'year')||' '||
                         (c.ref->>'reported_make')||' '||(c.ref->>'reported_model')
                     AND c.ref->>'reported_make' LIKE '% %'
                     AND (c.ref->>'reported_make')||' '||(c.ref->>'reported_model') =
                        split_part(o.structured_data->>'make',' ',1)||' '||(o.structured_data->>'model')
                     AND split_part(c.ref->>'reported_make',' ',1)=split_part(o.structured_data->>'make',' ',1)
                     AND nullif(c.ref->>'reported_model','') IS NOT NULL
                     AND c.ref->>('reported_'||p_field)<>f.proposed_value THEN
                     jsonb_build_object('value',c.ref->>('reported_'||p_field),
                       'source_field','title',
                       'source_value',CASE WHEN vw.privileged OR NOT EXISTS (
                           SELECT FROM pg_catalog.pg_attribute a
                           WHERE a.attrelid='public.vehicles'::regclass
                             AND a.attname IN ('year','make','model','listing_title')
                             AND a.attnum>0 AND NOT a.attisdropped
                             AND NOT pg_catalog.has_column_privilege(vw.role_name,a.attrelid,a.attnum,'SELECT')
                         ) THEN o.structured_data->>'title' END,
                       'normalization_version','cab_title_make_boundary_v1','extraction_corrected_at',sig.last->'asserted_at')
                   WHEN p_field='high_bid' AND c.ref->>'basis'='cab_cancelled_recommendation_v1'
                     AND c.ref->>'previous_high_bid'=f.proposed_value
                     AND c.ref->>'other_lot'<>o.source_identifier
                     AND EXISTS (
                       SELECT FROM public.superseded_rows h
                       WHERE h.id=CASE WHEN c.ref->>'superseded_row_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                       THEN (c.ref->>'superseded_row_id')::uuid END
                         AND h.source_table='vehicle_events' AND h.restored_at IS NULL
                         AND h.row_id::text=c.ref->>'vehicle_event_id'
                         AND h.row_data->>'vehicle_id'=o.vehicle_id::text
                         AND h.row_data->>'current_price'=f.proposed_value
                         AND h.row_data->>'source_listing_id'=o.source_identifier
                         AND h.row_data->>'source_url'=o.source_url
                         AND h.source->>'sha256'=c.ref->>'sha256'
                         AND h.source->>'replacement_event_id'=c.ref->>'replacement_event_id'
                     ) THEN
                     jsonb_build_object('value',NULL,'source_field','auction_status','source_value','Auction Canceled',
                       'normalization_version','cab_cancelled_recommendation_v1','extraction_corrected_at',sig.last->'asserted_at')
                   -- An invalidated citation cannot revive the rejected amount.
                   ELSE jsonb_build_object('value',NULL,'source_value',NULL) END
                 FROM public.field_evidence f CROSS JOIN viewer vw
                 CROSS JOIN LATERAL (SELECT f.contradicting_signals->-1 AS last) sig
                 CROSS JOIN LATERAL (SELECT sig.last->'source' AS ref) c
                 LEFT JOIN public.listing_page_snapshots p
                   ON p.id=CASE WHEN c.ref->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                                THEN (c.ref->>'snapshot_id')::uuid END
                  AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl'
                  AND p.platform='carsandbids' AND p.listing_url IN (o.source_url,o.source_url||'/')
                  AND p.html_sha256=c.ref->>'sha256'
                  AND p.fetched_at=(CASE WHEN pg_catalog.pg_input_is_valid(c.ref->>'captured_at','timestamptz')
                                         THEN (c.ref->>'captured_at')::timestamptz END)
                  AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
                 WHERE f.vehicle_id=o.vehicle_id AND f.field_name=p_field
                   AND f.source_type='cars-and-bids' AND f.proposed_value=o.structured_data->>p_field
                   AND f.extraction_context='dom_parse via observation-writer:1.0.0'
                   AND f.status='rejected' AND sig.last->>'asserted_by'='agent'
                   AND sig.last->'correction'='{"from_status":"pending","to_status":"rejected"}'::jsonb
                   AND c.ref->>'type'='listing_page_snapshot'
                   AND c.ref->>'basis' IN ('cab_title_make_boundary_v1','cab_cancelled_recommendation_v1')
                   AND c.ref->>'sha256' ~ '^[0-9a-f]{64}$'
                   AND c.ref->>'listing_observation_id'=o.id::text AND c.ref->>'field_evidence_id'=f.id::text
                   AND o.observed_at=(CASE WHEN pg_catalog.pg_input_is_valid(c.ref->>'observed_at','timestamptz')
                                          THEN (c.ref->>'observed_at')::timestamptz END)
                   AND c.ref->>'lot'=o.source_identifier AND c.ref->>'ref'=o.source_url
               ),'{}'::jsonb) ELSE '{}'::jsonb END
            || case when cg.record_count>1 then jsonb_build_object('capture_group',
                 jsonb_build_object('id',cg.group_id,'captured_at',cg.observed_at,'record_count',cg.record_count))
               else '{}'::jsonb end
            order by o.confidence_score desc nulls last,o.observed_at desc nulls last,o.ingested_at desc,o.id)
        from readable_observation_rows o left join capture_groups cg on cg.id=o.id), '[]'::jsonb)
      -- Photo GPS areas cite their latest row; value is the area label, never a point.
      || coalesce((select jsonb_agg(jsonb_build_object(
            'id',a.area->'latest_observation_id','value',a.area->'label','source_value',a.area->'label',
            'source_slug','photo_exif','source_url',null,'kind','location',
            'extraction_method','photo_gps_fold_v1','claim_role','photo_gps_area',
            'confidence',a.area->'confidence','observed_at',a.area->'last_taken_at','ingested_at',a.area->'ingested_at',
            'source_observed_at',a.area->'last_taken_at','observed_at_basis','photo_taken_at')
          order by a.ord)
        from photo_location_areas a), '[]'::jsonb) end,
    'image_observations', coalesce((
        select jsonb_agg(jsonb_build_object(
            'observation_id',o.id,'image_id',o.visible_image_id,
            'witness_id',o.witness_id,'witness_role',o.witness_role,
            'image_url',o.visible_image_url,'value',o.structured_data->>p_field,
            'source_slug',o.source_slug,'source_url',o.source_url,
            'source_observation_id',o.structured_data->>'source_observation_id',
            'source_extraction_method',o.structured_data->>'source_extraction_method',
            'source_model_confidence',o.structured_data->'source_model_confidence',
            'source_recorded_at',o.structured_data->>'source_recorded_at',
            'source_observed_at',o.structured_data->>'source_observed_at',
            'observed_at_basis',o.structured_data->>'observed_at_basis',
            'capture_at',o.structured_data->'capture_at','analyzed_at',o.structured_data->'analyzed_at',
            'extraction_method',o.extraction_method,'agent_model',o.agent_model,
            'observed_at',o.observed_at,'ingested_at',o.ingested_at,
            'confidence',o.confidence_score,
            'claim_role',o.structured_data->>'claim_role',
            'image_region',o.structured_data->'image_region',
            'reference',o.structured_data->'reference',
            'source_family',o.structured_data->>'source_family',
            'visual_relation',o.structured_data->>'visual_relation',
            'limitation',coalesce(o.structured_data->>'limitation',o.extraction_metadata->>'limitation'),
            'is_inferred',coalesce(o.structured_data->'is_inferred',o.extraction_metadata->'is_inferred'))
            order by o.confidence_score desc nulls last, o.ingested_at desc, o.id)
        from readable_image_rows o), '[]'::jsonb)
  ) || case when p_field = 'location' then jsonb_build_object(
    -- The map's area for each place the photos put the vehicle: anonymous callers get area grain only.
    'location_areas', coalesce((select jsonb_agg(a.area - 'ingested_at' order by a.ord)
      from photo_location_areas a), '[]'::jsonb),
    'photo_locations', coalesce((select f->'days' from photo_location_fold), '[]'::jsonb)
  ) else '{}'::jsonb end end as res
  ) answer;
END;
$function$;

REVOKE ALL ON FUNCTION public.vehicle_field_provenance_read(uuid, text[], boolean) FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.vehicle_field_provenance_read(uuid, text[], boolean) IS
'Internal. The provenance of several fields of one car from one read of the car: the only copy of the visibility and cached-reading rules behind get_field_provenance and get_vehicle_specs. p_with_observations false leaves ''observations'' null.';

CREATE OR REPLACE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  -- Every rule (who may see the car, the photo, the reading, the column) is in vehicle_field_provenance_read.
  RETURN (SELECT r.provenance FROM public.vehicle_field_provenance_read(p_vehicle_id, ARRAY[p_field], true) r);
END;
$function$;

CREATE OR REPLACE FUNCTION pg_temp.swap_once(p_text text, p_from text, p_to text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
  IF (length(p_text) - length(replace(p_text, p_from, ''))) <> length(p_from) THEN
    RAISE EXCEPTION 'expected one place holding: %', left(p_from, 60);
  END IF;
  RETURN replace(p_text, p_from, p_to);
END $f$;

DO $specs$
DECLARE fn constant regprocedure := 'public.get_vehicle_specs(uuid[],boolean,jsonb)';
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = fn) = '397171c3d8086f2ef9c60fd5100fd393' THEN RETURN; END IF;
  EXECUTE pg_temp.swap_once(pg_get_functiondef(fn), $a$  SELECT property_key,public.get_field_provenance(vehicle,property_key) AS provenance
  FROM (SELECT DISTINCT property_key FROM candidates WHERE image_scoped) f ), prov_obs$a$,
    $b$  -- specs_provenance_one_read_v1: one read of the car and its photos for all its photo properties.
  SELECT s.field AS property_key,s.provenance
  FROM public.vehicle_field_provenance_read(vehicle,
    ARRAY(SELECT DISTINCT property_key FROM candidates WHERE image_scoped),false) s ), prov_obs$b$);
END $specs$;

DO $copies$
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NOT NULL THEN
    UPDATE public.private_row_policy_copies SET reader = 'vehicle_field_provenance_read(uuid, text[], boolean)'
    WHERE reader = 'get_field_provenance(uuid,text)';
  END IF;
END $copies$;

DO $verify$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_field_provenance_read(uuid, text[], boolean)'::regprocedure) <> 'ac7a39b6777acb5eeda9b2190488ef67' THEN
    RAISE EXCEPTION 'vehicle_field_provenance_read did not become the reviewed definition';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_field_provenance(uuid,text)'::regprocedure) <> 'a7244c0240cfbc7e8f3297ae9569c59c' THEN
    RAISE EXCEPTION 'get_field_provenance did not become the reviewed definition';
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure) <> '397171c3d8086f2ef9c60fd5100fd393' THEN
    RAISE EXCEPTION 'get_vehicle_specs did not become the reviewed definition';
  END IF;
END $verify$;

COMMIT;
