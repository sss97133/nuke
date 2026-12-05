-- Empty disposable PG17. Read-only source fixtures exercise actual grants and
-- the shipping reader. No source archive fetch or testimony mutation.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL
     OR current_setting('server_version_num')::int / 10000 <> 17 THEN RAISE EXCEPTION 'Requires empty local PG17 fixture'; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
BEGIN;
CREATE SCHEMA fixture;
CREATE FUNCTION fixture.k(text) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5($1)::uuid;
CREATE FUNCTION fixture.pick(flag text, baseline text) RETURNS text LANGUAGE sql STABLE
RETURN coalesce(nullif(current_setting('fixture.'||flag,true),''),baseline);
CREATE FUNCTION fixture.url_for(scenario text) RETURNS text LANGUAGE sql IMMUTABLE RETURN
 'https://www.grautogallery.com/vehicles/b1234-k/1958-chevrolet-bel-air-'||scenario;
CREATE FUNCTION fixture.url() RETURNS text LANGUAGE sql STABLE RETURN fixture.url_for(fixture.pick('revisit','baseline'));
CREATE FUNCTION fixture.clock() RETURNS text LANGUAGE sql IMMUTABLE RETURN '2020-11-04T10:00:00+00:00';
CREATE VIEW public.vehicles WITH (security_invoker=true) AS
SELECT fixture.k('car') AS id, fixture.pick('vehicle','public')='public' AS is_public,
 CASE WHEN fixture.pick('deleted','no')='yes' THEN now() END AS deleted_at,
 CASE WHEN fixture.pick('merged','no')='yes' THEN fixture.k('replacement') END AS merged_into_vehicle_id,NULL::text AS listing_kind;
CREATE VIEW public.vehicle_events WITH (security_invoker=true) AS
SELECT fixture.k('event') AS id, fixture.k('car') AS vehicle_id, fixture.url() AS source_url,
 fixture.pick('stock','b1234-k') AS source_listing_id,'GR Auto Gallery'::text AS source_platform,
 fixture.pick('event','listing') AS event_type,fixture.pick('status','unknown') AS event_status,
 NULL::timestamptz AS ended_at,NULL::timestamptz AS sold_at,NULL::numeric AS final_price,
 'ingest:classified'::text AS extraction_method,jsonb_build_object('source_observed_at',fixture.pick('clock',fixture.clock())) AS metadata
WHERE fixture.pick('public_event','yes')='yes' OR current_user NOT IN ('anon','authenticated');
CREATE VIEW public.observation_sources AS
SELECT fixture.k('source') AS id,'gr-auto-gallery'::text AS slug,'dealer'::text AS species;
CREATE VIEW public.vehicle_observations AS
SELECT fixture.k('observation'||n) AS id,fixture.k('car') AS vehicle_id,fixture.k('source') AS source_id,
 fixture.url() AS source_url,'listing'::text AS kind,'dealer_microdata_v2'::text AS extraction_method,
 fixture.pick('deferred','yes')='yes' AS analysis_deferred,fixture.pick('superseded','no')='yes' AS is_superseded,NULL::uuid AS superseded_by,
 fixture.clock()::timestamptz AS observed_at, 'listing_page_snapshots:'||fixture.k('snapshot') AS raw_source_ref,
 'dealer_microdata_v2:'||fixture.k('snapshot')||':'||fixture.clock() AS source_identifier,
 jsonb_build_object('stock_id','b1234-k','platform','gr_auto_gallery','url',fixture.url(),'source_claims_only',true,
   'asking_price',NULL,'price_currency',NULLIF(fixture.pick('currency','missing'),'missing'),
   'source_price_text',fixture.pick('quote','Offered at: $59,900 From $1,379.57 / Month Click Here For More Info')) AS structured_data,
 jsonb_build_object('snapshot_id',fixture.pick('snapshot',fixture.k('snapshot')::text),'source_capture_sha256',repeat('a',64),
   'clock_basis',CASE fixture.pick('visit','witnessed') WHEN 'stored' THEN 'retained_body_capture' ELSE 'public_visit' END,
   'acquisition',CASE fixture.pick('visit','witnessed') WHEN 'stored' THEN 'retained_direct' ELSE 'public_direct' END,
   'visit_run_id',CASE fixture.pick('visit','witnessed') WHEN 'stored' THEN NULL ELSE fixture.k('run-'||fixture.pick('revisit','baseline')||'-'||fixture.pick('run','completed')) END) AS extraction_metadata
