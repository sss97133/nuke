-- Disposable PG17 only. Synthetic views model a scalar lagging the two event readers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL
    THEN RAISE EXCEPTION 'Empty disposable database required'; END IF;
  CREATE ROLE anon;
  CREATE ROLE authenticated;
  CREATE ROLE service_role;
  CREATE ROLE unrelated;
END $$;
CREATE SCHEMA extensions;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
SET timezone = 'UTC';
SET fixture.variant = 'match';
CREATE VIEW fixture AS
SELECT current_setting('fixture.variant') AS variant, md5('car')::uuid AS car, md5('lot')::uuid AS lot,
  'https://bringatrailer.com/listing/fixture-2' AS url, '2024-01-01 00:00Z'::timestamptz AS closed;
CREATE VIEW vehicles AS SELECT car id, variant <> 'private' is_public, null::timestamptz deleted_at,
  CASE WHEN variant='merged' THEN lot END merged_into_vehicle_id, null::text currency_code,
  'for_sale'::text sale_status, 'reserve_not_met'::text auction_outcome, null::numeric winning_bid,
  null::numeric sale_price, null::numeric sold_price, null::numeric bat_sold_price, null::date sale_date, null::date bat_sale_date
FROM fixture;
CREATE FUNCTION public.vehicle_publicly_readable(boolean,timestamptz,uuid) RETURNS boolean
  LANGUAGE sql AS 'SELECT $1 AND ($2 IS NULL OR $3 IS NOT NULL)';
CREATE VIEW facts AS SELECT car vehicle_id, CASE WHEN variant='sale' THEN 'sold' ELSE 'bid' END price_kind,
  variant='live' price_live, 12345::numeric price_amount, 12345::numeric bid_amount, 'high_bid'::text bid_from,
  closed::date + (variant='day')::int bid_on, url source_url, 'reserve_not_met'::text outcome,
  CASE WHEN variant='sale' THEN 12345 END sold_amount, null::date sold_on FROM fixture;
CREATE FUNCTION public.vehicle_price_facts(uuid[]) RETURNS SETOF public.facts
  LANGUAGE sql AS 'SELECT * FROM public.facts WHERE vehicle_id = ANY ($1)';
CREATE VIEW auction_events_canonical AS
 SELECT lot id,car vehicle_id,'bat'::text source,url source_url,url canonical_listing_url,closed auction_end_date,
   CASE WHEN variant='withdrawn' THEN 'withdrawn' ELSE 'reserve_not_met' END outcome, 'high_bid_unsold'::text price_kind,
   12345+(variant='different')::int high_bid,null::text currency_code,null::numeric winning_bid,null::numeric hammer_price,
   null::boolean price_basis_conflict FROM fixture
 UNION ALL SELECT car,car,'bat',url||'-3',url||'-3',closed+interval '1 month','sold','sale',12345,'CAD',12345,null,null
 FROM fixture WHERE variant='later-auction';
CREATE TYPE sale_outcome_t AS ENUM ('sold','bid_to','withdrawn','no_sale','unknown');
CREATE VIEW vehicle_events AS SELECT md5('event')::uuid id,car vehicle_id,'bat'::text source_platform,url source_url,
  'auction'::text event_type,'ended'::text event_status,closed ended_at,12345 current_price,null::text currency_code,
  CASE WHEN variant='conflict' THEN 'EUR' END high_bid_currency,null::numeric high_bid,null::timestamptz sold_at,
  null::numeric final_price,null::numeric hammer_price,null::boolean price_basis_conflict,null::text[] source_suspect,
  null::text price_verification,null::text identity_check,null::uuid duplicate_of_event_id,
  CASE WHEN variant='retracted' THEN 'withdrawn'::sale_outcome_t END sale_outcome,null::text price_kind FROM fixture
 UNION ALL SELECT car,car,'bat',url||'-3','auction','sold',closed+interval '1 day',12345,'CAD',null,null,
   closed+interval '1 day',12345,null,null,null,null,null,null,'sold',null FROM fixture WHERE variant='later-event';
CREATE VIEW bat_listing_currency_v1 AS SELECT url listing_url,'CAD'::text currency_code FROM fixture WHERE variant='cited-conflict';
CREATE VIEW fixture_page AS SELECT *,
  $page$<head><link rel="canonical" href="https://bringatrailer.com/listing/fixture-2/" />
