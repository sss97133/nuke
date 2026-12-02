-- Empty disposable PG17 only. Reuse the real migration chain and synthetic keys.
\set ON_ERROR_STOP on
\ir test_recorded_market_family_scope.sql
RESET ROLE;

CREATE TEMP TABLE lookup_cap_before AS SELECT pg_temp.unclocked(get_market_trends(family_request(1))) receipt;
CREATE TEMP TABLE lookup_cap_events AS SELECT * FROM auction_events WHERE id::text LIKE '97000000-%';
DELETE FROM auction_events WHERE id::text LIKE '97000000-%';

-- Duplicate/case aliases are one make match. Collisions across makes remain
-- ambiguous; an existing recorded make key keeps the reader's prior precedence.
-- Display/short names and trimmed variants are deliberately not new vocabulary.
INSERT INTO canonical_makes(id,canonical_name,aliases,display_name,short_name) VALUES
 ('98000000-0000-4000-8000-000000000001','Alpha',ARRAY['dup','DUP','alpha',NULL,'  padded  ','collision','alias_only'],'DisplayOnly','ShortOnly'),
 ('98000000-0000-4000-8000-000000000002','Beta',ARRAY['collision','BETA',NULL],NULL,NULL),
 ('98000000-0000-4000-8000-000000000003','Gamma',NULL,NULL,NULL),
 ('98000000-0000-4000-8000-000000000004',NULL,ARRAY['orphan'],NULL,NULL),
 ('98000000-0000-4000-8000-000000000005','',ARRAY[''],NULL,NULL),
 ('98000000-0000-4000-8000-000000000006','Delta','{}',NULL,NULL);
CREATE TEMP TABLE lookup_cases(i int PRIMARY KEY,make text,recorded_key int,expected_key int);
INSERT INTO lookup_cases VALUES
 (1,'ALIAS_ONLY',NULL,1),(2,'dup',NULL,1),(3,'Alpha',2,NULL),
 (4,'collision',NULL,NULL),(5,'collision',1,1),(6,NULL,1,1),
 (7,NULL,NULL,NULL),(8,'',NULL,5),(9,'  padded  ',NULL,1),
 (10,'padded',NULL,NULL),(11,'DisplayOnly',NULL,NULL),(12,'ShortOnly',NULL,NULL),
 (13,'unregistered',3,3),(14,'Gamma',NULL,3),(15,'ORPHAN',NULL,4),
 (16,'unregistered',NULL,NULL),(17,'DUP',1,1),(18,'beta',2,2),
 (19,'',1,NULL),(20,'delta',1,NULL);
