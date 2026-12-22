-- Synthetic cases for an empty disposable contract database. Only the IDs,
-- hashes and closing figures correspond to the reviewed manifest.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE TABLE fixture AS
WITH cells(lot,vehicle,auction,event_id,observation,snapshot,sha,closed,bid,bids) AS (VALUES
  ('30MYRL2p','252f582e-a74f-4734-9dd7-8cc479c632f1'::uuid,'8196683a-1420-431e-ab18-5b1b5bd25f80'::uuid,'43bd5836-e806-4ce9-adfb-ce6bd87f7b21'::uuid,
   '84e5fe34-c946-4af5-a1bf-96a7c03cdf3a'::uuid,'e8e0439e-9b4f-4bff-83b7-a148b531c6b4'::uuid,'a37e78827ba2442733320d92a9364fd9baf4a53703635f0cf9f72443dc410618',
   '2026-12-07 20:01:00+00'::timestamptz,11000,40),
  ('30PGdq4G','d49f9ef6-f6d0-414c-9f0c-278c1be46d14','715ed257-00ad-46fa-ae92-c7d2c19ba4c8','39db27bd-75f8-4766-9184-d1b6ebd9f2d8',
   '76cc848f-afec-42cc-b4cf-9167f7144905','931f79ed-50db-4ded-b5f1-947ca42fea6b','d3504f7872f49fc0f757042fd2aed899fda8fb837f306c072307f837fd1c5460',
   '2026-12-18 20:53:00+00',85000,36),
  ('356meNpR','5194490b-3998-4b4b-a3fb-7a86ad0c8198','408543e7-8758-4566-8a2a-531d674d0dd0','cf20530f-a0c7-4ca0-9f5d-8c4ca64c0df5',
   'd873f1b6-6ac0-4415-8ceb-1146db7a4364','30b7a3fa-0cb0-49ac-99c6-9e3519c6695c','3965d32b39b71357effb472fcae2976db565db0ac0e45ebfb388c7cdea177ea8',
   '2026-12-08 20:26:00+00',101500,3)
)
SELECT c.*, 'https://carsandbids.com/auctions/'||lot||'/example' AS url,
       closed+interval '1 day' AS captured,'ok'::text AS fault FROM cells c;

CREATE TABLE fixture_vehicles AS
SELECT vehicle id,url listing_url,url||'/' discovery_url,'active' status,true is_public,'vehicle' listing_kind,
       NULL::uuid merged_into_vehicle_id,NULL::timestamptz deleted_at,
       'available' sale_status,'ended' auction_status,NULL::text auction_outcome,NULL::text reserve_status,
       bid high_bid,bids bid_count,closed::text auction_end_date,NULL::date sale_date,
       NULL::integer sold_price,NULL::integer sale_price,NULL::integer winning_bid,
       '{"earlier":"kept"}'::jsonb provenance_metadata FROM fixture;
CREATE VIEW public.vehicles AS SELECT * FROM fixture_vehicles;
CREATE TABLE public.auction_events AS
SELECT auction id,vehicle vehicle_id,lot source_listing_id,url source_url,'cars_and_bids' source,
       'pending' outcome,closed auction_end_date,bids total_bids,bid high_bid,false reserve_disclosed,
       NULL::integer winning_bid,NULL::text winning_bidder,NULL::text price_basis,
       NULL::uuid duplicate_of,NULL::uuid merged_from_vehicle_id,
       jsonb_build_object('reserve_status','unknown','bids_claimed',bids,'prior_key','keep') AS raw_data,
       captured+interval '5 seconds' AS scraped_at,captured+interval '6 seconds' AS updated_at FROM fixture;
CREATE VIEW public.vehicle_events AS
SELECT event_id id,vehicle vehicle_id,lot source_listing_id,url source_url,'cars_and_bids' source_platform,
       closed ended_at,'ended' event_status,bid current_price,NULL::numeric final_price,
       NULL::uuid duplicate_of_event_id,NULL::uuid merged_from_vehicle_id FROM fixture;
CREATE VIEW public.observation_sources AS SELECT 1 id,'cars-and-bids' slug;
CREATE VIEW public.vehicle_observations AS
SELECT observation id,vehicle vehicle_id,1 source_id,url source_url,lot source_identifier,
       'listing' kind,'dom_parse' extraction_method,fault='superseded' is_superseded,
       captured+interval '1 second' observed_at,
       jsonb_build_object('auction_status','ended','high_bid',bid,'bid_count',bids,'auction_end_date',closed) structured_data,
       jsonb_build_object('raw',jsonb_build_object('source_captured_at',captured+interval '1 second')) extraction_metadata
  FROM fixture;
CREATE TABLE public.listing_page_snapshots AS
SELECT snapshot id,url||'/' listing_url,captured fetched_at,true success,200 http_status,
       'carsandbids' platform,'firecrawl' fetch_method,sha html_sha256,
       'Bid to <span class="bid-value">$'||to_char(bid,'FM999,999,999')||'</span>'||
       '<h4>Reserve not met, bid to</h4></div><span class="bid-value"><span class="dollar">$</span>'||
       to_char(bid,'FM999,999,999')||'</span>' AS html FROM fixture;

