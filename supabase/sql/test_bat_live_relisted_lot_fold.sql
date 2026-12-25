\set ON_ERROR_STOP on
\if :{?bat_fixture_path}
\else
\set bat_fixture_path /private/tmp/nuke-bat-prepared-fixture.json
\endif
-- OFFLINE ONLY (database nuke_soft_close_test). Contract test for 20261014060000_bat_live_fold_relisted_lot.sql.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
-- Incident (2026-10-14): a relisted car's lot has its events on the car's original vehicle, while the monitor binds the stub
-- vehicle made for the new URL. ingest_bat_live_events rejected every batch for such a lot ('canonical vehicle auction event
-- missing': 36,411 console lines a day) and the monitor could never retire. The captured frames are the same prepared
-- fixture test_bat_public_live_events.sql uses:
--   deno run --allow-write=/private/tmp/nuke-bat-prepared-fixture.json supabase/sql/prepare_bat_public_live_fixture.ts
--   psql -X -v ON_ERROR_STOP=1 -d nuke_soft_close_test -f supabase/sql/test_bat_live_relisted_lot_fold.sql
DO $$ BEGIN IF current_database()<>'nuke_soft_close_test' THEN RAISE EXCEPTION 'offline database required'; END IF; END $$;
DO $$ DECLARE role_name text; BEGIN
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN
      EXECUTE format('CREATE ROLE %I',role_name);
    END IF;
  END LOOP;
END $$;
DROP SCHEMA public CASCADE;
DROP SCHEMA IF EXISTS net CASCADE;
DROP SCHEMA IF EXISTS cron CASCADE;
DROP PUBLICATION IF EXISTS supabase_realtime;
CREATE PUBLICATION supabase_realtime;
CREATE SCHEMA public;
CREATE SCHEMA net;
CREATE SCHEMA cron;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
CREATE TYPE public.observation_kind AS ENUM ('listing','comment','bid','sale_result');
CREATE TABLE public.live_auction_sources(id uuid PRIMARY KEY,slug text UNIQUE,scraping_config jsonb DEFAULT '{}',
  last_successful_sync timestamptz,consecutive_failures integer DEFAULT 0,health_status text,last_sync_error text,is_active boolean DEFAULT true);
CREATE TABLE public.monitored_auctions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_id uuid,external_auction_id text,
  external_auction_url text,vehicle_id uuid,auction_end_time timestamptz,is_live boolean,current_bid_cents bigint,bid_count integer,
  high_bidder_username text,extension_count integer DEFAULT 0,last_extension_at timestamptz,is_in_soft_close boolean DEFAULT false,
  last_synced_at timestamptz,last_comment_count bigint,last_comment_synced_at timestamptz,sync_latency_ms integer,next_poll_at timestamptz,
  poll_interval_ms integer,priority integer,created_at timestamptz DEFAULT now(),updated_at timestamptz DEFAULT now(),UNIQUE(source_id,external_auction_id));
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,listing_url text,origin_metadata jsonb,deleted_at timestamptz,
  sale_status text,platform_source text,high_bid numeric,auction_end_date text);
CREATE TABLE public.auction_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),vehicle_id uuid,source text,source_url text,
  outcome text,auction_end_date timestamptz,high_bid numeric,winning_bid numeric,winning_bidder text,total_bids integer,
  page_views integer,watchers integer,comments_count integer,raw_data jsonb DEFAULT '{}',updated_at timestamptz DEFAULT now(),UNIQUE(vehicle_id,source_url));
CREATE TABLE public.vehicle_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),vehicle_id uuid,source_platform text,source_url text,
  ended_at timestamptz,current_price numeric,bid_count integer,view_count integer,watcher_count integer,event_status text,final_price numeric,sold_at timestamptz,
  metadata jsonb DEFAULT '{}',updated_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),vehicle_id uuid,vehicle_match_confidence numeric,vehicle_match_signals jsonb,source_id uuid,
  source_url text,source_identifier text,kind observation_kind,observed_at timestamptz,ingested_at timestamptz DEFAULT clock_timestamp(),
  content_text text,content_hash text,structured_data jsonb,extraction_method text,raw_source_ref text,extraction_metadata jsonb,
  confidence text,confidence_score numeric,UNIQUE(source_id,source_identifier,kind,content_hash));
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY,slug text UNIQUE);
CREATE TABLE public.external_identities(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),platform text,handle text,profile_url text,UNIQUE(platform,handle));
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),auction_event_id uuid,vehicle_id uuid,platform text,
  source_url text,content_hash text,sequence_number integer,posted_at timestamptz,hours_until_close numeric,author_username text,
  is_seller boolean,comment_type text,comment_text text,word_count integer,has_question boolean,has_media boolean,media_urls text[],bid_amount numeric,
  comment_likes integer,bat_author_id bigint,bat_comment_id bigint,bat_author_likes integer,author_total_likes integer,likers_count integer,
  external_identity_id uuid,UNIQUE(vehicle_id,content_hash));
