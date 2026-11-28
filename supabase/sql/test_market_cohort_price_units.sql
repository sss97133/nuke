-- PostgreSQL 17; synthetic records only, in an empty disposable database.
-- Exercises the actual existing comparison helper before and after the migration.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* PostgreSQL 17 database';
  END IF;
END $$;

SET statement_timeout = '5s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.uid(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS
$$ SELECT ('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid $$;
CREATE FUNCTION pg_temp.ok(label text, pass boolean) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN IF pass IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;
CREATE TYPE public.price_basis_t AS ENUM('hammer','gross_incl_premium','net_to_owner','unknown');
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,vin text,is_public boolean,deleted_at timestamptz);
CREATE TABLE public.data_sets(id uuid PRIMARY KEY,set_kind text,set_key text,label text);
CREATE TABLE public.data_set_members(id bigserial PRIMARY KEY,set_id uuid,vehicle_id uuid REFERENCES public.vehicles(id),member_type text,state text,basis_detail jsonb);
CREATE TABLE public.auction_events(id uuid PRIMARY KEY,vehicle_id uuid REFERENCES public.vehicles(id),canonical_listing_url text,source_url text,
  outcome text,auction_end_date timestamptz,currency_code text,high_bid numeric,hammer_price numeric,
  gross_price numeric,net_to_owner numeric,raw_data jsonb,duplicate_of uuid);
CREATE VIEW public.auction_events_canonical WITH(security_invoker=true) AS
  SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
CREATE TABLE public.vehicle_events(vehicle_id uuid REFERENCES public.vehicles(id),source_url text,sale_outcome text);
CREATE FUNCTION public.auction_event_typed_not_sold(v uuid,u text) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS(SELECT 1 FROM public.vehicle_events e WHERE e.vehicle_id=v AND e.source_url=u
  AND e.sale_outcome NOT IN('sold','unknown')) $$;
CREATE TABLE public.fixture_fx(currency text PRIMARY KEY,rate numeric,rate_date date);
CREATE FUNCTION public.fx_usd_rate(p_currency text,p_on date)
RETURNS TABLE(rate numeric,rate_date date,source text,source_url text) LANGUAGE sql STABLE AS
$$ SELECT f.rate,coalesce(f.rate_date,p_on),'fixture',NULL::text FROM public.fixture_fx f WHERE f.currency=p_currency $$;

\ir ../migrations/20261123184000_data_set_comps_event_from_basis.sql
CREATE TEMP TABLE before_metadata AS SELECT proacl,prosecdef,provolatile,proconfig
  FROM pg_proc WHERE oid='public.data_set_comps_one(uuid,uuid,price_basis_t)'::regprocedure;

INSERT INTO public.data_sets VALUES
 (pg_temp.uid(900),'engine_cid','fixture:427',NULL),
 (pg_temp.uid(901),'engine_cid','fixture:350',NULL),
 (pg_temp.uid(902),'comment_theme','fixture_theme',NULL),
 (pg_temp.uid(903),'engine_cid','fixture:empty',NULL);
INSERT INTO public.vehicles
SELECT pg_temp.uid(n),'VIN'||n,true,NULL FROM generate_series(1,32)n;
INSERT INTO public.vehicles VALUES(pg_temp.uid(800),'VIN18',true,NULL);
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.uid(16);
UPDATE public.vehicles SET deleted_at=now() WHERE id=pg_temp.uid(17);
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail)
SELECT pg_temp.uid(900),pg_temp.uid(n),'vehicle','active','{}' FROM generate_series(1,32)n;
-- A second witness is not a second vehicle or listing.
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail)
VALUES(pg_temp.uid(900),pg_temp.uid(1),'vehicle','active','{}');

INSERT INTO public.fixture_fx VALUES
 ('USD',1,NULL),('GBP',1.25,NULL),('CAD',-1,NULL),('AUD','Infinity',NULL),
 ('CHF','NaN',NULL),('EUR',1.1,'2099-01-01');
