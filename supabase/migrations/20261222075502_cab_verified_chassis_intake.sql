-- Source-specific admission for a fresh ended auction. This service-only
-- caller reuses the typed identifier writer. Its inputs are receipt IDs and
-- the capture digest, never a caller-provided identity or a VIN projection.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF EXISTS (SELECT FROM pg_proc WHERE oid=to_regprocedure('public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)')
             AND md5(prosrc)<>'3000504c09c72c8051b0d0b483dea5b6') THEN
    RAISE EXCEPTION 'Review changed Cars and Bids chassis reader';
  END IF;
  PERFORM 'public.land_identifier_claims(uuid,jsonb,text,text,text,uuid,uuid)'::regprocedure;
  PERFORM 'public.identifier_rule_for_vehicle(text,text,text,text,integer,text)'::regprocedure;
END $guard$;

CREATE OR REPLACE FUNCTION public.land_cab_retained_chassis(
  p_queue uuid, p_vehicle uuid, p_observation uuid, p_snapshot uuid, p_sha text
) RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp
SET lock_timeout = '500ms'
AS $admit$
DECLARE
  c record;
  receipt jsonb;
BEGIN
  SELECT x.*,q.chassis,v.year AS yr,v.make AS marque,v.model,a.source_url AS url,v.sale_status,v.auction_outcome,v.high_bid,v.sale_price,
         v.canonical_body_style,v.numbers_state,v.is_replica,r.rule_status
    INTO c
    FROM public.import_queue l
    JOIN public.source_targets t ON t.id=CASE WHEN (l.raw_data->>'target_id') ~ '^[1-9][0-9]{0,17}$'
                                      THEN (l.raw_data->>'target_id')::bigint END
   CROSS JOIN LATERAL (SELECT split_part(l.listing_url,'/',5) lot, l.vehicle_id AS vehicle,
                              p_observation AS observation, p_snapshot AS snapshot, p_sha AS sha) x
    JOIN public.vehicles v ON v.id=x.vehicle
    JOIN public.auction_events a ON a.vehicle_id=v.id AND a.source_url=l.listing_url
    JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_url=l.listing_url
    JOIN public.vehicle_observations o ON o.id=x.observation AND o.vehicle_id=v.id
    JOIN public.observation_sources s ON s.id=o.source_id AND s.slug='cars-and-bids'
    JOIN public.listing_page_snapshots p ON p.id=x.snapshot
   CROSS JOIN LATERAL (SELECT split_part(split_part(p.html,'<dt>VIN</dt><dd>',2),'</dd>',1) AS chassis) q
   CROSS JOIN LATERAL public.identifier_rule_for_vehicle(
      v.make,v.model,'chassis',q.chassis,v.year,v.canonical_vehicle_type) r
   WHERE l.id=p_queue AND l.vehicle_id=p_vehicle AND (l.snapshot_id IS NULL OR l.snapshot_id=p_snapshot)
     AND l.extractor_version='carsandbids-targets:1' AND l.source_id='960d1c7f-f711-4f95-9eb5-8e57833f7e0a'
     AND (l.status='complete' OR (l.status='revision' AND l.revision_reason='thin_landing'))
     AND l.locked_by IS NULL AND l.processed_at IS NOT NULL
     AND l.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
     AND t.source_slug='cars-and-bids' AND t.listing_url=l.listing_url AND t.sale_at<p.fetched_at
     AND p.fetched_at BETWEEN coalesce(l.last_attempt_at,l.created_at) AND l.processed_at
     AND l.processed_at <= p.fetched_at + interval '90 seconds'
     AND v.created_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
     AND v.status='active' AND v.is_public AND v.listing_kind='vehicle'
     AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND v.year BETWEEN 1886 AND 1980
     AND v.vin IS NULL AND v.vin_source IS NULL AND v.vin_source_image_id IS NULL
     AND v.user_id IS NULL AND v.owner_id IS NULL AND v.created_by_user_id IS NULL
     AND v.imported_by IS NULL AND v.uploaded_by IS NULL AND v.ownership_verified IS NOT TRUE
     AND v.listing_url=a.source_url AND lower(rtrim(v.discovery_url,'/'))=lower(a.source_url)
     AND a.source='cars_and_bids' AND a.source_listing_id=x.lot
     AND a.outcome IN ('sold','reserve_not_met') AND a.auction_end_date<p.fetched_at
     AND e.event_status=a.outcome AND v.auction_outcome=a.outcome
     AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
     AND e.source_url=a.source_url AND e.source_listing_id=x.lot AND e.source_platform=a.source
     AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL
     AND o.source_url=a.source_url AND o.source_identifier=x.lot AND o.kind='listing'
     AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
     AND o.structured_data->>'year'=v.year::text AND o.structured_data->>'make'=v.make
     AND o.structured_data->>'model'=v.model AND o.structured_data->>'vin' IS NULL
     AND (o.extraction_metadata#>>'{raw,source_captured_at}')::timestamptz=o.observed_at
     AND p.platform='carsandbids' AND p.success AND p.http_status=200 AND p.fetch_method='firecrawl'
     AND p.listing_url IN (a.source_url,a.source_url||'/') AND p.html_sha256=x.sha
     AND encode(sha256(convert_to(p.html,'UTF8')),'hex')=x.sha
     AND o.observed_at BETWEEN p.fetched_at AND p.fetched_at+interval '5 seconds'
     AND a.scraped_at BETWEEN p.fetched_at AND p.fetched_at+interval '30 seconds'
     AND q.chassis ~ '^[A-Z0-9]{5,10}$' AND q.chassis ~ '[0-9]' AND q.chassis !~ '(^0+$|X{5})'
     AND strpos(p.html,'<h1>'||v.year||' '||v.make||' '||v.model||'</h1>')>0
     AND array_length(string_to_array(p.html,'<h1>'),1)=2
     AND strpos(p.html,a.source_url||'#"')>0
     AND array_length(string_to_array(p.html,'<dl>'),1)=2
     AND strpos(p.html,'<div class="cnb-details-quick-facts"><dl><dt>Make</dt>')>
         strpos(p.html,'<h1>')
     AND strpos(split_part(split_part(p.html,'<dl>',2),'</dl>',1),'<dt>Model</dt>')>0
     AND strpos(split_part(split_part(p.html,'<dl>',2),'</dl>',1),'<dt>VIN</dt><dd>'||q.chassis||'</dd>')>0
     AND strpos(split_part(p.html,'<dl>',2),'</dl>')>0
     AND array_length(string_to_array(p.html,'<dt>VIN</dt>'),1)=2
     AND (r.rule_status IN ('no_rule','out_of_range') OR (r.rule_status='in_range' AND r.body_style IS NULL))
     AND NOT EXISTS (SELECT FROM public.vehicle_identifiers i
                      WHERE i.vehicle_id=v.id AND i.kind IN ('vin','chassis'))
     AND NOT EXISTS (SELECT FROM public.vehicle_vin_evidence z WHERE z.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.vehicle_id=v.id AND f.field_name='vin')
     AND NOT EXISTS (SELECT FROM public.superseded_rows z
                      WHERE z.source_table='vehicles' AND z.row_id=v.id AND z.row_data->>'field'='vin')
     AND NOT EXISTS (SELECT FROM public.vehicle_ownerships u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.ownership_verifications u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_user_permissions u WHERE u.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_documents d WHERE d.vehicle_id=v.id)
     AND NOT EXISTS (SELECT FROM public.listing_page_snapshots alt
                      WHERE alt.listing_url IN (a.source_url,a.source_url||'/') AND alt.success
                        AND alt.id<>p.id AND alt.fetched_at>=p.fetched_at)
     AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.vehicle_id=v.id AND alt.id<>a.id)
     AND NOT EXISTS (SELECT FROM public.auction_events alt WHERE alt.source=a.source
                      AND alt.source_url IN (a.source_url,a.source_url||'/') AND alt.id<>a.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.vehicle_id=v.id AND alt.id<>e.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_events alt WHERE alt.source_platform=e.source_platform
                      AND alt.source_listing_id=x.lot AND alt.id<>e.id)
     AND NOT EXISTS (SELECT FROM public.vehicle_observations alt
                      WHERE alt.source_identifier=x.lot AND alt.source_id=o.source_id AND alt.kind='listing'
                        AND alt.id<>o.id AND NOT alt.is_superseded)
   FOR UPDATE OF v
   FOR SHARE OF l,t,a,e,o,s,p;
  IF NOT FOUND THEN RETURN false; END IF;

  -- One claim at the existing labeled pre-1981 prior. The writer applies
  -- its own rule adjustment. Neither a plate reading nor a verified VIN.
  receipt := public.land_identifier_claims(c.vehicle,
     jsonb_build_object('identifiers',jsonb_build_array(jsonb_build_object(
          'kind','chassis','value',c.chassis,'quote','VIN '||c.chassis,'confidence',0.75))),
     c.url,'cab_quick_facts_chassis_v1','listing_text',NULL,p_snapshot);
  IF (receipt @> '{"status":"ok","field_evidence":0,"identifiers":1}'::jsonb) IS NOT TRUE THEN
    RAISE EXCEPTION 'Unexpected chassis receipt for lot %',c.lot;
  END IF;
  IF NOT EXISTS (
    SELECT FROM public.vehicles v
      JOIN public.vehicle_identifiers i ON i.vehicle_id=v.id AND i.run_id=p_snapshot
     WHERE v.id=c.vehicle AND i.kind='chassis' AND i.value=c.chassis AND i.value_norm=c.chassis
       AND i.quote='VIN '||c.chassis AND i.source_url=c.url AND i.source_kind='listing_text'
       AND i.source_image_id IS NULL AND i.superseded_at IS NULL
       AND i.rule_status=c.rule_status AND i.extractor='cab_quick_facts_chassis_v1'
       AND v.vin IS NULL AND v.listing_url=c.url
       AND (v.year,v.make,v.model,v.sale_status,v.auction_outcome,v.high_bid,v.sale_price,
            v.canonical_body_style,v.numbers_state,v.is_replica)
             IS NOT DISTINCT FROM
           (c.yr,c.marque,c.model,c.sale_status,c.auction_outcome,c.high_bid,c.sale_price,
            c.canonical_body_style,c.numbers_state,c.is_replica)
  ) THEN RAISE EXCEPTION 'Missing citation or unexpected vehicle change for lot %',c.lot; END IF;
  RETURN true;