FROM generate_series(1,fixture.pick('witnesses','1')::int) n
UNION ALL SELECT fixture.k('prior-observation'),fixture.k('car'),fixture.k('source'),fixture.url(),'listing','dealer_microdata_v2',
 true,true,fixture.k('observation1'),fixture.clock()::timestamptz-interval '1 day','listing_page_snapshots:'||fixture.k('older-body'),
 'prior-attestation',jsonb_build_object('url',fixture.url(),'stock_id','b1234-k','platform','gr_auto_gallery','source_claims_only',true),
 jsonb_build_object('snapshot_id',fixture.k('older-body'),'source_capture_sha256',repeat(CASE WHEN fixture.pick('revisit','baseline')='wrong-prior-digest' THEN 'c' ELSE 'b' END,64))
WHERE fixture.pick('revisit','baseline') NOT IN ('baseline','unparsed-sold','prior-removal');
CREATE VIEW public.listing_page_snapshots AS
SELECT fixture.k('snapshot') AS id,fixture.url() AS listing_url,'gr_auto_gallery'::text AS platform,
 true AS success,fixture.pick('method','direct') AS fetch_method,200 AS http_status,fixture.pick('digest',repeat('a',64)) AS html_sha256,
 fixture.clock()::timestamptz AS fetched_at
UNION ALL SELECT fixture.k('later'),fixture.url(),'gr_auto_gallery',fixture.pick('newer','none')<>'removed','direct',
 CASE fixture.pick('newer','none') WHEN 'removed' THEN 410 ELSE 200 END,
 CASE fixture.pick('newer','none') WHEN 'same' THEN repeat('a',64) ELSE repeat('b',64) END,fixture.clock()::timestamptz+interval '1 day'
WHERE fixture.pick('newer','none')<>'none'
UNION ALL SELECT fixture.k('older-body'),fixture.url(),'gr_auto_gallery',true,'direct',
 CASE WHEN fixture.pick('revisit','baseline')='prior-removal' THEN 410 ELSE 200 END,repeat('b',64),
 fixture.clock()::timestamptz-interval '1 day' WHERE fixture.pick('revisit','baseline')<>'baseline';
-- Use actual column types and install the shipping partial index over the
-- operation receipts. Each scenario has an independent canonical URL.
CREATE TABLE public.extraction_runs AS
WITH cases(scenario) AS (VALUES ('baseline'),('older-body'),('same-body'),('other-stock'),('wrong-digest'),
 ('bad-clock'),('wrong-source'),('outside-visit'),('earlier-visit'),('wrong-archive-clock'),('unparsed-sold'),('prior-removal'),('admitted-earlier'),('wrong-prior-digest')),
 clocks AS (SELECT fixture.clock()::timestamptz AS quote_at, fixture.clock()::timestamptz+interval '1 day' AS later)
SELECT fixture.k('run-'||scenario||'-'||state) AS id,'dealer-direct'::text AS source,state AS status,
 quote_at-interval '1 minute' AS started_at,quote_at AS completed_at,
 jsonb_build_object('profile','public_dealer_direct_v1','platform','gr_auto_gallery','url',fixture.url_for(scenario),
  'source_id',fixture.k('source'),'snapshot_id',fixture.k('snapshot'),'html_sha256',repeat('a',64),
  'original_snapshot_fetched_at',quote_at,'observed_at',fixture.clock()) AS metadata
