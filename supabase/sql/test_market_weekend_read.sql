-- Run with scripts/ci/run-db-contracts.sh test_market_weekend_read.sql.
-- Disposable PG17 only. Synthetic views, no writes to auction records.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty dm_refinement database';
  END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

-- Match the public venue aliases and normalized keys used on the live board.
\set venue `sed -n '/^CREATE OR REPLACE FUNCTION public.market_venue_label(p_source text)/,/^\$function\$;/p' supabase/migrations/20261210043900_market_venue_fb_and_future_sale_guard.sql`
:venue
\set norm `sed -n '/^create or replace function public.platform_key_norm(/,/^language sql immutable .*\$\$;/p' supabase/migrations/20261022200001_platform_fee_schedules_all_in_cost.sql`
:norm
CREATE VIEW public.live_board_snapshots AS SELECT house,t::timestamptz taken_at,lots FROM (VALUES
  ('bringatrailer','2024-12-15 18:15Z',5), ('bringatrailer','2024-12-22 18:00Z',99),
  ('other-house','2024-12-22 18:15Z',42), ('bringatrailer','2024-12-29 18:15Z',3)) w(house,t,lots);
CREATE VIEW public.canonical_makes AS SELECT 1 AS id,'Example'::text AS display_name;
-- Load only the production definitions used to identify a listing and
-- classify its title. The rest of both migrations needs the full catalog.
\set listing_key `sed -n '/^create or replace function public.canonical_listing_url(/,/^\$\$;/p' supabase/migrations/20261028120900_canonical_listing_url_duplicates.sql`
:listing_key
\set lot_type `awk '/^  create type public.lot_class_t as enum /{print;exit}' supabase/migrations/20261028120000_lot_class_gate.sql`
:lot_type
\set lot_class `sed -n '/^create or replace function public.lot_class_from_title(/,/^\$f\$;/p' supabase/migrations/20261028120000_lot_class_gate.sql`
:lot_class
CREATE VIEW public.vehicles AS
  SELECT n AS id, n<>5 AS is_public, CASE WHEN n=6 THEN now() END AS deleted_at,
    CASE WHEN n=7 THEN 'non_vehicle_item' ELSE 'vehicle' END AS listing_kind,
    CASE WHEN n<>8 THEN 1975 END AS year, 1 AS canonical_make_id,'EXAMPLE'::text AS make,
    'Test'::text AS model,
    CASE WHEN n>20 THEN 'https://example.test/lot/'||n ELSE 'https://bringatrailer.com/listing/lot-'||n||'/' END AS listing_url,
    'https://bringatrailer.com/wp-content/uploads/test.jpg'::text AS primary_image_url,
    CASE n
      WHEN 21 THEN '1975 Example Sport Coupe'
      WHEN 26 THEN 'Illuminated Example Signs'
      WHEN 27 THEN '1975 Racing Engine Cover'
      WHEN 28 THEN 'Race VIP Experience for Charity'
      WHEN 29 THEN 'Example Chassis & Drivetrain'
      WHEN 30 THEN 'Example Coupe with Spare Engine Cover'
      WHEN 32 THEN '1975 Example Sport Coupe Limited'
      WHEN 33 THEN 'Illuminated Dealer Signs'
      WHEN 35 THEN '1975 Example Coupe w/Parts Car'
    END AS listing_title,
    CASE WHEN n IN (21,32) THEN 'SportCoupe' END AS normalized_model
  FROM generate_series(1,38) n;
