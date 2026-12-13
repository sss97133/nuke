-- Run from the repo root, in an empty disposable PG17 database only.
-- psql -X -d dm_refinement_receipts -f scripts/discovery/market-sale-reconciliation-test.sql
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
 END IF;
END $$;
SET LOCAL TIME ZONE 'America/Los_Angeles';

-- Synthetic publisher evidence. All objects, including fixture views, roll back.
CREATE TABLE cases AS
 SELECT n,md5('lot'||n)::uuid lot,md5('event'||n)::uuid ev,
   md5('car'||CASE WHEN n=2 THEN 1 WHEN n=21 THEN 20 ELSE n END)::uuid car,
   'https://bringatrailer.com/listing/fixture-'||CASE n WHEN 4 THEN 3 WHEN 14 THEN 13 WHEN 16 THEN 15 ELSE n END url,
   '2024-01-02 18:00+00'::timestamptz - CASE WHEN n=1 THEN interval '24 hours' ELSE interval '0' END t,
   CASE WHEN n=1 THEN 15000 ELSE 12000 END amt
 FROM generate_series(1,24) g(n);
CREATE VIEW vehicles AS SELECT DISTINCT car id,n<>16 AS is_public,NULL::timestamptz deleted_at,
 NULL::uuid merged_into_vehicle_id,'active'::text status,'vehicle'::text listing_kind FROM cases;
CREATE VIEW auction_events_canonical AS
 SELECT lot id,car vehicle_id,url canonical_listing_url,
   CASE WHEN n=12 THEN 'cars_and_bids' ELSE 'bat' END AS source,
   url||'/' source_url,t auction_end_date,CASE WHEN n IN (1,3,7,10,13,15,20,21,22) THEN 'sold'
   WHEN n=4 THEN 'live' WHEN n=12 THEN 'reserve_not_met' ELSE 'no_sale' END AS outcome,
   CASE WHEN n=12 THEN 7000 END::numeric AS high_bid,
   CASE WHEN n IN (1,3,7,10,13,15,20,21,22) THEN amt END::numeric winning_bid,
   NULL::numeric hammer_price,NULL::boolean price_basis_conflict,
   CASE WHEN n<>3 THEN 'USD' END AS currency_code,NULL::text price_basis,false charity_lot
 FROM cases
 UNION ALL
 SELECT md5('many'||i)::uuid,car,url,'bat',url,t+interval '1 day','no_sale',NULL,NULL,NULL,NULL,'USD',NULL,false
 FROM cases CROSS JOIN generate_series(1,501) g(i) WHERE n=24;
CREATE VIEW vehicle_events AS
 SELECT ev id,car vehicle_id,'bat'::text source_platform,url source_url,t AS ended_at,t AS sold_at,
   CASE WHEN n IN (3,4) THEN NULL WHEN n=14 THEN 'withdrawn' ELSE 'sold' END AS sale_outcome,
   CASE WHEN n=4 THEN 'active' WHEN n IN (1,3,7,10,13,15,20,21,22) THEN 'sold' ELSE 'ended' END AS event_status,
   CASE WHEN n IN (3,4) THEN NULL WHEN n=6 THEN 'infinity'::timestamptz ELSE t+interval '9 days' END sale_outcome_observed_at,
   CASE WHEN n IN (3,4) THEN NULL WHEN n=8 THEN url||'-other' ELSE url END sale_outcome_source_url,
   CASE WHEN n<>4 THEN amt END::numeric final_price,CASE WHEN n NOT IN (3,4) THEN 'hammer' END price_basis,
   CASE WHEN n=5 THEN 'EUR' WHEN n<>3 THEN 'USD' END currency_code,
   CASE WHEN n IN (3,4) THEN NULL
    WHEN n=1 THEN 'Listing page fetched: Sold for USD $15,000 (snapshot 2024-01-04)'
    WHEN n IN (10,20,21,22) THEN 'Stored page snapshot: Sold for USD $12,000 (snapshot 2024-01-04)'
    WHEN n=17 THEN 'Seller: Sold for USD $12,000'
    ELSE 'Stored page snapshot: Sold for USD $12,000 on 2024-01-02 (page re-read; listing was untyped ended) (snapshot 2024-01-04)' END sale_outcome_evidence,
   'auction'::text event_type,NULL::text sale_truth_role,CASE WHEN n=11 THEN ev END duplicate_of_event_id,
   CASE WHEN n=7 THEN 'mismatch' END identity_check,NULL::text[] source_suspect,
   CASE WHEN n=18 THEN 'contradicted' END price_verification,NULL::boolean price_basis_conflict,
   NULL::numeric hammer_price,false charity_lot
 FROM cases, LATERAL generate_series(1,CASE WHEN n=23 THEN 2 ELSE 1 END) g;
CREATE VIEW vehicle_event_trust AS SELECT ev event_id,'low'::text trust,
 CASE WHEN n=2 THEN t END retired_at FROM cases WHERE n IN (2,9);