CREATE TABLE public.pipeline_registry(table_name text,column_name text,owned_by text,description text,do_not_write_directly boolean,
  write_via text,UNIQUE(table_name,column_name));
CREATE TABLE public.fixture_frames(doc jsonb);
\if :{?bat_fixture_json}
INSERT INTO public.fixture_frames VALUES(:'bat_fixture_json'::jsonb);
\else
INSERT INTO public.fixture_frames VALUES(pg_read_file(:'bat_fixture_path')::jsonb);
\endif
CREATE TABLE net.calls(id bigint GENERATED ALWAYS AS IDENTITY,body jsonb);
CREATE TABLE net._http_response(id bigint,timed_out boolean,status_code integer,created timestamptz);
CREATE FUNCTION net.http_post(url text,headers jsonb,body jsonb,timeout_milliseconds integer) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE i bigint;BEGIN INSERT INTO net.calls(body) VALUES(body) RETURNING id INTO i;RETURN i;END $$;
CREATE FUNCTION net.http_get(url text,headers jsonb,timeout_milliseconds integer) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE i bigint;BEGIN INSERT INTO net.calls(body) VALUES('{}') RETURNING id INTO i;RETURN i;END $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql AS $$SELECT 'offline-fixture'::text$$;
CREATE FUNCTION public.get_service_url() RETURNS text LANGUAGE sql AS $$SELECT 'http://offline.invalid'::text$$;
CREATE FUNCTION public.assay_vehicle_metric_fold() RETURNS jsonb LANGUAGE sql AS $$SELECT '{"status":"passed"}'::jsonb$$;
CREATE TABLE cron.job(jobid bigint,jobname text,schedule text,active boolean,command text);
CREATE TABLE cron.job_run_details(jobid bigint,status text,start_time timestamptz,return_message text);
INSERT INTO cron.job VALUES(510,'bat-live-pull','* * * * *',true,'SELECT bat_live_pull_run(3)');
INSERT INTO cron.job_run_details VALUES(510,'succeeded',now(),'ok');

\ir ../migrations/20261004182500_bat_public_live_event_intake.sql
\ir ../migrations/20261004205500_bat_clock_retired_recovery.sql
\ir ../migrations/20261014060000_bat_live_fold_relisted_lot.sql
\ir ../migrations/20261222055730_bat_live_admission_bindings.sql
GRANT USAGE ON SCHEMA public,net,cron TO service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public,net,cron TO service_role;
GRANT USAGE,SELECT ON ALL SEQUENCES IN SCHEMA public,net TO service_role;

INSERT INTO public.live_auction_sources(id,slug,health_status) VALUES('00000000-0000-0000-0000-000000000003','bat','healthy');
INSERT INTO public.observation_sources VALUES('00000000-0000-0000-0000-000000000004','bat');
-- ...02 is the stub the monitor binds: made for the relisted car's NEW url, no VIN, native post id in origin_metadata.
INSERT INTO public.vehicles VALUES('00000000-0000-0000-0000-000000000002','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',
  '{"source":"bat_auctions_page","external_id":"122706961"}',NULL,'auction_live','bringatrailer',30500,'2026-10-04T18:01:00Z');
-- ...05 is the car's original vehicle: its first listing's url, no stream locator.
INSERT INTO public.vehicles VALUES('00000000-0000-0000-0000-000000000005','https://bringatrailer.com/listing/2000-toyota-land-cruiser-103/',
  NULL,NULL,'sold','bringatrailer',28000,NULL);
INSERT INTO public.monitored_auctions(id,source_id,vehicle_id,external_auction_url,external_auction_id,auction_end_time,is_live)
  VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002',
    'https://bringatrailer.com/listing/2000-toyota-land-cruiser-155','2000-toyota-land-cruiser-155','2026-10-04T18:01:00Z',true);

-- 1. The incident: the reader filed the lot under the original vehicle. All six captured frames are admitted, filed there,
--    the sourced result retires the monitor, and nothing is made for the stub.
BEGIN;
INSERT INTO public.vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
  VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z');
INSERT INTO public.auction_events(vehicle_id,source,source_url,outcome,auction_end_date,raw_data)
  VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155','live','2026-10-04T18:01:00Z',
    '{"extractor":"extract-bat-core","source_read":{"at":"2026-10-04T18:00:00Z"}}');
