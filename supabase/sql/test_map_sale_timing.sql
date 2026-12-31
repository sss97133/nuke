-- Run in an EMPTY disposable database. Local fixture views supply synthetic testimony.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF to_regclass('public.vehicles') IS NOT NULL OR current_database()='postgres' THEN
   RAISE EXCEPTION 'This fixture requires an empty disposable database';
 END IF;
END $$;
DO $$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname=r) THEN EXECUTE format('CREATE ROLE %I',r); END IF;
 END LOOP;
END $$;
CREATE TABLE fixture_options(ready_at timestamptz, conflict boolean, quantity int, extra_results boolean DEFAULT false);
INSERT INTO fixture_options(ready_at,conflict,quantity) VALUES (null,false,7);
CREATE TYPE public.sale_outcome_t AS ENUM ('bid_to','no_sale','sold','unknown','withdrawn');
CREATE VIEW public.vehicles AS SELECT md5(i::text)::uuid AS id,1975 AS year,'Chevrolet'::text AS make,
 'Pickup '||i AS model,i<>6 AS is_public,NULL::timestamptz AS deleted_at,NULL::text AS listing_kind,
 NULL::uuid AS merged_into_vehicle_id,NULL::text AS status,NULL::text AS zip_code,NULL::text AS county FROM public.fixture_options,generate_series(1,quantity) i;
CREATE FUNCTION public.map_listing_coverage_ready(text,int,int) RETURNS boolean LANGUAGE sql AS $$
 SELECT ready_at IS NOT NULL OR ($1 IS NOT NULL AND $2 IS NOT NULL AND $3 BETWEEN $2 AND $2+2)
 FROM public.fixture_options
$$;
CREATE VIEW public.timing_fixture AS SELECT md5(i::text)::uuid AS id,'CO'::text AS state,NULL::text AS county_fips,
 NULL::text AS zip,'Alamosa'::text AS city,'city'::text AS place_precision,'listing_location_text'::text AS place_basis,
 CASE WHEN i=7 THEN 'classified' ELSE 'bat' END AS source,'https://lot.test/item/'||i AS listing_url,
 CASE WHEN i<>5 THEN '2020-11-23 13:05Z'::timestamptz END AS posted_at,NULL::timestamptz AS observed_at
 FROM public.fixture_options,generate_series(1,quantity) i;
CREATE FUNCTION public.map_listing_members(text,text,text,text,text,text,int,int,timestamptz,timestamptz)
RETURNS SETOF public.timing_fixture LANGUAGE sql AS $$
 SELECT * FROM public.timing_fixture WHERE ($1 IS NULL OR state=$1) AND ($9 IS NULL OR posted_at>=$9)
 AND ($10 IS NULL OR posted_at<$10)
