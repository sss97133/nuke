-- Contract for 20261220160500_cohort_terminal_confirmed_sales. scripts/ci/run-db-contracts.sh test_cohort_terminal_confirmed_sales.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. a lot typed bid_to, no_sale or withdrawn, or whose final_price is flagged, is in none of the price, flow, point and
--      comparable blocks and not in a seller's median; a lot typed sold or unknown, or not typed yet, still is;
--   2. the earlier exclusions hold (unverified, contradicted, duplicate) and a seller's event count still counts every lot;
--   3. anon can call it and reads the stored envelope; every healthy stored envelope is marked due, a failed one is not;
--   4. applying it twice changes nothing; a live body it does not know is refused.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_ database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, verdict boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF verdict IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; RAISE NOTICE 'PASS: %',label; END $$;
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT lpad(to_hex(i),32,'0')::uuid $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO anon;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.role',true),'') $$;

CREATE TYPE public.sale_outcome_t AS ENUM ('sold','bid_to','no_sale','withdrawn','unknown');
CREATE TABLE public.make_model_profiles (subject_id uuid PRIMARY KEY, canonical_make text, canonical_model text, grain text, year integer);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, trim text, mileage integer,
  primary_image_url text, is_public boolean DEFAULT true, deleted_at timestamptz, listing_kind text);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), seller_identifier text,
  event_status text, final_price numeric, price_verification text, sale_truth_role text, currency_code text, fx_to_usd numeric,
  sold_at timestamptz, ended_at timestamptz, created_at timestamptz DEFAULT '2026-01-01', source_platform text, source_url text,
  sale_outcome public.sale_outcome_t, source_suspect text[]);
CREATE FUNCTION public.cohort_members_public(uuid) RETURNS TABLE(vehicle_id uuid) LANGUAGE sql STABLE AS $$ SELECT id FROM public.vehicles $$;
CREATE TABLE public.comment_discoveries (vehicle_id uuid REFERENCES public.vehicles(id), sentiment_score numeric);
CREATE TABLE public.vehicle_production_data (make text, model text, year int, total_produced int, rarity_level text, source_url text, quarantined boolean);
CREATE TABLE public.survival_rate_estimates (make text, model text, year_start int, year_end int, survival_rate numeric, estimated_surviving int, confidence_score numeric);
CREATE TABLE public.projection_event (request_envelope jsonb, retracted_at timestamptz);
CREATE FUNCTION public.project_attribute(uuid,text) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT to_jsonb($2) $$;
CREATE TABLE public.make_model_terminal_snapshot (subject_id uuid PRIMARY KEY, payload jsonb, computed_at timestamptz,
  compute_ms integer, attempted_at timestamptz NOT NULL, last_error text);

INSERT INTO public.make_model_profiles VALUES (pg_temp.uid(100),'Porsche','911','year',2016),(pg_temp.uid(101),'Porsche','911','year',2017);
INSERT INTO public.vehicles (id,year,make,model) SELECT pg_temp.uid(i),2016,'Porsche','911' FROM generate_series(1,10) i;
INSERT INTO public.vehicle_events (id,vehicle_id,seller_identifier,event_status,final_price,price_verification,sale_truth_role,sold_at,source_platform,sale_outcome,source_suspect) VALUES
  (pg_temp.uid(201),pg_temp.uid(1),'one','sold',100000,NULL,NULL,'2026-01-05','bat','sold',NULL),
  (pg_temp.uid(202),pg_temp.uid(2),'one','sold',110000,NULL,NULL,'2026-01-06','bat',NULL,NULL),
  (pg_temp.uid(203),pg_temp.uid(3),'one','sold',120000,NULL,NULL,'2026-01-07','bat','unknown',ARRAY['vehicle_id']),
  (pg_temp.uid(204),pg_temp.uid(4),'one','sold',160,NULL,NULL,'2026-01-07','bat','bid_to',ARRAY['final_price']),
  (pg_temp.uid(205),pg_temp.uid(5),'one','sold',161,NULL,NULL,'2026-01-07','bat','no_sale',NULL),
  (pg_temp.uid(206),pg_temp.uid(6),'one','sold',162,NULL,NULL,'2026-01-07','bat','withdrawn',NULL),
  (pg_temp.uid(207),pg_temp.uid(7),'one','sold',163,NULL,NULL,'2026-01-07','bat','sold',ARRAY['final_price']),
  (pg_temp.uid(208),pg_temp.uid(8),'one','sold',164,'unverified',NULL,'2026-01-07','bat','sold',NULL),
  (pg_temp.uid(209),pg_temp.uid(9),'one','sold',165,'contradicted',NULL,'2026-01-07','bat','sold',NULL),
  (pg_temp.uid(210),pg_temp.uid(10),'one','sold',166,NULL,'duplicate','2026-01-07','bat','sold',NULL);