CREATE VIEW public.auction_events_canonical WITH (security_invoker=true) AS
  SELECT e.*, public.canonical_listing_url(e.source_url) AS canonical_listing_url,
         CASE WHEN e.id=25 THEN 'parts' WHEN e.id=34 THEN 'wheels' END AS lot_category
  FROM (
  SELECT v.id, v.id AS vehicle_id, 'bat'::text AS source, CASE WHEN v.id=9 THEN 1 END AS duplicate_of,
    CASE WHEN v.id=2 THEN 'https://bringatrailer.com/listing/repeat' ELSE v.listing_url END AS source_url,
    CASE WHEN v.id=10 THEN 'cancelled' WHEN v.id IN (11,12,13,15,16) THEN 'sold'
         WHEN v.id=14 THEN 'reserve_not_met' WHEN v.id=17 THEN 'bid_to' WHEN v.id=18 THEN 'no_sale' ELSE 'live' END AS outcome,
    CASE WHEN v.id IN (11,12,13,14,15,16) THEN 12000 END AS winning_bid,
    CASE WHEN v.id IN (12,14,16) THEN 'USD' WHEN v.id=13 THEN 'EUR' END AS currency_code,
    CASE WHEN v.id=4 THEN timestamptz '2024-12-28 11:00Z' ELSE timestamptz '2024-12-13 00:00Z' END AS created_at,
    CASE WHEN v.id=16 THEN timestamptz '2023-12-23 23:00Z' WHEN v.id>=11 THEN timestamptz '2024-12-23 23:00Z'
         ELSE timestamptz '2024-12-30 23:00Z' END AS auction_end_date
  FROM public.vehicles v WHERE v.id<=18 AND (current_user<>'authenticated' OR v.id<>1)
  UNION ALL SELECT 19,3,'other_house',NULL,'https://other.example/auctions/3/example','live',NULL,NULL,
    '2024-12-13 00:00Z','2024-12-30 20:00Z'
  UNION ALL SELECT 20,3,'other_house',NULL,'https://other.example/auctions/3/earlier','sold',NULL,NULL,
    '2024-12-13 00:00Z','2024-12-23 20:00Z'
  UNION ALL SELECT 39,3,'delayed',NULL,'https://delayed.example/auctions/3/current','live',NULL,NULL,
    '2024-12-13 00:00Z','2024-12-30 20:00Z'
  UNION ALL SELECT 40,3,'delayed',NULL,'https://delayed.example/auctions/3/earlier','sold',NULL,NULL,
    '2024-12-13 00:00Z','2024-12-23 20:00Z'
  UNION ALL SELECT v.id,v.id,'calendar',NULL,
    CASE v.id WHEN 24 THEN 'https://example.test/lot/23/' WHEN 33 THEN 'https://example.test/lot/original' ELSE v.listing_url END,
    'sold',100,CASE WHEN v.id NOT IN (36,37) THEN 'USD' END, '2024-12-10 15:10Z',
    CASE v.id WHEN 21 THEN timestamptz '2024-12-22 00:00Z' WHEN 22 THEN timestamptz '2024-12-29 00:00Z'
              WHEN 31 THEN timestamptz '2024-12-22 03:00Z' WHEN 32 THEN timestamptz '2024-12-29 04:00Z'
              WHEN 36 THEN timestamptz '2024-12-23 00:00Z' WHEN 37 THEN timestamptz '2024-12-29 00:00Z'
              WHEN 38 THEN timestamptz '2024-12-22 00:00Z' ELSE timestamptz '2024-12-24 19:00Z' END
  FROM public.vehicles v WHERE v.id>=21
  ) e;
-- Only a system clock for the same source, car, lot and instant counts.
CREATE VIEW public.timeline_events AS
  SELECT car AS vehicle_id,'auction_sold'::text AS event_type,'calendar'::text AS source,
    'system'::text AS source_type, NULL::uuid AS user_id, d::date AS event_date,
    jsonb_build_object('source_url','https://example.test/lot/'||listing||'/',
                       'occurred_at_source','data-ends','occurred_at',stamp) AS metadata
  FROM (VALUES
    (38,38,'2024-12-22','2024-12-22T00:00:00.000Z'),
    (21,38,'2024-12-22','2024-12-22T00:00:00.000Z'),
    (38,21,'2024-12-22','2024-12-22T00:00:00.000Z'),
    (21,21,'2024-12-19','2024-12-22T00:00:00Z'),
    (21,21,'2024-12-22','2024-12-22T19:00:00Z'),
    (21,21,'2024-12-22','invalid')
  ) t(car,listing,d,stamp);
