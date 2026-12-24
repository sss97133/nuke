-- Extend the public field reader fixture with a synthetic listing and two kinds of correction.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%'
     OR to_regclass('public.fp_base_rows') IS NULL
     OR to_regclass('public.listing_page_snapshots') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires the disposable retained listing contract';
  END IF;
END $$;
CREATE TABLE public.vehicle_ownerships(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.ownership_verifications(vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_user_permissions(vehicle_id uuid REFERENCES public.vehicles(id));
ALTER TABLE public.vehicles ADD COLUMN make text, ADD COLUMN model text, ADD COLUMN year integer,
  ADD COLUMN listing_url text, ADD COLUMN listing_title text, ADD COLUMN created_at timestamptz,
  ADD COLUMN status text, ADD COLUMN merged_into_vehicle_id uuid, ADD COLUMN ownership_verified boolean,
  ADD COLUMN high_bid numeric;
GRANT SELECT (make,model,year,listing_title,high_bid) ON public.vehicles TO anon,authenticated;
ALTER TABLE public.field_evidence ADD COLUMN id uuid DEFAULT gen_random_uuid(),
  ADD COLUMN contradicting_signals jsonb, ADD COLUMN extracted_at timestamptz,
  ADD COLUMN assigned_at timestamptz, ADD COLUMN derived_from uuid;
CREATE TABLE public.listing_page_snapshots(
  id uuid PRIMARY KEY, platform text, listing_url text, fetched_at timestamptz,
  success boolean, http_status int, fetch_method text, html text, html_sha256 text);
\ir ../../migrations/20260928153000_correct_field_evidence_chokepoint.sql

CREATE TABLE sample_cab_readings AS
WITH fixture AS (
  SELECT '9abCDE99'::text AS lot, 'aaaaaaaa-0000-4000-abcd-000000000022'::uuid AS car,
         gen_random_uuid() AS ob, gen_random_uuid() AS snap, gen_random_uuid() AS make_claim,
         gen_random_uuid() AS model_claim,gen_random_uuid() AS bid_claim,gen_random_uuid() AS hist,
         gen_random_uuid() AS event_id,gen_random_uuid() AS replacement,now() AS ts,
         'https://carsandbids.com/auctions/9abCDE99/sample'::text AS url,
         1987 AS year,'Land Rover'::text AS make,'90'::text AS model,
         '1987 Land Rover 90'::text AS heading,'Land'::text AS former_make,'Rover 90'::text AS former_model
), page AS (
  SELECT *, '<h1>'||heading||'</h1><a href="'||url||'#"></a>'||
         '<div class="cnb-details-quick-facts"><dl><dt>Make</dt><dd><a href="/abc">Land Rover</a></dd></dl></div>' AS html
    FROM fixture)
SELECT *,encode(sha256(convert_to(html,'UTF8')),'hex') AS sha FROM page;

INSERT INTO public.observation_sources(id,slug,base_trust_score)
VALUES ('33333333-4455-6677-aabb-444444444444','cars-and-bids',0.8);
INSERT INTO public.vehicles(id,is_public,status,listing_kind,listing_url,listing_title,year,make,model,created_at)
  SELECT car,true,'active','vehicle',url,heading,year,make,model,ts FROM sample_cab_readings;
INSERT INTO public.listing_page_snapshots
  SELECT snap,'carsandbids',url,ts,true,200,'firecrawl',html,sha FROM sample_cab_readings;
INSERT INTO public.fp_base_rows(id,vehicle_id,source_id,source_identifier,source_url,observed_at,ingested_at,
                             is_superseded,kind,extraction_method,structured_data,extraction_metadata)
  SELECT ob,car,'33333333-4455-6677-aabb-444444444444',lot,url,ts,ts,false,'listing','dom_parse',
         jsonb_build_object('make',former_make,'model',former_model,'year',year,'title',heading,'high_bid',31000),
         jsonb_build_object('raw',jsonb_build_object('source_captured_at',ts))
    FROM sample_cab_readings;
INSERT INTO public.field_evidence(id,vehicle_id,field_name,proposed_value,source_type,source_confidence,
                                  status,extraction_context,extracted_at)
  SELECT f.id,car,f.name,f.proposed,'cars-and-bids',80,'pending','dom_parse via observation-writer:1.0.0',ts
    FROM sample_cab_readings
    CROSS JOIN LATERAL (VALUES (make_claim,'make',former_make),(model_claim,'model',former_model),
                               (bid_claim,'high_bid','31000')) AS f(id,name,proposed);
CREATE FUNCTION pg_temp.cab_reading(p text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.get_field_provenance('aaaaaaaa-0000-4000-abcd-000000000022',p)
$$;
SET test.auth_uid='';
SET test.auth_role='anon';
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('model')#>>'{observations,0,value}'='Rover 90';
  ASSERT pg_temp.cab_reading('high_bid')#>>'{observations,0,value}'='31000';
END $$;
RESET ROLE;

\ir ../../migrations/20261222092440_cab_reviewed_field_readings.sql
\ir ../../migrations/20261222092440_cab_reviewed_field_readings.sql

DO $test$
DECLARE
  x sample_cab_readings%ROWTYPE := (SELECT s FROM sample_cab_readings s);
  m jsonb := jsonb_build_array(to_jsonb(x));
  ref jsonb;
BEGIN
  ASSERT pg_temp.retire_cab_title_splits(jsonb_build_array(m->0||'{"sha":"mismatch"}'::jsonb))=0;
  ASSERT pg_temp.retire_cab_title_splits(jsonb_build_array(m->0||jsonb_build_object('car',gen_random_uuid())))=0;
  INSERT INTO public.vehicle_ownerships VALUES(x.car);
  ASSERT pg_temp.retire_cab_title_splits(m)=0;
  DELETE FROM public.vehicle_ownerships WHERE vehicle_id=x.car;
  ASSERT pg_temp.retire_cab_title_splits(m)=2;
  ASSERT pg_temp.retire_cab_title_splits(m)=0;
  ASSERT (SELECT count(*)=2 FROM public.field_evidence WHERE vehicle_id=x.car AND status='rejected');
  ASSERT (SELECT structured_data->>'model'=x.former_model AND NOT is_superseded FROM public.fp_base_rows WHERE id=x.ob);

  -- One subject can carry both corrections. The saved episode must
  -- independently identify the same lot before the amount is withdrawn.
  ref := jsonb_build_object('type','listing_page_snapshot','ref',x.url,'basis','cab_cancelled_recommendation_v1',
     'listing_observation_id',x.ob,'field_evidence_id',x.bid_claim,'snapshot_id',x.snap,
     'sha256',x.sha,'captured_at',x.ts,'observed_at',x.ts,'lot',x.lot,'other_lot','4abc5678',
     'superseded_row_id',x.hist,'vehicle_event_id',x.event_id,'replacement_event_id',x.replacement,
     'previous_high_bid',31000);
  INSERT INTO public.superseded_rows(id,source_table,row_id,row_data,source,superseded_at)
  VALUES (x.hist,'vehicle_events',x.event_id,
     jsonb_build_object('current_price',31000,'vehicle_id',x.car,'source_url',x.url,'source_listing_id',x.lot),ref,now());
  PERFORM public.correct_field_evidence(ARRAY[x.bid_claim],'rejected',ref,'agent');
END $test$;
SET ROLE anon;
DO $$ DECLARE p jsonb := pg_temp.cab_reading('model'); b jsonb := pg_temp.cab_reading('high_bid'); BEGIN
  ASSERT p#>>'{observations,0,value}'='90',p::text;
  ASSERT p#>>'{observations,0,source_value}'='1987 Land Rover 90';
  ASSERT p#>>'{observations,0,normalization_version}'='cab_title_make_boundary_v1';
  ASSERT p#>>'{observations,0,extraction_corrected_at}' IS NOT NULL;
  ASSERT p->'evidence'='[]' AND jsonb_array_length(p->'observations')=1;
  ASSERT pg_temp.cab_reading('make')#>>'{observations,0,value}'='Land Rover';
  ASSERT b#>>'{observations,0,source_value}'='Auction Canceled', b::text;
  ASSERT b#>'{observations,0,value}'='null'::jsonb;
  ASSERT b->'evidence'='[]' AND jsonb_array_length(b->'observations')=1;
  ASSERT b#>>'{observations,0,normalization_version}'='cab_cancelled_recommendation_v1';
END $$;
RESET ROLE;
SET test.auth_role='authenticated';
SET test.auth_uid='cccccccc-cccc-cccc-cccc-cccccccccccc';
SET ROLE authenticated;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('model')#>>'{observations,0,value}'='90';
END $$;
RESET ROLE;
SET test.auth_role='anon';
SET test.auth_uid='';
REVOKE SELECT (make) ON public.vehicles FROM anon;
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('make')->'observations'='[]';
  ASSERT pg_temp.cab_reading('model')#>>'{observations,0,source_value}' IS NULL;
END $$;
RESET ROLE;
GRANT SELECT (make) ON public.vehicles TO anon;
UPDATE public.superseded_rows SET restored_at=now() WHERE id=(SELECT hist FROM sample_cab_readings);
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('high_bid')#>>'{observations,0,source_value}' IS NULL;
END $$;
RESET ROLE;
UPDATE public.listing_page_snapshots SET success=false WHERE id=(SELECT snap FROM sample_cab_readings);
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('model')#>'{observations,0,value}'='null'::jsonb;
END $$;
RESET ROLE;
UPDATE public.listing_page_snapshots SET success=true WHERE id=(SELECT snap FROM sample_cab_readings);
UPDATE public.fp_base_rows SET structured_data=structured_data||'{"invoice_number":"private"}'::jsonb
  WHERE id=(SELECT ob FROM sample_cab_readings);
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('model')->'observations'='[]';
END $$;
RESET ROLE;
UPDATE public.fp_base_rows SET structured_data=structured_data-'invoice_number',is_superseded=true WHERE id=(SELECT ob FROM sample_cab_readings);
SET ROLE anon;
DO $$ BEGIN
  ASSERT pg_temp.cab_reading('model')->'observations'='[]';
END $$;
RESET ROLE;
SELECT 'PASS: reviewed title and cancellation readings follow the exact current evidence' AS result;
