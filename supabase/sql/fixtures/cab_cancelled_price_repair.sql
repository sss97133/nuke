-- Run only in the synthetic calendar contract after cab_cancelled_episode.sql.
-- Keep the actual supersession, prediction index and field retirement code.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%'
     OR (SELECT count(*) FROM public.vehicle_events)>100
     OR to_regclass('public.field_evidence') IS NOT NULL
     OR md5(pg_get_functiondef('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure))
        <> '7e1b54acb29e032aa0ee67db9bb811b2' THEN
    RAISE EXCEPTION 'Requires the synthetic calendar contract';
  END IF;
END $$;

\ir ../../migrations/20261222083425_hammer_event_reference.sql
\ir ../../migrations/20260928153000_correct_field_evidence_chokepoint.sql

ALTER TABLE public.vehicle_events RENAME TO prior_calendar_events;
ALTER TABLE public.auction_events RENAME TO prior_calendar_auctions;
ALTER TABLE public.listing_page_snapshots RENAME TO prior_calendar_pages;
CREATE TABLE public.vehicle_ownerships(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.ownership_verifications(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_user_permissions(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_documents(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.classified_asks_live(event_id uuid);
CREATE TABLE public.listing_papers(sell_event_id uuid);
CREATE TABLE public.reported_spend_statements(sell_event_id uuid,since_event_id uuid);
CREATE TABLE public.vehicle_event_listing_mileage(vehicle_event_id uuid);

CREATE TABLE sample_cancellations AS
WITH sample AS (
  SELECT '3zYe2WxQ'::text AS lot, '3zYe2WxR'::text AS other_lot,
    'https://carsandbids.com/auctions/3zYe2WxQ/sample'::text AS url,
    gen_random_uuid() AS vehicle,gen_random_uuid() AS auction,gen_random_uuid() AS event_id,
    gen_random_uuid() AS observation,gen_random_uuid() AS snapshot,gen_random_uuid() AS evidence,
    21500 AS price,2 AS comments,1 AS bids
), page AS (
  SELECT *, '<a href="'||url||'#"></a>'||
    '<div class="bid-bar  ended"><div class="bar-bg "><ul class="bid-stats"><li class="ended">'
    '<span class="tag d-none">Auction Ended</span><span class="value">Auction Canceled</span></li></ul></div></div>'
    '<div class="bid-bar mini ended sold "><div class="bar-bg"><ul class="bid-stats"><li class="ended">'
    '<span class="value">Sold for <span class="bid-value">$21,500</span></span></li></ul></div></div>'
    '<a href="https://carsandbids.com/auctions/3zYe2WxR/other-lot">Other lot</a>'
    '<div class="current-bid ended d-flex flex-column flex-shrink-1 cancelled"><div class="bid-value">Canceled</div></div>' AS html
    FROM sample
)
SELECT *,encode(sha256(convert_to(html,'UTF8')),'hex') AS sha FROM page;

-- Extend the contract's synthetic vehicles so the event foreign key remains live.
ALTER TABLE public.vehicles
  ADD COLUMN created_at timestamptz, ADD COLUMN updated_at timestamptz, ADD COLUMN status text, ADD COLUMN listing_url text,
  ADD COLUMN discovery_url text, ADD COLUMN image_count integer, ADD COLUMN sale_status text,
  ADD COLUMN auction_status text, ADD COLUMN reserve_status text, ADD COLUMN auction_outcome text,
  ADD COLUMN high_bid integer, ADD COLUMN bid_count integer, ADD COLUMN auction_end_date text,
  ADD COLUMN sale_date date, ADD COLUMN sold_price integer, ADD COLUMN winning_bid integer,
  ADD COLUMN sale_price integer, ADD COLUMN asking_price numeric, ADD COLUMN merged_into_vehicle_id uuid,
  ADD COLUMN owner_id uuid, ADD COLUMN user_id uuid, ADD COLUMN created_by_user_id uuid,
  ADD COLUMN imported_by uuid, ADD COLUMN uploaded_by uuid, ADD COLUMN ownership_verified boolean,
  ADD COLUMN current_value numeric, ADD COLUMN bat_sold_price numeric(10,2), ADD COLUMN bat_auction_url text;
CREATE VIEW sample_sale AS SELECT * FROM public.vehicles;
INSERT INTO sample_sale(id,is_public,listing_kind,created_at,status,listing_url,discovery_url,
                        image_count,vin,sale_status,auction_status,high_bid,provenance_metadata)
  SELECT vehicle,true,'vehicle',now(),'active',url,url||'/',24,'TEST','available','ended',price,'{}'
    FROM sample_cancellations;
CREATE TABLE public.field_evidence AS
  SELECT evidence AS id,vehicle AS vehicle_id,'high_bid'::text AS field_name,'cars-and-bids'::text AS source_type,
         price::text AS proposed_value,'pending'::text AS status,NULL::timestamptz AS assigned_at,
         NULL::uuid AS derived_from,'dom_parse via observation-writer:1.0.0'::text AS extraction_context,
         created_at AS extracted_at,NULL::jsonb AS contradicting_signals
    FROM sample_cancellations c JOIN sample_sale v ON v.id=c.vehicle;
CREATE TABLE public.auction_comments AS
  SELECT vehicle AS vehicle_id,auction AS auction_event_id,i::text AS source_comment_id,
         CASE WHEN i<=bids THEN 10000+i END AS bid_amount
    FROM sample_cancellations CROSS JOIN LATERAL generate_series(1,comments) AS i;
CREATE TABLE public.external_auction_bids AS
  SELECT vehicle_id,auction_event_id,bid_amount,NULL::uuid AS superseded_by,NULL::uuid AS external_listing_id
    FROM public.auction_comments WHERE bid_amount IS NOT NULL;
CREATE TABLE public.listing_page_snapshots AS
  SELECT snapshot AS id,url AS listing_url,200 AS http_status,html,sha AS html_sha256,true AS success,
         created_at AS fetched_at,'carsandbids'::text AS platform,'firecrawl'::text AS fetch_method
    FROM sample_cancellations c JOIN sample_sale v ON v.id=c.vehicle;
CREATE TABLE public.auction_events AS
  SELECT auction AS id,url AS source_url,'cars_and_bids'::text AS source,lot AS source_listing_id,
         vehicle AS vehicle_id,price::numeric AS high_bid,'pending'::text AS outcome,
         '{"reserve_status":"unknown"}'::jsonb AS raw_data,created_at AS updated_at,created_at AS scraped_at,
         NULL::timestamptz AS auction_end_date,NULL::integer AS total_bids,NULL::text AS high_bidder,
         NULL::numeric AS starting_bid,false AS reserve_disclosed,
         NULL::numeric AS winning_bid,NULL::text AS winning_bidder,NULL::text AS price_basis,
         NULL::text AS price_kind,NULL::numeric AS hammer_price,NULL::numeric AS gross_price,
         NULL::uuid AS duplicate_of,NULL::uuid AS merged_from_vehicle_id
    FROM sample_cancellations c JOIN sample_sale v ON v.id=c.vehicle;
CREATE TABLE public.vehicle_events AS
  SELECT e.*,'extract-cars-and-bids-core:3'::text AS extractor_version,
         NULL::text AS price_basis,NULL::text AS sale_truth_role,0 AS bid_count
    FROM sample_cancellations c JOIN sample_sale v ON v.id=c.vehicle
    CROSS JOIN LATERAL jsonb_populate_record(NULL::public.prior_calendar_events,jsonb_build_object(
      'id',event_id,'source_url',url,'source_platform','cars_and_bids','source_listing_id',lot,
      'vehicle_id',vehicle,'current_price',price,'event_type','auction','event_status','ended',
      'metadata','{}'::jsonb,'extraction_source','carsandbids_snapshot',
      'created_at',created_at,'updated_at',created_at)) e;
ALTER TABLE public.vehicle_events ADD PRIMARY KEY(id), ADD FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id);
CREATE TRIGGER trg_guard_vehicle_event_clock_locks
  BEFORE UPDATE OF sold_at,ended_at,metadata,event_status,current_price ON public.vehicle_events FOR EACH ROW
  WHEN (OLD.metadata ? 'clock_locked_by_supersession' OR OLD.metadata ? 'episode_supersessions')
  EXECUTE FUNCTION public.guard_vehicle_event_clock_locks();
-- Model immutable listing testimony from the local sample.
ALTER TABLE public.vehicle_observations RENAME TO prior_calendar_observations;
ALTER TABLE public.observation_sources RENAME TO prior_calendar_sources;
CREATE TABLE public.observation_sources AS
  SELECT gen_random_uuid() AS id,'cars-and-bids'::text AS slug;
CREATE TABLE sample_cab_observations AS
  SELECT observation AS id,vehicle AS vehicle_id,p.id AS source_id,url AS source_url,
         lot AS source_identifier,'listing'::text AS kind,'dom_parse'::text AS extraction_method,
         false AS is_superseded,NULL::uuid AS source_vehicle_event_id,NULL::uuid AS auction_event_id,
         jsonb_build_object('auction_status','ended','high_bid',price) AS structured_data,
         jsonb_build_object('raw',jsonb_build_object('source_captured_at',created_at)) AS extraction_metadata,
         created_at AS observed_at,created_at AS ingested_at
    FROM sample_cancellations c JOIN sample_sale v ON v.id=c.vehicle CROSS JOIN public.observation_sources p;
ALTER INDEX public.idx_vehicle_observations_source_vehicle_event RENAME TO prior_calendar_source_event;
CREATE INDEX idx_vehicle_observations_source_vehicle_event ON sample_cab_observations(source_vehicle_event_id);
CREATE VIEW public.vehicle_observations AS SELECT * FROM sample_cab_observations;

-- Rebind the unchanged PL/pgSQL writer to the fixture's new composite type.
-- The preceding episode test already prepared a plan with the prior type.
DO $$ BEGIN
  EXECUTE pg_get_functiondef('public.supersede_vehicle_event_episode(uuid,jsonb,jsonb,text)'::regprocedure);
END $$;

-- Match the public correction writer's call, optimistic check and audit shape.
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(proposals jsonb,actor text,reason text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE item jsonb:=proposals->0;
BEGIN
  ASSERT jsonb_array_length(proposals)=1 AND actor='agent' AND length(reason)>0;
  ASSERT item#>>'{source,ref}' LIKE 'https://carsandbids.com/auctions/%';
  ASSERT item#>>'{source,replacement_event_id}' IS NOT NULL AND item#>>'{source,superseded_row_id}' IS NOT NULL;
  ASSERT item->'corrections'='{"sale_status":{"expected":"available","value":"ended"},
                              "high_bid":{"expected":21500,"value":null}}'::jsonb;
  UPDATE sample_sale
     SET sale_status=item#>>'{corrections,sale_status,value}', high_bid=(item#>>'{corrections,high_bid,value}')::integer,
         provenance_metadata=jsonb_build_object('sale_provenance_corrections',
           (SELECT jsonb_agg(jsonb_build_object('source',item->'source','field',key,
                      'original',value->>'expected','corrected',value->'value'))
              FROM jsonb_each(item->'corrections')))
   WHERE id=(item->>'vehicle_id')::uuid AND sale_status='available'
     AND high_bid=(item#>>'{corrections,high_bid,expected}')::integer;
  ASSERT FOUND;
  RETURN '{"ok":true,"vehicles_corrected":1,"fields_corrected":2,"stale":[],"missing":[],"superseded":[]}'::jsonb;
END $$;

\ir ../../migrations/20261222084910_cab_cancelled_price_repair.sql
\ir ../../migrations/20261222084910_cab_cancelled_price_repair.sql

BEGIN;
SET LOCAL statement_timeout = '8s';
DO $check$
DECLARE
  manifest jsonb:=(SELECT jsonb_agg(to_jsonb(x)-'html') FROM sample_cancellations x);
  sample sample_cancellations%ROWTYPE:=(SELECT x FROM sample_cancellations x);
  change jsonb;
BEGIN
  FOR change IN SELECT value FROM jsonb_array_elements('[
    {"price":20500},{"comments":1},{"bids":0},{"sha":"changed"},{"other_lot":"3zYe2WxU"}
  ]'::jsonb) LOOP
    ASSERT pg_temp.correct_cancelled_lot_prices(jsonb_build_array((manifest->0)||change))=0;
  END LOOP;
  INSERT INTO public.vehicle_documents(vehicle_id) VALUES(sample.vehicle);
  ASSERT pg_temp.correct_cancelled_lot_prices(manifest)=0, 'documented car changed';
  TRUNCATE public.vehicle_documents;

  -- A prediction makes the episode writer refuse even after the auction
  -- update. Both projections must return to the original state together.
  INSERT INTO public.hammer_predictions(id,external_listing_id) VALUES(gen_random_uuid(),sample.event_id);
  BEGIN
    PERFORM pg_temp.correct_cancelled_lot_prices(manifest);
    RAISE EXCEPTION 'correction ignored a linked prediction';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'Episode correction refused for %' THEN RAISE; END IF;
  END;
  ASSERT EXISTS (SELECT FROM public.auction_events WHERE id=sample.auction AND outcome='pending' AND high_bid=sample.price);
  ASSERT NOT EXISTS (SELECT FROM public.superseded_rows WHERE row_id=sample.event_id);
  ASSERT EXISTS (SELECT FROM public.field_evidence WHERE id=sample.evidence AND status='pending');
  DELETE FROM public.hammer_predictions WHERE external_listing_id=sample.event_id;

  ASSERT pg_temp.correct_cancelled_lot_prices(manifest)=1, 'missed eligible auction';
  ASSERT pg_temp.correct_cancelled_lot_prices(manifest)=0, 'applied twice';
  ASSERT (SELECT count(*)=1 FROM public.superseded_rows WHERE row_id=sample.event_id);
  ASSERT (SELECT count(*)=1 AND bool_and(event_status='cancelled' AND current_price IS NULL AND id<>sample.event_id)
            FROM public.vehicle_events WHERE vehicle_id=sample.vehicle);
  ASSERT (SELECT status='rejected' AND jsonb_array_length(contradicting_signals)=1 AND
                 contradicting_signals#>>'{0,correction,from_status}'='pending'
            FROM public.field_evidence WHERE id=sample.evidence);
  ASSERT (SELECT high_bid IS NULL AND sale_status='ended' AND vin='TEST' AND image_count=24
            FROM sample_sale WHERE id=sample.vehicle);
  ASSERT (SELECT count(*)=2 AND count(bid_amount)=1 AND max(bid_amount)=10001 FROM public.auction_comments);
  ASSERT (SELECT count(*)=1 AND max(bid_amount)=10001 FROM public.external_auction_bids);
END $check$;
COMMIT;