SET LOCAL ROLE service_role;
DO $$ DECLARE result jsonb; frames jsonb; BEGIN
  SELECT doc INTO frames FROM fixture_frames;
  result:=ingest_bat_live_events(frames->'frames','[]');
  ASSERT (result->>'recorded')::integer=6,'all six frames of a relisted lot are admitted';
  ASSERT (SELECT count(*)=6 FROM vehicle_observations WHERE vehicle_id='00000000-0000-0000-0000-000000000005'),'every raw frame is filed under the vehicle that holds the lot';
  ASSERT (SELECT count(*)=0 FROM vehicle_observations WHERE vehicle_id='00000000-0000-0000-0000-000000000002'),'nothing is filed under the stub';
  ASSERT (SELECT count(*)=6 FROM vehicle_observations WHERE vehicle_match_signals->>'monitor_vehicle_id'='00000000-0000-0000-0000-000000000002'
    AND vehicle_match_signals->>'binding_resolved_by'='lot_slug'),'a folded frame records the monitor vehicle and how it was resolved';
  ASSERT (SELECT count(*)=1 FROM auction_events),'the lot keeps its one auction row';
  ASSERT NOT EXISTS(SELECT 1 FROM auction_events WHERE vehicle_id='00000000-0000-0000-0000-000000000002')
    AND NOT EXISTS(SELECT 1 FROM vehicle_events WHERE vehicle_id='00000000-0000-0000-0000-000000000002'),'no event rows are made for the stub';
  ASSERT (SELECT outcome='sold' AND winning_bid=33000 FROM auction_events WHERE vehicle_id='00000000-0000-0000-0000-000000000005'),'native sold record reaches the lot row';
  ASSERT (SELECT event_status='sold' AND final_price=33000 AND sold_at='2026-10-04T18:08:34Z' FROM vehicle_events
    WHERE vehicle_id='00000000-0000-0000-0000-000000000005'),'result reaches the current UI event';
  ASSERT (SELECT metadata->'live_stream'->>'last_observation_id' IS NOT NULL FROM vehicle_events WHERE vehicle_id='00000000-0000-0000-0000-000000000005'),'the fold carries its receipt';
  ASSERT NOT (SELECT is_live FROM monitored_auctions WHERE id='00000000-0000-0000-0000-000000000001'),'the sourced result retires the stub monitor';
  ASSERT (SELECT count(*)=2 FROM auction_comments WHERE vehicle_id='00000000-0000-0000-0000-000000000005')
    AND NOT EXISTS(SELECT 1 FROM auction_comments WHERE vehicle_id='00000000-0000-0000-0000-000000000002'),'native comments land once, on the same vehicle';
  ASSERT (SELECT count(*)=1 FROM net.calls WHERE body->>'prefer_snapshot'='false' AND body->>'vehicle_id'='00000000-0000-0000-0000-000000000005'),
    'the final read is asked for the vehicle that holds the lot, not the stub';
  result:=ingest_bat_live_events(frames->'frames','[]');
  ASSERT (result->>'duplicates')::integer=6 AND (result->>'recorded')::integer=0,'overlapping workers replay safely';
  ASSERT (SELECT count(*)=1 FROM net.calls WHERE body->>'prefer_snapshot'='false'),'replay never repeats the final read';
  ASSERT (SELECT count(*)=2 FROM auction_comments),'replay never repeats a comment';
END $$;
RESET ROLE;
UPDATE vehicle_events SET current_price=100,event_status='active',final_price=NULL,
  metadata='{"source":"extract-bat-core","source_read":{"at":"2026-10-04T18:00:00Z"}}';
DO $$ BEGIN
  ASSERT (SELECT event_status='sold' AND final_price=33000 FROM vehicle_events),'a late old HTML read cannot regress the folded canonical event';
END $$;
ROLLBACK;

-- 2. A lot held by two vehicles is never guessed: the old refusal stands and nothing is written.
BEGIN;
INSERT INTO public.vehicles VALUES('00000000-0000-0000-0000-000000000006','https://bringatrailer.com/listing/2000-toyota-land-cruiser-103-b/',
  NULL,NULL,'sold','bringatrailer',28000,NULL);
INSERT INTO public.vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
  SELECT v,'bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z'
  FROM unnest(ARRAY['00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000006']::uuid[]) v;
SET LOCAL ROLE service_role;
DO $$ DECLARE frames jsonb; failed boolean:=false; msg text; BEGIN
  SELECT doc INTO frames FROM fixture_frames;
  BEGIN PERFORM ingest_bat_live_events(frames->'frames','[]'); EXCEPTION WHEN OTHERS THEN failed:=true; msg:=SQLERRM; END;
  ASSERT failed AND msg='canonical vehicle auction event missing','two holders: the lot is refused as before';
  ASSERT (SELECT count(*)=0 FROM vehicle_observations) AND NOT EXISTS(SELECT 1 FROM auction_events) AND (SELECT count(*)=0 FROM net.calls),'a refused batch writes nothing';
  ASSERT (SELECT is_live FROM monitored_auctions WHERE id='00000000-0000-0000-0000-000000000001'),'the monitor is untouched';
END $$;
ROLLBACK;

