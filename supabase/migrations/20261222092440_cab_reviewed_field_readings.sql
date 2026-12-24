-- Field evidence retirement removes a generated claim from the consensus
-- list. The original observation is also readable directly. Apply a cited
-- correction to that one field when presenting the source, after the same
-- admission and visibility checks. Preserve the observation ID and history.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.get_field_provenance(uuid,text)'::regprocedure;
  body text;
  def text;
  expected text;
  anchor constant text := $a$            order by o.confidence_score desc nulls last,o.observed_at desc nulls last,o.ingested_at desc,o.id)
        from readable_observation_rows o), '[]'::jsonb)$a$;
  term constant text := $t$            -- cab_reviewed_field_readings_v1. Keep the original record and clocks.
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
            order by o.confidence_score desc nulls last,o.observed_at desc nulls last,o.ingested_at desc,o.id)
        from readable_observation_rows o), '[]'::jsonb)$t$;
BEGIN
  SELECT p.prosrc,pg_get_functiondef(p.oid) INTO STRICT body,def FROM pg_proc p WHERE p.oid=target;
  -- The reviewed full reader and its base definition use this same
  -- observation projection. Preserve their distinct gates and plan settings.
  IF md5(body) IN ('ec6bcba93b576041eb85f8b642a48197',
                   '669f1156e47799d20ee85404f8bde4a0',
                   'ef5555757a8f922f6e7df97e54fb7bce') THEN RETURN; END IF;
  expected := CASE md5(body)
    WHEN 'd0bd1f623e9d41c10a85e148c16b6c25' THEN 'ec6bcba93b576041eb85f8b642a48197'
    WHEN '5481b1f10af6659386cf839ced9143f0' THEN '669f1156e47799d20ee85404f8bde4a0'
    WHEN 'b69fc9316a79e9c7c464fe2d70521e87' THEN 'ef5555757a8f922f6e7df97e54fb7bce' END;
  IF expected IS NULL OR length(body)-length(replace(body,anchor,''))<>length(anchor) THEN
    RAISE EXCEPTION 'Source reader changed. Review the report and visibility rules.';
  END IF;
  EXECUTE replace(def,anchor,term);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected field reader after reviewed listing patch';
  END IF;
END $patch$;