CREATE VIEW public.auction_comments AS
  SELECT n AS id,lot AS auction_event_id,car AS vehicle_id,post AS bat_comment_id,
    CASE WHEN n <> 5 THEN person END AS bat_author_id,
    stamp::timestamptz AS posted_at,received::timestamptz AS created_at,
    'bid'::text AS comment_type,100::numeric AS bid_amount,'bat'::text AS platform,NULL::text AS comment_text, NULL::text source_comment_id,
    -- Same linked bidder on different cars with and without a native author key.
    CASE WHEN n<>8 THEN ('00000000-0000-4000-8000-'||lpad(person::text,12,'0'))::uuid END AS external_identity_id
  FROM (VALUES
    (1,1,1,40,80001,'2024-12-27 18:15Z','2024-12-27 18:15Z'),
    (2,1,1,41,80001,'2024-12-27 18:15:01Z','2024-12-27 18:16Z'),
    (3,1,1,42,80002,'2024-12-29 18:15Z','2024-12-29 18:24Z'),
    (4,1,1,42,80002,'2024-12-29 18:15Z','2024-12-29 18:25Z'),
    (5,2,2,43,80002,'2024-12-28 18:15Z','2024-12-28 18:19Z'),
    (6,3,3,44,80001,'2024-12-29 19:02Z','2024-12-29 19:03Z'),
    (7,1,2,45,80003,'2024-12-28 18:15Z','2024-12-28 18:19Z'),
    (8,2,2,46,80003,'2024-12-28 19:15Z','2024-12-28 19:19Z'),
    (9,3,3,NULL,80003,'2024-12-29 18:00Z','2024-12-29 18:01Z')
  ) e(n,lot,car,post,person,stamp,received)
  UNION ALL SELECT n,n,n,n+100,NULL,'2024-12-23 23:00:02Z',NULL,'sold',NULL,'bat',
             'Sold on 12/23/24 for USD $'||price||'.00 to example',NULL,NULL
    FROM (VALUES(11,'12,000'),(15,'56,000')) v(n,price)
  -- A post next to an imported midnight is not a timed currency witness.
  UNION ALL SELECT 36,36,36,136,NULL,'2024-12-23 00:00:01Z',NULL,'sold',NULL,'calendar',
    'Sold on 12/23/24 for USD $100.00 to example',NULL,NULL
  -- A keyed receipt within the window that names the Pacific day
  -- witnesses a genuine 00:00Z close and its otherwise unmarked USD.
  UNION ALL SELECT 37,37,37,137,NULL,'2024-12-29 00:00:02Z',NULL,'sold',NULL,'calendar',
    'Sold on 12/28/24 for USD $100.00 to example',NULL,NULL
  UNION ALL SELECT 39,39,3,200,1,'2024-12-27 21:15Z','2024-12-30 00:00Z','bid',100,'delayed',NULL,NULL,NULL
  UNION ALL SELECT 40,40,3,201,1,'2024-12-20 21:15Z','2024-12-20 21:16Z','bid',100,'delayed',NULL,NULL,NULL
  UNION ALL SELECT 19,19,3,NULL,NULL,'2024-12-28 17:00Z','2024-12-28 17:01Z','bid',100,'other_house',NULL,
    'native-post-1','00000000-0000-4000-8000-000000000033'::uuid
  UNION ALL SELECT 20+i,20,3,NULL,NULL,'2024-12-21 17:00Z','2024-12-21 17:01Z','bid',100,'other_house',NULL,
    'native-earlier-'||i,'00000000-0000-4000-8000-000000000033'::uuid FROM generate_series(1,2) i;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon,authenticated;
\ir ../migrations/20261228120000_market_weekend_read.sql

