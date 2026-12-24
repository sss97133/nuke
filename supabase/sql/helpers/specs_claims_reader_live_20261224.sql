-- get_vehicle_specs(uuid[], boolean, jsonb) as production ran it on 2026-12-24 (md5 of prosrc 326797cee778d682867f79cfc6551da7).
CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_ids uuid[], p_include_typed_claims boolean, p_claim_cursor jsonb)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE native_history jsonb; base jsonb; claims jsonb; page jsonb; unresolved jsonb; contracts jsonb; image_unresolved jsonb;
 vehicle uuid; after_id uuid; page_size integer:=200; next_id uuid; has_more boolean;
 supported text[]:=ARRAY['year','make','model','vin','interior_color','exterior_color',
  'engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout','mileage_miles',
  'engine_family_label','trim','body_style','image_visible_rust_severity','image_visible_paint_stage',
  'image_visible_assembly_state','image_visible_badge_text','image_spid_rpo_codes'];
BEGIN
 IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids)=0 THEN RETURN; END IF;
 IF array_ndims(p_vehicle_ids)<>1 OR cardinality(p_vehicle_ids)<>1 OR array_position(p_vehicle_ids,NULL) IS NOT NULL
  OR p_include_typed_claims IS DISTINCT FROM true OR jsonb_typeof(p_claim_cursor) IS DISTINCT FROM 'object'
  OR EXISTS(SELECT FROM jsonb_object_keys(p_claim_cursor) k WHERE k NOT IN ('after','limit')) THEN
  RAISE EXCEPTION 'Source claim page requires one vehicle, typed claims and a cursor object' USING ERRCODE='22023'; END IF;
 IF p_claim_cursor ? 'after' THEN
  IF NOT pg_input_is_valid(p_claim_cursor->>'after','uuid') THEN RAISE EXCEPTION 'Invalid claim cursor' USING ERRCODE='22023'; END IF;
  after_id:=(p_claim_cursor->>'after')::uuid;
 END IF;
 IF p_claim_cursor ? 'limit' THEN
  IF NOT pg_input_is_valid(p_claim_cursor->>'limit','integer') THEN RAISE EXCEPTION 'Invalid page limit' USING ERRCODE='22023'; END IF;
  page_size:=(p_claim_cursor->>'limit')::integer;
  IF page_size NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'Page limit must be1..200' USING ERRCODE='22023'; END IF;
 END IF;
 vehicle:=p_vehicle_ids[1];
 -- Preserve the bulk reader's public, undeleted vehicle scope and retained
 -- record contract. Private documents never gain a public route here.
 SELECT r INTO base FROM public.get_vehicle_specs(p_vehicle_ids,false) r;
 IF base IS NULL THEN RETURN; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('property_key',k,'registration',CASE
  WHEN r.id IS NULL THEN 'unregistered' WHEN r.deprecated_at IS NOT NULL THEN 'deprecated'
  WHEN r.namespace<>'core' OR r.ratified_at IS NULL THEN 'pending' ELSE 'registered' END,
  'state_owner','vehicle_canonical','reader','get_vehicle_specs:source_claims_v1') ORDER BY k),'[]') INTO contracts
 FROM unnest(supported) k LEFT JOIN public.observation_properties r ON r.property_key=k;
 WITH req_props AS MATERIALIZED (
  SELECT r.id,r.property_key,r.label,r.data_type,r.unit,r.discriminator_key,r.applies_to_kinds,
         r.property_key LIKE 'image_%' AS image_scoped
  FROM public.observation_properties r
  WHERE r.property_key=ANY(supported)
    AND r.namespace='core' AND r.ratified_at IS NOT NULL AND r.deprecated_at IS NULL
 ), canon AS MATERIALIZED (
  SELECT c.observation_id,c.property_id
  FROM public.vehicle_canonical c
  WHERE c.vehicle_id=vehicle
    AND c.property_id=ANY(ARRAY(SELECT id FROM req_props))
 ), obs_sources AS MATERIALIZED (
  SELECT s.id,s.supported_observations FROM public.observation_sources s
 ), candidates AS MATERIALIZED (
  SELECT o.id,o.vehicle_id,o.structured_data,o.kind,o.source_id,o.source_url,o.source_observation_id,
   o.observed_at,o.ingested_at,o.extraction_method,o.agent_model,o.confidence_score,
   r.id AS property_id,r.property_key,r.label,r.data_type,r.unit,r.discriminator_key,
   r.image_scoped
  FROM canon c
  JOIN req_props r ON r.id=c.property_id
  JOIN public.vehicle_observations o ON o.id=c.observation_id
   AND o.vehicle_id=vehicle AND o.property_id IS NOT NULL AND o.is_superseded=false
   AND o.observed_at<=statement_timestamp() AND o.ingested_at<=statement_timestamp()
   AND o.kind=ANY(r.applies_to_kinds)
   AND public.observation_is_public(o.kind,o.structured_data)
  JOIN obs_sources source ON source.id=o.source_id
   AND (source.supported_observations IS NULL OR o.kind=ANY(source.supported_observations))
  LEFT JOIN public.vehicle_images image ON image.id=CASE WHEN r.image_scoped
    AND pg_input_is_valid(o.structured_data->>'image_id','uuid') THEN (o.structured_data->>'image_id')::uuid END
   AND image.vehicle_id=vehicle
  WHERE (NOT r.image_scoped OR (image.id IS NOT NULL AND image.is_sensitive IS NOT TRUE
    AND image.is_document IS NOT TRUE AND image.doc_flag IS NOT TRUE))
   AND CASE WHEN r.property_key='image_visible_rust_severity' THEN o.structured_data->>r.property_key IN ('none','surface','pitting','perforation')
    WHEN r.property_key='image_visible_paint_stage' THEN o.structured_data->>r.property_key IN ('bare_metal','primer','sealer','base','clear','aged')
    WHEN r.property_key='image_visible_assembly_state' THEN o.structured_data->>r.property_key IN ('stripped','partial','assembled')
    WHEN r.data_type IN ('string','enum') THEN jsonb_typeof(o.structured_data->r.property_key)='string'
    WHEN r.data_type='numeric' THEN jsonb_typeof(o.structured_data->r.property_key)='number'
    WHEN r.data_type='integer' THEN CASE WHEN jsonb_typeof(o.structured_data->r.property_key)='number'
     THEN (o.structured_data->>r.property_key)::numeric=trunc((o.structured_data->>r.property_key)::numeric) ELSE false END
    WHEN r.data_type='jsonb' AND r.property_key='image_spid_rpo_codes' THEN
     CASE WHEN jsonb_typeof(o.structured_data->r.property_key)='array' THEN
      jsonb_array_length(o.structured_data->r.property_key) BETWEEN 1 AND 120
      AND NOT EXISTS(SELECT FROM jsonb_array_elements(o.structured_data->r.property_key)v
       WHERE jsonb_typeof(v)<>'string' OR (v#>>'{}') !~ '^[A-Z0-9]{3}$')
      AND (SELECT count(DISTINCT v) FROM jsonb_array_elements(o.structured_data->r.property_key)v)=jsonb_array_length(o.structured_data->r.property_key)
     ELSE false END
    ELSE false END
 ), image_fields AS MATERIALIZED (
  SELECT property_key,public.get_field_provenance(vehicle,property_key) AS provenance
  FROM (SELECT DISTINCT property_key FROM candidates WHERE image_scoped) f ), prov_obs AS MATERIALIZED (
  SELECT f.property_key,
         w->>'observation_id' AS obs_id_text,
         CASE WHEN pg_input_is_valid(w->>'observation_id','uuid') THEN (w->>'observation_id')::uuid END AS obs_id,
         w->>'image_id' AS image_id,
         w AS witness,
         ord
  FROM image_fields f
  CROSS JOIN LATERAL jsonb_array_elements(coalesce(f.provenance->'image_observations','[]')) WITH ORDINALITY AS x(w, ord)
 ), prov_witness AS MATERIALIZED (
  SELECT DISTINCT ON (property_key, obs_id_text) property_key, obs_id_text, image_id, witness
  FROM prov_obs
  ORDER BY property_key, obs_id_text, ord
 ), selected_base AS MATERIALIZED (
  SELECT c.*,w.witness,w.image_id AS witness_image_id
  FROM candidates c
  LEFT JOIN prov_witness w ON c.image_scoped AND w.property_key=c.property_key AND w.obs_id_text=c.id::text
  WHERE (NOT c.image_scoped OR w.witness IS NOT NULL)
    AND (after_id IS NULL OR c.id>after_id)
  ORDER BY c.id
  LIMIT page_size+1
 ), selected AS (
  SELECT s.*,coalesce(alt.disputed,false) AS disputed,coalesce(alt.readings,'[]') AS alternative_readings
  FROM selected_base s
  LEFT JOIN LATERAL(
   SELECT bool_or(CASE WHEN s.property_key='image_spid_rpo_codes' THEN
    ARRAY(SELECT v FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(a.structured_data->s.property_key)='array'
     THEN a.structured_data->s.property_key ELSE '[]'::jsonb END)v ORDER BY v)
     IS DISTINCT FROM ARRAY(SELECT v FROM jsonb_array_elements_text(s.structured_data->s.property_key)v ORDER BY v)
    ELSE a.structured_data->s.property_key IS DISTINCT FROM s.structured_data->s.property_key END) AS disputed,
    jsonb_agg(jsonb_build_object('observation_id',a.id,'value',a.structured_data->s.property_key,
     'confidence_score',a.confidence_score,'extraction_method',a.extraction_method,'agent_model',a.agent_model)
      ORDER BY a.id) AS readings
   FROM prov_obs other
   JOIN public.vehicle_observations a ON a.id=other.obs_id AND a.property_id=s.property_id
    AND a.vehicle_id=s.vehicle_id AND a.is_superseded IS NOT TRUE
   WHERE other.property_key=s.property_key
     AND other.image_id=s.witness_image_id
     AND other.obs_id IS NOT NULL
     AND other.obs_id<>s.id
  )alt ON s.image_scoped
 ) SELECT coalesce(jsonb_agg(jsonb_build_object('property_id',property_id,'property_key',property_key,'label',label,
  'data_type',data_type,'unit',unit,'value',structured_data->property_key,'status','current_canonical_claim',
  'evidence_state',CASE WHEN disputed THEN 'disputed' WHEN image_scoped THEN 'interpreted' ELSE 'reported' END,
  'alternative_readings',alternative_readings,
  'measurement_scope',CASE WHEN image_scoped THEN 'one_image_reading' ELSE 'attributed_source_claim' END,
  'mechanical_verification','unestablished','observation_id',id,'source_id',source_id,'source_url',source_url,
  'source_observation_id',coalesce(source_observation_id::text,witness->>'source_observation_id'),
  'image_id',witness->>'image_id','image_url',witness->>'image_url',
  'kind',kind,'extraction_method',extraction_method,'agent_model',agent_model,'confidence_score',confidence_score,
  'observed_at',observed_at,'ingested_at',ingested_at,
  'qualifiers',jsonb_strip_nulls(jsonb_build_object('claim_role',structured_data->'claim_role',
   'observed_at_basis',coalesce(structured_data->'observed_at_basis',structured_data->'source_observed_at_basis'),
   'source_value',structured_data->'source_value','normalization_version',structured_data->'normalization_version',
   'independent_source',structured_data->'independent_source','factory_configuration_status','unknown',
   'current_configuration_status','unknown','limitation',coalesce(structured_data->>'limitation',
    CASE WHEN image_scoped THEN 'An image reading does not establish whole-vehicle condition, originality or installed mechanical configuration.'
     ELSE 'A reported source claim does not independently verify installed or factory configuration.' END)))) ORDER BY id),'[]'),
  coalesce((SELECT jsonb_agg(jsonb_build_object('property_key',f.property_key,'reason','source_reader_refused_input_limit'))
   FROM image_fields f WHERE f.provenance#>>'{coverage,status}'='refused_input_limit'),'[]')
  INTO claims,image_unresolved FROM selected;
 -- Refusal remains explicit; an existing provenance input ceiling cannot look
 -- like zero evidence or trigger a fresh paid reading.
 SELECT coalesce(jsonb_agg(jsonb_build_object('property_key',key,'reason',reason)),'[]') INTO unresolved FROM(
  SELECT p->>'property_key' AS key,'property_'||(p->>'registration') AS reason FROM jsonb_array_elements(contracts)p
   WHERE p->>'registration'<>'registered'
 )reasons;
 unresolved:=unresolved||image_unresolved;
 has_more:=jsonb_array_length(claims)>page_size;
 SELECT coalesce(jsonb_agg(v ORDER BY n),'[]') INTO page FROM jsonb_array_elements(claims) WITH ORDINALITY x(v,n) WHERE n<=page_size;
 IF has_more THEN next_id:=(page->(page_size-1)->>'observation_id')::uuid; END IF;

 -- cc_native_profile_history_v1: publisher quantities, never verified sales.
 -- Choose the latest capture before closed/withdrawal qualification.
 WITH recent AS MATERIALIZED (
  SELECT o.* FROM public.vehicle_observations o
  WHERE o.vehicle_id=vehicle AND o.kind='listing'
   AND o.source_id='892f9062-8d05-4281-8119-9a197135d593'
   AND o.extraction_method='cc_native_listing_v1'
   AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=vehicle AND v.is_public=true
    AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.status IS DISTINCT FROM 'merged'
    AND coalesce(v.listing_kind,'')<>'non_vehicle_item')
  ORDER BY o.observed_at DESC NULLS LAST,o.ingested_at DESC,o.id DESC LIMIT 51
 ), bounded AS MATERIALIZED (
  SELECT * FROM recent ORDER BY observed_at DESC NULLS LAST,ingested_at DESC,id DESC LIMIT 50
 ), latest AS MATERIALIZED (
  SELECT DISTINCT ON (rtrim(source_url,'/')) * FROM bounded
  ORDER BY rtrim(source_url,'/'),observed_at DESC NULLS LAST,ingested_at DESC,id DESC
 ), qualified AS MATERIALIZED (
  SELECT o.*,o.structured_data AS d FROM latest o
  JOIN public.observation_sources source ON source.id=o.source_id AND source.slug='collecting-cars'
   AND source.species='timed_auction' AND source.requires_auth=false AND 'listing'=ANY(source.supported_observations)
  JOIN public.listing_page_snapshots s ON s.id=CASE
   WHEN pg_input_is_valid(o.extraction_metadata#>>'{source_capture,snapshot_id}','uuid')
   THEN (o.extraction_metadata#>>'{source_capture,snapshot_id}')::uuid END
  WHERE o.is_superseded=false AND o.superseded_by IS NULL AND o.subject_type='vehicle' AND o.subject_id IS NULL AND o.submitted_by_user_id IS NULL
   AND o.source_url ~ '^https://collectingcars[.]com/for-sale/[a-zA-Z0-9+-]+$'
   AND o.structured_data->>'url'=o.source_url AND o.structured_data->>'listing_url'=o.source_url
   AND o.structured_data->>'listing_id' ~ '^[0-9]+$' AND o.structured_data->>'lot_type'='car'
   AND o.structured_data->'source_claims_only'='true'::jsonb AND o.structured_data->>'capture_kind'='listing_page'
   AND o.structured_data->>'stage' IN ('sold','unsold')
   AND (o.structured_data->>'sale_outcome'=o.structured_data->>'stage'
    OR (o.structured_data->>'stage'='unsold' AND o.structured_data->>'sale_outcome'='sealed_unsold'))
   AND o.raw_source_ref='listing_page_snapshots:'||s.id::text
   AND s.platform='collectingcars' AND s.listing_url=o.source_url AND s.success=true AND s.http_status=200
   AND s.html_sha256 ~ '^[0-9a-f]{64}$' AND s.html_sha256=o.extraction_metadata#>>'{source_capture,sha256}'
   AND coalesce(s.metadata->>'rows_only','false')='false' AND coalesce(s.metadata->>'withdrawn','false')='false'
   AND s.fetched_at=o.observed_at AND s.created_at>=s.fetched_at AND s.created_at<=statement_timestamp()
   AND o.extraction_metadata#>>'{source_capture,source_url}'=o.source_url
   AND CASE WHEN pg_input_is_valid(o.extraction_metadata#>>'{source_capture,source_read_at}','timestamptz')
    THEN (o.extraction_metadata#>>'{source_capture,source_read_at}')::timestamptz=o.observed_at ELSE false END
   AND isfinite(o.observed_at) AND o.observed_at<=statement_timestamp()
   AND o.ingested_at>=o.observed_at AND o.ingested_at<=statement_timestamp()
 ), entries AS (
  SELECT jsonb_build_object('observation_id',id,'source_url',source_url,'source_listing_id',d->>'listing_id',
   'source','collecting-cars','qualification','publisher_reported_unverified',
   'reported_outcome',d->>'stage',
   'reported_amount_kind',CASE WHEN d->>'stage'='sold' AND d->>'price_kind'='sold' THEN 'sale_price'
    WHEN d->>'stage'='unsold' AND d->>'price_kind'='high_bid' THEN 'high_bid' END,
   'reported_amount',CASE WHEN ((d->>'stage'='sold' AND d->>'price_kind'='sold') OR (d->>'stage'='unsold' AND d->>'price_kind'='high_bid'))
    AND jsonb_typeof(d->'price_amount')='number' THEN CASE WHEN (d->>'price_amount')::numeric>0
     THEN d->'price_amount' END END,
   'currency',CASE WHEN d->>'currency' IN ('USD','GBP','EUR','AUD','CAD','CHF','JPY','HKD','SGD','NZD','AED','ZAR','SEK','NOK','DKK') THEN d->>'currency' END,
   'reported_event_at',CASE WHEN coalesce(d->>'sold_at',d->>'auction_end_at') ~ '^\d{4}-\d{2}-\d{2}T'
    AND pg_input_is_valid(CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END,'timestamptz')
    THEN CASE WHEN (CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END)::timestamptz<=observed_at
     THEN (CASE WHEN d->>'stage'='sold' THEN d->>'sold_at' ELSE d->>'auction_end_at' END)::timestamptz END END,
   -- Extractor mileage is normalized miles even when mileage_unit retains km.
   -- Use the original explicit native reading, not that mixed-unit pair.
   'mileage',CASE WHEN m.parts IS NOT NULL AND replace(m.parts[1],',','')::numeric<10000000
    AND ((m.parts[2] IN ('mi','mile','miles') AND d->>'mileage_unit'='mi')
     OR (m.parts[2] IN ('km','kilometres','kilometers') AND d->>'mileage_unit'='km'))
    THEN replace(m.parts[1],',','')::numeric END,
   'mileage_unit',CASE WHEN m.parts IS NOT NULL AND replace(m.parts[1],',','')::numeric<10000000
    AND ((m.parts[2] IN ('mi','mile','miles') AND d->>'mileage_unit'='mi')
     OR (m.parts[2] IN ('km','kilometres','kilometers') AND d->>'mileage_unit'='km'))
    THEN d->>'mileage_unit' END,
   'bid_count',CASE WHEN jsonb_typeof(d->'bid_count')='number' THEN CASE
    WHEN (d->>'bid_count')::numeric BETWEEN 0 AND 10000000 AND (d->>'bid_count')::numeric=trunc((d->>'bid_count')::numeric)
    THEN d->'bid_count' END END,
   'source_captured_at',observed_at,'ingested_at',ingested_at) AS entry,observed_at,id
  FROM qualified
  CROSS JOIN LATERAL (SELECT regexp_match(lower(btrim(d->>'mileage_raw')),
   '^([0-9]{1,7}|[0-9]{1,3}(,[0-9]{3}){1,2})[ ]*(mi|mile|miles|km|kilometres|kilometers)([ ]+\(indicated\))?$') AS raw_parts) raw
  CROSS JOIN LATERAL (SELECT CASE WHEN raw.raw_parts IS NOT NULL THEN ARRAY[raw.raw_parts[1],raw.raw_parts[3]] END AS parts) m
 ) SELECT jsonb_build_object('reader','cc_native_profile_history_v1','entries',
  coalesce((SELECT jsonb_agg(entry ORDER BY observed_at DESC,id DESC) FROM entries),'[]'::jsonb),
  'capture_limit',50,'has_more_captures',(SELECT count(*)>50 FROM recent)) INTO native_history;
 RETURN NEXT base||jsonb_build_object('native_listing_history',native_history,'typed_claims_status','current_registered_scope_read','typed_claims',page,
  'property_contracts',contracts,'unresolved_properties',unresolved,
  'claim_page',jsonb_build_object('limit',page_size,'has_more',has_more,'next_after',next_id,
   'selection','current_active_sources_each_page','reader','registered_profile_source_claims_v1'),
  'model_scope',base->'model_scope'||jsonb_build_object('canonical_property_keys',NULL,
   'declared_source_property_keys',cardinality(supported),'reader','registered_profile_source_claims_v1','complete_vehicle_model',false));
END $function$;