-- 3. No vehicle holds the lot (a stub the reader has not read yet): refused as before, nothing written.
BEGIN;
SET LOCAL ROLE service_role;
DO $$ DECLARE frames jsonb; failed boolean:=false; msg text; BEGIN
  SELECT doc INTO frames FROM fixture_frames;
  BEGIN PERFORM ingest_bat_live_events(frames->'frames','[]'); EXCEPTION WHEN OTHERS THEN failed:=true; msg:=SQLERRM; END;
  ASSERT failed AND msg='canonical vehicle auction event missing','no holder: the lot is refused as before';
  ASSERT (SELECT count(*)=0 FROM vehicle_observations) AND NOT EXISTS(SELECT 1 FROM auction_events),'a refused batch writes nothing';
END $$;
ROLLBACK;

-- 4. The only holder is a deleted vehicle: never a fold target.
BEGIN;
UPDATE public.vehicles SET deleted_at=now() WHERE id='00000000-0000-0000-0000-000000000005';
INSERT INTO public.vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
  VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z');
SET LOCAL ROLE service_role;
DO $$ DECLARE frames jsonb; failed boolean:=false; msg text; BEGIN
  SELECT doc INTO frames FROM fixture_frames;
  BEGIN PERFORM ingest_bat_live_events(frames->'frames','[]'); EXCEPTION WHEN OTHERS THEN failed:=true; msg:=SQLERRM; END;
  ASSERT failed AND msg='canonical vehicle auction event missing','a deleted holder is not used';
  ASSERT (SELECT count(*)=0 FROM vehicle_observations),'a refused batch writes nothing';
END $$;
ROLLBACK;