FROM cases CROSS JOIN clocks CROSS JOIN (VALUES ('completed'),('failed')) states(state)
UNION ALL
SELECT fixture.k('revisit-'||scenario),'dealer-direct','completed',later-interval '1 minute',later,
 jsonb_build_object('profile','public_dealer_direct_v1','platform','gr_auto_gallery',
  'url',CASE WHEN scenario='other-stock' THEN fixture.url_for('unrelated') ELSE fixture.url_for(scenario) END,
  'source_id',fixture.k(CASE WHEN scenario='wrong-source' THEN 'another-source' ELSE 'source' END),
  'snapshot_id',fixture.k(CASE WHEN scenario='same-body' THEN 'snapshot' ELSE 'older-body' END),
  'html_sha256',CASE scenario WHEN 'same-body' THEN repeat('a',64) WHEN 'wrong-digest' THEN repeat('c',64) ELSE repeat('b',64) END,
  'original_snapshot_fetched_at',CASE WHEN scenario IN ('same-body','wrong-archive-clock') THEN quote_at ELSE quote_at-interval '1 day' END,
  'observed_at',CASE scenario WHEN 'bad-clock' THEN 'invalid' WHEN 'outside-visit' THEN (later+interval '1 hour')::text
    WHEN 'earlier-visit' THEN (quote_at-interval '1 hour')::text ELSE later::text END)
FROM cases CROSS JOIN clocks WHERE scenario NOT IN ('baseline','unparsed-sold','prior-removal','admitted-earlier','wrong-prior-digest')
UNION ALL
-- Similar to the measured size of the service ledger. This exercises the URL
-- and lower clock bound even when many genuine GR visits belong to other URLs.
SELECT fixture.k('other-visit-'||n),CASE WHEN n%3=0 THEN 'dealer-direct' ELSE 'another-system' END,'completed',
 fixture.clock()::timestamptz+interval '1 hour',fixture.clock()::timestamptz+interval '2 hours',
 jsonb_build_object('profile','public_dealer_direct_v1','platform','gr_auto_gallery','url',fixture.url_for('stock-'||n))