-- Mirror the cited writer contract. Record expected-value checks and audit
-- entries in the fixture, preserving fields outside this correction.
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(proposals jsonb,actor text,reason text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE item jsonb; n integer := 0;
BEGIN
  FOR item IN SELECT value FROM jsonb_array_elements(proposals) LOOP
    ASSERT item#>>'{source,ref}' LIKE 'https://carsandbids.com/auctions/%';
    ASSERT actor='agent' AND reason IS NOT NULL;
    ASSERT item->'corrections'='{"sale_status":{"expected":"available","value":"not_sold"},
       "auction_outcome":{"expected":null,"value":"reserve_not_met"},
       "reserve_status":{"expected":null,"value":"reserve_not_met"}}'::jsonb;
    UPDATE fixture_vehicles
       SET sale_status=item#>>'{corrections,sale_status,value}',
           auction_outcome=item#>>'{corrections,auction_outcome,value}',
           reserve_status=item#>>'{corrections,reserve_status,value}',
           provenance_metadata=provenance_metadata || jsonb_build_object('sale_provenance_corrections',
             (SELECT jsonb_agg(jsonb_build_object('source',item->'source','field',key))
                FROM jsonb_each(item->'corrections')))
     WHERE id=(item->>'vehicle_id')::uuid AND sale_status='available'
       AND auction_outcome IS NULL AND reserve_status IS NULL;
    IF FOUND THEN n:=n+1; END IF;
  END LOOP;
  RETURN jsonb_build_object('ok',true,'vehicles_corrected',n,'fields_corrected',3*n,
         'stale','[]'::jsonb,'missing','[]'::jsonb,'superseded','[]'::jsonb);
END $$;

-- A different body hash, an already superseded listing and a later
-- agreement must never become reserve outcomes through this batch.
UPDATE public.listing_page_snapshots SET html_sha256='different'
 WHERE id=(SELECT snapshot FROM fixture WHERE lot='30MYRL2p');
UPDATE fixture SET fault='superseded' WHERE lot='30PGdq4G';
UPDATE public.auction_events SET raw_data=raw_data||'{"post_auction_sale":{"price":104000}}'
 WHERE source_listing_id='356meNpR';
\ir ../migrations/20261222062115_cab_cited_reserve_outcomes.sql
UPDATE public.listing_page_snapshots p SET html_sha256=f.sha FROM fixture f WHERE p.id=f.snapshot;
UPDATE fixture SET fault='ok';
UPDATE public.auction_events SET raw_data=raw_data-'post_auction_sale';

-- A new page, another event, or a status already corrected by someone else.
INSERT INTO public.listing_page_snapshots
SELECT gen_random_uuid(),listing_url,fetched_at+interval '1 second',success,http_status,platform,fetch_method,html_sha256,html
  FROM public.listing_page_snapshots WHERE listing_url LIKE '%/30MYRL2p/%';
INSERT INTO public.auction_events (id,vehicle_id,source_listing_id)
SELECT gen_random_uuid(),vehicle,'different' FROM fixture WHERE lot='30PGdq4G';
UPDATE fixture_vehicles SET sale_status='not_sold' WHERE listing_url LIKE '%/356meNpR/%';
\ir ../migrations/20261222062115_cab_cited_reserve_outcomes.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM public.auction_events WHERE outcome='pending')=3;
  ASSERT NOT EXISTS (SELECT FROM fixture_vehicles WHERE auction_outcome IS NOT NULL);
END $$;

-- The other two cases remain ineligible. One precise change, once.
UPDATE fixture_vehicles SET sale_status='available' WHERE listing_url LIKE '%/356meNpR/%';
\ir ../migrations/20261222062115_cab_cited_reserve_outcomes.sql
CREATE TABLE after_one AS SELECT * FROM public.auction_events;
\ir ../migrations/20261222062115_cab_cited_reserve_outcomes.sql
DO $$ BEGIN
  ASSERT NOT EXISTS ((SELECT * FROM public.auction_events EXCEPT SELECT * FROM after_one)
                    UNION ALL (SELECT * FROM after_one EXCEPT SELECT * FROM public.auction_events));
  ASSERT (SELECT count(*) FROM public.auction_events WHERE outcome='reserve_not_met')=1;
  ASSERT (SELECT count(*) FROM public.vehicles WHERE sale_status='not_sold')=1;
  ASSERT EXISTS (
    SELECT FROM fixture f JOIN public.auction_events a ON a.id=f.auction JOIN public.vehicles v ON v.id=f.vehicle
     WHERE f.lot='356meNpR' AND a.outcome='reserve_not_met' AND a.high_bid=f.bid
       AND a.scraped_at=f.captured+interval '5 seconds' AND a.winning_bid IS NULL
       AND a.raw_data->>'prior_key'='keep' AND a.raw_data#>>'{retained_close_20261222,previous_outcome}'='pending'
       AND a.raw_data#>>'{retained_close_20261222,previous_reserve_status}'='unknown'
       AND a.raw_data#>>'{retained_close_20261222,listing_observation_id}'=f.observation::text
       AND v.provenance_metadata->>'earlier'='kept'
       AND jsonb_array_length(v.provenance_metadata->'sale_provenance_corrections')=3
       AND v.sale_status='not_sold' AND v.auction_outcome='reserve_not_met' AND v.reserve_status='reserve_not_met'
       AND v.sale_price IS NULL AND v.sale_date IS NULL AND v.high_bid=f.bid);
END $$;