$$;
CREATE FUNCTION public.map_listing_url_key(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
 SELECT regexp_replace(regexp_replace($1,'^https?://(www\.)?','','i'),'/+$','')
$$;
CREATE VIEW public.auction_events_canonical AS SELECT md5(('a'||i)::text)::uuid AS id,md5(i::text)::uuid AS vehicle_id,
 'bat'::text AS source,CASE WHEN i=7 THEN 'https://lot.test/other' ELSE 'https://www.lot.test/item/'||i||'/' END AS source_url,
 '2020-11-30 12:00Z'::timestamptz AS auction_end_date,
 CASE WHEN i=2 THEN 'reserve_not_met' WHEN i=3 THEN 'no_sale' ELSE 'sold' END AS outcome,
 50000::numeric AS winning_bid,CASE WHEN i=4 THEN 'CAD' ELSE 'USD' END AS currency_code,
 false AS price_basis_conflict,50000::numeric AS hammer_price FROM generate_series(1,7) i;
CREATE VIEW public.vehicle_events AS SELECT md5('conflict')::uuid AS id,md5('1')::uuid AS vehicle_id,
 'https://lot.test/item/1'::text AS source_url,NULL::uuid AS duplicate_of_event_id,NULL::text AS identity_check,
 NULL::text[] AS source_suspect,'no_sale'::public.sale_outcome_t AS sale_outcome,'https://lot.test/item/1'::text AS sale_outcome_source_url,
 null::text AS sale_truth_role,'unsold'::text AS event_status,NULL::text AS price_verification,NULL::numeric AS final_price,NULL::timestamptz AS sold_at,
 NULL::text AS sold_at_precision,NULL::text AS currency_code,NULL::boolean AS price_basis_conflict,NULL::numeric AS hammer_price,
 NULL::text AS price_kind,NULL::jsonb AS metadata,NULL::timestamptz AS ended_at
 FROM public.fixture_options WHERE conflict
 UNION ALL
 SELECT md5('event'||n)::uuid,md5(n::text)::uuid,'https://lot.test/item/'||n,NULL::uuid,NULL::text,
   CASE WHEN n=8 THEN ARRAY['sold_at']::text[] END,
   CASE WHEN n IN (7,9,12) THEN 'bid_to'::public.sale_outcome_t WHEN n IN (8,10,11,13) THEN 'sold'::public.sale_outcome_t END,
   'https://lot.test/item/'||n,NULL::text,CASE WHEN n=8 OR n>=10 THEN 'sold' ELSE 'unsold' END,
   CASE WHEN n IN (10,12) THEN 'contradicted' ELSE 'verified' END,
   CASE WHEN n IN (8,10) THEN 25000::numeric END,CASE WHEN n=8 OR n>=10 THEN '2020-12-03T14:00Z'::timestamptz END,
   CASE WHEN n=10 THEN 'month' ELSE 'day' END,'USD',false,CASE WHEN n IN (8,10) THEN 25000::numeric END,
   CASE WHEN n=3 THEN 'high_bid_unsold' END,
   CASE WHEN n=3 THEN '{"no_sale_corrections":[{"house_citation":"https://lot.test/item/3"}]}'::jsonb
        WHEN n=9 THEN '{"ended_at_precision":"month"}'::jsonb WHEN n=10 THEN '{"sold_at_precision":"day"}'::jsonb
        WHEN n=11 THEN '{"sold_at_precision":"month"}'::jsonb WHEN n=13 THEN '{"sold_at_method":"lot_page"}'::jsonb END,
   CASE WHEN n=3 THEN '2020-12-01'::timestamptz WHEN n=12 THEN '2020-12-04'::timestamptz ELSE '2020-12-02'::timestamptz END
 FROM public.fixture_options CROSS JOIN unnest(ARRAY[3,7,8,9,10,11,12,13]) AS n WHERE extra_results;
CREATE FUNCTION public.vehicle_event_comp_excluded(uuid,text[]) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION public.record_is_quarantined(text,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_event_low_trust(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
\ir ../migrations/20261205002000_map_sale_timing.sql
\ir ../migrations/20261205004000_map_sale_timing_scope.sql
\ir ../migrations/20261231001100_map_sale_timing_read_ahead.sql
\ir ../migrations/20261231001100_map_sale_timing_read_ahead.sql
SET ROLE anon;
DO $$ BEGIN
 IF map_sale_timing()->>'status'<>'indexing' THEN RAISE EXCEPTION 'unfinished index'; END IF;
 IF map_sale_timing('{"p_make":"GM","p_year_min":1975,"p_year_max":1976}')->>'status'<>'ready' THEN
   RAISE EXCEPTION 'complete narrow lookup withheld during catalog initialization';
 END IF;
END $$;
RESET ROLE;
UPDATE fixture_options SET ready_at=now();
SET ROLE anon;
DO $$ DECLARE r jsonb; b jsonb; BEGIN
 r:=map_sale_timing('{"p_state":"CO","p_coarse_only":true}');
 IF (r->>'as_of')::timestamptz IS DISTINCT FROM statement_timestamp() THEN RAISE EXCEPTION 'missing calculation clock'; END IF;
 SELECT value INTO b FROM jsonb_array_elements(r->'buckets') WHERE value->>'bucket'='1';
 IF (r->>'total')::int IS DISTINCT FROM 6 OR (b->>'listings')::int IS DISTINCT FROM 5 OR (b->>'known')::int<>3 OR (b->>'sold')::int<>2
 OR (b->>'priced')::int<>1 OR (b->>'hammer')::numeric<>50000 OR (b->>'days')::numeric<>7
 OR (b->>'sold_share')::numeric<>66.7 THEN RAISE EXCEPTION 'cohort mismatch %',r; END IF;
 IF map_sale_timing('{"p_state":"CO","p_city":"Alamosa","p_coarse_only":true}')->>'total' IS DISTINCT FROM '0'
 OR map_sale_timing('{"p_state":"CO","p_zip":"80904","p_coarse_only":true}')->>'total' IS DISTINCT FROM '0'
 THEN RAISE EXCEPTION 'a terminal area has no smaller-area bucket'; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',1);
 IF jsonb_array_length(r->'records')<>3 THEN RAISE EXCEPTION 'wrong denominator records %',r; END IF;
 r:=map_sale_timing('{}','month','classified','listings',11);
 IF r->>'total'<>'1' OR r#>>'{records,0,outcome}' IS NOT NULL THEN RAISE EXCEPTION 'wrong sale borrowed'; END IF;
 r:=map_sale_timing('{}','month',NULL,'sold_share',11,0,NULL,'result');
 IF jsonb_array_length(r->'records')<>4 OR r#>>'{records,0,group_day}' IS DISTINCT FROM '2020-11-30'
 THEN RAISE EXCEPTION 'wrong result clock %',r; END IF;
 IF map_sale_timing('{}','weekday',NULL,'listings',1,0,'old')->>'status'<>'changed' THEN RAISE EXCEPTION 'stale snapshot'; END IF;
 r:=map_sale_timing('{"p_posted_from":"2020-12-01"}');
 IF r->>'total'<>'0' THEN RAISE EXCEPTION 'wrong posted window'; END IF;
END $$;
RESET ROLE;
UPDATE fixture_options SET conflict=true;
SET ROLE anon;
DO $$ DECLARE r jsonb; BEGIN
 r:=map_sale_timing('{}','weekday',NULL,'hammer',1);
 IF jsonb_array_length(r->'records')<>0 THEN RAISE EXCEPTION 'contradicted result leaked'; END IF;
END $$;
RESET ROLE;
UPDATE fixture_options SET quantity=13,extra_results=true,conflict=false;
SET ROLE anon;
DO $$ DECLARE r jsonb; BEGIN
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',2,0,NULL,'result');
 IF r#>>'{records,0,id}' IS DISTINCT FROM md5('3')::uuid::text OR r#>>'{records,0,outcome}' IS DISTINCT FROM 'unsold'
 THEN RAISE EXCEPTION 'missed house-cited no-sale with no published bid %',r; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',3,0,NULL,'result');
 IF jsonb_array_length(r->'records')<>1 OR r#>>'{records,0,id}' IS DISTINCT FROM md5('7')::uuid::text
 THEN RAISE EXCEPTION 'qualified closing day for typed no-sale %',r; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'hammer',0,0,NULL,'result');
 IF r#>>'{records,0,id}' IS DISTINCT FROM md5('8')::uuid::text OR r#>>'{records,0,hammer_usd}' IS DISTINCT FROM '25000'
 OR r#>>'{records,0,days_to_sale}' IS NOT NULL THEN RAISE EXCEPTION 'suspect close must preserve independent sale and price %',r; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',0,0,NULL,'result');
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(r->'records') AS e WHERE e->>'id'=md5('9')::uuid::text AND e->>'group_day' IS NULL)
 THEN RAISE EXCEPTION 'month-grain no-sale placed on a weekday'; END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(r->'records') AS e WHERE e->>'id' IN (md5('11')::uuid::text,md5('13')::uuid::text)
   AND e->>'days_to_sale' IS NULL)<>2 THEN RAISE EXCEPTION 'coarse or missing corrected precision reused the old day'; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',4,0,NULL,'result');
 IF r#>>'{records,0,id}' IS DISTINCT FROM md5('10')::uuid::text OR r#>>'{records,0,days_to_sale}' IS DISTINCT FROM '10'
 OR r#>>'{records,0,hammer_usd}' IS NOT NULL THEN RAISE EXCEPTION 'corrected day or independent cited sale lost %',r; END IF;
 r:=map_sale_timing('{}','weekday',NULL,'sold_share',5,0,NULL,'result');
 IF r#>>'{records,0,id}' IS DISTINCT FROM md5('12')::uuid::text OR r#>>'{records,0,outcome}' IS DISTINCT FROM 'unsold'
 THEN RAISE EXCEPTION 'disputed amount hid the independently cited no-sale %',r; END IF;