CREATE TEMP TABLE cases(n integer PRIMARY KEY,amount numeric,currency text,expected_exclusion text,expected_usd numeric);
INSERT INTO cases VALUES
 (1,100,'USD',NULL,100),(2,80,'GBP',NULL,100),
 (3,20000,NULL,'currency_unknown',NULL),(4,20000,'','currency_unknown',NULL),
 (5,20000,'gbp','currency_invalid',NULL),(6,20000,'JPY','fx_unavailable',NULL),
 (7,20000,'EUR','fx_unavailable',NULL),(8,20000,'GBP','fx_date_unknown',NULL),
 (9,NULL,'USD','amount_missing',NULL),(10,0,'USD','amount_invalid',NULL),
 (11,-1,'USD','amount_invalid',NULL),(12,'NaN','USD','amount_invalid',NULL),
 (13,'Infinity','USD','amount_invalid',NULL),(14,20000,'CAD','fx_unavailable',NULL),
 (15,999,'USD',NULL,NULL),(16,999999,'USD',NULL,NULL),(17,999999,'USD',NULL,NULL),
 (18,500,'USD',NULL,500),(19,999999,'USD',NULL,NULL),(20,999999,'USD',NULL,NULL),
 (21,999999,'USD',NULL,NULL),(22,123,'USD',NULL,NULL),
 (23,20000,'CHF','fx_unavailable',NULL),(24,20000,'AUD','fx_unavailable',NULL),
 (25,20000,'US D','currency_invalid',NULL),(26,20000,'   ','currency_unknown',NULL),
 (27,'-Infinity','USD','amount_invalid',NULL),(28,20000,'ZZZ','fx_unavailable',NULL),
 (29,20000,'USD',NULL,NULL),(30,999999,'USD',NULL,NULL),
 (31,300,'USD',NULL,300),(32,0.25,'USD',NULL,0.25);
INSERT INTO public.auction_events
SELECT pg_temp.uid(n+100),pg_temp.uid(n),NULL,'https://example.test/lot/'||n,
  CASE WHEN n IN(15,19,30) THEN 'reserve_not_met' WHEN n=22 THEN NULL ELSE 'sold' END,
  CASE WHEN n=8 THEN NULL WHEN n=31 THEN '2024-12-31T23:30:00Z'::timestamptz ELSE '2026-01-02T12:00:00Z' END,
  currency,CASE WHEN n=30 THEN 'Infinity'::numeric ELSE amount END,
  amount,amount*1.2,amount*0.9,'{}',NULL FROM cases;
-- Same listing under two aliases, metadata duplicate, canonical duplicate and a
-- typed no-sale conflicting with the old sold state: none supplies a sold price.
UPDATE public.auction_events SET source_url='https://example.test/lot/1/' WHERE id=pg_temp.uid(119);
UPDATE public.auction_events SET raw_data='{"duplicate_of":"retained-source-id"}' WHERE id=pg_temp.uid(120);
UPDATE public.auction_events SET duplicate_of=pg_temp.uid(101) WHERE id=pg_temp.uid(121);
INSERT INTO public.vehicle_events VALUES(pg_temp.uid(29),'https://example.test/lot/29','reserve_not_met');
-- A separate single-lot set exercises independent fee bases and comment-keyed
-- episode routing without treating the whole vehicle history as that comment.
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail) VALUES
 (pg_temp.uid(901),pg_temp.uid(1),'vehicle','active','{}'),
 (pg_temp.uid(902),pg_temp.uid(1),'auction_comment','active',jsonb_build_object('auction_event_id',pg_temp.uid(101)));

