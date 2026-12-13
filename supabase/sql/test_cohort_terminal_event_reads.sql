-- PG17, scripts/ci/run-db-contracts.sh test_cohort_terminal_event_reads.sql
\set ON_ERROR_STOP on
SELECT current_database() = 'dm_refinement_cohort_terminal_event_reads'
   AND current_setting('server_version_num')::int / 10000 = 17
   AND (inet_server_addr() IS NULL OR :'HOST' = 'localhost')
   AND NOT EXISTS (SELECT FROM pg_extension WHERE extname = 'pg_cron')
   AND NOT EXISTS (SELECT FROM pg_class WHERE relnamespace = 'public'::regnamespace)
   AND NOT EXISTS (SELECT FROM pg_proc WHERE pronamespace = 'public'::regnamespace) AS disposable \gset
\if :disposable
\else
  DO $$ BEGIN RAISE EXCEPTION 'Requires empty local PG17 dm_refinement_cohort_terminal_event_reads'; END $$;
\endif
SET plpgsql.check_asserts = on;
SET timezone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.role',true),'')
$$;

-- Use the actual cohort helpers through the same fixture as the public popup.
CREATE TABLE public.canonical_models (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, canonical_model text, aliases text[], year_start integer, year_end integer);
CREATE TABLE public.make_model_profiles (
  subject_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_make text, canonical_model text, grain text, year integer,
  year_start integer, year_end integer, canonical_model_id uuid REFERENCES public.canonical_models(id),
  comparison_scope_status text, comparison_scope_basis text);
CREATE TABLE public.test_inventory (
  id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean DEFAULT true,
  deleted_at timestamptz, listing_kind text, primary_image_url text, mileage integer, owner_id uuid,
  sale_status text DEFAULT 'available', auction_outcome text, reserve_status text,
  sale_price numeric, bat_sold_price numeric, sold_price numeric, winning_bid numeric, high_bid numeric,
  asking_price numeric, sale_date date, bat_sale_date date, listing_updated_at timestamptz,
  listing_posted_at timestamptz, nuke_estimate numeric, nuke_estimate_confidence integer,
  valuation_calculated_at timestamptz, canonical_outcome text, canonical_platform text DEFAULT 'bat',
  listing_url text, bat_auction_url text, platform_url text, discovery_url text,
  notes text, import_metadata jsonb, created_at timestamptz DEFAULT '2026-10-03',
  auction_end_date text, heat_score numeric, deal_score numeric);
ALTER TABLE public.test_inventory ADD COLUMN trim text;
CREATE TABLE public.test_events (
  vehicle_id uuid REFERENCES public.test_inventory(id), started_at timestamptz, current_price numeric, event_type text,
  source_platform text DEFAULT 'fixture', source_url text, sold_at timestamptz, ended_at timestamptz,
  created_at timestamptz DEFAULT '2025-01-03', event_status text DEFAULT 'sold', final_price numeric, currency_code text,
  fx_to_usd numeric, price_verification text, sale_truth_role text, seller_identifier text);
CREATE TABLE public.auction_comments (
  id uuid PRIMARY KEY, auction_event_id uuid, vehicle_id uuid REFERENCES public.test_inventory(id), posted_at timestamptz, is_seller boolean, comment_type text,
  external_identity_id uuid, source_url text, comment_text text, bid_amount numeric);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.test_inventory(id));
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY, source_comment_id uuid, content_text text, structured_data jsonb, confidence_score numeric,
  observed_at timestamptz, ingested_at timestamptz, agent_model text, extraction_method text, vehicle_id uuid REFERENCES public.test_inventory(id), kind text,
  is_superseded boolean);
CREATE TABLE public.comment_claims_progress (comment_id uuid PRIMARY KEY, llm_processed boolean, extraction_version text, processed_at timestamptz);
CREATE TABLE public.test_sentiment (vehicle_id uuid REFERENCES public.test_inventory(id), raw_extraction jsonb,
  overall_sentiment text, sentiment_score numeric, comment_count integer, discovered_at timestamptz);
CREATE TABLE public.description_discoveries (vehicle_id uuid REFERENCES public.test_inventory(id), raw_extraction jsonb, discovered_at timestamptz);
CREATE TABLE public.vehicle_production_data (
  make text, model text, year int, total_produced int, rarity_level text, source_url text, quarantined boolean);
CREATE TABLE public.survival_rate_estimates (
  make text, model text, year_start int, year_end int, survival_rate numeric, estimated_surviving int, confidence_score numeric);