-- 5. An ordinary lot (the monitor's own vehicle holds the event) is unchanged: it folds there and never touches another
--    vehicle that carries the same slug.
BEGIN;
INSERT INTO public.vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
  SELECT v,'bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z'
  FROM unnest(ARRAY['00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005']::uuid[]) v;
SET LOCAL ROLE service_role;
DO $$ DECLARE result jsonb; frames jsonb; BEGIN
  SELECT doc INTO frames FROM fixture_frames;
  result:=ingest_bat_live_events(frames->'frames','[]');
  ASSERT (result->>'recorded')::integer=6,'an ordinary lot admits all six frames';
  ASSERT (SELECT count(*)=6 FROM vehicle_observations WHERE vehicle_id='00000000-0000-0000-0000-000000000002'),'frames stay under the monitor vehicle';
  ASSERT NOT EXISTS(SELECT 1 FROM vehicle_observations WHERE vehicle_match_signals ? 'monitor_vehicle_id'),'an ordinary frame carries no fold note';
  ASSERT (SELECT event_status='sold' AND final_price=33000 FROM vehicle_events WHERE vehicle_id='00000000-0000-0000-0000-000000000002'),'the monitor vehicle event is folded';
  ASSERT (SELECT event_status='active' AND current_price=100 FROM vehicle_events WHERE vehicle_id='00000000-0000-0000-0000-000000000005'),'another vehicle with the same slug is untouched';
  ASSERT (SELECT count(*)=1 FROM net.calls WHERE body->>'vehicle_id'='00000000-0000-0000-0000-000000000002'),'the final read is asked for the monitor vehicle';
END $$;
ROLLBACK;

-- 6. 20261224191500 changes only how the holder is found. The body production ran on 2026-12-24 and the repaired one land
--    the same rows for the same frames, in one call, one frame per call, and replayed.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture row below goes to the disposable offline database this file requires.
CREATE INDEX idx_vehicle_events_bat_lot_slug ON public.vehicle_events(lower(substring(source_url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
  WHERE source_platform='bat';
CREATE FUNCTION public.landed_rows(split boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE frames jsonb; result jsonb; f jsonb; recorded integer:=0; landed jsonb; earlier jsonb; BEGIN
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
    VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z');
  SELECT doc->'frames' INTO frames FROM fixture_frames;
  FOR pass IN 1..2 LOOP
    IF split THEN
      FOR f IN SELECT x FROM jsonb_array_elements(frames) WITH ORDINALITY a(x,i) ORDER BY (x->>'received_at')::timestamptz,i LOOP
        result:=ingest_bat_live_events(jsonb_build_array(f),'[]'); recorded:=recorded+(result->>'recorded')::integer;
      END LOOP;
    ELSE result:=ingest_bat_live_events(frames,'[]'); recorded:=recorded+(result->>'recorded')::integer; END IF;
    -- Row ids and write clocks differ between any two runs; every other observation and comment column must match.
    SELECT jsonb_build_object('recorded',recorded,
      'observations',(SELECT jsonb_agg(to_jsonb(o)-'id'-'ingested_at' ORDER BY o.source_identifier,o.kind,o.content_hash) FROM vehicle_observations o),
      'comments',(SELECT jsonb_agg(to_jsonb(c)-'id'-'auction_event_id'-'external_identity_id' ORDER BY c.sequence_number,c.content_hash) FROM auction_comments c),
      'auction',(SELECT jsonb_agg(jsonb_build_array(a.vehicle_id,a.source_url,a.outcome,a.auction_end_date,a.high_bid,a.winning_bid,a.winning_bidder,a.total_bids)) FROM auction_events a),
      'event',(SELECT jsonb_agg(jsonb_build_array(e.vehicle_id,e.source_url,e.ended_at,e.current_price,e.bid_count,e.event_status,e.final_price,e.sold_at)) FROM vehicle_events e),
      'monitor',(SELECT jsonb_agg(jsonb_build_array(m.is_live,m.current_bid_cents,m.bid_count,m.high_bidder_username,m.auction_end_time,m.extension_count)) FROM monitored_auctions m),
      'final_reads',(SELECT count(*) FROM net.calls)) INTO landed;
    ASSERT recorded=6 AND jsonb_array_length(landed->'observations')=6,'six frames land once';
    ASSERT earlier IS NULL OR earlier=landed,'a replay adds and changes nothing';
    earlier:=landed;
  END LOOP;
  RETURN landed;
END $$;
GRANT EXECUTE ON FUNCTION public.landed_rows(boolean) TO service_role;
\ir fixtures/ingest_bat_live_events_live_20261224.sql
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(false) AS live_batch \gset
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(true) AS live_split \gset
ROLLBACK;
\ir ../migrations/20261224191500_bat_live_lot_index_key_restore.sql
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(false)=:'live_batch'::jsonb AS same_batch \gset
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(true)=:'live_split'::jsonb AS same_split \gset
ROLLBACK;
SELECT set_config('contract.same',:'same_batch'||:'same_split',false) AS same \gset
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc)='2984020e4ddb4d72864a405d53c43bda' FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'the repaired body ran';
  ASSERT current_setting('contract.same')='tt','the repaired body lands the same rows as the live one';
END $$;

-- 7. 20261224235900: recovered_comment_id moves only on recovered comments; last_comment_id and every row land as before.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture row below goes to the disposable offline database this file requires.
CREATE FUNCTION public.hold_lot() RETURNS void LANGUAGE sql AS $$
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,current_price,event_status,ended_at)
    VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155',100,'active','2026-10-04T18:01:00Z') $$;
CREATE FUNCTION public.recovery_cursor() RETURNS bigint LANGUAGE sql AS
  $$ SELECT coalesce((stream_state->>'recovered_comment_id')::bigint,0) FROM monitored_auctions $$;
CREATE FUNCTION public.send_comment(nth integer,via text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT ingest_bat_live_events(jsonb_build_array(x||jsonb_build_object('transport',via)),'[]') FROM (
    SELECT x FROM fixture_frames,jsonb_array_elements(doc->'frames') x WHERE x->>'native_comment_id' IS NOT NULL
    ORDER BY (x->>'native_comment_id')::bigint OFFSET nth-1 LIMIT 1) s $$;
CREATE TABLE public.comment_ids AS SELECT min((x->>'native_comment_id')::bigint) older,max((x->>'native_comment_id')::bigint) newer
  FROM fixture_frames,jsonb_array_elements(doc->'frames') x WHERE x->>'native_comment_id' IS NOT NULL;
GRANT EXECUTE ON FUNCTION public.hold_lot(),public.recovery_cursor(),public.send_comment(integer,text) TO service_role;
GRANT SELECT ON public.comment_ids TO service_role;
-- The older comment in one call with a frame the writer refuses: the call is atomic, so neither lands.
CREATE FUNCTION public.fail_older() RETURNS void LANGUAGE plpgsql AS $$
DECLARE x jsonb; BEGIN
  SELECT y INTO x FROM fixture_frames,jsonb_array_elements(doc->'frames') y WHERE y->>'native_comment_id' IS NOT NULL
    ORDER BY (y->>'native_comment_id')::bigint LIMIT 1;
  x:=x||'{"transport":"missed_comments"}';
  BEGIN
    PERFORM ingest_bat_live_events(jsonb_build_array(x,x||'{"content_hash":"refused"}'),'[]');
    ASSERT false,'the writer must refuse this call';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM='live source/parent binding mismatch',SQLERRM;
  END;
  ASSERT (SELECT count(*)=0 FROM auction_comments),'the older comment did not land';
END $$;
GRANT EXECUTE ON FUNCTION public.fail_older() TO service_role;
-- The fault, on the body production ran: the newer comment lands live and the only cursor passes the older, unsaved one.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  PERFORM hold_lot(); PERFORM fail_older(); PERFORM send_comment(2,'public_pusher');
  ASSERT (SELECT older<newer AND stream_state->>'last_comment_id'=newer::text AND NOT stream_state ? 'recovered_comment_id' FROM comment_ids,monitored_auctions),
    'the old body skips the unsaved comment';
END $$;
ROLLBACK;
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
BEGIN; SET LOCAL ROLE service_role;
DO $$ DECLARE before_row jsonb; BEGIN
  PERFORM hold_lot(); PERFORM fail_older(); PERFORM send_comment(2,'public_pusher');
  ASSERT (SELECT stream_state->>'recovered_comment_id'='0' FROM monitored_auctions) AND (SELECT count(*)=1 FROM auction_comments),
    'a live comment lands and writes the cursor before it';
  ASSERT (SELECT m.stream_state->>'last_comment_id'=newer::text AND e.metadata->'live_stream'->>'last_comment_id'=newer::text
    FROM comment_ids,monitored_auctions m,vehicle_events e),'the newest comment still reaches the page';
  PERFORM send_comment(2,'direct_html');
  ASSERT recovery_cursor()=0,'a page read leaves the cursor';
  PERFORM ingest_bat_live_events((SELECT jsonb_build_array(x||'{"transport":"missed_comments","after_refused":true}') FROM fixture_frames,
    jsonb_array_elements(doc->'frames') x,comment_ids WHERE x->>'native_comment_id'=newer::text LIMIT 1),'[]');
  ASSERT recovery_cursor()=0,'one recovered past a refused comment leaves the cursor';
  PERFORM send_comment(1,'missed_comments');
  ASSERT (SELECT recovery_cursor()=older FROM comment_ids) AND (SELECT count(*)=2 FROM auction_comments),
    'the skipped comment is recovered and moves the cursor';
  SELECT to_jsonb(m)-'stream_state'-'updated_at' INTO before_row FROM monitored_auctions m;
  ASSERT send_comment(2,'missed_comments')->>'duplicates'='1','the comment that landed live is a duplicate';
  ASSERT (SELECT recovery_cursor()=newer FROM comment_ids),'a recovered duplicate still moves the cursor';
  ASSERT (SELECT to_jsonb(m)-'stream_state'-'updated_at'=before_row FROM monitored_auctions m)
    AND (SELECT count(*)=2 FROM auction_comments),'and changes nothing else';
  PERFORM send_comment(1,'missed_comments');
  ASSERT (SELECT recovery_cursor()=newer FROM comment_ids),'the cursor never moves back';
END $$;
ROLLBACK;
-- A lot already streaming when this lands starts from its last_comment_id, not from the first comment.
BEGIN;
UPDATE monitored_auctions SET stream_state='{"last_comment_id":7}';
SET LOCAL ROLE service_role;
DO $$ BEGIN PERFORM hold_lot(); PERFORM send_comment(2,'public_pusher'); ASSERT recovery_cursor()=7,'the old start is kept'; END $$;
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(false)=:'live_batch'::jsonb AS same_batch \gset
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(true)=:'live_split'::jsonb AS same_split \gset
ROLLBACK;
SELECT set_config('contract.same',:'same_batch'||:'same_split',false) AS same \gset
DO $$ BEGIN ASSERT current_setting('contract.same')='tt','the new body lands the same rows as before'; END $$;
\ir ../rollbacks/20261224235900_bat_live_recovery_cursor_down.sql
\ir ../rollbacks/20261224235900_bat_live_recovery_cursor_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc)='2984020e4ddb4d72864a405d53c43bda' FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),
    'the undo returns the exact previous body';
  EXECUTE replace(pg_get_functiondef('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'invalid live admission size','another agent edited this');
END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
SELECT :'LAST_ERROR_MESSAGE' LIKE '%not the body this change was written for%' AS up_refused \gset
ROLLBACK;
\ir ../rollbacks/20261224235900_bat_live_recovery_cursor_down.sql
SELECT :'LAST_ERROR_MESSAGE' LIKE '%not the body this change was written for%' AS down_refused \gset
ROLLBACK;
\set ON_ERROR_STOP on
SELECT set_config('contract.refused',:'up_refused'||:'down_refused',false) AS refused \gset
DO $$ BEGIN
  ASSERT current_setting('contract.refused')='tt','an unknown body is refused by both files';
  ASSERT (SELECT strpos(prosrc,'another agent edited this')>0 FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),
    'and kept as it is';
END $$;

-- 8. 20261225113500: one auction event per lot when the page reader files it under the car with the VIN and the monitor
-- holds the car made for the URL (2003-pontiac-sunfire-custom, 2026-12-23: 27 bids on one event, 9 on another).
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to the disposable offline database this file requires.
\ir fixtures/ingest_bat_live_events_live_20261224.sql
\ir ../migrations/20261224191500_bat_live_lot_index_key_restore.sql
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
DO $$ BEGIN ASSERT (SELECT md5(prosrc)='53c996994733b2edeffff610be1d3bf6' FROM pg_proc
  WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'the body production runs is installed'; END $$;
ALTER TABLE public.vehicles ADD COLUMN vin text,ADD COLUMN merged_into_vehicle_id uuid;
ALTER TABLE public.auction_events ADD COLUMN duplicate_of uuid,ADD COLUMN created_at timestamptz DEFAULT clock_timestamp();
-- What extract-bat-core leaves: the event (printed VIN in raw_data) and a comment on the VIN's car, while the monitor's
-- car still holds the vehicle_events row an older reader made.
CREATE FUNCTION public.page_reader_files(owner_vin text,printed_vin text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE url text:='https://bringatrailer.com/listing/2000-toyota-land-cruiser-155'; ev uuid; BEGIN
  UPDATE vehicles SET vin=owner_vin WHERE id='00000000-0000-0000-0000-000000000005';
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,event_status) VALUES
    ('00000000-0000-0000-0000-000000000002','bat',url,'active'),('00000000-0000-0000-0000-000000000005','bat',url||'/','active');
  INSERT INTO auction_events(vehicle_id,source,source_url,outcome,raw_data)
    VALUES('00000000-0000-0000-0000-000000000005','bat',url||'/','live',jsonb_build_object('listing_details',jsonb_build_object('vin',printed_vin)))
    RETURNING id INTO ev;
  INSERT INTO auction_comments(auction_event_id,vehicle_id,platform,source_url,content_hash,comment_type,bid_amount)
    VALUES(ev,'00000000-0000-0000-0000-000000000005','bat',url||'/','page-reader-bid','bid',50);
END $$;
CREATE FUNCTION public.lot_events() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(e.vehicle_id::text,1)||':'||(SELECT count(*) FROM auction_comments c
    WHERE c.auction_event_id=e.id AND c.vehicle_id=e.vehicle_id),' ' ORDER BY e.vehicle_id) FROM auction_events e $$;
GRANT EXECUTE ON FUNCTION public.page_reader_files(text,text),public.lot_events() TO service_role;
-- The fault, on the body production runs.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  PERFORM page_reader_files('JT3HT05J0Y0000001','JT3HT05J0Y0000001');
  PERFORM send_comment(1,'public_pusher'); PERFORM send_comment(2,'public_pusher');
  ASSERT lot_events()='2:2 5:1','the old body splits the lot: '||lot_events();
END $$;
ROLLBACK;
-- Production's guard on both rows reads this column; the older one in the intake migration did not.
ALTER TABLE vehicle_events ADD COLUMN IF NOT EXISTS high_bid numeric;
\ir ../migrations/20261225113500_bat_live_one_event_per_lot.sql
\ir ../migrations/20261225113500_bat_live_one_event_per_lot.sql
-- Page reader first.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  PERFORM page_reader_files('JT3HT05J0Y0000001','jt3ht05j0y0000001');
  PERFORM send_comment(1,'public_pusher'); PERFORM send_comment(2,'public_pusher');
  ASSERT lot_events()='5:3','one event holds every bid: '||lot_events();
  ASSERT (SELECT count(*)=2 AND bool_and(vehicle_id='00000000-0000-0000-0000-000000000005'
    AND vehicle_match_signals->>'binding_resolved_by'='lot_event'
    AND vehicle_match_signals->>'monitor_vehicle_id'='00000000-0000-0000-0000-000000000002') FROM vehicle_observations),
    'the observations go with it and name the monitor''s car';
  ASSERT (SELECT count(*)=2 AND bool_and(metadata->'live_stream'->>'last_comment_id'=(SELECT newer::text FROM comment_ids))
    FROM vehicle_events),'both cars'' lot rows take the second update too';
  -- ALLOW_RAW_TESTIMONY_WRITE: a fixture row in the disposable offline database this file requires.
  UPDATE vehicle_events SET source_url='https://bringatrailer.com/listing/another-lot',current_price=1
    WHERE vehicle_id='00000000-0000-0000-0000-000000000002';
  ASSERT (SELECT count(*)=0 FROM vehicle_events WHERE current_price=1),'an observation of another lot on another car moves nothing';
  ASSERT send_comment(2,'missed_comments')->>'duplicates'='1' AND lot_events()='5:3','a replay adds nothing';
  ASSERT (SELECT count(bat_comment_id)=count(DISTINCT bat_comment_id) FROM auction_comments),'each comment is held once';
END $$;
ROLLBACK;
-- Live writer first: its event is on the monitor's car, and it stays there once the VIN is known. The page reader's half of
-- this order is supabase/functions/extract-bat-core/lotEvent.test.ts.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,event_status)
    VALUES('00000000-0000-0000-0000-000000000002','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155','active');
  PERFORM send_comment(1,'public_pusher');
  UPDATE auction_events SET raw_data=raw_data||'{"listing_details":{"vin":"JT3HT05J0Y0000001"}}';
  UPDATE vehicles SET vin='JT3HT05J0Y0000001' WHERE id='00000000-0000-0000-0000-000000000005';
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,event_status)
    VALUES('00000000-0000-0000-0000-000000000005','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155/','active');
  PERFORM send_comment(2,'public_pusher');
  ASSERT lot_events()='2:2','one event holds both comments: '||lot_events();
END $$;
ROLLBACK;
-- The same order when the page reader moves the lot's only vehicle_events row to the VIN's car, as its update by listing key does.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture row below goes to the disposable offline database this file requires.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  INSERT INTO vehicle_events(vehicle_id,source_platform,source_url,event_status)
    VALUES('00000000-0000-0000-0000-000000000002','bat','https://bringatrailer.com/listing/2000-toyota-land-cruiser-155','active');
  PERFORM send_comment(1,'public_pusher');
  UPDATE vehicle_events SET vehicle_id='00000000-0000-0000-0000-000000000005';
  PERFORM send_comment(2,'public_pusher');
  ASSERT lot_events()='2:2','one event holds both comments after the move: '||lot_events();
  ASSERT (SELECT count(*)=1 AND bool_and(metadata->'live_stream'->>'last_comment_id'=(SELECT newer::text FROM comment_ids)) FROM vehicle_events),
    'and the moved row stays current';
END $$;
ROLLBACK;
-- A car whose VIN is not the printed one, a short number, and a monitor's car with its own VIN are never joined.
BEGIN; SET LOCAL ROLE service_role;
DO $$ DECLARE c record; BEGIN
  FOR c IN SELECT * FROM (VALUES('JT3HT05J0Y0000009','JT3HT05J0Y0000001',NULL),('FJ40123','FJ40123',NULL),
    ('JT3HT05J0Y0000001',NULL,NULL),('JT3HT05J0Y0000001','JT3HT05J0Y0000001','JT3HT05J0Y0000009')) x(owner_vin,printed_vin,monitor_vin) LOOP
    BEGIN
      PERFORM page_reader_files(c.owner_vin,c.printed_vin);
      UPDATE vehicles SET vin=c.monitor_vin WHERE id='00000000-0000-0000-0000-000000000002';
      PERFORM send_comment(1,'public_pusher');
      ASSERT lot_events()='2:1 5:1','the other car''s event is left alone: '||lot_events()||' '||c::text;
      RAISE EXCEPTION USING ERRCODE='ZZ001';
    EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL;
    END;
  END LOOP;
END $$;
ROLLBACK;
-- A lot that is already split keeps its first event; one marked a duplicate is not chosen.
BEGIN; SET LOCAL ROLE service_role;
DO $$ BEGIN
  PERFORM page_reader_files('JT3HT05J0Y0000001','JT3HT05J0Y0000001');
  INSERT INTO auction_events(vehicle_id,source,source_url,outcome,created_at,duplicate_of)
    SELECT '00000000-0000-0000-0000-000000000002','bat',rtrim(source_url,'/'),'live',created_at-interval '1 day',id FROM auction_events;
  PERFORM send_comment(1,'public_pusher');
  ASSERT lot_events()='2:0 5:2','the unmarked event is used: '||lot_events();
END $$;
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(false)=:'live_batch'::jsonb AS same_batch \gset
ROLLBACK;
BEGIN; SET LOCAL ROLE service_role;
SELECT landed_rows(true)=:'live_split'::jsonb AS same_split \gset
ROLLBACK;
SELECT set_config('contract.same',:'same_batch'||:'same_split',false) AS same \gset
DO $$ BEGIN ASSERT current_setting('contract.same')='tt','an ordinary lot lands the same rows as before'; END $$;
\ir ../rollbacks/20261225113500_bat_live_one_event_per_lot_down.sql
\ir ../rollbacks/20261225113500_bat_live_one_event_per_lot_down.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc)='53c996994733b2edeffff610be1d3bf6' FROM pg_proc WHERE oid='public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),
    'the undo returns the exact previous body';
  ASSERT (SELECT md5(prosrc)='2cbf159dd64d06240689cb1e705c0055' FROM pg_proc WHERE oid='public.preserve_bat_live_projection()'::regprocedure),
    'and production''s guard body';
  EXECUTE replace(pg_get_functiondef('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),'invalid live admission size','another agent edited this');
END $$;
CREATE TEMP TABLE bodies AS SELECT oid,md5(prosrc) body FROM pg_proc
  WHERE oid IN ('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure,'public.preserve_bat_live_projection()'::regprocedure);
\set ON_ERROR_STOP off
\ir ../migrations/20261225113500_bat_live_one_event_per_lot.sql
ROLLBACK;
SELECT count(*)=2 AS up_refused FROM bodies b JOIN pg_proc p ON p.oid=b.oid AND md5(p.prosrc)=b.body \gset
\ir ../rollbacks/20261225113500_bat_live_one_event_per_lot_down.sql
ROLLBACK;
SELECT count(*)=2 AS down_refused FROM bodies b JOIN pg_proc p ON p.oid=b.oid AND md5(p.prosrc)=b.body \gset
\set ON_ERROR_STOP on
SELECT set_config('contract.refused',:'up_refused'||:'down_refused',false) AS refused \gset
DO $$ BEGIN ASSERT current_setting('contract.refused')='tt','both files leave both functions alone when one body is unknown'; END $$;

SELECT 'bat live relisted-lot fold contract passed' AS result;