CREATE TEMP TABLE old_payload AS SELECT public.data_set_comps_one(pg_temp.uid(900),NULL,'hammer') AS j;
SELECT pg_temp.ok('baseline actually pools unknown-currency amounts into USD',
  (SELECT (j#>>'{sold,n_currency_unknown}')::int>0 FROM old_payload));

\ir ../migrations/20261128140104_market_cohort_price_units.sql

CREATE TEMP TABLE results AS SELECT public.data_set_comps_one(pg_temp.uid(900),NULL,'hammer') AS j;
SELECT pg_temp.ok('ownership characteristics, existing ACL and caller settings are preserved',
 (SELECT p.proacl IS NOT DISTINCT FROM b.proacl AND p.prosecdef=b.prosecdef AND p.provolatile=b.provolatile
   AND p.proconfig IS NOT DISTINCT FROM b.proconfig FROM pg_proc p CROSS JOIN before_metadata b
   WHERE p.oid='public.data_set_comps_one(uuid,uuid,price_basis_t)'::regprocedure));
SELECT pg_temp.ok('helper remains inaccessible to public clients',
 NOT has_function_privilege('anon','public.data_set_comps_one(uuid,uuid,price_basis_t)','EXECUTE')
 AND NOT has_function_privilege('authenticated','public.data_set_comps_one(uuid,uuid,price_basis_t)','EXECUTE'));
SELECT pg_temp.ok('only the five explicitly usable price claims enter USD statistics',
 (SELECT (j#>>'{sold,n}')::int=5 AND (j#>>'{sold,median}')::numeric=100
   AND (j#>>'{sold,min}')::numeric=0.25 AND (j#>>'{sold,max}')::numeric=500 FROM results));
SELECT pg_temp.ok('eligible, excluded and retained sold listing counts partition',
 (SELECT (j#>>'{price_measurement,retained_sold_listings}')::int
    =(j#>>'{price_measurement,eligible_usd_price_claims}')::int+(j#>>'{price_measurement,excluded_price_claims}')::int FROM results));
SELECT pg_temp.ok('all exclusion counts agree with explicit independent input cases',
 (SELECT j#>'{price_measurement,exclusions}'=(SELECT jsonb_object_agg(expected_exclusion,n)
   FROM(SELECT expected_exclusion,count(*) n FROM cases WHERE expected_exclusion IS NOT NULL GROUP BY expected_exclusion)q) FROM results));
SELECT pg_temp.ok('unknown currencies are excluded and still counted',
 (SELECT (j#>>'{sold,n_currency_unknown}')::int=3 FROM results));
SELECT pg_temp.ok('every price statistic declares the retained-claim qualification limit',
 (SELECT j#>>'{price_measurement,unit}'='USD'
  AND (j#>>'{price_measurement,source_qualified}')::boolean IS FALSE
  AND (j#>>'{price_measurement,at_sale_configuration_qualified}')::boolean IS FALSE
  AND (j#>>'{price_measurement,settlement_qualified}')::boolean IS FALSE
  AND (j#>>'{price_measurement,profit_supported}')::boolean IS FALSE FROM results));
SELECT pg_temp.ok('all period counts use the same eligible inputs',
 (SELECT (SELECT sum((p->>'n')::int) FROM jsonb_array_elements(j->'sold_by_period')p)=(j#>>'{sold,n}')::int FROM results));
SELECT pg_temp.ok('native GBP remains separate even where FX is missing a usable close date',
 (SELECT (SELECT (p->>'n')::int FROM jsonb_array_elements(j->'native_currency_claims')p WHERE p->>'currency_code'='GBP')=2 FROM results));
SELECT pg_temp.ok('native USD median is not polluted by unknown currency',
 (SELECT NOT EXISTS(SELECT FROM jsonb_array_elements(j->'native_currency_claims')p WHERE p->>'currency_code' IS NULL)
  AND (SELECT (p->>'median')::numeric FROM jsonb_array_elements(j->'native_currency_claims')p WHERE p->>'currency_code'='USD')=200 FROM results));
SELECT pg_temp.ok('source evidence is bounded with explicit omissions',
 (SELECT jsonb_array_length(j->'price_evidence')=20 AND (j#>>'{price_measurement,evidence_returned}')::int=20
  AND (j#>>'{price_measurement,evidence_omitted}')::int=(j#>>'{price_measurement,retained_sold_listings}')::int-20 FROM results));
SELECT pg_temp.ok('each returned source ID and eligibility agrees with the input row',
 (SELECT bool_and((p->>'usd_eligible')::boolean=(c.expected_exclusion IS NULL)
  AND p->>'exclusion' IS NOT DISTINCT FROM c.expected_exclusion
  AND (p->>'usd_amount')::numeric IS NOT DISTINCT FROM c.expected_usd)
  FROM results CROSS JOIN LATERAL jsonb_array_elements(j->'price_evidence')p
  JOIN cases c ON (p->>'auction_event_id')::uuid=pg_temp.uid(c.n+100)));
SELECT pg_temp.ok('private/deleted and canonical/raw duplicates never supply price evidence',
 (SELECT NOT EXISTS(SELECT FROM jsonb_array_elements(j->'price_evidence')p
   WHERE (p->>'vehicle_id')::uuid=ANY(ARRAY[pg_temp.uid(16),pg_temp.uid(17),pg_temp.uid(19),pg_temp.uid(20),pg_temp.uid(21),pg_temp.uid(29)])) FROM results));
SELECT pg_temp.ok('one source listing stays one price despite duplicate memberships',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{sold,n}')::int=1);
SELECT pg_temp.ok('comment theme uses the stamped episode',
 (public.data_set_comps_one(pg_temp.uid(902),NULL,'hammer')#>>'{sold,n}')::int=1);
SELECT pg_temp.ok('gross and owner net amounts never substitute for hammer',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'gross_incl_premium')#>>'{sold,median}')::numeric=120
 AND (public.data_set_comps_one(pg_temp.uid(901),NULL,'net_to_owner')#>>'{sold,median}')::numeric=90);
SELECT pg_temp.ok('own-VIN exclusion removes that physical vehicle from all price calculations',
 (public.data_set_comps_one(pg_temp.uid(900),pg_temp.uid(800),'hammer')#>>'{sold,n}')::int=4
 AND NOT EXISTS(SELECT FROM jsonb_array_elements(public.data_set_comps_one(pg_temp.uid(900),pg_temp.uid(800),'hammer')->'price_evidence')p
  WHERE (p->>'vehicle_id')::uuid=pg_temp.uid(18)));
SELECT pg_temp.ok('unknown-currency or invalid high bids cannot create a USD bid median',
 (SELECT (SELECT (p->>'median_high_bid_not_a_sale')::numeric FROM jsonb_array_elements(j->'by_outcome')p
  WHERE p->>'outcome'='reserve_not_met')=999 FROM results));
SET TIME ZONE 'Asia/Tokyo';
SELECT pg_temp.ok('periods use UTC rather than caller timezone at a year boundary',
 EXISTS(SELECT FROM jsonb_array_elements(public.data_set_comps_one(pg_temp.uid(900),NULL,'hammer')->'sold_by_period')p
  WHERE p->>'period'='2024' AND (p->>'n')::int=1));
RESET TIME ZONE;
SELECT pg_temp.ok('empty set returns measured empty arrays/counts and null statistics',
 (public.data_set_comps_one(pg_temp.uid(903),NULL,'hammer')#>>'{sold,n}')::int=0
 AND public.data_set_comps_one(pg_temp.uid(903),NULL,'hammer')->'price_evidence'='[]'::jsonb
 AND public.data_set_comps_one(pg_temp.uid(903),NULL,'hammer')#>'{sold,median}'='null'::jsonb);
DO $$ BEGIN
 BEGIN PERFORM public.data_set_comps_one(pg_temp.uid(900),NULL,'unknown'); RAISE EXCEPTION 'accepted unknown basis';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='accepted unknown basis' THEN RAISE; END IF; END;
 BEGIN PERFORM public.data_set_comps_one(pg_temp.uid(900),NULL,NULL); RAISE EXCEPTION 'accepted null basis';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='accepted null basis' THEN RAISE; END IF; END;
END $$;

-- Extreme finite numeric values must fail eligibility, not fail the entire
-- endpoint when PostgreSQL's percentile function casts them to double precision.
UPDATE public.auction_events SET hammer_price='1e1000' WHERE id=pg_temp.uid(101);
SELECT pg_temp.ok('unrepresentable finite amount is explicitly excluded without a percentile error',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{price_measurement,exclusions,amount_invalid}')::int=1
 AND public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>'{sold,median}'='null'::jsonb);
UPDATE public.auction_events SET hammer_price='1.6e308',currency_code='GBP' WHERE id=pg_temp.uid(101);
SELECT pg_temp.ok('finite native amount whose converted USD overflows is explicitly excluded',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{price_measurement,exclusions,usd_out_of_range}')::int=1);
UPDATE public.fixture_fx SET rate='1e1000' WHERE currency='GBP';
SELECT pg_temp.ok('unrepresentable FX rate is explicitly unavailable',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{price_measurement,exclusions,fx_unavailable}')::int=1);

-- Adversarial distribution and evidence-selection simulation. All numbers and
-- vehicles below are synthetic; these are invariants, not market results.
UPDATE public.auction_events SET hammer_price=100,currency_code='USD' WHERE id=pg_temp.uid(101);
UPDATE public.fixture_fx SET rate=1.25 WHERE currency='GBP';
CREATE TEMP TABLE baseline AS SELECT public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer') AS j;
INSERT INTO public.vehicles SELECT pg_temp.uid(n),'STRESS'||n,true,NULL FROM generate_series(10000,10999)n;
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail)
 SELECT pg_temp.uid(901),pg_temp.uid(n),'vehicle','active','{}' FROM generate_series(10000,10999)n;
INSERT INTO public.auction_events(id,vehicle_id,source_url,outcome,auction_end_date,currency_code,hammer_price,raw_data)
 SELECT pg_temp.uid(n+10000),pg_temp.uid(n),'https://example.test/stress/'||n,'sold','2026-11-28T00:00:00Z',NULL,n,'{}'
 FROM generate_series(10000,10999)n;
CREATE TEMP TABLE unknown_injected AS SELECT public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer') AS j;
SELECT pg_temp.ok('1000 unknown-unit amounts cannot move the original USD median or count',
 (SELECT u.j#>'{sold,median}'=b.j#>'{sold,median}' AND u.j#>'{sold,n}'=b.j#>'{sold,n}'
  AND (u.j#>>'{sold,n_currency_unknown}')::int=1000 FROM unknown_injected u CROSS JOIN baseline b));
SELECT pg_temp.ok('actual price contributor remains inspectable despite 1000 newer ineligible rows',
 EXISTS(SELECT FROM unknown_injected CROSS JOIN LATERAL jsonb_array_elements(j->'price_evidence')p
  WHERE (p->>'auction_event_id')::uuid=pg_temp.uid(101) AND (p->>'usd_eligible')::boolean));
SELECT pg_temp.ok('returned and omitted contributor/exclusion counts each partition their population',
 (SELECT (j#>>'{price_measurement,evidence_eligible_returned}')::int=1
   AND (j#>>'{price_measurement,evidence_eligible_omitted}')::int=0
   AND (j#>>'{price_measurement,evidence_excluded_returned}')::int=19
   AND (j#>>'{price_measurement,evidence_excluded_omitted}')::int=981 FROM unknown_injected));
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail)
 SELECT pg_temp.uid(901),pg_temp.uid(n),'vehicle','active','{}'
 FROM generate_series(10000,10999)n CROSS JOIN generate_series(1,5)copy;
SELECT pg_temp.ok('5000 additional witnesses do not change listing/price denominators',
 (SELECT public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')->'listings'=j->'listings'
   AND public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')->'sold'=j->'sold' FROM unknown_injected));
INSERT INTO public.vehicles SELECT pg_temp.uid(n),'UNIT'||n,true,NULL FROM generate_series(11000,11199)n;
INSERT INTO public.data_set_members(set_id,vehicle_id,member_type,state,basis_detail)
 SELECT pg_temp.uid(901),pg_temp.uid(n),'vehicle','active','{}' FROM generate_series(11000,11199)n;
INSERT INTO public.auction_events(id,vehicle_id,source_url,outcome,auction_end_date,currency_code,hammer_price,raw_data)
 SELECT pg_temp.uid(n+10000),pg_temp.uid(n),'https://example.test/units/'||n,'sold','2026-11-27T00:00:00Z',
 CASE WHEN n%2=0 THEN 'GBP' ELSE 'USD' END,CASE WHEN n%2=0 THEN 80 ELSE 100 END,'{}'
 FROM generate_series(11000,11199)n;
CREATE TEMP TABLE equal_units AS SELECT public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer') AS j;
SELECT pg_temp.ok('200 equal-value unit pairs preserve the median and all quantiles',
 (SELECT (j#>>'{sold,n}')::int=201 AND (j#>>'{sold,median}')::numeric=100
  AND (j#>>'{sold,p25}')::numeric=100 AND (j#>>'{sold,p75}')::numeric=100 FROM equal_units));
SELECT pg_temp.ok('full statistics survive the bounded 20-record evidence sample',
 (SELECT jsonb_array_length(j->'price_evidence')=20
  AND (j#>>'{price_measurement,retained_sold_listings}')::int=1201
  AND (j#>>'{price_measurement,evidence_omitted}')::int=1181
  AND (j#>>'{price_measurement,evidence_eligible_omitted}')::int=181
  AND NOT EXISTS(SELECT FROM jsonb_array_elements(j->'price_evidence')p WHERE NOT (p->>'usd_eligible')::boolean) FROM equal_units));
UPDATE public.fixture_fx SET rate=2 WHERE currency='GBP';
SELECT pg_temp.ok('changed FX recomputes the distribution from current retained claims',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{sold,p75}')::numeric=160);
UPDATE public.vehicles SET is_public=false WHERE id=ANY(SELECT pg_temp.uid(n) FROM generate_series(11000,11049)n);
SELECT pg_temp.ok('50 private parents leave no source rows and no price denominator contribution',
 (public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')#>>'{sold,n}')::int=151
 AND NOT EXISTS(SELECT FROM jsonb_array_elements(public.data_set_comps_one(pg_temp.uid(901),NULL,'hammer')->'price_evidence')p
  WHERE (p->>'vehicle_id')::uuid=ANY(SELECT pg_temp.uid(n) FROM generate_series(11000,11049)n)));