<script nonce='abc' type="application/ld+json">{"@type":"BreadcrumbList"}</script>
<script nonce='abc' type="application/ld+json">{"@type":"Product","offers":{"@type":"Offer","priceCurrency":"USD","price":12345}}</script></head>
<div class="listing-available">
<div class="listing-available-info">
<span data-listing-currently="9876"></span><span class="info-value noborder-tiny">Bid to <strong>USD $12,345</strong> <span class="date date-localize" data-timestamp="1704067200" data-format="L">on 1/1/24</span></span></div></div>
<div id="comments">Bid to USD $12,345</div>$page$ AS template FROM fixture;
CREATE VIEW fixture_html AS SELECT *, CASE variant
  WHEN 'cad' THEN replace(template,'USD','CAD')
  WHEN 'disagree' THEN replace(template,'USD $','CAD $')
  WHEN 'symbol' THEN replace(template,'USD $','$')
  WHEN 'sold-banner' THEN replace(template,'Bid to <','Sold for <')
  WHEN 'banner' THEN replace(template,'12,345','12,346')
  WHEN 'offer' THEN replace(template,'12345','12346')
  WHEN 'clock' THEN replace(template,'1704067200','1704067201')
  WHEN 'canonical' THEN replace(template,'fixture-2','fixture-3')
  WHEN 'malformed' THEN replace(template,'"offers":','bad:')
  WHEN 'duplicate' THEN replace(template,'"offers":','"offers":{},"offers":')
  WHEN 'comment-only' THEN split_part(template,'<div class="listing-available">',1)||'<div id="comments">USD $12,345</div>'
  ELSE template END AS html FROM fixture_page;
CREATE VIEW listing_page_snapshots AS
 SELECT lot id,'bat'::text platform,url||'/' listing_url,
  closed + CASE WHEN variant='early' THEN interval '-1 minute' ELSE interval '1 hour' END fetched_at,
  'direct'::text fetch_method,true success,200 http_status,null::text error_message,
  jsonb_build_object('vehicle_id',CASE WHEN variant='car' THEN lot ELSE car END,'auction_event_id',
    CASE WHEN variant='lot' THEN car ELSE lot END,'extractor','extract-auction-comments') metadata,
  html,encode(extensions.digest(CASE WHEN variant='hash' THEN '' ELSE html END,'sha256'),'hex') html_sha256 FROM fixture_html
 UNION ALL SELECT car,'bat',url,closed + CASE WHEN variant='tie' THEN interval '1 hour' ELSE interval '2 hours' END,
  'direct',false,500,'error',null,null,null FROM fixture WHERE variant IN ('tie','failed');
\ir ../migrations/20261213062000_ended_bid_currency.sql

SET ROLE anon;
DO $$ DECLARE proof jsonb := public.ended_bid_currency(md5('car')::uuid); variant text; BEGIN
  IF proof IS DISTINCT FROM jsonb_build_object('vehicle_id',md5('car')::uuid,'auction_event_id',md5('lot')::uuid,
    'source_url','https://bringatrailer.com/listing/fixture-2','ended_at','2024-01-01 00:00Z'::timestamptz,
    'observed_at','2024-01-01 01:00Z'::timestamptz,'amount',12345,'currency_code','USD','basis','bat_reserve_not_met_offer_v1')
    THEN RAISE EXCEPTION 'unexpected public fields %',proof; END IF;
  IF has_table_privilege('listing_page_snapshots','SELECT')
    OR has_function_privilege('unrelated','public.ended_bid_currency(uuid)','EXECUTE')
    OR NOT has_function_privilege('authenticated','public.ended_bid_currency(uuid)','EXECUTE')
    THEN RAISE EXCEPTION 'archive or reader ACL'; END IF;
  PERFORM set_config('fixture.variant','cad',true);
  IF public.ended_bid_currency(md5('car')::uuid)->>'currency_code' IS DISTINCT FROM 'CAD'
    THEN RAISE EXCEPTION 'native CAD'; END IF;
  FOREACH variant IN ARRAY ARRAY['private','merged','sale','live','day','withdrawn','different','later-auction',
    'conflict','retracted','later-event','cited-conflict','disagree','symbol','sold-banner','banner','offer',
    'clock','canonical','malformed','duplicate','comment-only','early','car','lot','hash','tie','failed'] LOOP
    PERFORM set_config('fixture.variant',variant,true);
    IF public.ended_bid_currency(md5('car')::uuid) IS NOT NULL THEN RAISE EXCEPTION 'unexpected proof for %',variant; END IF;
  END LOOP;
END $$;
RESET ROLE;