INSERT INTO vehicles(id,make,canonical_make_id)
 SELECT ('98100000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,make,
 CASE WHEN recorded_key IS NOT NULL THEN
 ('98000000-0000-4000-8000-'||lpad(recorded_key::text,12,'0'))::uuid END FROM lookup_cases;
INSERT INTO auction_events(id,vehicle_id,source_url,auction_end_date)
 SELECT ('98200000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 ('98100000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
 'https://bringatrailer.com/listing/lookup-fixture-'||i,
 date_trunc('day',now())-interval '1 day'+i*interval '1 second' FROM lookup_cases;

-- text[] admits multidimensional aliases. The old canonical-make path unnests
-- them; a scalar array_prepend optimization would accidentally reject them.
INSERT INTO vehicles(id,make) VALUES ('98100000-0000-4000-8000-000000000021','GRID');
INSERT INTO auction_events(id,vehicle_id,source_url,auction_end_date) VALUES
 ('98200000-0000-4000-8000-000000000021','98100000-0000-4000-8000-000000000021',
 'https://bringatrailer.com/listing/lookup-array-fixture',date_trunc('day',now())-interval '1 day');
UPDATE canonical_makes SET aliases=ARRAY[['matrix','MATRIX'],['grid',NULL]]
 WHERE id='98000000-0000-4000-8000-000000000003';
CREATE TEMP TABLE lookup_array_before AS SELECT pg_temp.unclocked(get_market_trends(
 count_request('canonical_make','98000000-0000-4000-8000-000000000003'))) receipt;
UPDATE canonical_makes SET aliases=NULL WHERE id='98000000-0000-4000-8000-000000000003';

CREATE TEMP TABLE lookup_requests AS
 SELECT label,req FROM family_legacy_before
 UNION ALL SELECT 'family '||k,family_request(k) FROM generate_series(1,7) k
 UNION ALL SELECT 'family exact year',family_request(1,1969)
 UNION ALL SELECT 'family literal leaf',family_request(1,1969,'Camaro Coupe 6-Speed')
 UNION ALL SELECT 'family range',jsonb_set(family_request(1),'{scope}',
   family_request(1)->'scope'||jsonb_build_object('year_start',1967,'year_end',1970))
 UNION ALL SELECT 'pinned evidence first page',family_request(2)||jsonb_build_object(
   'evidence_bucket',(date_trunc('day',now())-interval '6 days')::date,
   'evidence_series','selected','evidence_limit',1)
 UNION ALL SELECT 'historical refusal',family_request(1)||jsonb_build_object('knowledge_as_of',now()-interval '1 day')
 UNION ALL SELECT 'alias cases',captured_request()||jsonb_build_object(
   'event_from',count_request()->>'event_from','event_to',count_request()->>'event_to',
   'scope',jsonb_build_object(
   'kind','canonical_make','canonical_make_id','98000000-0000-4000-8000-000000000001'));
GRANT SELECT ON lookup_cases,lookup_requests TO anon,authenticated,service_role;
CREATE TEMP TABLE lookup_before(label text,reader_role text,receipt jsonb);
GRANT INSERT,SELECT ON lookup_before TO anon,authenticated,service_role;
SET ROLE anon;
INSERT INTO lookup_before SELECT label,'anon',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
SET ROLE authenticated;
INSERT INTO lookup_before SELECT label,'authenticated',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
SET ROLE service_role;
INSERT INTO lookup_before SELECT label,'service_role',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
RESET ROLE;
CREATE TEMP TABLE lookup_metadata_before AS
 SELECT oid,proowner,proacl,prosecdef,proconfig,provolatile,proparallel,proisstrict
 FROM pg_proc WHERE oid='public.get_market_trends(jsonb)'::regprocedure;

\ir ../migrations/20261128152602_market_make_label_lookup.sql
\ir ../migrations/20261128152602_market_make_label_lookup.sql

CREATE TEMP TABLE lookup_after(label text,reader_role text,receipt jsonb);
GRANT INSERT,SELECT ON lookup_after TO anon,authenticated,service_role;
SET ROLE anon;
INSERT INTO lookup_after SELECT label,'anon',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
SET ROLE authenticated;
INSERT INTO lookup_after SELECT label,'authenticated',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
SET ROLE service_role;
INSERT INTO lookup_after SELECT label,'service_role',pg_temp.unclocked(get_market_trends(req)) FROM lookup_requests;
RESET ROLE;
SELECT assert_count((SELECT count(*) FROM lookup_before)=(SELECT count(*)*3 FROM lookup_requests)
 AND NOT EXISTS(SELECT FROM lookup_before WHERE receipt IS NULL)
 AND NOT EXISTS(SELECT * FROM lookup_before EXCEPT SELECT * FROM lookup_after)
 AND NOT EXISTS(SELECT * FROM lookup_after EXCEPT SELECT * FROM lookup_before),
 'make label lookup: complete outputs match across all scopes, both metrics, evidence and refusal paths, all three caller roles');
SELECT assert_count(NOT EXISTS(SELECT FROM lookup_metadata_before b JOIN pg_proc p USING(oid)
 WHERE b.proowner<>p.proowner OR b.proacl IS DISTINCT FROM p.proacl OR b.prosecdef<>p.prosecdef
 OR b.proconfig IS DISTINCT FROM p.proconfig OR b.provolatile<>p.provolatile
 OR b.proparallel<>p.proparallel OR b.proisstrict<>p.proisstrict),
 'make label lookup: owner, ACL, invoker security, volatility and five-second UTC reader settings preserved');

-- Check externally visible source membership against an explicit expectation,
-- rather than merely comparing two implementations of the resolver expression.
CREATE TEMP TABLE lookup_case_membership AS
 SELECT c.*,
 CASE WHEN c.expected_key IS NULL THEN '[]'::jsonb
 ELSE jsonb_build_array(CASE WHEN c.expected_key=1 THEN 'selected' ELSE 'benchmark' END) END AS expected_series,
 (SELECT coalesce(jsonb_agg(e->>'series'),'[]'::jsonb)
 FROM jsonb_array_elements(b.receipt#>'{evidence,contributors}') e
 WHERE e->>'auction_event_id'='98200000-0000-4000-8000-'||lpad(c.i::text,12,'0')) AS actual_series
 FROM lookup_cases c CROSS JOIN lookup_before b
 WHERE b.label='alias cases' AND b.reader_role='anon';
SELECT assert_count(NOT EXISTS(SELECT FROM lookup_case_membership WHERE expected_series<>actual_series),
 'make label lookup: exact source membership, failed cases='||coalesce((SELECT jsonb_agg(to_jsonb(c))::text
 FROM lookup_case_membership c WHERE expected_series<>actual_series),'none'));
SELECT assert_count((SELECT count(*)=20 FROM lookup_cases)
 AND (SELECT jsonb_array_length(receipt#>'{evidence,contributors}')>=11 FROM lookup_before
 WHERE label='alias cases' AND reader_role='anon'),
 'make label lookup: adversarial cases actually reached the bounded public source reader');

UPDATE canonical_makes SET aliases=ARRAY[['matrix','MATRIX'],['grid',NULL]]
 WHERE id='98000000-0000-4000-8000-000000000003';
SELECT assert_count((SELECT receipt=pg_temp.unclocked(get_market_trends(
 count_request('canonical_make','98000000-0000-4000-8000-000000000003')))
 AND EXISTS(SELECT FROM jsonb_array_elements(receipt#>'{evidence,contributors}') e
 WHERE e->>'auction_event_id'='98200000-0000-4000-8000-000000000021' AND e->>'series'='selected')
 FROM lookup_array_before), 'make label lookup: multidimensional aliases retain exact public source membership and payload');
UPDATE canonical_makes SET aliases=NULL WHERE id='98000000-0000-4000-8000-000000000003';

INSERT INTO auction_events SELECT * FROM lookup_cap_events;
SET ROLE anon;
SELECT assert_count((SELECT receipt=pg_temp.unclocked(get_market_trends(family_request(1))) FROM lookup_cap_before),
 'make label lookup: candidate-cap refusal and withheld exact counts remain identical');
RESET ROLE;