-- Compare the two real implementations as the same visitor, including
-- zero-bid and unresolved episodes. Only the time of the read may change.
SET ROLE anon;
CREATE TEMP TABLE original_draw AS
  SELECT public.market_weekend_read('2024-12-29','bat') - 'asOf' AS bids,
         public.market_weekend_read('2024-12-29','bat','sales') - 'asOf' AS sales;
RESET ROLE;
\ir ../migrations/20261228135431_batch_market_weekend_read.sql
\ir ../migrations/20261228143303_market_weekend_recorded_days.sql
\ir ../migrations/20261228185504_market_weekend_bid_pace.sql

-- Compare both reference periods across the change to the clock lookup.
-- The same calendar fixtures include exact, mismatched and malformed clocks.
SET ROLE anon;
CREATE TEMP TABLE earlier_closings AS
  SELECT source, lens, public.market_weekend_read('2024-12-29',source,lens) - 'asOf' AS reading
  FROM (VALUES ('calendar','sales_year'), ('calendar','sales_prior'), ('bat','sales_year')) cases(source,lens);
RESET ROLE;
\ir ../migrations/20261228214922_market_weekend_date_lookup.sql
\ir ../rollbacks/20261228214922_market_weekend_date_lookup_down.sql
\ir ../migrations/20261228214922_market_weekend_date_lookup.sql

SET ROLE anon;
DO $$
DECLARE
  b jsonb := public.market_weekend_read('2024-12-29','bat');
  s jsonb := public.market_weekend_read('2024-12-29','bat','sales');
  dates jsonb := public.market_weekend_read('2024-12-29','calendar','sales_prior');
  pair jsonb;
  ref text;
  part text;
