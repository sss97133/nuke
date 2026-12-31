-- The final number in each Barrett-Jackson URL is an item ID. Each merged
-- record still has two canonical rows for one URL, one with that item ID as
-- the lot and no price. Keep the priced entry and every original row, photo,
-- observation, event and clock. No VIN is attributed or identity merged.
--
-- Both exact retained pages were rehashed and checked for the printed
-- lot, USD result, sold flag, matching event and local run day. The sources
-- here are the sale result, event ledgers and captured docket. No pending
-- native specification or projected hammer is used as a sale result.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='18s';
SET LOCAL TIME ZONE 'UTC';

CREATE TEMP TABLE reviewed_docket_aliases ON COMMIT DROP AS
WITH reviewed(vehicle, upper_id, retired, proposal, sale_result, snapshot, digest, listing, item, lot, amount,
              ran, was, dated, primary_event, duplicate_event, priced, placeholder, photos, model_year, make, model, stage) AS (VALUES
  ('1a423eda-e4db-4741-b1a8-5cd396b3bb70'::uuid,'1a423eda-e4db-4741-b1a8-5cd396b3bb71'::uuid,
   '24f91980-11d6-4f7a-bbe0-6d9f985818fb'::uuid,'435beb19-f364-454a-b437-c80cf2345fc3'::uuid,
   'd5c408c6-e8e3-404f-98a1-35aea433ccc3'::uuid,'b888a9c3-1d6b-4253-8baf-5cc79bcecbe6'::uuid,
   '0b39aa7160d2767e0140f688e10be2fe690a43f25c5da8c2a841b82df8d33b15',
   'https://barrett-jackson.com/palm-beach-2024/docket/vehicle/1949-dodge-power-wagon-fire-truck-277877',
   '277877','463',71500,'2024-04-19'::date,'2024-04-15'::date,'2024-04-18'::date,
   '73004fe6-0d70-40f3-845b-27a921a57eca'::uuid,'31f3c556-a3db-41ba-8cce-cfcd9b78edde'::uuid,
   'e69f1150-d4d2-410c-8a19-ff6bef92ad6a'::uuid,'957c2899-dc08-42a5-ac0e-1ae045c13679'::uuid,
   36,1949,'Dodge','Power Wagon Fire Truck','pending'),
  ('67e1be20-84eb-43d3-8371-77e44eea97c7'::uuid,'67e1be20-84eb-43d3-8371-77e44eea97c8'::uuid,
   '561a3018-0f6d-4ced-9b18-f3c9131f4648'::uuid,'ccadee70-ed77-41dd-b2e1-3bb6f878fd75'::uuid,
   '1328c8f7-c1f8-4a41-8dd3-9bf2b5e64dc4'::uuid,'b0b650b2-045b-4bbe-b2b7-1a766c3dde0c'::uuid,
   'c6864d9250acbe835a6146bca3231642749158832b972f3e4ec8497ee12d8c7a',
   'https://barrett-jackson.com/scottsdale-fall-2024/docket/vehicle/1969-ford-f-100-custom-pickup-279946',
   '279946','969',20900,'2024-10-13'::date,'2024-10-10'::date,'2024-10-10'::date,
   '5923bd6d-8cb1-446c-a95d-e23d90882724'::uuid,'25ea9533-5a59-4e58-9e23-11c67d280f25'::uuid,
   '24c3330e-ca97-4185-bf30-e8f9cb72896a'::uuid,'67b55af7-1707-477a-90b1-95f41034a2ec'::uuid,
   11,1969,'Ford','F-100 Custom Pickup','active')
)
SELECT p.*, s.fetched_at
FROM reviewed p
JOIN public.vehicles v ON v.id=p.vehicle
JOIN public.vehicles old ON old.id=p.retired AND old.merged_into_vehicle_id=v.id
JOIN public.vehicle_merge_proposals m ON m.id=p.proposal
  AND m.primary_vehicle_id=v.id AND m.duplicate_vehicle_id=old.id
