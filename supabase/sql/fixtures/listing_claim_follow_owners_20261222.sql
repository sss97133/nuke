-- Live definitions (pg_get_functiondef, 2026-12-22) of the owners the listing-claim follow fold meets: the claim guard and its matcher,
-- the merge, its carry step and its undo. Test fixture only (test_listing_claims_follow_their_source.sql); never applied to production.
SET check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.observation_is_public(p_kind observation_kind, p_data jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT p_kind IN ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition', 'media', 'splice')
     AND COALESCE(p_data::text, '') !~* ('"(invoice_number|line_items|subtotal|tax|total_amount|receipt_id|file_url'
                                         '|receipt_type|vendor_address|client_billing|billing|billed_usd|paid_usd|cost_usd'
                                         '|price_usd|amount_usd|payment_method|payment|payments|amount_paid|balance_due'
                                         '|order_number|order_contents|order|client|correct_owner|prior_owner_id'
                                         '|correct_owner_discovered_person_id|customer_name|client_name|email|phone'
                                         '|total_?paid|balance_?remaining|full_?name|first_?name|last_?name'
                                         '|given_?name|family_?name|legal_?name|buyer_?name|seller_?name'
                                         '|owner_?name|person_?name|technician_?name|participant_?name|contact_?name)"\s*:')
     AND NOT (p_kind IN ('condition', 'media') AND COALESCE(p_data::text, '') ~* '(invoice|receipt|\$\s?[0-9])');
$function$;

CREATE OR REPLACE FUNCTION public.retained_powertrain_value(p_key text, p_raw jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE t text; m text[]; v text; vals text[]:=ARRAY[]::text[]; n numeric; unit text;
BEGIN
 IF jsonb_typeof(p_raw) IS DISTINCT FROM 'string' THEN RETURN NULL; END IF;
 t:=btrim(p_raw#>>'{}');
 IF t='' OR length(t)>500 OR t ~* '\m(unknown|unspecified|not|no|without|or)\M' THEN RETURN NULL; END IF;
 IF p_key='drivetrain_layout' THEN
  RETURN CASE WHEN t ~* '^(FWD|RWD|AWD|4WD)$' THEN to_jsonb(upper(t)) END;
 ELSIF p_key='transmission_type' THEN
  FOR m IN SELECT regexp_matches(lower(t),'\m(manual|automatic|cvt|semi)\M','g') LOOP
   IF NOT m[1]=ANY(vals) THEN vals:=array_append(vals,m[1]); END IF;
  END LOOP;
 ELSIF p_key='engine_configuration' THEN
  FOR m IN SELECT regexp_matches(lower(t),'\m(v|i|inline|flat)[-\s]?(2|3|4|5|6|8|10|12|16|two|three|four|five|six|eight|ten|twelve|sixteen)\M','g') LOOP
   v:=(CASE m[1] WHEN 'flat' THEN 'flat-' WHEN 'v' THEN 'V' ELSE 'I' END)||
    (CASE m[2] WHEN 'two' THEN '2' WHEN 'three' THEN '3' WHEN 'four' THEN '4' WHEN 'five' THEN '5'
     WHEN 'six' THEN '6' WHEN 'eight' THEN '8' WHEN 'ten' THEN '10' WHEN 'twelve' THEN '12' WHEN 'sixteen' THEN '16' ELSE m[2] END);
   IF NOT v=ANY(vals) THEN vals:=array_append(vals,v); END IF;
  END LOOP;
 ELSIF p_key='engine_displacement_l' THEN
  FOR m IN SELECT regexp_matches(lower(t),'(?<![-+.,\d])\m(\d+(?:,\d{3})*(?:\.\d+)?)\s*-?\s*(liter|litre|l|cc|ci)\M','g') LOOP
   vals:=array_append(vals,m[1]); unit:=m[2];
  END LOOP;
  IF cardinality(vals)<>1 THEN RETURN NULL; END IF;
  n:=replace(vals[1],',','')::numeric * CASE unit WHEN 'cc' THEN .001 WHEN 'ci' THEN .016387064 ELSE 1 END;
  RETURN CASE WHEN n>0 AND n<=30 THEN to_jsonb(round(n,6)) END;
 ELSE RETURN NULL;
 END IF;
 RETURN CASE WHEN cardinality(vals)=1 THEN to_jsonb(vals[1]) END;
END $function$;

CREATE OR REPLACE FUNCTION public.retained_native_listing_source(p vehicle_observations)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE snap uuid;captured timestamptz;archived timestamptz;
BEGIN
 -- retained_listing_source_profiles (2026-12-20): profile rows admit sources without their own custody path.
 IF public.retained_listing_profile_source(p) THEN RETURN true; END IF;
 -- mccormick_retained_identity_v1. Only the original captured listing labels:
 -- all other native property fields must be absent in this parser profile.
 IF p.source_id='006f01c3-e5fb-44f5-ab40-e55b0654de1c'::uuid THEN
  RETURN coalesce(p.kind::text='listing' AND p.extraction_method='mccormick_html_v1'
   AND p.is_superseded IS FALSE AND p.property_id IS NULL
   AND p.subject_type='vehicle' AND p.subject_id IS NULL
   AND p.confidence_score BETWEEN 0.6 AND 1
   AND isfinite(p.ingested_at) AND p.ingested_at<=statement_timestamp()
   AND isfinite(p.observed_at) AND p.observed_at<=p.ingested_at
   AND p.structured_data->>'parser'='mccormick_html_v1'
   AND p.structured_data->'source_claims_only'='true'::jsonb
   AND p.structured_data->'source_event_at'='null'::jsonb
   AND p.structured_data->>'evidence_scope' IS NULL
   AND NOT p.structured_data ?| ARRAY['color','interior_color','engine_size','transmission','drivetrain','engine_family_label','mileage_miles']
   AND p.extraction_metadata->>'parser'='mccormick_html_v1'
   AND p.extraction_metadata->>'html_sha256' ~ '^[0-9a-f]{64}$'
   AND p.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
   AND p.raw_source_ref='listing_page_snapshots:'||(p.extraction_metadata->>'snapshot_id')
   AND p.source_identifier='auctionid:'||(p.structured_data->>'source_id')||':'||(p.extraction_metadata->>'html_sha256')
   AND (p.structured_data->>'source_captured_at')::timestamptz=p.observed_at
   AND p.source_url=CASE
    WHEN p.structured_data->>'presentation'='archive'
     AND p.structured_data->>'auction_number' ~ '^[1-9][0-9]{0,3}$'
     AND p.structured_data->>'source_id' ~ '^[1-9][0-9]{0,9}$'
    THEN 'https://www.classic-carauction.com/auction-results?auctionnbr='||(p.structured_data->>'auction_number')||'&auctionid='||(p.structured_data->>'source_id')
    WHEN p.structured_data->>'presentation'='unknown' AND p.structured_data->>'source_id' ~ '^[1-9][0-9]{0,9}$'
    THEN 'https://www.classic-carauction.com/auction-cars?auctionid='||(p.structured_data->>'source_id')
    WHEN p.structured_data->>'presentation'='showroom' AND p.structured_data->>'source_id' ~ '^showroom:[1-9][0-9]{0,9}$'
    THEN 'https://www.classic-carauction.com/Showroom-Inventory?sp=1&id='||substr(p.structured_data->>'source_id',10)
   END
   AND EXISTS(SELECT FROM public.vehicle_observations q
    JOIN public.vehicles v ON v.id=q.vehicle_id
    JOIN public.observation_sources r ON r.id=q.source_id AND r.slug='mccormicks' AND 'specification'=ANY(r.supported_observations)
    JOIN public.listing_page_snapshots s ON s.id=(p.extraction_metadata->>'snapshot_id')::uuid
    WHERE q.id=p.id AND q.vehicle_id=p.vehicle_id AND q.source_id=p.source_id AND q.source_url=p.source_url
     AND q.kind=p.kind AND q.is_superseded IS FALSE AND q.property_id IS NULL
     AND q.subject_type='vehicle' AND q.subject_id IS NULL
     AND q.extraction_method=p.extraction_method AND q.structured_data=p.structured_data
     AND q.extraction_metadata=p.extraction_metadata AND q.raw_source_ref=p.raw_source_ref
     AND q.source_identifier=p.source_identifier AND q.observed_at=p.observed_at
     AND q.ingested_at=p.ingested_at AND q.confidence_score=p.confidence_score
     AND public.observation_is_public(q.kind,q.structured_data)
     AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND s.success IS TRUE AND s.http_status=200 AND s.platform='mccormicks'
     AND s.listing_url IN(p.source_url,
      -- mccormick_capture_query_order_v1: exact stored native alias, no extra parameters.
      CASE p.structured_data->>'presentation'
       WHEN 'archive' THEN 'https://www.classic-carauction.com/auction-results?auctionid='||(p.structured_data->>'source_id')||'&auctionnbr='||(p.structured_data->>'auction_number')
       WHEN 'showroom' THEN 'https://www.classic-carauction.com/Showroom-Inventory?id='||substr(p.structured_data->>'source_id',10)||'&sp=1'
      END)
     AND s.html_sha256=p.extraction_metadata->>'html_sha256'
     AND s.fetched_at=p.observed_at AND s.created_at<=p.ingested_at),false);
 END IF;
 -- Fast refusal before protected reads; every remaining lookup is a primary key.
 IF p.source_id NOT IN('fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid,'755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid)
  OR p.extraction_method NOT IN('next_data_json_parse','retained_native_fields_v1')
  OR p.kind::text NOT IN('listing','sale_result') OR p.is_superseded IS DISTINCT FROM false
  OR p.property_id IS NOT NULL OR p.subject_type IS DISTINCT FROM 'vehicle' OR p.subject_id IS NOT NULL
  OR p.confidence_score IS NULL OR p.confidence_score NOT BETWEEN 0.6 AND 1
  OR p.ingested_at IS NULL OR NOT isfinite(p.ingested_at) OR p.ingested_at>statement_timestamp()
  OR (p.observed_at IS NOT NULL AND (NOT isfinite(p.observed_at) OR p.observed_at>statement_timestamp())) THEN RETURN false;END IF;
 IF NOT EXISTS(SELECT FROM public.vehicle_observations q JOIN public.vehicles v ON v.id=q.vehicle_id
  JOIN public.observation_sources s ON s.id=q.source_id AND 'specification'=ANY(s.supported_observations)
  WHERE q.id=p.id AND q.vehicle_id=p.vehicle_id AND q.source_id=p.source_id AND q.source_url=p.source_url
   AND q.kind=p.kind AND q.is_superseded IS FALSE AND q.property_id IS NULL AND q.subject_type='vehicle' AND q.subject_id IS NULL
   AND q.extraction_method=p.extraction_method AND q.structured_data=p.structured_data AND q.raw_source_ref IS NOT DISTINCT FROM p.raw_source_ref
   AND q.observed_at IS NOT DISTINCT FROM p.observed_at AND q.ingested_at=p.ingested_at AND q.confidence_score=p.confidence_score
   AND public.observation_is_public(q.kind,q.structured_data)
   AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND ((s.slug='mecum' AND q.source_url ~ '^https://(www[.])?mecum[.]com/lots/[0-9]+/[^/?#]+/?$')
     OR(s.slug='barrett-jackson' AND q.source_url ~ '^https://(www[.])?barrett-jackson[.]com/[^/?#]+/docket/vehicle/[^/?#]+/?$'))) THEN RETURN false;END IF;
 IF p.extraction_method='next_data_json_parse' THEN RETURN p.source_id='fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid;END IF;
 IF p.kind::text<>'listing' OR p.structured_data->>'source_profile' IS DISTINCT FROM 'retained_native_fields_v1'
  OR p.structured_data->>'extractor' IS DISTINCT FROM 'batch-extract-snapshots'
  OR p.structured_data->>'source_event_time_status' IS DISTINCT FROM 'unknown'
  OR p.structured_data->>'claim_role' IS DISTINCT FROM 'extractor_claim'
  OR coalesce(p.structured_data->>'source_capture_sha256','') !~ '^[0-9a-f]{64}$'
  OR coalesce(p.raw_source_ref,'') !~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
  OR p.structured_data->>'source_captured_at' IS NULL OR p.structured_data->>'source_archive_ingested_at' IS NULL THEN RETURN false;END IF;
 snap:=substr(p.raw_source_ref,24)::uuid;
 captured:=(p.structured_data->>'source_captured_at')::timestamptz;
 archived:=(p.structured_data->>'source_archive_ingested_at')::timestamptz;
 IF NOT isfinite(captured) OR NOT isfinite(archived) OR captured IS DISTINCT FROM p.observed_at OR archived<captured OR archived>p.ingested_at THEN RETURN false;END IF;
 RETURN EXISTS(SELECT FROM public.listing_page_snapshots s WHERE s.id=snap AND s.success IS TRUE AND s.http_status=200
  AND s.platform=CASE p.source_id WHEN 'fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid THEN 'mecum' ELSE 'barrett-jackson' END
  AND s.listing_url=p.source_url AND s.html_sha256=p.structured_data->>'source_capture_sha256'
  AND s.fetched_at=captured AND s.created_at=archived
  AND ((s.metadata->>'vehicle_id'=p.vehicle_id::text AND s.metadata->'vehicle_matched'='true'::jsonb)
   OR (p.structured_data->>'source_association_basis'='exact_record_url_and_native_labels'
    AND (s.metadata->>'vehicle_id' IS NULL OR s.metadata->>'vehicle_id'=p.vehicle_id::text)
    AND (s.metadata->'vehicle_matched' IS NULL OR s.metadata->'vehicle_matched'='null'::jsonb)
    AND EXISTS(SELECT FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE
     AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND EXISTS(SELECT FROM unnest(ARRAY[v.listing_url,v.discovery_url]) u(url)
      WHERE regexp_replace(regexp_replace(lower(split_part(split_part(u.url,'?',1),'#',1)),'^https?://(www[.])?',''),'/+$','')
       =regexp_replace(regexp_replace(lower(p.source_url),'^https?://(www[.])?',''),'/+$',''))
     AND jsonb_typeof(p.structured_data->'year')='number' AND p.structured_data->>'year'=v.year::text
     AND regexp_replace(lower(p.structured_data->>'make'),'[^a-z0-9]','','g')<>''
     AND regexp_replace(lower(p.structured_data->>'make'),'[^a-z0-9]','','g')=regexp_replace(lower(v.make),'[^a-z0-9]','','g')
     AND regexp_replace(lower(p.structured_data->>'model'),'[^a-z0-9]','','g')<>''
     AND regexp_replace(lower(v.model),'[^a-z0-9]','','g') IN(
      regexp_replace(lower(p.structured_data->>'model'),'[^a-z0-9]','','g'),
      regexp_replace(lower((p.structured_data->>'model')||' '||coalesce(p.structured_data->>'publisher_style_label',p.structured_data->>'trim','')),'[^a-z0-9]','','g'))))));
 EXCEPTION WHEN invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow THEN RETURN false;
END $function$;

CREATE OR REPLACE FUNCTION public.retained_listing_property_result_matches(p_source uuid, p_property uuid, p_result uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '3s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
-- retained_bat_sale_properties_v1 (fast projection branch first)
   EXISTS(SELECT 1 FROM public.vehicle_observations o
 JOIN public.vehicle_observations p ON p.id=p_source
 JOIN public.vehicles v ON v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
  AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
 JOIN public.observation_sources s ON s.id=p.source_id AND (s.slug='bat' OR public.retained_native_listing_source(p))
 JOIN public.observation_properties r ON r.id=p_property AND r.namespace='core' AND r.deprecated_at IS NULL
 WHERE o.id=p_result AND o.id<>p.id AND o.source_observation_id=p.id AND o.property_id=r.id
 AND o.vehicle_id=p.vehicle_id AND o.source_id=p.source_id AND o.source_url=p.source_url
 AND (((p.kind='listing' OR (p.kind='sale_result' AND p.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND public.observation_is_public(p.kind,p.structured_data))) AND p.extraction_method='html_match') OR public.retained_native_listing_source(p)) AND p.is_superseded IS FALSE
 AND p.property_id IS NULL AND p.subject_type='vehicle' AND p.subject_id IS NULL
 AND (p.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$' OR public.retained_native_listing_source(p))
 AND p.confidence_score BETWEEN 0.6 AND 1 AND isfinite(p.ingested_at)
 AND (p.observed_at IS NULL OR isfinite(p.observed_at))
 AND o.kind='specification' AND o.is_superseded IS FALSE AND o.subject_type='vehicle' AND o.subject_id IS NULL
 AND o.extraction_method='retained_listing_property_projection_v1' AND o.observed_at=p.ingested_at
 AND o.raw_source_ref='vehicle_observations:'||p.id::text AND o.confidence_score BETWEEN 0 AND 0.6
 AND o.agent_cost_cents=0 AND o.content_hash IS NOT NULL
 AND r.property_key IN('interior_color','exterior_color','engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') AND 'specification'=ANY(r.applies_to_kinds)
 AND o.source_identifier='retained_listing_'||r.property_key||'_v1:'||p.id::text
 AND o.structured_data->>'source_observation_id'=p.id::text
 AND o.structured_data->>'property_key'=r.property_key AND o.structured_data->>'claim_role'='listing_claim'
 AND o.structured_data->>'observed_at_basis'='source_testimony_recorded_at'
 AND o.structured_data->>'source_field'=CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END
 AND ((r.property_key IN('interior_color','exterior_color') AND o.structured_data->r.property_key=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)) OR
  (r.property_key IN('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout')
   AND o.structured_data->r.property_key=public.retained_powertrain_value(r.property_key,p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END))
   AND o.structured_data->'source_value'=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)
   AND o.structured_data->>'normalization_version'='retained_powertrain_v1'))
 AND o.structured_data->>'projection_version'='retained_listing_'||r.property_key||'_v1'
 AND o.structured_data->>'analysis_kind'='retained_listing_property_projection'
 AND (o.structured_data->>'source_recorded_at')::timestamptz=p.ingested_at
 AND (o.structured_data->>'source_observed_at')::timestamptz IS NOT DISTINCT FROM p.observed_at
 AND o.structured_data->'source_confidence_score'=to_jsonb(p.confidence_score)
 AND o.structured_data->>'source_extraction_method'=p.extraction_method
 AND o.structured_data->>'factory_configuration_status'='unknown'
 AND o.structured_data->>'current_configuration_status'='unknown'
 AND o.structured_data->'independent_source'='false'::jsonb)
  OR EXISTS(SELECT FROM public.vehicle_observations p JOIN public.vehicle_observations o ON o.id=p_result
  WHERE p.id=p_source AND o.property_id=p_property AND (public.retained_description_property_matches(p,o) OR public.retained_listing_identity_matches(p,o) OR public.retained_craigslist_odometer_matches(p,o) OR public.retained_craigslist_year_matches(p,o) OR public.retained_description_year_matches(p,o) OR public.retained_description_identity_matches(p,o)))
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.validate_retained_listing_property_source()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
-- retained_bat_sale_properties_v1
DECLARE p public.vehicle_observations%ROWTYPE; v_property_key text; source_field text; projection_mode text;
BEGIN
  IF NEW.component_subject_id IS NOT NULL OR NEW.extraction_method='retained_component_reading_v1'
   OR EXISTS(SELECT 1 FROM public.observation_properties WHERE id=NEW.property_id AND property_key='component_visible_present')
   OR NEW.structured_data ? 'component_ref' OR NEW.structured_data ? 'component_reading'
   OR (TG_OP='UPDATE' AND OLD.component_subject_id IS NOT NULL) THEN
   IF TG_OP='UPDATE' THEN
    IF (to_jsonb(NEW)-ARRAY['is_superseded','superseded_by','superseded_at','lineage_chain'])
     IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['is_superseded','superseded_by','superseded_at','lineage_chain']) THEN
     RAISE EXCEPTION 'Component reading is immutable; supersede instead' USING ERRCODE='23514'; END IF;
    RETURN NEW;
   END IF;
   IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Component reading requires service role' USING ERRCODE='42501'; END IF;
   DECLARE image_row public.vehicle_images%ROWTYPE; source_row public.vehicle_observations%ROWTYPE; candidate jsonb; source_pn text; BEGIN
    SELECT * INTO image_row FROM public.vehicle_images WHERE id=(NEW.structured_data->>'image_id')::uuid FOR SHARE NOWAIT;
    SELECT * INTO source_row FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.vehicles WHERE id=NEW.vehicle_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.observation_witnesses WHERE observation_id=source_row.id AND image_id=image_row.id FOR SHARE NOWAIT;
    IF public.component_reading_matches(source_row,NEW,image_row) IS DISTINCT FROM true THEN
     RAISE EXCEPTION 'Component reading source or scope unavailable' USING ERRCODE='23514'; END IF;
    FOR candidate IN SELECT value FROM jsonb_array_elements(NEW.structured_data->'component_receipt_candidates') LOOP
     PERFORM 1 FROM public.receipt_items WHERE id=(candidate->>'receipt_item_id')::uuid FOR SHARE NOWAIT;
     PERFORM 1 FROM public.receipts WHERE id=(candidate->>'receipt_id')::uuid FOR SHARE NOWAIT;
     PERFORM 1 FROM public.receipt_vehicle_links WHERE id=(candidate->>'link_id')::uuid FOR SHARE NOWAIT;
     IF candidate->>'source_table'='vehicle_documents' THEN
      PERFORM 1 FROM public.vehicle_documents WHERE id=(candidate->>'source_id')::uuid FOR SHARE NOWAIT;
     ELSE PERFORM 1 FROM public.vehicle_images WHERE id=(candidate->>'source_id')::uuid FOR SHARE NOWAIT; END IF;
     IF public.component_receipt_candidate(NEW.vehicle_id,candidate,false) IS NULL THEN
      RAISE EXCEPTION 'Component receipt candidate unavailable' USING ERRCODE='23514'; END IF;
     IF candidate->>'association_basis'='same_printed_part_number' THEN
      source_pn:=source_row.structured_data#>>ARRAY['components_seen',NEW.structured_data#>>'{component_reading,path,1}','part_number_guess'];
      IF nullif(public.receipt_product_number(source_pn),'') IS NULL OR public.receipt_product_number(source_pn)
       IS DISTINCT FROM public.receipt_product_number(candidate->>'part_number') THEN
       RAISE EXCEPTION 'Component part-number candidate does not match retained reading' USING ERRCODE='23514'; END IF;
     END IF;
    END LOOP;
   END;
   RETURN NEW;
  END IF;
  IF TG_OP='INSERT' AND (NEW.extraction_method='retained_native_fields_v1'
   OR NEW.structured_data->>'source_profile'='retained_native_fields_v1'
   OR (NEW.extraction_method='next_data_json_parse' AND NEW.source_id='fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid))
   AND current_user NOT IN('postgres','service_role') THEN
   RAISE EXCEPTION 'Native extractor receipts require service role' USING ERRCODE='42501';END IF;
  IF TG_OP='INSERT' AND NEW.source_id='755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid AND NEW.kind::text='specification'
   AND (NEW.extraction_method IS DISTINCT FROM 'retained_listing_property_projection_v1' OR NEW.source_observation_id IS NULL OR NEW.property_id IS NULL) THEN
   RAISE EXCEPTION 'Native specifications require canonical retained source custody' USING ERRCODE='23514';END IF;

  IF TG_OP='UPDATE' AND OLD.extraction_method='protected_cab_listing_capture_v1' THEN
    IF (to_jsonb(NEW)-ARRAY['is_superseded','superseded_by','superseded_at','lineage_chain'])
      IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['is_superseded','superseded_by','superseded_at','lineage_chain']) THEN
      RAISE EXCEPTION 'listing capture receipt is immutable; supersede instead' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.extraction_method='protected_cab_listing_capture_v1' OR NEW.structured_data ? 'listing_capture_receipt' THEN
    IF TG_OP='UPDATE' THEN
      RAISE EXCEPTION 'listing capture receipt is immutable; supersede instead' USING ERRCODE='23514';
    END IF;
    IF current_setting('role',true) IS DISTINCT FROM 'service_role' AND session_user<>'service_role' THEN
      RAISE EXCEPTION 'listing capture admission requires service role' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM public.vehicles WHERE id=NEW.vehicle_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.observation_sources WHERE id=NEW.source_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.auction_events WHERE id=NEW.auction_event_id FOR SHARE NOWAIT;
    PERFORM 1 FROM public.listing_page_snapshots WHERE id=NEW.source_snapshot_id FOR SHARE NOWAIT;
    DECLARE q jsonb; expected public.vehicle_observations%ROWTYPE; expected_fields jsonb;
    BEGIN
      q:=public.qualify_cab_listing_capture(NEW.source_observation_id,NEW.source_snapshot_id,NEW.auction_event_id);
      IF q->'ok' IS DISTINCT FROM 'true'::jsonb THEN
        RAISE EXCEPTION 'listing capture custody refused: %',q->>'reason' USING ERRCODE='23514';
      END IF;
      expected:=jsonb_populate_record(NULL::public.vehicle_observations,q->'input');
      SELECT jsonb_object_agg(k,to_jsonb(expected)->k) INTO expected_fields
      FROM jsonb_object_keys((q->'input')-'source_slug'-'defer_analysis') AS keys(k);
      IF NOT (to_jsonb(NEW) @> expected_fields)
        OR NEW.source_comment_id IS NOT NULL OR NEW.source_vehicle_event_id IS NOT NULL OR NEW.ingested_at IS DISTINCT FROM transaction_timestamp()
        OR NEW.is_superseded IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'listing capture input differs from independently qualified receipt' USING ERRCODE='23514';
      END IF;
    END;
    RETURN NEW;
  END IF;
  IF NEW.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND NEW.kind='activity'
    AND (NEW.source_observation_id IS NULL OR NEW.extraction_method IS DISTINCT FROM 'retained_listing_reported_work_v1') THEN
    IF TG_OP='INSERT' THEN
      RAISE EXCEPTION 'BaT activity requires protected retained report admission' USING ERRCODE='23514';
    ELSIF ROW(NEW.source_id,NEW.kind,NEW.vehicle_id,NEW.subject_type,NEW.subject_id,NEW.source_observation_id,NEW.extraction_method,
      NEW.property_id,NEW.source_url,NEW.source_identifier,NEW.raw_source_ref,NEW.observed_at,NEW.ingested_at,NEW.structured_data,NEW.content_text,NEW.content_hash)
      IS DISTINCT FROM ROW(OLD.source_id,OLD.kind,OLD.vehicle_id,OLD.subject_type,OLD.subject_id,OLD.source_observation_id,OLD.extraction_method,
      OLD.property_id,OLD.source_url,OLD.source_identifier,OLD.raw_source_ref,OLD.observed_at,OLD.ingested_at,OLD.structured_data,OLD.content_text,OLD.content_hash) THEN
      RAISE EXCEPTION 'BaT activity conversion requires protected retained report admission' USING ERRCODE='23514';
    END IF;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    IF OLD.source_observation_id IS NOT NULL AND
      ROW(NEW.id,NEW.source_observation_id,NEW.vehicle_id,NEW.kind,NEW.property_id,NEW.subject_type,NEW.subject_id,
        NEW.source_id,NEW.source_url,NEW.source_identifier,NEW.raw_source_ref,NEW.observed_at,NEW.ingested_at,
        NEW.extraction_method,NEW.confidence_score,NEW.structured_data,NEW.content_hash,NEW.content_text)
      IS DISTINCT FROM
      ROW(OLD.id,OLD.source_observation_id,OLD.vehicle_id,OLD.kind,OLD.property_id,OLD.subject_type,OLD.subject_id,
        OLD.source_id,OLD.source_url,OLD.source_identifier,OLD.raw_source_ref,OLD.observed_at,OLD.ingested_at,
        OLD.extraction_method,OLD.confidence_score,OLD.structured_data,OLD.content_hash,OLD.content_text) THEN
      RAISE EXCEPTION 'retained property source tuple is immutable' USING ERRCODE='23514';
    END IF;
    IF OLD.source_observation_id IS NOT DISTINCT FROM NEW.source_observation_id THEN RETURN NEW; END IF;
    RAISE EXCEPTION 'retained source links are assigned only on insert' USING ERRCODE='23514';
  END IF;
  IF NEW.source_observation_id IS NULL THEN
    IF NEW.extraction_method IN ('retained_listing_property_projection_v1','retained_listing_reported_work_v1') THEN
      RAISE EXCEPTION 'retained projection requires typed source' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  -- image_property_projection_source_key_v1: a cached image property projection names its source reading
  IF NEW.extraction_method='cached_byok_property_projection_v1' OR NEW.structured_data->>'analysis_kind'='image_property_projection' THEN
    SELECT * INTO p FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE;
    IF NOT FOUND OR p.is_superseded IS TRUE OR p.vehicle_id IS DISTINCT FROM NEW.vehicle_id
      OR p.kind::text IS DISTINCT FROM 'condition' OR NEW.kind::text IS DISTINCT FROM 'condition'
      OR p.structured_data->>'analysis_kind' IS DISTINCT FROM 'image_deep_byok'
      OR NEW.extraction_method IS DISTINCT FROM 'cached_byok_property_projection_v1'
      OR NEW.structured_data->>'analysis_kind' IS DISTINCT FROM 'image_property_projection'
      OR NEW.structured_data->>'source_observation_id' IS DISTINCT FROM p.id::text
      OR NEW.raw_source_ref IS DISTINCT FROM 'vehicle_observations:'||p.id::text
      OR NEW.structured_data->>'image_id' IS DISTINCT FROM p.structured_data->>'image_id'
      OR coalesce(NEW.structured_data->>'property_key','') NOT IN ('image_visible_rust_severity','image_visible_paint_stage','image_visible_assembly_state')
      OR NOT EXISTS (SELECT 1 FROM public.observation_properties r WHERE r.id=NEW.property_id
        AND r.property_key=NEW.structured_data->>'property_key')
      OR jsonb_typeof(NEW.structured_data->(NEW.structured_data->>'property_key')) IS DISTINCT FROM 'string'
      OR NEW.structured_data->(NEW.structured_data->>'property_key') IS DISTINCT FROM
        p.structured_data->'state_observations'->(CASE NEW.structured_data->>'property_key'
          WHEN 'image_visible_rust_severity' THEN 'rust_severity'
          WHEN 'image_visible_paint_stage' THEN 'paint_state' ELSE 'completeness' END) THEN
      RAISE EXCEPTION 'image property projection must name its current source reading' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.extraction_method='retained_listing_reported_work_v1' OR NEW.structured_data->>'analysis_kind'='retained_reported_work' THEN
    SELECT * INTO p FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE;
    IF NOT FOUND OR NOT public.retained_reported_work_matches(p,NEW) THEN
      RAISE EXCEPTION 'Retained reported work must match exact public source assertion' USING ERRCODE='23514'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('retained_reported_work:'||NEW.vehicle_id::text||':'||NEW.source_url||':'||md5(NEW.structured_data->>'source_value'),0));
    IF EXISTS(SELECT 1 FROM public.vehicle_observations o JOIN public.vehicle_observations op ON op.id=o.source_observation_id
      WHERE o.vehicle_id=NEW.vehicle_id AND o.kind='activity' AND o.extraction_method='retained_listing_reported_work_v1'
        AND o.source_id=NEW.source_id AND o.source_url=NEW.source_url AND o.is_superseded IS FALSE AND o.id IS DISTINCT FROM NEW.id
        AND o.structured_data->>'source_value'=NEW.structured_data->>'source_value' AND public.retained_reported_work_matches(op,o)) THEN
      RAISE EXCEPTION 'Retained reported work already admitted for this listing sentence' USING ERRCODE='23514'; END IF;
    RETURN NEW;
  END IF;
  v_property_key := NEW.structured_data->>'property_key';
  IF v_property_key IN('year','make','model','vin') THEN
    SELECT * INTO p FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE;
    IF NOT FOUND OR NOT (public.retained_listing_identity_matches(p,NEW) OR public.retained_craigslist_year_matches(p,NEW) OR public.retained_description_year_matches(p,NEW) OR public.retained_description_identity_matches(p,NEW)) THEN
     RAISE EXCEPTION 'Retained identity must match exact source label' USING ERRCODE='23514';END IF;
    RETURN NEW;
  END IF;
  IF v_property_key='engine_family_label' THEN
    SELECT * INTO p FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE;
    IF NOT FOUND OR NOT public.retained_description_property_matches(p,NEW) THEN
      RAISE EXCEPTION 'retained engine family must match ratified property and exact native source witness' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  IF v_property_key='interior_color' THEN
    source_field := 'interior_color'; projection_mode := 'retained_listing_interior_color_v1';
  ELSIF v_property_key='exterior_color' THEN
    source_field := 'color'; projection_mode := 'retained_listing_exterior_color_v1';
  ELSIF v_property_key IN ('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') THEN
    source_field:=CASE v_property_key WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END;
    projection_mode:='retained_listing_'||v_property_key||'_v1';
  ELSIF v_property_key='mileage_miles' THEN
    source_field:='content_text';projection_mode:='retained_listing_mileage_miles_v1';
  ELSE
    RAISE EXCEPTION 'unsupported retained property' USING ERRCODE='23514';
  END IF;
  SELECT * INTO p FROM public.vehicle_observations WHERE id=NEW.source_observation_id FOR SHARE;
  IF FOUND AND p.source_id='d7dad87c-0dc3-4b98-a31a-edf511618f8c'::uuid THEN
   IF NOT public.retained_craigslist_odometer_matches(p,NEW) THEN RAISE EXCEPTION 'Craigslist odometer must match retained attribute' USING ERRCODE='23514';END IF;
   RETURN NEW;
  END IF;
  IF FOUND AND p.extraction_method='html_description_capture' THEN
   IF NOT public.retained_description_property_matches(p,NEW) THEN
    RAISE EXCEPTION 'retained description must match exact source witness' USING ERRCODE='23514'; END IF;
   RETURN NEW;
  END IF;
  IF NOT FOUND OR p.is_superseded IS DISTINCT FROM false
    OR p.property_id IS NOT NULL OR p.subject_type IS DISTINCT FROM 'vehicle' OR p.subject_id IS NOT NULL
    OR NOT (((p.kind='listing' OR (p.kind='sale_result' AND p.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND public.observation_is_public(p.kind,p.structured_data))) AND p.extraction_method='html_match' AND p.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$') OR public.retained_native_listing_source(p))
    OR p.source_url IS NULL OR p.ingested_at IS NULL OR NOT isfinite(p.ingested_at)
    OR (p.observed_at IS NOT NULL AND NOT isfinite(p.observed_at))
    OR p.confidence_score IS NULL OR p.confidence_score < 0.6 OR p.confidence_score > 1
    OR jsonb_typeof(p.structured_data->source_field) IS DISTINCT FROM 'string'
    OR nullif(btrim(p.structured_data->>source_field),'') IS NULL
    OR length(p.structured_data->>source_field)>500
    OR btrim(p.structured_data->>source_field) ~* '^(unknown|n/a|unspecified)$'
    OR NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id=p.vehicle_id AND v.is_public IS TRUE
      AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item')
    OR NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id=p.source_id AND (s.slug='bat' OR public.retained_native_listing_source(p))) THEN
    RAISE EXCEPTION 'ineligible retained listing source' USING ERRCODE='23514';
  END IF;
  IF NEW.vehicle_id IS DISTINCT FROM p.vehicle_id OR NEW.source_id IS DISTINCT FROM p.source_id
    OR NEW.source_url IS DISTINCT FROM p.source_url OR NEW.kind::text IS DISTINCT FROM 'specification'
    OR NEW.subject_type IS DISTINCT FROM 'vehicle' OR NEW.subject_id IS NOT NULL
    OR NEW.observed_at IS DISTINCT FROM p.ingested_at
    OR NEW.extraction_method IS DISTINCT FROM 'retained_listing_property_projection_v1'
    OR NEW.source_identifier IS DISTINCT FROM projection_mode||':'||p.id::text
    OR NEW.raw_source_ref IS DISTINCT FROM 'vehicle_observations:'||p.id::text
    OR NEW.confidence_score IS NULL OR NEW.confidence_score<0 OR NEW.confidence_score>0.6
    OR NEW.structured_data->v_property_key IS DISTINCT FROM
      (CASE WHEN v_property_key IN ('interior_color','exterior_color') THEN p.structured_data->source_field
       ELSE public.retained_powertrain_value(v_property_key,p.structured_data->source_field) END)
    OR (v_property_key IN ('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') AND
      (public.retained_powertrain_value(v_property_key,p.structured_data->source_field) IS NULL
       OR NEW.structured_data->'source_value' IS DISTINCT FROM p.structured_data->source_field
       OR NEW.structured_data->>'normalization_version' IS DISTINCT FROM 'retained_powertrain_v1'
       OR NEW.structured_data->>'factory_configuration_status' IS DISTINCT FROM 'unknown'
       OR NEW.structured_data->>'current_configuration_status' IS DISTINCT FROM 'unknown'
       OR NEW.structured_data->'independent_source' IS DISTINCT FROM 'false'::jsonb))
    OR NEW.structured_data->>'source_observation_id' IS DISTINCT FROM p.id::text
    OR NEW.structured_data->>'claim_role' IS DISTINCT FROM 'listing_claim'
    OR NEW.structured_data->>'observed_at_basis' IS DISTINCT FROM 'source_testimony_recorded_at'
    OR NEW.structured_data->>'source_field' IS DISTINCT FROM source_field
    OR NEW.structured_data->>'property_key' IS DISTINCT FROM v_property_key
    OR NEW.structured_data->>'projection_version' IS DISTINCT FROM projection_mode
    OR NEW.structured_data->>'analysis_kind' IS DISTINCT FROM 'retained_listing_property_projection'
    OR (NEW.structured_data->>'source_recorded_at')::timestamptz IS DISTINCT FROM p.ingested_at
    OR (NEW.structured_data->>'source_observed_at')::timestamptz IS DISTINCT FROM p.observed_at
    OR NEW.structured_data->'source_confidence_score' IS DISTINCT FROM to_jsonb(p.confidence_score)
    OR NEW.structured_data->>'source_extraction_method' IS DISTINCT FROM p.extraction_method
    OR NOT EXISTS (SELECT 1 FROM public.observation_properties r WHERE r.id=NEW.property_id
      AND r.property_key=v_property_key AND r.namespace='core' AND r.deprecated_at IS NULL
      AND 'specification'=ANY(r.applies_to_kinds)) THEN
    RAISE EXCEPTION 'retained property must match exact source tuple' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.merge_carry_children(p_primary uuid, p_dup uuid, p_fill_owner boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  spec record;
  v_hit_tbls text[];
  v_ids uuid[];
  v_collide text;
  v_carry jsonb := '{}'::jsonb;
  v_errors jsonb := '{}'::jsonb;
  v_filled jsonb := '{}'::jsonb;
  dup record;
  sur record;
BEGIN
  IF p_primary IS NULL OR p_dup IS NULL OR p_primary = p_dup THEN RETURN '{}'::jsonb; END IF;

  -- Wave 25 (2026-12-22): Single static cached existence probe replaces 16 per-call dynamic
  -- EXECUTE queries (saves ~160 dynamic parses/plans per fold_ebay_relists batch).
  SELECT array_remove(ARRAY[
    CASE WHEN EXISTS (SELECT 1 FROM public.work_sessions WHERE vehicle_id = p_dup) THEN 'work_sessions' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.receipts WHERE vehicle_id = p_dup) THEN 'receipts' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.deal_jackets WHERE vehicle_id = p_dup) THEN 'deal_jackets' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.journal_entries WHERE vehicle_id = p_dup) THEN 'journal_entries' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.qb_transactions WHERE vehicle_id = p_dup) THEN 'qb_transactions' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.work_orders WHERE vehicle_id = p_dup) THEN 'work_orders' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_user_permissions WHERE vehicle_id = p_dup) THEN 'vehicle_user_permissions' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_contributors WHERE vehicle_id = p_dup) THEN 'vehicle_contributors' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.user_vehicle_links WHERE vehicle_id = p_dup) THEN 'user_vehicle_links' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_user_relationships WHERE vehicle_id = p_dup) THEN 'vehicle_user_relationships' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.organization_vehicles WHERE vehicle_id = p_dup) THEN 'organization_vehicles' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.image_sets WHERE vehicle_id = p_dup) THEN 'image_sets' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_resolver_aliases WHERE vehicle_id = p_dup) THEN 'vehicle_resolver_aliases' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_listings WHERE vehicle_id = p_dup) THEN 'vehicle_listings' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_builder_attribution WHERE vehicle_id = p_dup) THEN 'vehicle_builder_attribution' END,
    CASE WHEN EXISTS (SELECT 1 FROM public.vehicle_field_sources WHERE vehicle_id = p_dup) THEN 'vehicle_field_sources' END
  ], NULL) INTO v_hit_tbls;

  IF cardinality(v_hit_tbls) > 0 THEN
    FOR spec IN SELECT * FROM (VALUES
        ('work_sessions', ARRAY['start_time']),
        ('receipts', ARRAY[]::text[]),
        ('deal_jackets', ARRAY[]::text[]),
        ('journal_entries', ARRAY[]::text[]),
        ('qb_transactions', ARRAY[]::text[]),
        ('work_orders', ARRAY[]::text[]),
        ('vehicle_user_permissions', ARRAY['user_id']),
        ('vehicle_contributors', ARRAY['user_id', 'role']),
        ('user_vehicle_links', ARRAY['user_id', 'link_type']),
        ('vehicle_user_relationships', ARRAY['user_id', 'role']),
        ('organization_vehicles', ARRAY['organization_id', 'relationship_type']),
        ('image_sets', ARRAY[]::text[]),
        ('vehicle_resolver_aliases', ARRAY['alias', 'alias_type']),
        ('vehicle_listings', ARRAY[]::text[]),
        ('vehicle_builder_attribution', ARRAY['organization_id']),
        ('vehicle_field_sources', ARRAY['field_name'])
      ) AS t(tbl, keys)
      WHERE t.tbl = ANY(v_hit_tbls)
    LOOP
      v_collide := '';
      IF cardinality(spec.keys) > 0 THEN
        v_collide := format(' AND NOT EXISTS (SELECT 1 FROM public.%I p WHERE p.vehicle_id = $1 AND %s)', spec.tbl,
          (SELECT string_agg(format('p.%1$I IS NOT DISTINCT FROM d.%1$I', k), ' AND ') FROM unnest(spec.keys) k));
      ELSIF spec.tbl = 'vehicle_listings' THEN
        -- one active and one draft listing per vehicle (partial unique indexes)
        v_collide := ' AND NOT (d.status IN (''active'', ''draft'') AND EXISTS (SELECT 1 FROM public.vehicle_listings p WHERE p.vehicle_id = $1 AND p.status = d.status))';
      END IF;
      BEGIN
        EXECUTE format('WITH m AS (UPDATE public.%I d SET vehicle_id = $1 WHERE d.vehicle_id = $2%s RETURNING d.id) SELECT coalesce(array_agg(id), ''{}''::uuid[]) FROM m',
                       spec.tbl, v_collide) INTO v_ids USING p_primary, p_dup;
        IF cardinality(v_ids) > 0 THEN v_carry := v_carry || jsonb_build_object(spec.tbl, to_jsonb(v_ids)); END IF;
      EXCEPTION WHEN OTHERS THEN
        v_errors := v_errors || jsonb_build_object(spec.tbl, left(SQLERRM, 160));
      END;
    END LOOP;
  END IF;

  -- Rows that name the vehicle only through their scope.
  BEGIN
    WITH m AS (UPDATE public.receipts r SET scope_id = p_primary::text WHERE r.scope_type = 'vehicle' AND r.scope_id = p_dup::text RETURNING r.id)
    SELECT array_agg(id) INTO v_ids FROM m;
    IF v_ids IS NOT NULL THEN v_carry := v_carry || jsonb_build_object('receipts_scope', to_jsonb(v_ids)); END IF;
  EXCEPTION WHEN OTHERS THEN
    v_errors := v_errors || jsonb_build_object('receipts_scope', left(SQLERRM, 160));
  END;
  BEGIN
    WITH m AS (UPDATE public.payment_events e SET scope_id = p_primary WHERE e.scope_type = 'vehicle' AND e.scope_id = p_dup RETURNING e.id)
    SELECT array_agg(id) INTO v_ids FROM m;
    IF v_ids IS NOT NULL THEN v_carry := v_carry || jsonb_build_object('payment_events_scope', to_jsonb(v_ids)); END IF;
  EXCEPTION WHEN OTHERS THEN
    v_errors := v_errors || jsonb_build_object('payment_events_scope', left(SQLERRM, 160));
  END;

  -- The owner link: an owner column the survivor lacks comes from the duplicate (a conflict never reaches here: the callers refuse it).
  -- vehicles.user_id is generated from uploaded_by, so filling uploaded_by fills it.
  IF p_fill_owner THEN
    BEGIN
      SELECT owner_id, uploaded_by INTO dup FROM public.vehicles WHERE id = p_dup;
      SELECT owner_id, uploaded_by INTO sur FROM public.vehicles WHERE id = p_primary;
      IF FOUND THEN
        IF sur.owner_id IS NULL AND dup.owner_id IS NOT NULL THEN v_filled := v_filled || jsonb_build_object('owner_id', dup.owner_id); END IF;
        IF sur.uploaded_by IS NULL AND dup.uploaded_by IS NOT NULL THEN v_filled := v_filled || jsonb_build_object('uploaded_by', dup.uploaded_by); END IF;
        IF v_filled <> '{}'::jsonb THEN
          UPDATE public.vehicles v
             SET owner_id = COALESCE(v.owner_id, dup.owner_id), uploaded_by = COALESCE(v.uploaded_by, dup.uploaded_by)
           WHERE v.id = p_primary;
        END IF;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      v_filled := '{}'::jsonb;
      v_errors := v_errors || jsonb_build_object('owner_columns', left(SQLERRM, 160));
    END;
  END IF;

  RETURN (CASE WHEN v_carry = '{}'::jsonb THEN '{}'::jsonb ELSE jsonb_build_object('carried', v_carry) END)
      || (CASE WHEN v_filled = '{}'::jsonb THEN '{}'::jsonb ELSE jsonb_build_object('owner_filled', v_filled) END)
      || (CASE WHEN v_errors = '{}'::jsonb THEN '{}'::jsonb ELSE jsonb_build_object('errors', v_errors) END);