BEGIN
  IF EXISTS (SELECT FROM earlier_closings
             WHERE reading IS DISTINCT FROM (public.market_weekend_read('2024-12-29',source,lens) - 'asOf')) THEN
    RAISE EXCEPTION 'Clock lookup changed the measured comparison';
  END IF;
  -- The production classifier recognizes the final word "Drivetrain"
  -- even when the conjunction in the listing uses an ampersand.
  IF public.lot_class_from_title('Example Chassis & Drivetrain') IS DISTINCT FROM 'part'
     OR public.lot_class_from_title('Example Chassis and Drivetrain') IS DISTINCT FROM 'part'
     OR public.lot_class_from_title('Example Coupe with Spare Engine Cover') IS NOT NULL THEN
    RAISE EXCEPTION 'Source title classification changed';
  END IF;
  -- The date-only first day belongs in this week. A real time that
  -- precedes midnight Pacific belongs in the preceding week instead.
  IF (dates->'lots' @> '[
      {"event":21,"key":"current","closeDay":"2024-12-22","model":"SportCoupe"},
      {"event":30,"key":"current"},{"event":31,"key":"prior"},{"event":32,"key":"current","model":"Test"},
      {"event":33,"key":"current"},{"event":35,"key":"current"},
      {"event":36,"key":"current","closeDay":"2024-12-23"},
      {"event":37,"key":"current","usd":100},{"event":38,"key":"prior","usd":100}
    ]') IS NOT TRUE OR jsonb_array_length(dates->'lots') IS DISTINCT FROM 9
    OR EXISTS (SELECT FROM jsonb_array_elements(dates->'lots') r WHERE r?'closeDay' AND r->>'event' NOT IN ('21','36'))
    OR (dates->'totals' @> '[{"make":null,"key":"current","lots":7,"sold":7,"volume":600,"priced":6},
                           {"make":null,"key":"prior","lots":2,"sold":2,"volume":200}]') IS NOT TRUE THEN
    RAISE EXCEPTION 'Calendar day, duplicate URL, source title, or non-vehicle admission failed %',dates;
  END IF;
  -- New metadata may extend a bid group but cannot change the measured
  -- auctions, totals, calendar or legacy fields of this paired reading.
  IF jsonb_set(b - 'asOf','{totals}',(
       SELECT jsonb_agg(r - 'capture' - 'hours' ORDER BY ord)
       FROM jsonb_array_elements(b->'totals') WITH ORDINALITY t(r,ord)
     )) IS DISTINCT FROM (SELECT bids FROM original_draw)
     OR (s - 'asOf') IS DISTINCT FROM (SELECT sales FROM original_draw)
    THEN RAISE EXCEPTION 'Batching changed the original results'; END IF;
  IF b#>>'{totals,0,capture}' IS DISTINCT FROM 'recorded'
     OR jsonb_array_length(b#>'{totals,0,hours}') IS DISTINCT FROM 49
     OR b#>'{totals,0,hours,0}' IS DISTINCT FROM '[0,0]'::jsonb
     OR b#>'{totals,0,hours,1}' IS DISTINCT FROM '[1,0.333333]'::jsonb
     OR b#>'{totals,0,hours,23}' IS DISTINCT FROM '[1,0.333333]'::jsonb
     OR b#>'{totals,0,hours,24}' IS DISTINCT FROM '[2,0.666667]'::jsonb
     OR b#>'{totals,0,hours,25}' IS DISTINCT FROM '[3,1]'::jsonb
     OR b#>'{totals,0,hours,48}' IS DISTINCT FROM '[4,1.333333]'::jsonb
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(b->'totals') r
                    WHERE r->>'key'='prior' AND r @> '{"capture":"missing","hours":null}')
     OR EXISTS (SELECT FROM jsonb_array_elements(s->'totals') r WHERE r ? 'capture' OR r ? 'hours')
     THEN RAISE EXCEPTION 'Hourly pacing, boundary or capture mismatch'; END IF;
  pair := public.market_weekend_read('2024-12-29','delayed');
  IF (pair->'totals' @> '[{"key":"current","bids":1,"late":1,"capture":"after_cutoff","hours":null},
                          {"key":"prior","bids":1,"capture":"recorded","changes":{"lots":0}}]') IS NOT TRUE
     OR EXISTS (SELECT FROM jsonb_array_elements(pair->'totals') r
                WHERE r->>'key'='prior' AND (r->'changes') IS DISTINCT FROM '{"lots":0}'::jsonb)
     THEN RAISE EXCEPTION 'A wholly late log must not support comparative bidding'; END IF;
  FOREACH ref IN ARRAY ARRAY['prior','year'] LOOP
    pair := public.market_weekend_read('2024-12-29','bat','sales_'||ref);
    IF pair->>'view' IS DISTINCT FROM 'sales' OR pair->'board' IS DISTINCT FROM s->'board' OR
       jsonb_array_length(pair->'periods') IS DISTINCT FROM 2 THEN
      RAISE EXCEPTION 'Missing sales comparison %',ref;
    END IF;
    FOREACH part IN ARRAY ARRAY['periods','lots','totals'] LOOP
      IF pair->part IS DISTINCT FROM (
        SELECT coalesce(jsonb_agg(v ORDER BY pos),'[]'::jsonb)
        FROM jsonb_array_elements(s->part) WITH ORDINALITY AS data(v,pos)
        WHERE v->>'key' IN ('current',ref)
      ) THEN RAISE EXCEPTION 'Pair %, wrong %', ref, part; END IF;
    END LOOP;
  END LOOP;
  IF (public.market_weekend_read('2024-12-29','bat','board') @>
           jsonb_build_object('board',b->'board','periods','[]'::jsonb,'totals','[]'::jsonb,'lots','[]'::jsonb)) IS NOT TRUE
    THEN RAISE EXCEPTION 'Board-only read must match the comparison without lot data'; END IF;
  IF (public.market_weekend_read('2024-12-29','other_house') @>
           '{"source":"other_house","lots":[{"url":"https://other.example/auctions/3/example","logged":true}],
             "totals":[{"key":"current","lots":1,"bids":1,"people":1,"logged":1},
                       {"key":"prior","changes":{"lots":0,"bids":-50,"people":0,"perLot":-50,"activeShare":0}}],"board":[{"lots":42}]}') IS NOT TRUE
    THEN RAISE EXCEPTION 'Source filter, native text post key, external account or house lost'; END IF;
  IF b#>>'{board,2,change}' IS DISTINCT FROM '-40.00000'
     OR (b#>'{totals,0}' @> '{"activeShare":66.66667,"quiet":1,"missing":0,"pairBids":4}') IS NOT TRUE
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(b->'totals') r
        WHERE r->>'key'='prior' AND r->'changes' @> '{"lots":-57.14286}' AND NOT (r->'changes' ? 'bids'))
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(s->'totals') r
        WHERE r->>'key'='year' AND r->'changes' @> '{"lots":600,"sold":300,"volume":100,"sellThrough":-20}')
     THEN RAISE EXCEPTION 'Invalid changes, points or missing base'; END IF;
  IF b IS NULL OR b#>>'{board,0,lots}' IS DISTINCT FROM '5' OR b#>>'{board,1,lots}' IS NOT NULL
       OR b#>>'{board,2,lots}' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'Snapshot mismatch %',b; END IF;
  IF (b#>'{totals,0}' @> '{"key":"current","lots":3,"bids":4,"people":2,"active":2,"unidentified":1,"late":1}') IS NOT TRUE
     OR jsonb_array_length(b->'lots')<>10 OR b::text ~ '(bat_author|parties|00000000-0000-4000-8000-|: 80001[,}]|: 80002[,}])' THEN
     RAISE EXCEPTION 'Window, coverage, account or duplicate error %',b;
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(b->'lots') l WHERE l->>'url' LIKE '%/lot-3/' AND l->'ticks'='[]' AND l?'after')
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(b->'lots') l WHERE l->>'url' LIKE '%/repeat' AND NOT l?'image')
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(b->'lots') l WHERE l->>'url' LIKE '%/lot-1/' AND l?'image' AND l?'before') THEN
    RAISE EXCEPTION 'Zero, time boundary or photo mismatch %',b;
  END IF;
  IF (s#>'{totals,0}' @> '{"key":"current","lots":7,"sold":4,"unsold":1,"known":5,"unknown":2,"sellThrough":80,"priced":2,"volume":24000}') IS NOT TRUE
     OR (SELECT count(*) FROM jsonb_array_elements(s->'lots') l WHERE l->>'outcome'='unknown') <> 2
     OR NOT EXISTS(SELECT FROM jsonb_array_elements(s->'totals') r WHERE r->>'key'='year' AND r->>'sold'='1')
     OR EXISTS(SELECT FROM jsonb_array_elements(s->'lots') l WHERE l->>'outcome' <> 'sold' AND l?'usd') THEN
    RAISE EXCEPTION 'Sale outcome, currency or year mismatch %',s;
  END IF;
  IF public.market_weekend_read('2024-12-28','bat') IS NOT NULL OR public.market_weekend_read('2024-12-29','bat','other') IS NOT NULL
     OR public.market_weekend_read('infinity','bat') IS NOT NULL OR public.market_weekend_read(NULL,'bat') IS NOT NULL THEN
    RAISE EXCEPTION 'Invalid comparison accepted';
  END IF;
  IF (public.market_weekend_read('2024-03-10','bat')#>>'{periods,1,cut}')::bigint
       <> extract(epoch FROM timestamptz '2024-03-10 17:15Z') THEN RAISE EXCEPTION 'Pacific daylight clock'; END IF;
END $$;
RESET ROLE;
SET ROLE authenticated;
DO $$ BEGIN
  IF public.market_weekend_read('2024-12-29','bat')#>>'{totals,0,lots}' IS DISTINCT FROM '2'
     OR public.market_weekend_read('2024-12-29','bat')#>'{totals,0,hours,48}' IS DISTINCT FROM '[2,1]'::jsonb THEN
    RAISE EXCEPTION 'Reader must honor caller restrictions';
  END IF;
END $$;
RESET ROLE;