JOIN public.listing_page_snapshots s ON s.id=p.snapshot
JOIN public.vehicle_observations o ON o.id=p.sale_result AND o.vehicle_id=v.id
JOIN public.vehicle_events e ON e.id=p.primary_event AND e.vehicle_id=v.id
JOIN public.vehicle_events c ON c.id=p.duplicate_event AND c.vehicle_id=v.id
JOIN public.auction_events a ON a.id=p.priced AND a.vehicle_id=v.id
JOIN public.auction_events d ON d.id=p.placeholder AND d.vehicle_id=v.id
WHERE v.is_public AND v.status=p.stage AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
  AND v.listing_kind='vehicle' AND v.source='barrett-jackson' AND v.owner_id IS NULL
  AND v.user_id IS NULL AND v.uploaded_by IS NULL AND v.vin IS NULL
  AND (v.year,v.make,v.model)=(p.model_year,p.make,p.model)
  AND v.listing_url=p.listing AND (v.discovery_url IS NULL OR v.discovery_url=d.source_url)
  AND v.canonical_platform='barrett-jackson' AND v.canonical_outcome='sold' AND v.auction_outcome='sold'
  AND v.sale_status=CASE p.stage WHEN 'active' THEN 'sold' ELSE 'available' END
  AND v.sale_price=p.amount AND v.canonical_sold_price=p.amount AND v.sale_date=p.was
  AND v.sold_price IS NOT DISTINCT FROM CASE p.stage WHEN 'pending' THEN p.amount END
  AND v.high_bid IS NOT DISTINCT FROM CASE p.stage WHEN 'active' THEN p.amount END
  AND v.winning_bid IS NOT DISTINCT FROM v.high_bid
  AND v.auction_end_date IS NULL AND v.auction_status IS NULL AND v.is_for_sale IS FALSE AND v.asking_price IS NULL
  AND v.bat_sale_date IS NULL AND v.bat_sold_price IS NULL
  AND v.sale_price_currency IS NULL AND v.sale_price_usd IS NULL
  AND v.sale_price_fx_provider IS NULL AND v.sale_price_fx_date IS NULL
  AND v.sale_price_fx_rate IS NULL AND v.sale_price_fx_source IS NULL
  AND NOT public.vehicle_sale_price_untrusted(v.id,p.amount)
  AND NOT EXISTS (SELECT FROM public.deal_jackets dj WHERE dj.vehicle_id=v.id)
  AND NOT EXISTS (SELECT FROM public.vehicle_listing_identity_conflicts z WHERE z.vehicle_id=v.id AND z.retired_at IS NULL)
  AND NOT EXISTS (SELECT FROM public.field_evidence f WHERE f.vehicle_id=v.id
      AND f.status IS DISTINCT FROM 'rejected' AND f.status IS DISTINCT FROM 'superseded'
      AND (f.field_name='sale_date' OR (f.field_name='sale_price' AND f.proposed_value IS DISTINCT FROM p.amount::text)))
  AND NOT EXISTS (SELECT FROM jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
      WHERE q->>'field'='sale_price' OR (q->>'field'='sale_date' AND
       (q->'corrected'='null'::jsonb OR coalesce(q#>>'{source,type}','') NOT IN ('listing_url','barrett_jackson_episode_sold_at'))))
  AND old.status='merged' AND old.deleted_at IS NOT NULL
  AND ((p.lot='463' AND old.listing_url IS NULL AND old.discovery_url=d.source_url)
    OR (p.lot='969' AND old.listing_url=p.listing AND old.discovery_url IS NULL))
  AND m.status='merged' AND m.merged_at BETWEEN s.fetched_at AND statement_timestamp()
  AND m.unmerged_at IS NULL AND NOT (m.merge_journal ? 'unmerge') AND m.merge_journal->>'method'='merge_into_primary_batch'
  AND s.platform='barrett-jackson' AND s.success AND s.http_status=200 AND s.html_sha256=p.digest
  AND s.fetched_at > (p.ran::timestamp AT TIME ZONE 'UTC') AND s.listing_url=p.listing
  AND s.metadata->'vehicle_matched'='true'::jsonb AND s.metadata->>'vehicle_id'=p.retired::text
  AND NOT s.metadata ?| ARRAY['withdrawn_at','retired_at','deleted_at','redacted','failed']
  AND o.source_id='755185e3-3d21-4373-b806-ddcbf0d5e39c' AND o.kind='sale_result'
  AND o.extraction_method='backfill-sale-results' AND o.is_superseded IS FALSE
  AND o.source_url=d.source_url AND o.structured_data->>'sale_price'=p.amount::text
  AND NOT EXISTS (SELECT FROM public.vehicle_observations r WHERE r.vehicle_id=v.id
      AND r.kind='sale_result' AND r.id<>o.id AND NOT r.is_superseded)
  AND e.duplicate_of_event_id IS NULL AND c.duplicate_of_event_id=e.id AND c.sale_truth_role='duplicate'
  AND e.sold_at=p.dated::timestamp AT TIME ZONE 'UTC' AND e.sale_truth_role IS NULL
  AND e.source_url=d.source_url AND c.source_url=p.listing
  AND (SELECT count(*) FROM public.vehicle_events r WHERE r.vehicle_id=v.id)=2
  AND (SELECT count(*) FROM public.vehicle_events r WHERE r.vehicle_id=v.id AND r.source_platform='barrettjackson'
      AND r.lot_number=p.lot AND r.metadata->>'lot_number'=p.lot AND r.event_status='sold' AND r.sale_outcome='sold'
      AND r.event_type='auction' AND r.final_price=p.amount AND r.currency_code='USD'
      AND r.price_kind IS NULL AND r.identity_check IS NULL AND r.price_basis_conflict IS NOT TRUE
      AND coalesce(cardinality(r.source_suspect),0)=0 AND r.price_verification IS NULL)=2
  -- The existing marker ranks the non-www URL first when both have image
  -- links and end dates. Limit each half-open UUID range to one vehicle.
  AND a.source='barrett-jackson' AND d.source=a.source AND a.outcome='sold' AND d.outcome='sold'
  AND a.currency_code='USD' AND d.currency_code='USD' AND a.duplicate_of IS NULL AND d.duplicate_of IS NULL
  AND a.source_url=p.listing AND d.source_url=replace(p.listing,'https://','https://www.')
  AND a.canonical_listing_url=p.listing AND d.canonical_listing_url=p.listing
  AND ((p.lot='463' AND a.merged_from_vehicle_id IS NULL AND d.merged_from_vehicle_id=old.id)
    OR (p.lot='969' AND a.merged_from_vehicle_id=old.id AND d.merged_from_vehicle_id IS NULL))
  AND a.auction_end_date IS NOT NULL AND d.auction_end_date IS NOT NULL
  AND a.lot_number=p.lot AND a.winning_bid=p.amount AND a.gross_price=p.amount AND a.high_bid IS NULL
  AND d.lot_number=p.item AND right(p.listing,length(p.item)+1)='-'||p.item
  AND d.winning_bid IS NULL AND d.gross_price IS NULL AND d.hammer_price IS NULL AND d.high_bid IS NULL
  AND d.broadcast_video_url IS NULL AND d.broadcast_video_id IS NULL AND d.broadcast_clip_url IS NULL
  AND d.broadcast_timestamp_start IS NULL AND d.broadcast_timestamp_end IS NULL
  AND d.broadcast_evidence_last_observation_id IS NULL AND d.raw_data IS NULL
  AND d.comments_count IS NULL AND d.total_bids IS NULL
  AND NOT EXISTS (SELECT FROM public.vehicle_observations r WHERE r.vehicle_id=v.id AND NOT r.is_superseded
    AND (r.auction_event_id=d.id OR (r.structured_data#>>'{event_context,matched_event,table}'='auction_events'
      AND r.structured_data#>>'{event_context,matched_event,id}'=d.id::text)))
  AND NOT EXISTS (SELECT FROM public.auction_events z WHERE z.duplicate_of IN (a.id,d.id))
  AND NOT EXISTS (SELECT FROM public.auction_event_duplicate_mark h WHERE h.event_id IN (a.id,d.id))
  AND NOT EXISTS (SELECT FROM public.auction_comments t WHERE t.auction_event_id=d.id)
  AND NOT EXISTS (SELECT FROM public.external_auction_bids t WHERE t.auction_event_id=d.id)
  AND NOT EXISTS (SELECT FROM public.auction_event_links t WHERE t.from_auction_event_id=d.id OR t.to_auction_event_id=d.id)
  AND (SELECT count(*) FROM public.auction_events z WHERE z.vehicle_id=v.id)=2
  AND (SELECT count(*) FROM public.vehicle_image_listing_links l WHERE l.auction_event_id=a.id AND l.retired_at IS NULL
    AND l.method='bj_item_id' AND l.confidence='high' AND l.listing_url=a.source_url)=p.photos
  AND (SELECT count(*) FROM public.vehicle_image_listing_links l WHERE l.auction_event_id=d.id AND l.retired_at IS NULL
    AND l.method='bj_item_id' AND l.confidence='high' AND l.listing_url=d.source_url)=p.photos
  AND EXISTS(SELECT FROM public.vehicle_listing_photo_summary h WHERE h.vehicle_id=v.id AND h.retired_at IS NULL
    AND h.listing_key=p.listing AND h.n_high=p.photos AND h.n_photos=p.photos)
ORDER BY v.id
FOR UPDATE OF v,old,m,s,o,e,c,a,d;

DO $apply$
DECLARE
  x record;
  batch text;
  evidence jsonb;
  receipt jsonb;
  n integer:=0;
BEGIN
  FOR x IN SELECT * FROM reviewed_docket_aliases ORDER BY vehicle LOOP
    batch := 'bj_docket_alias_20261223_'||x.item;
    -- The public marker records a reversible same-vehicle mark and schedules
    -- the normal summary refresh. Its two temporary work tables live to commit.
    receipt := public.mark_listing_duplicates_v1(batch,x.vehicle,x.upper_id);
    IF (receipt @> '{"candidates":1,"marked":1,"by_source":{"barrett-jackson":1}}') IS NOT TRUE
       OR NOT EXISTS (SELECT FROM public.auction_events d JOIN public.auction_event_duplicate_mark h ON h.event_id=d.id
         WHERE d.id=x.placeholder AND d.vehicle_id=x.vehicle AND d.duplicate_of=x.priced
           AND h.run_id=batch AND h.duplicate_of=x.priced AND h.retired_at IS NULL
           AND h.vehicle_id=x.vehicle AND h.canonical_listing_url=x.listing)
       OR NOT EXISTS (SELECT FROM public.auction_events_canonical a WHERE a.id=x.priced
         AND a.vehicle_id=x.vehicle AND a.lot_number=x.lot AND a.winning_bid=x.amount)
       OR EXISTS (SELECT FROM public.auction_events_canonical a WHERE a.id=x.placeholder)
    THEN RAISE EXCEPTION 'Docket mark mismatch for %',x.listing; END IF;
    DROP TABLE pg_temp._d,pg_temp._u;

    evidence := jsonb_build_object('type','listing_page_snapshot','ref',x.listing,
      'basis','retained_bj_lot_run_day_v1','snapshot_id',x.snapshot,'html_sha256',x.digest,
      'captured_at',x.fetched_at,'event_id',x.primary_event,'auction_id',x.priced,
      'sale_result_observation',x.sale_result,'alias_run',batch,'lot_number',x.lot,
      'run_day',x.ran,'precision','day','reported_amount',x.amount,'currency','USD',
      'amount_basis','house_published','field','vehicle.attributes.run_datetime',
      'checked_against','run_date, event dates and sold flag');
    receipt := public.correct_vehicle_sale_provenance_batch(jsonb_build_array(
      jsonb_build_object('vehicle_id',x.vehicle,'source',evidence,
        'corrections',jsonb_build_object('sale_date',jsonb_build_object('value',x.ran,'expected',x.was)))),
      'agent','Use the exact sold docket lot and its printed run day');
    IF (receipt @> '{"ok":true,"vehicles_corrected":1,"fields_corrected":1,"stale":[],"missing":[],"superseded":[]}') IS NOT TRUE
       OR NOT EXISTS (SELECT FROM public.vehicles v
         CROSS JOIN LATERAL jsonb_array_elements(v.provenance_metadata->'sale_provenance_corrections') q
         WHERE v.id=x.vehicle AND v.sale_price=x.amount AND v.sale_date=x.ran AND v.vin IS NULL
           AND v.canonical_sold_price=x.amount AND v.canonical_outcome='sold' AND v.status=x.stage
           AND v.canonical_platform='barrett-jackson' AND v.sale_price_currency IS NULL AND v.sale_price_usd IS NULL
           AND q->>'field'='sale_date' AND q->'source'=evidence
           AND q->>'original'=x.was::text AND q->>'corrected'=x.ran::text)
       OR public.canonical_listing_url(public.vehicle_sold_event_source(x.vehicle,x.amount)->>'url') IS DISTINCT FROM x.listing
    THEN RAISE EXCEPTION 'Docket date mismatch for %',x.listing; END IF;
    n:=n+1;
  END LOOP;
  RAISE NOTICE 'Reviewed Barrett-Jackson catalog aliases and dates: % of 2',n;
END $apply$;
COMMIT;