INSERT INTO public.make_model_terminal_snapshot VALUES
  (pg_temp.uid(100),'{"stored":true}',now(),10,now(),NULL),(pg_temp.uid(101),NULL,NULL,NULL,now(),'timeout');

\ir ../migrations/20261220160500_cohort_terminal_confirmed_sales.sql

CREATE TEMP TABLE answer AS SELECT public.get_make_model_terminal_by_subject(pg_temp.uid(100)) AS j;
SELECT pg_temp.ok('only lots that sold are priced',
 (SELECT (j#>>'{price_distribution,n}')::int=3 AND (j#>>'{price_distribution,min}')::numeric=100000
     AND (j#>>'{price_distribution,median}')::numeric=110000 AND (j#>>'{price_distribution,max}')::numeric=120000 FROM answer));
SELECT pg_temp.ok('flow, points and comparables hold the same three lots',
 (SELECT (j#>>'{market_flow,series,0,sales}')::int=3 AND jsonb_array_length(j#>'{market_flow,series}')=1
     AND (SELECT array_agg((p->>'price')::numeric ORDER BY (p->>'price')::numeric) FROM jsonb_array_elements(j#>'{price_points,points}') p)=ARRAY[100000,110000,120000]::numeric[]
     AND (SELECT array_agg((c->>'sale_price')::numeric ORDER BY (c->>'sale_price')::numeric) FROM jsonb_array_elements(j#>'{comps,rows}') c)=ARRAY[100000,110000,120000]::numeric[]
  FROM answer));
SELECT pg_temp.ok('a seller keeps every lot in the count, and only sales in the median',
 (SELECT (j#>>'{dealer_flow,top,0,events}')::int=10 AND (j#>>'{dealer_flow,top,0,median_price}')::numeric
     =(SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY final_price) FROM public.vehicle_events WHERE sale_outcome IS DISTINCT FROM 'bid_to'
        AND sale_outcome IS DISTINCT FROM 'no_sale' AND sale_outcome IS DISTINCT FROM 'withdrawn' AND NOT ('final_price'=ANY(coalesce(source_suspect,'{}'))))
  FROM answer));
SELECT pg_temp.ok('healthy envelopes are due again and a failed one keeps its clock',
 (SELECT bool_and(CASE WHEN last_error IS NULL THEN attempted_at < now()-interval '72 hours' ELSE attempted_at > now()-interval '1 hour' END)
  FROM public.make_model_terminal_snapshot));

SET request.jwt.claim.role='anon';
SET ROLE anon;
SELECT pg_temp.ok('anon reads the stored envelope',(SELECT (public.get_make_model_terminal_by_subject(lpad(to_hex(100),32,'0')::uuid)->>'stored')::boolean));
RESET ROLE;
RESET request.jwt.claim.role;

CREATE TEMP TABLE body AS SELECT pg_get_functiondef('public.get_make_model_terminal_by_subject(uuid)'::regprocedure) AS def;
\ir ../migrations/20261220160500_cohort_terminal_confirmed_sales.sql
SELECT pg_temp.ok('applying it twice changes nothing',
 (SELECT def=pg_get_functiondef('public.get_make_model_terminal_by_subject(uuid)'::regprocedure) FROM body));

DO $$ BEGIN EXECUTE (SELECT replace(def,'v_subject uuid := p_subject_id;','v_subject uuid := p_subject_id; -- someone else''s change') FROM body); END $$;
UPDATE body SET def=pg_get_functiondef('public.get_make_model_terminal_by_subject(uuid)'::regprocedure);
\set ON_ERROR_STOP off
\echo 'expected next: ERROR the live reader changed'
\ir ../migrations/20261220160500_cohort_terminal_confirmed_sales.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('an unknown live body is refused and kept',
 (SELECT def=pg_get_functiondef('public.get_make_model_terminal_by_subject(uuid)'::regprocedure) FROM body));