CREATE TABLE public.test_projections (request_envelope jsonb, retracted_at timestamptz);
CREATE FUNCTION public.project_attribute(uuid,text) RETURNS text LANGUAGE sql STABLE AS $$ SELECT $2 $$;
-- Synthetic relations only. The reader sees these fixtures through views.
CREATE VIEW public.vehicles AS SELECT * FROM public.test_inventory;
CREATE VIEW public.vehicle_events AS SELECT * FROM public.test_events;
CREATE VIEW public.comment_discoveries AS SELECT * FROM public.test_sentiment;
CREATE VIEW public.projection_event AS SELECT * FROM public.test_projections;
\ir helpers/popup_vehicle_intel_live_20261014.sql
\ir ../migrations/20261014052500_popup_vehicle_intel_public_cohort.sql
\ir ../migrations/20261025235000_make_model_terminal_sold_usd.sql
ALTER FUNCTION public.get_make_model_terminal(text,text,integer,text) RENAME TO old_terminal;
\ir ../migrations/20261025235000_make_model_terminal_sold_usd.sql
GRANT EXECUTE ON FUNCTION public.get_make_model_terminal(text,text,integer,text) TO anon, authenticated, service_role;
CREATE TEMP TABLE original AS SELECT oid,proacl,proowner,provolatile,prosecdef,proconfig,proargnames,prorettype
FROM pg_proc WHERE oid='public.get_make_model_terminal(text,text,integer,text)'::regprocedure;
\ir ../migrations/20261213082000_cohort_terminal_event_reads.sql
\ir ../migrations/20261213082000_cohort_terminal_event_reads.sql

CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT lpad(to_hex(i),32,'0')::uuid $$;
DO $$ BEGIN
  ASSERT EXISTS (SELECT FROM original b JOIN pg_proc p USING (oid)
    WHERE (b.proacl,b.proowner,b.provolatile,b.prosecdef,b.proconfig,b.proargnames,b.prorettype)
      IS NOT DISTINCT FROM (p.proacl,p.proowner,p.provolatile,p.prosecdef,p.proconfig,p.proargnames,p.prorettype)),
      'API, role access or definer settings changed';
END $$;

BEGIN;
INSERT INTO canonical_models (id, make, canonical_model, aliases)
VALUES (pg_temp.uid(100),'Sample','Alpha',ARRAY['A-1','Alpha+','A.1']);
INSERT INTO make_model_profiles (subject_id,canonical_make,canonical_model,grain,year,year_start,year_end,canonical_model_id) VALUES
  (pg_temp.uid(101),'Sample','Alpha','year',1980,NULL,NULL,pg_temp.uid(100)),
  (pg_temp.uid(102),'Sample','Alpha','generation',NULL,1979,1981,pg_temp.uid(100)),
  (pg_temp.uid(103),'Sample','Alpha','model',NULL,1978,1982,pg_temp.uid(100)),
  (pg_temp.uid(104),'Sample','Rare','year',1980,NULL,NULL,NULL),
  (pg_temp.uid(105),'Sample','Empty','year',1980,NULL,NULL,NULL);
INSERT INTO test_inventory (id,year,make,model,trim,is_public,deleted_at,listing_kind,mileage)
SELECT pg_temp.uid(i), CASE i WHEN 8 THEN 1979 WHEN 9 THEN 1981 WHEN 10 THEN 1982 ELSE 1980 END,
  CASE WHEN i=11 THEN 'Other' ELSE 'SAMPLE' END,
  CASE i WHEN 1 THEN 'A-1 LX' WHEN 2 THEN 'a.1' WHEN 6 THEN 'AlphaNumeric' WHEN 7 THEN 'AX1'
         WHEN 12 THEN 'Rare' ELSE 'Alpha' END,
  'trim',i<>3,CASE WHEN i=4 THEN now() END,CASE WHEN i=5 THEN 'non_vehicle_item' END,i*123
FROM generate_series(1,12) i;
INSERT INTO test_events (vehicle_id,final_price,sold_at,seller_identifier)
SELECT pg_temp.uid(i),100*i,'2024-01-01','one' FROM generate_series(1,11) i;
-- Same vehicle, different sale. Preserve missing dates in points only. Seller
-- counts include unsold and excluded prices, unlike the four sale blocks.
INSERT INTO test_events
  (vehicle_id,final_price,ended_at,currency_code,fx_to_usd,event_status,price_verification,sale_truth_role,seller_identifier)
