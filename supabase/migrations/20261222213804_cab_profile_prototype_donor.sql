-- A donor year belongs to an observed claim, never to the subject vehicle.
-- Preserve the existing invoker, record permissions and all other masthead keys.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='10s';
DO $patch$
DECLARE
  def text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  original constant text := $base$'listing', public.vehicle_listing_state(v.id)))$base$;
  qualified constant text := $addition$'listing', public.vehicle_listing_state(v.id))
      || CASE WHEN v.year IS NULL THEN coalesce((
        -- cab_prototype_donor_v1. Show only the current listing observation,
        -- never a donor identity copied from the parent or inferred from a VIN.
        SELECT jsonb_build_object('prototype_donor',jsonb_build_object(
          'method','cab_prototype_donor_v1','role','listing_claim',
          'donor_year',m.claim->'donor_year','make',p.make,'model',p.model,
          'source',jsonb_build_object('kind','listing','url',o.source_url,'observation_id',o.id,
                                     'listing_id',o.source_identifier,'observed_at',o.observed_at)))
        FROM public.vehicles p
        JOIN public.vehicle_events e ON e.vehicle_id=p.id
        JOIN public.auction_events_canonical a ON a.vehicle_id=p.id AND a.source=e.source_platform
          AND a.source_listing_id=e.source_listing_id AND a.source_url=e.source_url
        JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(e.metadata->>'auction_observation_id','uuid')
          THEN (e.metadata->>'auction_observation_id')::uuid END
          AND o.vehicle_id=p.id AND o.source_url=e.source_url AND o.source_identifier=e.source_listing_id
        CROSS JOIN LATERAL (VALUES(o.extraction_metadata#>'{raw,import_metadata,manufacturer_prototype}')) m(claim)
        WHERE p.id=v.id AND p.status='active' AND p.is_public AND p.listing_kind='vehicle'
          AND p.deleted_at IS NULL AND p.merged_into_vehicle_id IS NULL AND p.year IS NULL AND p.vin IS NULL
          AND p.vin_source IS NULL AND p.vin_source_image_id IS NULL
          AND p.discovery_source='cars-and-bids' AND p.listing_url=o.source_url
          AND lower(rtrim(p.discovery_url,'/'))=lower(o.source_url)
          AND o.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
          AND split_part(o.source_url,'/',5)=o.source_identifier AND o.kind='listing'
          AND o.is_superseded IS FALSE AND o.extraction_method='dom_parse'
          AND o.structured_data->>'listing_url'=o.source_url AND o.structured_data->>'title_status'='Bill of Sale'
          AND o.structured_data->>'year' IS NULL AND o.structured_data->>'vin' IS NULL
          AND o.structured_data->>'listing_title'=p.listing_title AND o.structured_data->>'make'=p.make
          AND o.structured_data->>'model'=p.model AND o.structured_data->>'sale_status'='sold'
          AND o.extraction_metadata#>>'{raw,import_metadata,platform}'='carsandbids'
          AND o.extraction_metadata#>'{raw,import_metadata,from_cache}'='true'::jsonb
          AND o.extraction_metadata#>>'{raw,html_sha256}'=e.metadata->>'html_sha256'
          AND e.metadata->>'html_sha256' ~ '^[0-9a-f]{64}$'
          AND e.metadata->>'seed_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND a.raw_data->>'seed_snapshot_id'=e.metadata->>'seed_snapshot_id' AND a.raw_data->>'seed_event_id'=e.id::text
          AND (o.extraction_metadata#>>'{raw,source_captured_at}')=a.raw_data->>'snapshot_fetched_at'
          AND o.observed_at=CASE WHEN pg_input_is_valid(a.raw_data->>'snapshot_fetched_at','timestamptz')
              THEN (a.raw_data->>'snapshot_fetched_at')::timestamptz END
          AND e.event_type='auction' AND e.source_platform='cars_and_bids' AND e.event_status='sold'
          AND e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
          AND e.extractor_version='extract-cars-and-bids-core:3' AND e.metadata->>'withdrawn_at' IS NULL
          AND e.identity_check IS NULL AND e.sale_truth_role IS NULL AND coalesce(cardinality(e.source_suspect),0)=0
          AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL AND e.metadata->>'title'=m.claim->>'title'
          AND a.outcome='sold' AND a.auction_end_date=e.ended_at AND e.ended_at=e.sold_at
          AND e.ended_at<o.observed_at AND o.observed_at<=e.extracted_at AND e.extracted_at<=now()
          AND m.claim->>'make'=p.make AND m.claim->>'model'=p.model AND m.claim->>'title'=p.listing_title
          AND m.claim->>'title' ~* '\mconcept\M' AND m.claim->>'title' !~ '\m(19|20)[0-9]{2}\M'
          AND m.claim->>'listing_vin' ~ '^[A-HJ-NPR-Z0-9]{17}$'
          AND jsonb_typeof(m.claim->'donor_year')='number' AND m.claim->>'donor_year' ~ '^(19|20)[0-9]{2}$'
          AND m.claim->>'donor_statement'='using a '||(m.claim->>'donor_year')||' '||p.make||' '||p.model||' donor vehicle'
          AND NOT EXISTS (SELECT FROM public.vehicle_observations x WHERE x.vehicle_id=p.id
              AND x.kind='listing' AND x.id<>o.id AND x.is_superseded IS FALSE)
          AND NOT EXISTS (SELECT FROM public.vehicle_events x WHERE x.vehicle_id=p.id AND x.id<>e.id)
          AND NOT EXISTS (SELECT FROM public.auction_events_canonical x WHERE x.vehicle_id=p.id AND x.id<>a.id)
      ),'{}'::jsonb) ELSE '{}'::jsonb END)$addition$;
  needle constant text := original;
  replacement constant text := qualified;
BEGIN
  IF (SELECT prosecdef OR provolatile<>'s' FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure)
    THEN RAISE EXCEPTION 'Profile execution contract changed'; END IF;
  IF strpos(def,replacement)>0 THEN RETURN; END IF;
  IF length(def)-length(replace(def,needle,''))<>length(needle) OR strpos(def,'cab_prototype_donor_v1')>0 THEN
    RAISE EXCEPTION 'Recheck the profile listing projection'; END IF;
  EXECUTE replace(def,needle,replacement);
END
$patch$;
COMMIT;