FROM generate_series(1,25881) n;
ALTER TABLE public.extraction_runs ADD PRIMARY KEY(id);
GRANT USAGE ON SCHEMA fixture TO anon,authenticated;
GRANT SELECT ON public.vehicles,public.vehicle_events TO anon,authenticated;
CREATE FUNCTION public.t_assert(ok boolean,label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; RAISE NOTICE 'PASS: %',label; END; $$;
COMMIT;
\ir ../migrations/20261205040437_dealer_listing_quoted_ask.sql

BEGIN;
SET LOCAL ROLE anon;
SELECT t_assert(public.dealer_listing_quoted_ask(fixture.k('event')) =
 jsonb_build_object('event_id',fixture.k('event'),'vehicle_id',fixture.k('car'),'source_url',fixture.url(),'currency_code',NULL,
 'ask_display','$59,900','observed_at',fixture.clock()::timestamptz,'source_observation_id',fixture.k('observation1'),'snapshot_id',fixture.k('snapshot')),
 'visitor sees only the labelled cash offer and its precise source receipt from an eligible classified event');
SELECT t_assert(public.dealer_listing_quoted_ask(fixture.k('other event')) IS NULL
 AND NOT has_schema_privilege(current_user,'private','USAGE') AND NOT has_table_privilege(current_user,'public.extraction_runs','SELECT'),
 'no other listing, helper schema or private service logs exposed');
SET LOCAL ROLE authenticated;
SELECT t_assert(public.dealer_listing_quoted_ask(fixture.k('event'))->>'ask_display'='$59,900','signed-in viewer uses same public source');
DO $$ DECLARE pair record; BEGIN
 FOR pair IN SELECT * FROM (VALUES
  ('public_event','hidden','normal event visibility'),('vehicle','private','private vehicle'),('deleted','yes','deleted vehicle'),
  ('merged','yes','merged vehicle'),('event','auction','auction'),
  ('status','sold','sold event'),('stock','b1235-k','different stock'),('snapshot','missing','malformed archive pointer'),
  ('deferred','no','untrusted method string'),('clock','not a timestamp','invalid visit clock'),
  ('clock','2020-11-04T10:01:00Z','stale visit clock'),('superseded','yes','superseded observation'),
  ('witnesses','2','ambiguous source observations'),('digest',repeat('c',64),'incorrect retained digest'),
  ('run','failed','unacknowledged visit'),('method','user_upload','non-dealer archive'),
  ('quote','From $1,379.57 / Month','monthly payment alone'),('quote','Offered at: $59,900 or $62,900','conflicting amounts'),
  ('quote','Offered at: CAD $59,900','qualified foreign dollars'),('currency','USD','declared-currency converter owns normalized asks'),
  ('revisit','unparsed-sold','older sold body → active quote → sold body reused without a receipt: chronological offer is unprovable'),
  ('revisit','wrong-prior-digest','an older historical parser receipt for different immutable bytes cannot establish that offer history'),
  ('revisit','prior-removal','older removal has no trusted proof of a distinct later return to that removal'),
  ('revisit','older-body','A→B→A: a later visit reusing an older different body withdraws the previous quote'),
  ('newer','changed','later unprocessed changed capture'),('newer','removed','subsequent 410')) t(flag,value,label)
 LOOP
   PERFORM set_config('fixture.'||pair.flag,pair.value,true);
   PERFORM public.t_assert(public.dealer_listing_quoted_ask(fixture.k('event')) IS NULL,pair.label);
   PERFORM set_config('fixture.'||pair.flag,'',true);
 END LOOP;
END $$;
DO $$ DECLARE scenario text; BEGIN
 FOREACH scenario IN ARRAY ARRAY['same-body','other-stock','wrong-digest','bad-clock','wrong-source',
   'outside-visit','earlier-visit','wrong-archive-clock','admitted-earlier'] LOOP
   PERFORM set_config('fixture.revisit',scenario,true);
   PERFORM public.t_assert(public.dealer_listing_quoted_ask(fixture.k('event'))->>'ask_display'='$59,900',
     'preserves dated quote for subsequent visit case '||scenario);
 END LOOP;
 PERFORM set_config('fixture.revisit','',true);
END $$;
SET LOCAL fixture.newer='same';
SELECT t_assert(public.dealer_listing_quoted_ask(fixture.k('event'))->>'ask_display'='$59,900','later identical source bytes preserve the earlier quoted amount and clock');
SET LOCAL fixture.visit='stored';
SET LOCAL fixture.quote='Offered at: $2,000.50';
SELECT t_assert(public.dealer_listing_quoted_ask(fixture.k('event'))->>'ask_display'='$2,000.50','same-clock retained body and explicit cash without financing');
ROLLBACK;

ANALYZE public.extraction_runs;
DO $$ DECLARE definition text; query_plan jsonb; condition text; BEGIN
 SELECT prosrc INTO STRICT definition FROM pg_proc WHERE oid='private.gr_dealer_cash_quotation(uuid)'::regprocedure;
 EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, TIMING OFF, FORMAT JSON) '||
   replace(definition,'p_event_id',$event$fixture.k('event')$event$) INTO query_plan;
 SELECT step->>'Index Cond' INTO condition
 FROM jsonb_path_query(query_plan,'strict $.** ? (exists (@."Index Name"))') step
 WHERE step->>'Index Name'='idx_extraction_runs_gr_dealer_url_completed';
 PERFORM public.t_assert(condition LIKE '%metadata%url% = %' AND condition LIKE '%completed_at > %'
   AND condition LIKE '%completed_at <= %','newer receipt lookup uses the exact URL and both completion-time bounds in the index');
END $$;