VALUES
  (pg_temp.uid(1),401,'2024-04-04','eur',1.25,'sold','verified',NULL,'one'),
  (pg_temp.uid(2),300,NULL,'usd',NULL,'sold',NULL,NULL,'two'),
  (pg_temp.uid(2),800,'2024-05-02','GBP',NULL,'sold',NULL,NULL,'two'),
  (pg_temp.uid(2),900,'2024-05-02',NULL,NULL,'unsold',NULL,NULL,'two'),
  (pg_temp.uid(1),700,'2024-05-02',NULL,NULL,'sold','unverified',NULL,'one'),
  (pg_temp.uid(1),710,'2024-05-02',NULL,NULL,'sold','contradicted',NULL,'one'),
  (pg_temp.uid(2),720,'2024-05-02',NULL,NULL,'sold',NULL,'duplicate','one'),
  (pg_temp.uid(2),0,'2024-05-02',NULL,NULL,'sold',NULL,NULL,'');
INSERT INTO test_sentiment (vehicle_id,sentiment_score) VALUES (pg_temp.uid(1),0.7),(pg_temp.uid(3),0.1);
INSERT INTO vehicle_production_data VALUES ('Sample','Alpha',1980,200,'low','https://example.test',false),
  ('Sample','Alpha',1980,350,'high','https://example.test',true);
INSERT INTO survival_rate_estimates VALUES ('Sample','Alpha',1980,1981,0.5,100,0.8);
INSERT INTO test_projections SELECT jsonb_build_object('attribute','curated','subject_kind','make_model',
  'subject_id',pg_temp.uid(101)),NULL;

CREATE FUNCTION pg_temp.compare_terminals() RETURNS void LANGUAGE plpgsql AS $$
DECLARE a record; expected jsonb; actual jsonb;
BEGIN
  FOR a IN SELECT * FROM (VALUES
    ('sample','Alpha',1980,'year'), ('Sample','A-1',1980,'year'), ('Sample','a.1',1980,'year'),
    ('Sample','Alpha',NULL,'generation'), ('Sample','Alpha',NULL,'model'),
    ('Sample','Rare',1980,'year'), ('Sample','Empty',1980,'year'),
    ('Sample','Missing',1980,'year'), ('Sample','Alpha',2000,'year'),
    ('Unknown','Alpha',1980,'year'), ('Sample','Alpha',NULL,'year')
  ) v(mk,model,yr,grain) LOOP
    expected := old_terminal(a.mk,a.model,a.yr,a.grain);
    actual := get_make_model_terminal(a.mk,a.model,a.yr,a.grain);
    ASSERT actual IS NOT DISTINCT FROM expected, format('terminal changed for %s under %s',a,current_user);
  END LOOP;
  actual := get_make_model_terminal('Sample','Alpha',1980);
  ASSERT actual#>>'{cohort_count,value}'='2' AND actual#>>'{price_distribution,n}'='4'
     AND actual#>>'{price_distribution,median}'='250' AND actual#>>'{price_distribution,max}'='501'
     AND actual#>>'{price_points,n_dated}'='3' AND actual#>>'{comps,n}'='3'
     AND actual#>>'{price_points,points,2,date_exact}'='false'
     AND actual#>>'{dealer_flow,top,0,events}'='6' AND actual#>>'{sentiment,n}'='1'
     AND actual#>>'{production,total_produced}'='200' AND actual#>>'{survival,estimated_surviving}'='100';
  ASSERT jsonb_array_length(actual->'cited_fields') = (CASE WHEN current_user='service_role' THEN 1 ELSE 0 END);
  ASSERT get_make_model_terminal('Sample','Alpha',NULL,'generation')#>>'{cohort_count,value}'='4';
  ASSERT get_make_model_terminal('Sample','Alpha',NULL,'model')#>>'{cohort_count,value}'='5';
  ASSERT get_make_model_terminal('Sample','Missing',1980)->>'resolved'='false';
END $$;
SET LOCAL ROLE anon;
SET LOCAL request.jwt.claim.role = 'anon';
SELECT pg_temp.compare_terminals();
SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.role = 'authenticated';
SELECT pg_temp.compare_terminals();
SET LOCAL ROLE service_role;
SET LOCAL request.jwt.claim.role = 'service_role';
SELECT pg_temp.compare_terminals();
RESET ROLE;

-- One large fixture to catch clipping, extra source rows and the generic plan.
SET LOCAL plan_cache_mode = force_generic_plan;
INSERT INTO test_events (vehicle_id,final_price,sold_at)
SELECT pg_temp.uid(1),10000+i,now() FROM generate_series(1,1200) i;
DO $$
DECLARE a jsonb := get_make_model_terminal('Sample','Alpha',1980);
BEGIN
  ASSERT a=old_terminal('Sample','Alpha',1980);
  ASSERT jsonb_array_length(a#>'{comps,rows}')=1203 AND jsonb_array_length(a#>'{price_points,points}')=1204;
END $$;
ROLLBACK;