END;
$function$;

CREATE OR REPLACE FUNCTION public.merge_into_primary(primary_id uuid, dup_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_dup_status TEXT;
  v_proposal_id UUID;
  v_journal JSONB := '{}'::jsonb;
  v_ids UUID[];
  v_left UUID[];
  v_sup JSONB;
  n_images INT := 0; n_obs INT := 0; n_auction_events INT := 0; n_comments INT := 0; n_obs_disc INT := 0;
  n_vehicle_events INT := 0; n_timeline INT := 0; n_obs_superseded INT := 0;
  v_carry JSONB := '{}'::jsonb;
  v_prior_skip_img_cnt TEXT;
BEGIN
  -- Guard: skip if same ID or already merged
  IF primary_id = dup_id THEN
    RETURN jsonb_build_object('skipped', 'same_id');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles WHERE id = primary_id AND (status IS DISTINCT FROM 'merged')) THEN
    RETURN jsonb_build_object('skipped', 'primary_not_found');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicles WHERE id = dup_id AND (status IS DISTINCT FROM 'merged')) THEN
    RETURN jsonb_build_object('skipped', 'dup_already_merged');
  END IF;

  -- Gate 2 (2026-07-08): NEVER auto-merge an OWNED vehicle without owner-approval evidence. Owned is user_id, owner_id or uploaded_by
  -- set, or an active owner / co_owner permission (2026-10-20: 126 live vehicles were owned through owner_id alone and passed).
  IF EXISTS (SELECT 1 FROM vehicles WHERE id IN (primary_id, dup_id) AND (user_id IS NOT NULL OR owner_id IS NOT NULL OR uploaded_by IS NOT NULL))
     OR EXISTS (SELECT 1 FROM vehicle_user_permissions WHERE vehicle_id IN (primary_id, dup_id) AND is_active AND role IN ('owner', 'co_owner')) THEN
    IF NOT EXISTS (
      SELECT 1 FROM vehicle_merge_proposals
      WHERE ((primary_vehicle_id = primary_id AND duplicate_vehicle_id = dup_id)
          OR (primary_vehicle_id = dup_id AND duplicate_vehicle_id = primary_id))
        AND status = 'approved' AND reviewed_by IS NOT NULL
    ) THEN
      RETURN jsonb_build_object('skipped', 'owned_requires_approval', 'primary', primary_id, 'dup', dup_id);
    END IF;
  END IF;

  -- Two different owners are two vehicles' owners: never merged here either (an owner column set on both rows and different).
  IF EXISTS (
    SELECT 1 FROM vehicles p, vehicles d
     WHERE p.id = primary_id AND d.id = dup_id
       AND ((p.user_id IS NOT NULL AND d.user_id IS NOT NULL AND p.user_id <> d.user_id)
         OR (p.owner_id IS NOT NULL AND d.owner_id IS NOT NULL AND p.owner_id <> d.owner_id))
  ) THEN
    RETURN jsonb_build_object('skipped', 'owner_conflict', 'primary', primary_id, 'dup', dup_id);
  END IF;

  -- Two different VINs are two vehicles, whatever URL they share: never merged here (the rule merge_into_primary_batch
  -- already enforces; 49 single-pair merges since 2026-10-17 joined two 11+ character VINs and wait for unmerge review).
  IF EXISTS (
    SELECT 1 FROM vehicles p, vehicles d
     WHERE p.id = primary_id AND d.id = dup_id
       AND length(btrim(p.vin)) >= 11 AND length(btrim(d.vin)) >= 11
       AND upper(btrim(p.vin)) <> upper(btrim(d.vin))
  ) THEN
    RETURN jsonb_build_object('skipped', 'vin_conflict', 'primary', primary_id, 'dup', dup_id);
  END IF;

  SELECT status INTO v_dup_status FROM vehicles WHERE id = dup_id;

  SELECT id INTO v_proposal_id
  FROM vehicle_merge_proposals
  WHERE primary_vehicle_id = primary_id AND duplicate_vehicle_id = dup_id
  LIMIT 1;

  IF v_proposal_id IS NULL THEN
    INSERT INTO vehicle_merge_proposals (
      primary_vehicle_id, duplicate_vehicle_id,
      match_type, confidence_score, status, detected_by, detected_at
    ) VALUES (
      primary_id, dup_id,
      'exact_listing_url', 100, 'merged', 'dedup-worker', NOW()
    )
    ON CONFLICT (primary_vehicle_id, duplicate_vehicle_id) DO UPDATE
      SET status = 'merged', merged_at = NOW()
    RETURNING id INTO v_proposal_id;
  END IF;

  -- 1. vehicle_images. A photo whose (vehicle_id, file_hash) the primary already holds stays on the duplicate.
  SELECT array_agg(d.id) FILTER (WHERE NOT (d.file_hash IS NOT NULL AND COALESCE(d.is_superseded, false) = false AND EXISTS (
           SELECT 1 FROM vehicle_images p WHERE p.vehicle_id = primary_id AND p.file_hash = d.file_hash AND COALESCE(p.is_superseded, false) = false))),
         array_agg(d.id) FILTER (WHERE d.file_hash IS NOT NULL AND COALESCE(d.is_superseded, false) = false AND EXISTS (
           SELECT 1 FROM vehicle_images p WHERE p.vehicle_id = primary_id AND p.file_hash = d.file_hash AND COALESCE(p.is_superseded, false) = false))
    INTO v_ids, v_left
  FROM vehicle_images d WHERE d.vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('images_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'images_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb));
  v_prior_skip_img_cnt := COALESCE(current_setting('app.skip_image_count_trigger', true), '');
  PERFORM set_config('app.skip_image_count_trigger', '1', true);
  UPDATE vehicle_images SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_images = ROW_COUNT;
  PERFORM set_config('app.skip_image_count_trigger', v_prior_skip_img_cnt, true);

  -- 2. vehicle_observations: testimony. A duplicate observation that shares (source_id, source_identifier, kind) with one the
  --    primary holds is SUPERSEDED by it (and still moved); nothing is deleted.
  WITH hits AS (
    SELECT d.id,
           (SELECT p.id FROM vehicle_observations p
             WHERE p.vehicle_id = primary_id AND p.source_id = d.source_id
               AND p.source_identifier = d.source_identifier AND p.kind = d.kind
             ORDER BY p.observed_at DESC NULLS LAST, p.id LIMIT 1) AS by_id
    FROM vehicle_observations d
    WHERE d.vehicle_id = dup_id AND d.is_superseded IS NOT TRUE
  ), sup AS (
    UPDATE vehicle_observations o
       SET is_superseded = true, superseded_by = h.by_id, superseded_at = now()
      FROM hits h
     WHERE o.id = h.id AND h.by_id IS NOT NULL
    RETURNING o.id, h.by_id
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'by', by_id)), '[]'::jsonb), count(*) INTO v_sup, n_obs_superseded FROM sup;
  -- Protected rows stay on the duplicate, as in merge_into_primary_batch: guard_retained_vin_observation and
  --    validate_retained_listing_property_source refuse to move them (they are re-derived on the survivor).
  SELECT array_agg(id) FILTER (WHERE source_vin IS NULL
           AND source_vin_taxonomy_revision_id IS NULL
           AND extraction_method IS DISTINCT FROM 'protected_retained_vin_reference_v1'
           AND source_vehicle_event_id IS NULL
           AND source_observation_id IS NULL
           AND source_comment_id IS NULL
           AND source_snapshot_id IS NULL),
         array_agg(id) FILTER (WHERE NOT (source_vin IS NULL
           AND source_vin_taxonomy_revision_id IS NULL
           AND extraction_method IS DISTINCT FROM 'protected_retained_vin_reference_v1'
           AND source_vehicle_event_id IS NULL
           AND source_observation_id IS NULL
           AND source_comment_id IS NULL
           AND source_snapshot_id IS NULL))
    INTO v_ids, v_left
  FROM vehicle_observations WHERE vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('observations_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'observations_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb),
                                               'observations_superseded', v_sup);
  UPDATE vehicle_observations SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_obs = ROW_COUNT;

  -- 3. auction_events. An event whose (vehicle_id, source_url) the primary already holds stays on the duplicate.
  SELECT array_agg(d.id) FILTER (WHERE NOT (d.source_url IS NOT NULL AND EXISTS (SELECT 1 FROM auction_events p WHERE p.vehicle_id = primary_id AND p.source_url = d.source_url))),
         array_agg(d.id) FILTER (WHERE d.source_url IS NOT NULL AND EXISTS (SELECT 1 FROM auction_events p WHERE p.vehicle_id = primary_id AND p.source_url = d.source_url))
    INTO v_ids, v_left
  FROM auction_events d WHERE d.vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('events_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'events_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb));
  UPDATE auction_events SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_auction_events = ROW_COUNT;

  -- 4. auction_comments. auction_comments has no supersession columns and a unique (vehicle_id, content_hash): a comment whose
  --    content_hash the primary already holds is the same comment; it stays on the duplicate (kept, not deleted).
  SELECT array_agg(d.id) FILTER (WHERE NOT (d.content_hash IS NOT NULL AND EXISTS (SELECT 1 FROM auction_comments p WHERE p.vehicle_id = primary_id AND p.content_hash = d.content_hash))),
         array_agg(d.id) FILTER (WHERE d.content_hash IS NOT NULL AND EXISTS (SELECT 1 FROM auction_comments p WHERE p.vehicle_id = primary_id AND p.content_hash = d.content_hash))
    INTO v_ids, v_left
  FROM auction_comments d WHERE d.vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('comments_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'comments_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb));
  UPDATE auction_comments SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_comments = ROW_COUNT;

  -- 5. observation_discoveries: no unique key; move all.
  SELECT array_agg(id) INTO v_ids FROM observation_discoveries WHERE vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('obs_disc_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb));
  UPDATE observation_discoveries SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_obs_disc = ROW_COUNT;

  -- 6. vehicle_events (listing episodes). An episode whose listing key the primary already holds stays on the duplicate.
  SELECT array_agg(d.id) FILTER (WHERE NOT (
           (d.source_listing_id IS NOT NULL AND EXISTS (SELECT 1 FROM vehicle_events p WHERE p.vehicle_id = primary_id AND p.source_platform = d.source_platform AND p.source_listing_id = d.source_listing_id))
        OR (d.source_listing_id IS NULL AND d.source_url IS NOT NULL AND EXISTS (SELECT 1 FROM vehicle_events p WHERE p.vehicle_id = primary_id AND p.source_platform = d.source_platform AND p.source_url = d.source_url AND p.source_listing_id IS NULL)))),
         array_agg(d.id) FILTER (WHERE
           (d.source_listing_id IS NOT NULL AND EXISTS (SELECT 1 FROM vehicle_events p WHERE p.vehicle_id = primary_id AND p.source_platform = d.source_platform AND p.source_listing_id = d.source_listing_id))
        OR (d.source_listing_id IS NULL AND d.source_url IS NOT NULL AND EXISTS (SELECT 1 FROM vehicle_events p WHERE p.vehicle_id = primary_id AND p.source_platform = d.source_platform AND p.source_url = d.source_url AND p.source_listing_id IS NULL)))
    INTO v_ids, v_left
  FROM vehicle_events d WHERE d.vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('vehicle_events_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'vehicle_events_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb));
  UPDATE vehicle_events SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_vehicle_events = ROW_COUNT;

  -- 7. timeline_events. A photo-session day the primary already has (idx_timeline_events_one_photo_session_per_day) stays.
  SELECT array_agg(d.id) FILTER (WHERE NOT (d.event_type IN ('photo_session', 'batch_image_upload') AND EXISTS (
           SELECT 1 FROM timeline_events p WHERE p.vehicle_id = primary_id AND p.event_type IN ('photo_session', 'batch_image_upload')
             AND p.event_date IS NOT DISTINCT FROM d.event_date AND COALESCE(p.user_id::text, 'system') = COALESCE(d.user_id::text, 'system')))),
         array_agg(d.id) FILTER (WHERE d.event_type IN ('photo_session', 'batch_image_upload') AND EXISTS (
           SELECT 1 FROM timeline_events p WHERE p.vehicle_id = primary_id AND p.event_type IN ('photo_session', 'batch_image_upload')
             AND p.event_date IS NOT DISTINCT FROM d.event_date AND COALESCE(p.user_id::text, 'system') = COALESCE(d.user_id::text, 'system')))
    INTO v_ids, v_left
  FROM timeline_events d WHERE d.vehicle_id = dup_id;
  v_journal := v_journal || jsonb_build_object('timeline_moved_ids', COALESCE(to_jsonb(v_ids), '[]'::jsonb),
                                               'timeline_left_ids', COALESCE(to_jsonb(v_left), '[]'::jsonb));
  UPDATE timeline_events SET vehicle_id = primary_id, merged_from_vehicle_id = dup_id WHERE id = ANY (COALESCE(v_ids, '{}'));
  GET DIAGNOSTICS n_timeline = ROW_COUNT;

  -- 7b. Records about the car or its people follow the merge (work sessions, receipts and jackets, journals, permissions and links,
  --     organization links, albums, aliases, listings), and the owner link fills an unowned survivor. Collisions stay on the duplicate;
  --     a table whose carry fails is recorded and skipped, never failing the merge. Journaled for unmerge_vehicle.
  v_carry := public.merge_carry_children(primary_id, dup_id);
  v_journal := v_journal || jsonb_build_object('carry', v_carry);

  -- 8. bat_listings, comment_discoveries, description_discoveries: unique per vehicle and not stamped, so they are neither moved nor
  --    deleted: they stay on the soft-deleted duplicate (.claude/rules/db-safety.md lists them as testimony; the old merge archived
  --    then deleted them). Counts go in the journal.
  v_journal := v_journal || jsonb_build_object(
    'bat_left_count', (SELECT count(*) FROM bat_listings WHERE vehicle_id = dup_id),
    'comment_disc_left_count', (SELECT count(*) FROM comment_discoveries WHERE vehicle_id = dup_id),
    'desc_disc_left_count', (SELECT count(*) FROM description_discoveries WHERE vehicle_id = dup_id));

  -- 11. Soft-delete the duplicate; its photos are on the primary now (or stayed by file_hash, counted as duplicates).
  UPDATE vehicles SET merged_into_vehicle_id = primary_id, status = 'merged', deleted_at = NOW(),
         image_count = (SELECT count(*) FROM vehicle_images i WHERE i.vehicle_id = dup_id AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE)
   WHERE id = dup_id;

  -- 12. image_count on the primary, only when a photo moved (the row trigger recounts the new vehicle only).
  IF n_images > 0 THEN
    UPDATE vehicles v
       SET image_count = (SELECT count(*) FROM vehicle_images i WHERE i.vehicle_id = v.id AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE)
     WHERE v.id = primary_id;
  END IF;

  -- 13. Journal.
  UPDATE vehicle_merge_proposals
     SET status = 'merged', merged_at = NOW(), merge_journal = v_journal, pre_merge_dup_status = v_dup_status
   WHERE id = v_proposal_id;

  RETURN jsonb_build_object(
    'proposal_id', v_proposal_id,
    'images_moved', n_images,
    'observations_moved', n_obs,
    'observations_superseded', n_obs_superseded,
    'events_moved', n_auction_events,
    'comments_moved', n_comments,
    'obs_disc_moved', n_obs_disc,
    'vehicle_events_moved', n_vehicle_events,
    'timeline_events_moved', n_timeline,
    'carry', v_carry,
    'bat_left', (v_journal->>'bat_left_count')::int,
    'comment_disc_left', (v_journal->>'comment_disc_left_count')::int,
    'desc_disc_left', (v_journal->>'desc_disc_left_count')::int
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.unmerge_vehicle(p_proposal_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_filled_columns CONSTANT text[] := ARRAY['listing_url', 'discovery_url', 'primary_image_url', 'sale_date', 'color', 'interior_color',
    'transmission', 'description', 'vin', 'year', 'make', 'model', 'trim', 'series', 'generation', 'body_style', 'engine_size',
    'engine_type', 'drivetrain', 'fuel_type'];
  v_proposal RECORD;
  v_journal JSONB;
  v_primary_id UUID;
  v_dup_id UUID;
  v_images_returned INT := 0; v_comments_returned INT := 0; v_observations_returned INT := 0; v_events_returned INT := 0;
  v_obs_disc_returned INT := 0; v_vehicle_events_returned INT := 0; v_timeline_returned INT := 0;
  v_unsuperseded INT := 0; v_archived_restored INT := 0; v_mp_rows INT := 0; v_n INT;
  v_key TEXT; v_val JSONB; v_reverted JSONB := '{}'::jsonb; v_dup_listing TEXT; v_parked TEXT;
  v_row RECORD;
  v_carry_returned JSONB := '{}'::jsonb; v_ids UUID[]; v_table TEXT; v_col TEXT; v_owner_val JSONB;
  c_carry_tables CONSTANT text[] := ARRAY['work_sessions', 'receipts', 'deal_jackets', 'journal_entries', 'qb_transactions', 'work_orders',
    'vehicle_user_permissions', 'vehicle_contributors', 'user_vehicle_links', 'vehicle_user_relationships', 'organization_vehicles',
    'image_sets', 'vehicle_resolver_aliases', 'vehicle_listings', 'vehicle_builder_attribution', 'vehicle_field_sources'];
BEGIN
  IF coalesce(auth.role(), '') IN ('authenticated', 'anon') THEN
    IF auth.uid() IS NULL OR NOT (public.is_admin_or_moderator() OR EXISTS (SELECT 1 FROM public.vehicle_merge_proposals mp WHERE mp.id = p_proposal_id AND public.user_can_edit_vehicle(mp.primary_vehicle_id, auth.uid()))) THEN
      RAISE EXCEPTION 'unmerge_vehicle: only an editor of the primary vehicle (or an admin) can unmerge' USING ERRCODE = '42501';
    END IF;
  END IF;

  SELECT * INTO v_proposal FROM vehicle_merge_proposals WHERE id = p_proposal_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('error', 'proposal_not_found'); END IF;
  IF v_proposal.status <> 'merged' THEN RETURN jsonb_build_object('error', 'not_merged', 'current_status', v_proposal.status); END IF;

  v_primary_id := v_proposal.primary_vehicle_id;
  v_dup_id := v_proposal.duplicate_vehicle_id;
  v_journal := v_proposal.merge_journal;

  -- A merge_into_primary_batch merge from 2026-10-17 on that predates its journal archived nothing and stamped every row it moved;
  -- its supersessions are the moved observations it superseded in its own transaction (superseded_at = merged_at).
  IF v_journal IS NULL AND v_proposal.detected_by = 'dedup-worker' AND v_proposal.match_type = 'exact_listing_url'
     AND v_proposal.merged_at >= '2026-10-17 00:00:00+00'
     AND NOT EXISTS (SELECT 1 FROM merge_deleted_rows WHERE proposal_id = p_proposal_id) THEN
    SELECT jsonb_build_object('method', 'merge_into_primary_batch', 'derived_at_unmerge', true,
             'observations_superseded', COALESCE(jsonb_agg(jsonb_build_object('id', o.id, 'by', o.superseded_by)), '[]'::jsonb))
      INTO v_journal
      FROM vehicle_observations o
     WHERE o.vehicle_id = v_primary_id AND o.merged_from_vehicle_id = v_dup_id
       AND o.is_superseded AND o.superseded_at = v_proposal.merged_at;
  END IF;
  IF v_journal IS NULL THEN
    RETURN jsonb_build_object('error', 'no_journal', 'message', 'This merge predates the journal system and cannot be automatically reversed.');
  END IF;

  -- The restored duplicate takes its VIN back: refuse while the primary holds that VIN by its own record (not by this merge).
  IF EXISTS (SELECT 1 FROM vehicles p, vehicles d
              WHERE p.id = v_primary_id AND d.id = v_dup_id
                AND nullif(upper(btrim(p.vin)), '') = upper(btrim(d.vin))
                AND to_jsonb(p.vin) IS DISTINCT FROM v_journal -> 'survivor_filled' -> 'vin') THEN
    RETURN jsonb_build_object('error', 'vin_shared', 'message', 'The primary holds the duplicate''s VIN; correct one of the VINs before unmerging.');
  END IF;

  -- 1. Rows that carry this merge's stamp go back. Post-merge additions have no stamp and stay on the primary.
  UPDATE vehicle_images SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_images_returned = ROW_COUNT;

  UPDATE vehicle_observations SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;

  -- 1b. Clear exactly the supersessions this merge recorded (still pointing at the row the merge chose).
  UPDATE vehicle_observations o
     SET is_superseded = false, superseded_by = NULL, superseded_at = NULL
    FROM jsonb_to_recordset(COALESCE(v_journal->'observations_superseded', '[]'::jsonb)) AS j(id uuid, by uuid)
   WHERE o.id = j.id AND o.superseded_by = j.by;
  GET DIAGNOSTICS v_unsuperseded = ROW_COUNT;

  UPDATE auction_events SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_events_returned = ROW_COUNT;

  UPDATE auction_comments SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_comments_returned = ROW_COUNT;

  UPDATE observation_discoveries SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_obs_disc_returned = ROW_COUNT;

  UPDATE vehicle_events SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_vehicle_events_returned = ROW_COUNT;

  UPDATE timeline_events SET vehicle_id = v_dup_id, merged_from_vehicle_id = NULL WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_timeline_returned = ROW_COUNT;

  -- 1c. Records the merge carried (merge_carry_children) go back by the ids it journaled, while they still sit on the primary; the owner
  --     columns it filled are cleared while they still hold the filled value. Rows added after the merge are not in the journal and stay.
  FOR v_table, v_val IN SELECT key, value FROM jsonb_each(COALESCE(v_journal -> 'carry' -> 'carried', '{}'::jsonb)) LOOP
    SELECT COALESCE(array_agg(x::uuid), '{}') INTO v_ids FROM jsonb_array_elements_text(v_val) x;
    IF v_table = 'receipts_scope' THEN
      UPDATE receipts SET scope_id = v_dup_id::text WHERE id = ANY (v_ids) AND scope_type = 'vehicle' AND scope_id = v_primary_id::text;
    ELSIF v_table = 'payment_events_scope' THEN
      UPDATE payment_events SET scope_id = v_dup_id WHERE id = ANY (v_ids) AND scope_type = 'vehicle' AND scope_id = v_primary_id;
    ELSIF v_table = ANY (c_carry_tables) AND to_regclass(format('public.%I', v_table)) IS NOT NULL THEN
      EXECUTE format('UPDATE public.%I SET vehicle_id = $1 WHERE id = ANY ($2) AND vehicle_id = $3', v_table) USING v_dup_id, v_ids, v_primary_id;
    ELSE
      CONTINUE;
    END IF;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_carry_returned := v_carry_returned || jsonb_build_object(v_table, v_n);
  END LOOP;
  FOR v_col, v_owner_val IN SELECT key, value FROM jsonb_each(COALESCE(v_journal -> 'carry' -> 'owner_filled', '{}'::jsonb)) LOOP
    CONTINUE WHEN v_col NOT IN ('owner_id', 'uploaded_by');
    EXECUTE format('UPDATE vehicles SET %1$I = NULL WHERE id = $1 AND to_jsonb(%1$I) = $2', v_col) USING v_primary_id, v_owner_val;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 1 THEN v_carry_returned := v_carry_returned || jsonb_build_object('owner_' || v_col, true); END IF;
  END LOOP;

  -- 2. Archived rows: derived tables from this merge, and observations/comments archived by merges that predate this migration.
  FOR v_row IN SELECT * FROM merge_deleted_rows WHERE proposal_id = p_proposal_id AND restored_at IS NULL ORDER BY source_table LOOP
    BEGIN
      CASE v_row.source_table
        WHEN 'vehicle_observations' THEN
          INSERT INTO vehicle_observations SELECT * FROM jsonb_populate_record(NULL::vehicle_observations, v_row.row_data) ON CONFLICT DO NOTHING;
        WHEN 'auction_comments' THEN
          INSERT INTO auction_comments SELECT * FROM jsonb_populate_record(NULL::auction_comments, v_row.row_data) ON CONFLICT DO NOTHING;
        WHEN 'bat_listings' THEN
          INSERT INTO bat_listings SELECT * FROM jsonb_populate_record(NULL::bat_listings, v_row.row_data) ON CONFLICT DO NOTHING;
        WHEN 'comment_discoveries' THEN
          INSERT INTO comment_discoveries SELECT * FROM jsonb_populate_record(NULL::comment_discoveries, v_row.row_data) ON CONFLICT DO NOTHING;
        WHEN 'description_discoveries' THEN
          INSERT INTO description_discoveries SELECT * FROM jsonb_populate_record(NULL::description_discoveries, v_row.row_data) ON CONFLICT DO NOTHING;
        ELSE
          NULL;
      END CASE;
      UPDATE merge_deleted_rows SET restored_at = NOW() WHERE id = v_row.id;
      v_archived_restored := v_archived_restored + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'Failed to restore archived row % from %: %', v_row.row_id, v_row.source_table, SQLERRM;
    END;
  END LOOP;

  -- 2b. Survivor columns the merge filled from the duplicate, while they still hold the filled value.
  FOR v_key, v_val IN SELECT key, value FROM jsonb_each(COALESCE(v_journal -> 'survivor_filled', '{}'::jsonb)) LOOP
    CONTINUE WHEN NOT (v_key = ANY (c_filled_columns));
    EXECUTE format('UPDATE vehicles SET %1$I = NULL WHERE id = $1 AND to_jsonb(%1$I) = $2', v_key) USING v_primary_id, v_val;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 1 THEN v_reverted := v_reverted || jsonb_build_object(v_key, v_val); END IF;
  END LOOP;

  -- 2c. A live vehicle holding the duplicate's listing_url keeps it; the duplicate's copy is parked in the journal.
  SELECT listing_url INTO v_dup_listing FROM vehicles WHERE id = v_dup_id;
  IF nullif(v_dup_listing, '') IS NOT NULL
     AND EXISTS (SELECT 1 FROM vehicles WHERE listing_url = v_dup_listing AND deleted_at IS NULL AND id <> v_dup_id) THEN
    UPDATE vehicles SET listing_url = NULL WHERE id = v_dup_id;
    v_parked := v_dup_listing;
  END IF;

  -- 3. Restore the duplicate.
  UPDATE vehicles SET status = COALESCE(v_proposal.pre_merge_dup_status, 'active'), merged_into_vehicle_id = NULL, deleted_at = NULL WHERE id = v_dup_id;

  -- 4. image_count on both vehicles.
  UPDATE vehicles v
     SET image_count = (SELECT count(*) FROM vehicle_images i WHERE i.vehicle_id = v.id AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE)
   WHERE v.id IN (v_primary_id, v_dup_id);

  -- 5. Proposal status (with what the unmerge changed), and the merge_proposals row that was executed for this pair.
  UPDATE vehicle_merge_proposals
     SET status = 'unmerged', unmerged_at = NOW(), unmerged_by = auth.uid(),
         merge_journal = v_journal || jsonb_build_object('unmerge', jsonb_build_object(
           'at', NOW(), 'reason', p_reason, 'survivor_reverted', v_reverted, 'dup_listing_url_parked', v_parked, 'carry_returned', v_carry_returned))
   WHERE id = p_proposal_id;

  UPDATE merge_proposals mp
     SET status = 'unmerged',
         evidence = COALESCE(mp.evidence, '{}'::jsonb) || jsonb_build_object('unmerge', jsonb_build_object(
           'at', NOW(), 'reason', p_reason, 'vehicle_merge_proposal_id', p_proposal_id, 'by', auth.uid()))
   WHERE mp.status = 'executed'
     AND ((mp.vehicle_a_id = v_primary_id AND mp.vehicle_b_id = v_dup_id) OR (mp.vehicle_a_id = v_dup_id AND mp.vehicle_b_id = v_primary_id));
  GET DIAGNOSTICS v_mp_rows = ROW_COUNT;

  RETURN jsonb_build_object(
    'success', true,
    'dup_vehicle_id', v_dup_id,
    'primary_vehicle_id', v_primary_id,
    'images_returned', v_images_returned,
    'observations_returned', v_observations_returned,
    'observations_unsuperseded', v_unsuperseded,
    'events_returned', v_events_returned,
    'comments_returned', v_comments_returned,
    'obs_disc_returned', v_obs_disc_returned,
    'vehicle_events_returned', v_vehicle_events_returned,
    'timeline_events_returned', v_timeline_returned,
    'archived_restored', v_archived_restored,
    'merge_proposals_reopened', v_mp_rows,
    'survivor_reverted', v_reverted,
    'dup_listing_url_parked', v_parked,
    'carry_returned', v_carry_returned
  );
END;
$function$;

RESET check_function_bodies;