END
$admit$;
REVOKE ALL ON FUNCTION public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text) TO service_role;
COMMENT ON FUNCTION public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text) IS
  'Cite a single, retained pre-1981 auction chassis through land_identifier_claims. A false result leaves queue and vehicle untouched.';

-- The three new intake receipts since the original reviewed batch.
-- Reruns, supersession, relisting or new testimony leave each record alone.
SELECT public.land_cab_retained_chassis(q,v,o,s,h)
FROM (VALUES
  ('99233e41-5c07-4ffd-a3a5-a03fac1a83ee'::uuid,'841d4d25-f50c-4e9f-ae14-caf10f684761'::uuid,
   '0b4c9899-88d3-453d-864a-a1200c22ec78'::uuid,'40f4c1ef-6001-412d-9351-b102e9a31990'::uuid,
   'f553f2ee705baa80aec6e2ce5de952a345a79d5ff208df08b3e6a87699cdfbfe'),
  ('678083f5-4568-4adc-920b-a16d486f024d'::uuid,'8ed64283-8732-4afd-9799-768c818bc943'::uuid,
   '652a639b-4057-48b1-8069-e1cee0e924a8'::uuid,'754cdf20-51c3-45b8-b875-002745161cf7'::uuid,
   'f2d7119a2f79b08794d55bc7c6fb14a7d07cd7addccb3497cb0a888b35601361'),
  ('d7559279-77a9-490b-a11a-cd86a72283fa'::uuid,'ef57455b-2b81-44ce-b1f8-44dc8e7f3ce6'::uuid,
   'dad153e6-60fe-4ade-8a46-8ab6e4a41aa3'::uuid,'9730339f-a491-423f-b53a-6aa1035c134a'::uuid,
   '0bb383eea1e719efcc367a732dff44eca8c2e6da7adddea9d8b0b14c922f309e')
) AS manifest(q,v,o,s,h);

COMMIT;
