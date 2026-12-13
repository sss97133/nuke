-- Empty disposable PG17 only; synthetic source views, no testimony writes.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000<>17
   OR to_regclass('public.auction_comments') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
END $$;
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon,authenticated,service_role;

CREATE VIEW public.vehicles AS SELECT * FROM (VALUES
 ('00000000-0000-4000-8000-000000000101'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',10000,'automatic','VIN-1',8,'Current car'),
 ('00000000-0000-4000-8000-000000000102'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',20000,'manual','VIN-2',4,'Conflicting car'),
 ('00000000-0000-4000-8000-000000000103'::uuid,false,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Private car'),
 ('00000000-0000-4000-8000-000000000104'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Ambiguous car'),
 ('00000000-0000-4000-8000-000000000105'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'No comments car'),
 ('00000000-0000-4000-8000-000000000106'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Future estimate car'),
 ('00000000-0000-4000-8000-000000000107'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Tied estimates car'),
 ('00000000-0000-4000-8000-000000000108'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'WWW alias car'),
 ('00000000-0000-4000-8000-000000000109'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Mixed-case alias car'),
 ('00000000-0000-4000-8000-000000000110'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Cross-vehicle alias car'),
 ('00000000-0000-4000-8000-000000000111'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Missing-key alias car'),
 ('00000000-0000-4000-8000-000000000112'::uuid,true,NULL::timestamptz,NULL::uuid,'active','car',NULL::integer,NULL::text,NULL::text,0,'Stale-key alias car')
) v(id,is_public,deleted_at,merged_into_vehicle_id,status,listing_kind,mileage,transmission,vin,image_count,title);

-- Same normalizer used by the installed trigger and historical backfill.
create or replace function public.canonical_listing_url(u text) returns text
language sql immutable parallel safe set search_path = pg_catalog as $$
  select case when u is null or btrim(u) = '' then null else
    regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
                   '^https?://(www\.)?', 'https://'), '/+$', '') end
$$;
-- Empty source-shaped table supplies the index prerequisite; all test events
-- below are read from the synthetic view and no testimony rows are inserted.
CREATE TABLE public.auction_events (source text,source_url text,duplicate_of uuid);
CREATE INDEX auction_events_bat_source_key_idx ON public.auction_events (public.canonical_listing_url(source_url))
 WHERE source IN ('bat','bringatrailer') AND duplicate_of IS NULL;

CREATE VIEW public.auction_events_canonical AS SELECT e.*,
 CASE WHEN e.id='00000000-0000-4000-8000-000000000217'::uuid THEN NULL
      WHEN e.id='00000000-0000-4000-8000-000000000219'::uuid THEN 'https://bringatrailer.com/listing/stale-other'
      ELSE public.canonical_listing_url(e.source_url) END AS canonical_listing_url
FROM (VALUES
 ('00000000-0000-4000-8000-000000000201'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'bat','https://bringatrailer.com/listing/current/'),
 ('00000000-0000-4000-8000-000000000202'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'bat','https://bringatrailer.com/listing/old/'),
 ('00000000-0000-4000-8000-000000000203'::uuid,'00000000-0000-4000-8000-000000000102'::uuid,'bat','https://bringatrailer.com/listing/conflict/'),
 ('00000000-0000-4000-8000-000000000204'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','https://bringatrailer.com/listing/private/'),
 ('00000000-0000-4000-8000-000000000205'::uuid,'00000000-0000-4000-8000-000000000104'::uuid,'bat','https://bringatrailer.com/listing/ambiguous/'),
 ('00000000-0000-4000-8000-000000000206'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','http://bringatrailer.com/listing/ambiguous?source=duplicate'),
 ('00000000-0000-4000-8000-000000000207'::uuid,'00000000-0000-4000-8000-000000000105'::uuid,'bat','https://bringatrailer.com/listing/empty/'),
 ('00000000-0000-4000-8000-000000000208'::uuid,'00000000-0000-4000-8000-000000000106'::uuid,'bat','https://bringatrailer.com/listing/future/'),
 ('00000000-0000-4000-8000-000000000209'::uuid,'00000000-0000-4000-8000-000000000107'::uuid,'bat','https://bringatrailer.com/listing/tied/'),
 ('00000000-0000-4000-8000-000000000210'::uuid,'00000000-0000-4000-8000-000000000108'::uuid,'bat','https://bringatrailer.com/listing/www-alias/'),
 ('00000000-0000-4000-8000-000000000211'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','https://www.bringatrailer.com/listing/www-alias'),
 ('00000000-0000-4000-8000-000000000212'::uuid,'00000000-0000-4000-8000-000000000109'::uuid,'bat','https://bringatrailer.com/listing/case-alias/'),
 ('00000000-0000-4000-8000-000000000213'::uuid,'00000000-0000-4000-8000-000000000109'::uuid,'bat','https://BringATrailer.com/listing/CASE-alias?utm=1'),
 ('00000000-0000-4000-8000-000000000214'::uuid,'00000000-0000-4000-8000-000000000110'::uuid,'bat','https://bringatrailer.com/listing/cross-case/'),
 ('00000000-0000-4000-8000-000000000215'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','HTTP://WWW.BringATrailer.com/listing/CROSS-case?ref=duplicate'),
 ('00000000-0000-4000-8000-000000000216'::uuid,'00000000-0000-4000-8000-000000000111'::uuid,'bat','https://bringatrailer.com/listing/null-key/'),
 ('00000000-0000-4000-8000-000000000217'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','HTTP://WWW.BringATrailer.com/listing/NULL-key?ref=duplicate'),
 ('00000000-0000-4000-8000-000000000218'::uuid,'00000000-0000-4000-8000-000000000112'::uuid,'bat','https://bringatrailer.com/listing/stale-key/'),
 ('00000000-0000-4000-8000-000000000219'::uuid,'00000000-0000-4000-8000-000000000103'::uuid,'bat','HTTP://WWW.BringATrailer.com/listing/STALE-key?ref=duplicate')
) e(id,vehicle_id,source,source_url);

CREATE VIEW public.auction_comments AS SELECT * FROM (VALUES
 ('00000000-0000-4000-8000-000000000301'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'00000000-0000-4000-8000-000000000201'::uuid,'https://bringatrailer.com/listing/current/',now()-interval '1 hour',now()-interval '50 minutes','bid','ExampleBidder',false,false,3100::numeric,2,'private words'),
 ('00000000-0000-4000-8000-000000000302'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'00000000-0000-4000-8000-000000000201'::uuid,'https://www.bringatrailer.com/listing/current/#comment-12',now()-interval '50 minutes',now()-interval '45 minutes','question','ExamplePerson',false,true,NULL::numeric,4,'private question'),
 ('00000000-0000-4000-8000-000000000303'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'00000000-0000-4000-8000-000000000202'::uuid,'https://bringatrailer.com/listing/old/',now()-interval '1 day',now()-interval '1 day','bid','OldBidder',false,false,26250::numeric,2,'old source words'),
 ('00000000-0000-4000-8000-000000000304'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,'00000000-0000-4000-8000-000000000201'::uuid,'https://bringatrailer.com/listing/current/',now()-interval '30 minutes',now()-interval '5 minutes','bid','LateBidder',false,false,9000::numeric,2,'late source words'),
 ('00000000-0000-4000-8000-000000000305'::uuid,'00000000-0000-4000-8000-000000000102'::uuid,'00000000-0000-4000-8000-000000000203'::uuid,'https://bringatrailer.com/listing/another/',now()-interval '1 hour',now()-interval '1 hour','bid','Mismatch',false,false,4000::numeric,2,'wrong source words'),
 ('00000000-0000-4000-8000-000000000306'::uuid,'00000000-0000-4000-8000-000000000101'::uuid,NULL::uuid,'https://bringatrailer.com/listing/current/',now()-interval '1 hour',now()-interval '1 hour','bid','Unkeyed',false,false,6000::numeric,2,'unkeyed source words')
) c(id,vehicle_id,auction_event_id,source_url,posted_at,created_at,comment_type,author_username,is_seller,has_question,bid_amount,word_count,comment_text);

CREATE VIEW public.hammer_predictions AS SELECT * FROM (VALUES
 ('00000000-0000-4000-8000-000000000101'::uuid,33,now()-interval '30 minutes',3100::numeric,
  '{"source_event_id":"00000000-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/current","source_identity_basis":"canonical_event_url_match"}'::text),
 ('00000000-0000-4000-8000-000000000105'::uuid,33,now()-interval '1 hour',1000::numeric,
  '{"source_event_id":"00000000-0000-4000-8000-000000000207","source_listing_url":"https://bringatrailer.com/listing/empty","source_identity_basis":"canonical_event_url_match"}'::text),
 ('00000000-0000-4000-8000-000000000105'::uuid,33,now()-interval '20 minutes',1000::numeric,'{}'::text),
 ('00000000-0000-4000-8000-000000000106'::uuid,33,now()+interval '1 minute',1000::numeric,'{}'::text),
 ('00000000-0000-4000-8000-000000000107'::uuid,33,now()-interval '20 minutes',1000::numeric,'{}'::text),
 ('00000000-0000-4000-8000-000000000107'::uuid,33,now()-interval '20 minutes',2000::numeric,'{}'::text)
) p(vehicle_id,model_version,predicted_at,current_bid,notes);

-- The exact installed predecessor, without its historical migration settings.
CREATE OR REPLACE FUNCTION public.live_finish_33_inputs(p_vehicle_ids uuid[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
SET statement_timeout = '10s'
AS $$
BEGIN
  IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids) = 0 OR cardinality(p_vehicle_ids) > 200 THEN
    RAISE EXCEPTION 'live_finish_33_inputs reads 1 to 200 lots per call (got %)', coalesce(cardinality(p_vehicle_ids)::text, 'null')
      USING ERRCODE = '22023';
  END IF;
  RETURN jsonb_build_object(
    'as_of', now(),
    'lot_columns', jsonb_build_array('vehicle_id', 'mileage', 'transmission', 'vin', 'image_count', 'title'),
    'lots', coalesce((
      SELECT jsonb_agg(jsonb_build_array(v.id, v.mileage, v.transmission, v.vin, v.image_count, v.title) ORDER BY v.id)
      FROM public.vehicles v
      WHERE v.id = ANY (p_vehicle_ids)), '[]'::jsonb),
    'comment_columns', jsonb_build_array('vehicle_id', 'posted_at', 'comment_type', 'author_key', 'is_seller', 'has_question',
                                         'bid_amount', 'word_count'),
    'comments', coalesce((
      SELECT jsonb_agg(jsonb_build_array(c.vehicle_id, c.posted_at, c.comment_type, md5(lower(c.author_username)), c.is_seller,
                                         c.has_question, c.bid_amount, c.word_count) ORDER BY c.vehicle_id, c.posted_at)
      FROM public.auction_comments c
      WHERE c.vehicle_id = ANY (p_vehicle_ids) AND c.posted_at IS NOT NULL), '[]'::jsonb));
END
$$;

\ir ../migrations/20261128202500_live_finish_33_episode_inputs.sql
\ir ../migrations/20261128202500_live_finish_33_episode_inputs.sql

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %',label; END IF;
 RAISE NOTICE 'PASS %',label;
END $$;
CREATE FUNCTION pg_temp.fails(label text, stmt text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
 BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'PASS % (%)',label,SQLERRM; RETURN; END;
 RAISE EXCEPTION 'Contract failed: %',label;
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.ok(text,boolean),pg_temp.fails(text,text) TO anon,authenticated,service_role;

SELECT pg_temp.ok('only service can execute the new reader',
 has_function_privilege('service_role','public.live_finish_33_episode_inputs(jsonb,timestamptz)','EXECUTE')
 AND NOT has_function_privilege('anon','public.live_finish_33_episode_inputs(jsonb,timestamptz)','EXECUTE')
 AND NOT has_function_privilege('authenticated','public.live_finish_33_episode_inputs(jsonb,timestamptz)','EXECUTE'));

SET ROLE service_role;
DO $$
DECLARE doc jsonb; req jsonb := '[
 {"vehicle_id":"00000000-0000-4000-8000-000000000101","listing_url":"https://bringatrailer.com/listing/current"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000102","auction_event_id":"00000000-0000-4000-8000-000000000203","listing_url":"https://bringatrailer.com/listing/conflict"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000103","auction_event_id":"00000000-0000-4000-8000-000000000204","listing_url":"https://bringatrailer.com/listing/private"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000104","auction_event_id":"00000000-0000-4000-8000-000000000205","listing_url":"https://bringatrailer.com/listing/ambiguous"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000105","auction_event_id":"00000000-0000-4000-8000-000000000207","listing_url":"https://bringatrailer.com/listing/empty"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000106","listing_url":"https://bringatrailer.com/listing/future"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000107","listing_url":"https://bringatrailer.com/listing/tied"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000108","listing_url":"https://bringatrailer.com/listing/www-alias"},
 {"vehicle_id":"00000000-0000-4000-8000-000000000109","listing_url":"https://bringatrailer.com/listing/case-alias"}]';
BEGIN
 -- The timestamp deliberately contains the digits of a withheld bid.
 doc:=public.live_finish_33_episode_inputs(req,date_trunc('second',now())-interval '10 minutes'+interval '0.900012 seconds');
 PERFORM pg_temp.ok('current and empty exact episodes accepted, unsafe episodes withheld',
   jsonb_array_length(doc->'lots')=2 AND jsonb_array_length(doc->'accepted')=2 AND (doc->>'withheld_count')::int=7);
 PERFORM pg_temp.ok('only current-event rows recorded by the source clock leave',
   doc#>>'{comment_columns,6}'='bid_amount'
   AND (SELECT jsonb_agg(jsonb_build_array(c->0,c->2,c->3,c->6) ORDER BY ord)
        FROM jsonb_array_elements(doc->'comments') WITH ORDINALITY AS rows(c,ord))
       =jsonb_build_array(
          jsonb_build_array(req->0->>'vehicle_id','bid',md5('examplebidder'),3100),
          jsonb_build_array(req->0->>'vehicle_id','question',md5('exampleperson'),NULL)));
 PERFORM pg_temp.ok('username and source text do not leave',
   position('ExampleBidder' IN doc::text)=0 AND position('ExamplePerson' IN doc::text)=0 AND position('private words' IN doc::text)=0
   AND doc->'comments'->0->>3=md5('examplebidder'));
 PERFORM pg_temp.ok('response identifies the accepted event and source',
   doc->'accepted'->0->>'auction_event_id'='00000000-0000-4000-8000-000000000201'
   AND doc->'accepted'->0->>'listing_url'='https://bringatrailer.com/listing/current');
 PERFORM pg_temp.ok('only the latest prediction with this exact source is reusable',
   jsonb_array_length(doc->'prior')=1 AND doc->'prior'->0->>'vehicle_id'='00000000-0000-4000-8000-000000000101'
   AND (doc->'prior'->0->>'bid_at_estimate')::numeric=3100);
 doc:=public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000202","listing_url":"https://bringatrailer.com/listing/current"}]',now());
 PERFORM pg_temp.ok('a supplied old event cannot override the current URL',
   jsonb_array_length(doc->'accepted')=0 AND (doc->>'withheld_count')::int=1);
 doc:=public.live_finish_33_episode_inputs('[
  {"vehicle_id":"00000000-0000-4000-8000-000000000110","listing_url":"https://bringatrailer.com/listing/cross-case"},
  {"vehicle_id":"00000000-0000-4000-8000-000000000111","listing_url":"https://bringatrailer.com/listing/null-key"},
  {"vehicle_id":"00000000-0000-4000-8000-000000000112","listing_url":"https://bringatrailer.com/listing/stale-key"}]',now());
 PERFORM pg_temp.ok('cross-vehicle mixed-case aliases refuse with present, missing or stale keys',
   jsonb_array_length(doc->'accepted')=0 AND (doc->>'withheld_count')::int=3);
END $$;
SELECT pg_temp.fails('non-array input refuses', $s$SELECT public.live_finish_33_episode_inputs('{}',now())$s$);
SELECT pg_temp.fails('empty input refuses', $s$SELECT public.live_finish_33_episode_inputs('[]',now())$s$);
SELECT pg_temp.fails('missing key refuses', $s$SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101"}]',now())$s$);
SELECT pg_temp.fails('stale source clock refuses', $s$SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000201","listing_url":"https://bringatrailer.com/listing/current"}]',now()-interval '3 hours')$s$);
SELECT pg_temp.fails('future source clock refuses', $s$SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000201","listing_url":"https://bringatrailer.com/listing/current"}]',now()+interval '1 minute')$s$);
SELECT pg_temp.fails('missing source clock refuses', $s$SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000201","listing_url":"https://bringatrailer.com/listing/current"}]',NULL)$s$);
SELECT pg_temp.fails('duplicate vehicle refuses', $s$SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000201","listing_url":"https://bringatrailer.com/listing/current"},{"vehicle_id":"00000000-0000-4000-8000-000000000101","auction_event_id":"00000000-0000-4000-8000-000000000202","listing_url":"https://bringatrailer.com/listing/old"}]',now())$s$);
SELECT pg_temp.fails('more than 100 lots refuses', $s$SELECT public.live_finish_33_episode_inputs((SELECT jsonb_agg('{}'::jsonb) FROM generate_series(1,101)),now())$s$);
BEGIN;
SET LOCAL statement_timeout='2s';
SELECT public.live_finish_33_episode_inputs('[{"vehicle_id":"00000000-0000-4000-8000-000000000105","auction_event_id":"00000000-0000-4000-8000-000000000207","listing_url":"https://bringatrailer.com/listing/empty"}]',now());
SELECT pg_temp.ok('caller shorter timeout is not raised',current_setting('statement_timeout')::interval=interval '2 seconds');
COMMIT;
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.fails('anonymous execution refuses', $s$SELECT public.live_finish_33_episode_inputs('[]',now())$s$);
RESET ROLE;
SELECT 'episode source boundaries and clock PASS' AS result;