END $$;
RESET ROLE;
-- 20261231001100: the three checks run only on rows that state an outcome, and still decide them.
CREATE TABLE fixture_answers AS SELECT 'before'::text AS step,map_sale_timing('{}','weekday',NULL,'sold_share',0,0,NULL,'result') AS r;
CREATE OR REPLACE FUNCTION public.record_is_quarantined(text,uuid) RETURNS boolean LANGUAGE sql AS
 $$ SELECT $1='auction_events' AND $2=md5(('a1')::text)::uuid $$;
INSERT INTO fixture_answers SELECT 'lot quarantined',map_sale_timing('{}','weekday',NULL,'sold_share',0,0,NULL,'result');
CREATE OR REPLACE FUNCTION public.record_is_quarantined(text,uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE OR REPLACE FUNCTION public.vehicle_event_comp_excluded(uuid,text[]) RETURNS boolean LANGUAGE sql AS $$ SELECT $1=md5('event8')::uuid $$;
INSERT INTO fixture_answers SELECT 'event excluded',map_sale_timing('{}','weekday',NULL,'sold_share',0,0,NULL,'result');
CREATE OR REPLACE FUNCTION public.vehicle_event_comp_excluded(uuid,text[]) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE OR REPLACE FUNCTION public.vehicle_event_low_trust(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT $1=md5('event8')::uuid $$;
INSERT INTO fixture_answers SELECT 'event low trust',map_sale_timing('{}','weekday',NULL,'sold_share',0,0,NULL,'result');
CREATE OR REPLACE FUNCTION public.vehicle_event_low_trust(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
DO $$ DECLARE n jsonb; BEGIN
 SELECT jsonb_object_agg(step,(SELECT sum((b->>'known')::int) FROM jsonb_array_elements(r->'buckets') b)) INTO n FROM fixture_answers;
 IF (n->>'lot quarantined')::int<>(n->>'before')::int-1 OR (n->>'event excluded')::int<>(n->>'before')::int-1
 OR (n->>'event low trust')::int<>(n->>'before')::int-1 THEN RAISE EXCEPTION 'a check no longer decides its row %',n; END IF;
 IF current_setting('enable_indexscan')<>'on' THEN RAISE EXCEPTION 'the planner setting leaked to the caller'; END IF;
END $$;
UPDATE fixture_options SET quantity=2005;
SET ROLE anon;
DO $$ BEGIN IF map_sale_timing()->>'status'<>'narrow_search' THEN RAISE EXCEPTION 'truncated comparison'; END IF; END $$;
RESET ROLE;
-- The rollback gives the earlier reader back, and on this fixture both say the same.
UPDATE fixture_options SET quantity=13;
CREATE TABLE fixture_new AS SELECT g,c,s,map_sale_timing('{}',g,s,'sold_share',b,0,NULL,c)-'as_of' AS r,b
 FROM unnest(ARRAY['weekday','month']) g,unnest(ARRAY['posted','result']) c,unnest(ARRAY[NULL,'bat','classified']) s,generate_series(0,7) b;
\ir ../rollbacks/20261231001100_map_sale_timing_read_ahead_down.sql
DO $$ BEGIN
 IF EXISTS(SELECT FROM fixture_new WHERE r IS DISTINCT FROM map_sale_timing('{}',g,s,'sold_share',b,0,NULL,c)-'as_of') THEN
  RAISE EXCEPTION 'the two readers disagree'; END IF;
END $$;