CREATE VIEW bat_listings AS
 SELECT md5('catalog'||n)::uuid id,NULL::uuid vehicle_id,url||'/' bat_listing_url,'sold'::text listing_status,
  t+interval '1 day' scraped_at,jsonb_build_object('url',url||'/','active',false,'currency','USD',
   'timestamp_end',extract(epoch FROM t)::bigint,'sold_text_timestamp',extract(epoch FROM t)::bigint,
   'current_bid',amt,'sold_text',CASE WHEN n=19 THEN 'Sold for USD $12,001 <span> on 1/2/2024 </span>'
        ELSE 'Sold for USD $12,000 <span> on 1/2/2024 </span>' END) raw_data
 FROM cases WHERE n NOT IN (1,4,10,14,16);
CREATE VIEW v_family_sales_by_venue AS SELECT car vehicle_id,'2024-01-02'::date AS sale_date,
 'Bring a Trailer'::text AS source,amt::numeric usd FROM cases WHERE n IN (1,20);
CREATE VIEW external_auction_bids AS SELECT car vehicle_id,lot auction_event_id,
 CASE WHEN n=2 AND i=3 THEN ev END superseded_by,'USD'::text currency,'source_posted'::text bid_timestamp_basis,
 (i*5000)::numeric bid_amount,t+make_interval(secs=>i-1) bid_timestamp
 FROM cases,LATERAL generate_series(1,CASE WHEN n=10 THEN 501 ELSE 3 END) g(i) WHERE n IN (2,10);

CREATE TEMP TABLE query_source(seq bigint GENERATED ALWAYS AS IDENTITY,line text);
\copy query_source(line) FROM 'scripts/discovery/market-sale-reconciliation.sql' WITH (FORMAT csv, DELIMITER E'\x01', QUOTE E'\x02', ESCAPE E'\x02')
SELECT 'PREPARE reconciliation(date,uuid,integer) AS '||string_agg(line,E'\n' ORDER BY seq) FROM query_source
\gexec
CREATE FUNCTION pg_temp.run(d date,n int,h int DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE result jsonb;
BEGIN
 EXECUTE format('EXECUTE reconciliation(%L,%L,%L)',d,(SELECT car FROM cases WHERE cases.n=run.n),h) INTO result;
 RETURN result;
END $$;
DO $$
DECLARE r jsonb; i int;
BEGIN
 r:=pg_temp.run(NULL,1);
 IF (r->'summary' @> '{"reported_sales":2,"pace_rows":1,"attributed_vehicles":1,"typed_usd_hammer":2}'
   AND r#>>'{listings,0,pace_check}'='other_day'
   AND r#>'{listings,1}' @> '{"price_change":-3000,"bid_count":2,"later_bids":1,"cutoff_high":5000,"pace_check":"other_price"}')
   IS NOT TRUE THEN RAISE EXCEPTION 'repeat sale, clocks or pace grain %',r; END IF;
 r:=pg_temp.run(NULL,3);
 IF (r#>'{listings,0}' @> '{"state":"reported_sale","comparison":"identity_review","amount":12000,"unit":"USD","vehicle_id":null}'
   AND jsonb_array_length(r#>'{listings,0,lot_ids}')=2) IS NOT TRUE THEN RAISE EXCEPTION 'shared sale %',r; END IF;
 FOREACH i IN ARRAY ARRAY[5,6,7,8,9,11,12,13,14,15,16,17,18,19,23] LOOP
  r:=pg_temp.run(NULL,i);
  IF (r#>>'{summary,reported_sales}'='0') IS NOT TRUE THEN RAISE EXCEPTION 'unexpected sale % %',i,r; END IF;
 END LOOP;
 r:=pg_temp.run(NULL,20);
 IF (r#>>'{summary,same_venue_day_amount}'='0' AND r#>>'{summary,pace_rows}'='1'
   AND NOT EXISTS(SELECT FROM jsonb_array_elements(r->'listings') j
                  WHERE j->>'pace_check'<>'ambiguous' OR j->>'price_change' IS NOT NULL))
   IS NOT TRUE THEN RAISE EXCEPTION 'same-day collision %',r; END IF;
 r:=pg_temp.run(NULL,10);
 IF (r#>'{listings,0}' @> '{"state":"reported_sale","bid_overflow":true,"bid_count":null,"retained_high":null}') IS NOT TRUE
 THEN RAISE EXCEPTION 'old notice or partial bid count %',r; END IF;
 r:=pg_temp.run('2024-01-02',NULL,18);
 IF (r#>>'{summary,seed_lots}'='22' AND r->>'bid_drill'='false' AND NOT EXISTS(
   SELECT FROM jsonb_array_elements(r->'listings') j WHERE j->>'bid_count' IS NOT NULL))
   IS NOT TRUE THEN RAISE EXCEPTION 'hour or bid leakage %',r->'summary'; END IF;
 IF (pg_temp.run('2024-01-02',NULL,17)#>>'{summary,seed_lots}'='0'
   AND pg_temp.run('2024-01-03',NULL) @> '{"state":"scope_overflow","summary":null,"listings":[],"seeds":[]}'
   AND pg_temp.run(NULL,NULL)->>'state'='invalid_scope'
   AND pg_temp.run('2024-01-02',1)->>'state'='invalid_scope'
   AND pg_temp.run('2024-01-02',NULL,24)->>'state'='invalid_scope')
   IS NOT TRUE THEN RAISE EXCEPTION 'invalid or partial population'; END IF;
 RAISE NOTICE 'PASS shadow sale reconciliation';
END $$;
ROLLBACK;