-- Retire only the mistaken field on the reviewed observations. The vehicles
-- already have the correct names. Their source testimony remains immutable.
CREATE OR REPLACE FUNCTION pg_temp.retire_cab_title_splits(manifest jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp AS $repair$
DECLARE
  r record;
  changed integer := 0;
  result jsonb;
  cite jsonb;
BEGIN
  IF (jsonb_typeof(manifest)='array' AND jsonb_array_length(manifest) BETWEEN 1 AND 10) IS NOT TRUE THEN
    RAISE EXCEPTION 'Expected the reviewed Cars and Bids title receipts';
  END IF;
  FOR r IN
    SELECT x.lot,x.ob,x.snap,x.sha,f.id AS claim,f.field_name,f.proposed_value,
           o.observed_at,p.fetched_at,o.source_url,v.listing_title,v.make,v.model
      FROM jsonb_to_recordset(manifest) x(lot text,car uuid,ob uuid,snap uuid,sha text,make_claim uuid,model_claim uuid)
      JOIN public.vehicles v ON v.id=x.car
      JOIN public.vehicle_observations o ON o.id=x.ob AND o.vehicle_id=v.id
      JOIN public.observation_sources s ON s.id=o.source_id AND s.slug='cars-and-bids'
      JOIN public.listing_page_snapshots p ON p.id=x.snap
      JOIN public.field_evidence f ON f.vehicle_id=v.id
         AND ((f.id=x.make_claim AND f.field_name='make') OR (f.id=x.model_claim AND f.field_name='model'))
     WHERE v.is_public AND v.status='active' AND v.listing_kind='vehicle'
       AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
       AND v.owner_id IS NULL AND v.user_id IS NULL AND v.uploaded_by IS NULL
       AND v.created_by_user_id IS NULL AND v.ownership_verified IS NOT TRUE
       AND NOT EXISTS (SELECT FROM public.vehicle_ownerships u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.ownership_verifications u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_user_permissions u WHERE u.vehicle_id=v.id)
       AND NOT EXISTS (SELECT FROM public.vehicle_documents u WHERE u.vehicle_id=v.id)
       AND o.source_url=v.listing_url AND o.source_identifier=x.lot
       AND o.source_url LIKE 'https://carsandbids.com/auctions/'||x.lot||'/%'
       AND o.kind='listing' AND o.extraction_method='dom_parse'
       AND o.is_superseded IS FALSE AND o.source_observation_id IS NULL
       AND o.observed_at=(o.extraction_metadata#>>'{raw,source_captured_at}')::timestamptz
       AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
       AND v.created_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
       AND f.source_type=s.slug AND f.extraction_context='dom_parse via observation-writer:1.0.0'
       AND f.status='pending' AND f.assigned_at IS NULL AND f.derived_from IS NULL
       AND coalesce(f.contradicting_signals,'[]'::jsonb)='[]'::jsonb
       AND f.extracted_at BETWEEN o.observed_at AND o.observed_at+interval '2 seconds'
       AND f.proposed_value = o.structured_data->>f.field_name
       AND f.proposed_value <> CASE f.field_name WHEN 'make' THEN v.make ELSE v.model END
       AND v.make LIKE '% %' AND nullif(btrim(v.model),'') IS NOT NULL
       AND v.listing_title=v.year::text||' '||v.make||' '||v.model
       AND v.listing_title=o.structured_data->>'title' AND v.year::text=o.structured_data->>'year'
       AND split_part(v.make,' ',1)=split_part(o.structured_data->>'make',' ',1)
       AND v.make||' '||v.model=split_part(v.make,' ',1)||' '||(o.structured_data->>'model')
       AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl' AND p.platform='carsandbids'
       AND p.listing_url IN (o.source_url,o.source_url||'/') AND p.html_sha256=x.sha
       AND encode(sha256(convert_to(p.html,'UTF8')),'hex')=x.sha
       AND strpos(p.html,o.source_url||'#"')>0
       AND strpos(p.html,'<h1>'||v.listing_title||'</h1>')>0
       AND regexp_count(p.html,'<h1[ >]',1,'i')=1 AND regexp_count(p.html,'<dt>Make</dt>')=1
       AND strpos(p.html,'<h1>')<strpos(p.html,'<div class="cnb-details-quick-facts">')
       AND substring(p.html FROM '<div class="cnb-details-quick-facts"><dl><dt>Make</dt><dd><a [^>]+>([^<>]+)</a></dd>')=v.make
       AND NOT EXISTS (SELECT FROM public.vehicle_observations alt
           WHERE alt.source_id=o.source_id AND alt.source_identifier=x.lot AND alt.kind='listing'
             AND alt.is_superseded IS FALSE AND alt.id<>o.id)
     ORDER BY f.id
     FOR UPDATE OF f FOR SHARE OF v,o,s,p
  LOOP
    cite := jsonb_build_object('type','listing_page_snapshot','ref',r.source_url,
       'reason','The native Make label and full title agree on a multiword manufacturer.',
       'basis','cab_title_make_boundary_v1','lot',r.lot,'snapshot_id',r.snap,'sha256',r.sha,
       'captured_at',r.fetched_at,'observed_at',r.observed_at,'listing_observation_id',r.ob,
       'field_evidence_id',r.claim,'field',r.field_name,'previous_value',r.proposed_value,
       'heading',r.listing_title,'reported_make',r.make,'reported_model',r.model);
    result := public.correct_field_evidence(ARRAY[r.claim],'rejected',cite,'agent');
    IF (result @> '{"ok":true,"changed":1,"already":0,"status":"rejected"}'::jsonb) IS NOT TRUE
       OR NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.id=r.claim AND f.status='rejected'
         AND f.proposed_value=r.proposed_value AND f.contradicting_signals#>'{-1,source}'=cite)
    THEN RAISE EXCEPTION 'Unexpected field retirement for %',r.lot; END IF;
    changed := changed+1;
  END LOOP;
  RETURN changed;
END $repair$;

WITH receipts(lot,car,ob,snap,sha,make_claim,model_claim) AS (VALUES
  ('rMWjk8po', '32a1e368-f53e-4012-b864-b598a3872bd4'::uuid, 'f23256d4-683e-426b-aa0c-e0ff39e3bd0d'::uuid,
   'd577c2f5-8ee4-4bef-a18e-5d1aff70ab3b'::uuid, '4b7804aaf802e8c87150d20643b45086cbb2349e4f8a38a3a535e570e2f5d701',
   'a37100fb-0a66-48de-90c6-1cae597b8922'::uuid, '64df56bd-5a14-4c34-a295-556e1a6d2d95'::uuid),
  ('KVV4WwNP', 'd1f32dd2-cfdc-45dd-b03e-3979a5efc9b3'::uuid, '6e73a68a-b08e-452e-b548-eabf8b7369ac'::uuid,
   '627dd07f-2cbf-42a4-b13f-b7e4b9aa65d7'::uuid, 'c7ad8e8dc4eae682c9e1470f6d1399509906099628c594c89e8215b77f95ffcc',
   NULL::uuid, '8aef1608-43c1-45e8-8a41-fa7e09a1707a'::uuid),
  ('9XjvxAPx', '9dc819dc-fd84-4227-8c42-50459cb16d9b'::uuid, 'b0f97a4b-c5cb-4d6a-80c4-33bb46e4a329'::uuid,
   '478de10d-2449-4341-9c4c-7d919629adb7'::uuid, '1e5200436da9daae5cc028add56b0f7a29a06002bf16bc92deb509f236f35ae8',
   NULL::uuid, '92c9ffc3-ae86-4f2e-a159-d3ad03b4c7a5'::uuid),
  ('3gnm0pxE', 'eee68d11-986b-46a1-9a47-0c18476cfdc7'::uuid, '3654c331-4867-47b2-ae43-94c8ef5c93db'::uuid,
   '46fe0dd4-2530-45fe-ab8c-d54573f96ef7'::uuid, 'c869a6e8b0946f15816dd16abdd8edbd4d75692f5fc6e9514ae504fe59b52c12',
   '4f8ceeb4-40ef-4f5e-a834-9279d4e29a7b'::uuid, 'e0350d26-f32c-45ac-a0fb-58210625c9b6'::uuid),
  ('rwNy0g4Z', '7d1f484b-f878-4d83-9e36-3366c7630f2c'::uuid, '078bc714-1b16-4c0a-b302-4958f7681fa9'::uuid,
   'aa73ecbe-1090-4597-89d7-09041ee50466'::uuid, '000439cacf9df57d0de07cd6b8869907bece9d0d3e1d8c358101a8f23ba09d8b',
   NULL::uuid, '96fa93d4-6e5f-4bc5-98ff-fb6606c88c8a'::uuid),
  ('3qWX7x2z', 'b3cac3cc-456d-48c7-a677-5ef2a04f5fbc'::uuid, 'b0d16710-a996-4063-b0fa-c40f6423846e'::uuid,
   '416234fe-b90f-4c71-8c0e-0c6c46d8031d'::uuid, '3490560a3503a6234fc2be55e17ba578efb84ea0c5e22fc46fa9ced680f84dbc',
   '10f72834-c89c-4871-8e61-d5ade327270b'::uuid, '60aa7419-b2d3-40d4-99cb-bf42380162c0'::uuid),
  ('rGxbLWwX', '7030f6dc-822a-44d6-a46d-060be35ae1ee'::uuid, '7147945c-3556-4fae-ba01-3801bf739c66'::uuid,
   'b4f52271-1393-49ea-955c-7d4ee5101aa4'::uuid, '7a08a388e523b45aa70a50d187d3c01fc2b1269b0941c163753b619af2203a76',
   NULL::uuid, 'd64295cc-5593-420d-93d8-04f39062971d'::uuid),
  ('K1ZbAdXj', '111e7f99-cc87-473e-8cc8-70d1ff8ad967'::uuid, 'b1f59105-049f-49a2-a3ab-3bc589481c88'::uuid,
   '34cc2051-967c-409b-843d-8c8b2726c5e5'::uuid, '5eaaa9b39a33fe335346e14a9c8c6c0823d1bf78280be421c36854296739afba',
   NULL::uuid, '12363489-8c8a-4a4e-a864-8c6cc4484e96'::uuid),
  ('KDGxZba8', '0ebe28c3-f7d7-4307-90f1-0c674fe48faa'::uuid, '9ae7508c-8497-421a-a2b6-c5d705eec713'::uuid,
   'f598d13f-c1f5-483e-8e00-d7d2f37f76f5'::uuid, '4ccc78e3eb6ca651104f704b00fd12da290414b2e4f2948748f7280f1ceaf06c',
   'a6e44b2e-8466-4d13-afc9-59fb869e4788'::uuid, '50673a1d-2d1f-4560-a3bd-6ead935d80e4'::uuid),
  ('rN0ZDgnw', '41277bc0-0d3d-420c-857a-4120636d375e'::uuid, '860a6cda-5764-43b5-bc8f-bf2dc7a013d1'::uuid,
   '4bbad5c6-0b2b-4130-b8a8-89d2254427b7'::uuid, 'abcb8aafb038fa2c75482413ca3015647e93c95a8038f9018b1e1987c3882516',
   '129cf3d1-6a73-4f7e-ad81-2de29d59210e'::uuid, 'afdcbd37-4791-4ca8-8023-d663698788c3'::uuid))
SELECT pg_temp.retire_cab_title_splits(jsonb_agg(to_jsonb(r))) FROM receipts r;
COMMIT;
