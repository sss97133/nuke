-- Disposable PostgreSQL 17 fixture only. Contract for 20261202162000_bat_rep_lot_watch.sql:
-- a live BaT lot is rep'd when its seller handle is a claimed BaT identity or its vehicle has an active, unrevoked,
-- unexpired permission in the rule row's roles; the run posts one extract-bat-core read per rep'd lot per cadence,
-- outside the closing window only, stamps the monitor so the puller does not read it again first, and writes its gauge;
-- the check fails on a stale read or a fetch budget overrun; the questions view flags a question unanswered until a
-- later seller comment replies to its author; nothing is executable by anon or authenticated; re-applying is a no-op.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database only'; END IF; END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job(jobname,schedule,command) VALUES($1,$2,$3) RETURNING jobid $$;
CREATE SCHEMA net;
CREATE TABLE net.calls(id bigserial PRIMARY KEY, url text, body jsonb);
CREATE FUNCTION net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) RETURNS bigint
  LANGUAGE sql AS $$ INSERT INTO net.calls(url, body) VALUES (url, body) RETURNING id $$;
CREATE FUNCTION public.get_service_url() RETURNS text LANGUAGE sql AS $$ SELECT 'https://fixture.invalid' $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql AS $$ SELECT 'fixture-key' $$;

CREATE TABLE public.job_assay_readings(jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer,
  attempted_at timestamptz, attempt_error text, refresh_every interval, fresh_for interval, run_started_at timestamptz);
CREATE TABLE public.live_auction_sources(id uuid PRIMARY KEY, slug text UNIQUE, scraping_config jsonb DEFAULT '{}');
-- guardrail-allow(center-key-fk): monitored_auctions: disposable fixture with the live columns the watch reads
-- guardrail-allow(center-key-fk): vehicle_events: disposable fixture with the live columns the watch reads
-- guardrail-allow(center-key-fk): vehicle_user_permissions: disposable fixture with the live columns the watch reads
-- guardrail-allow(center-key-fk): auction_comments: disposable fixture with the live columns the watch reads
CREATE TABLE public.monitored_auctions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid, external_auction_url text,
  vehicle_id uuid, is_live boolean, auction_end_time timestamptz, last_synced_at timestamptz, next_poll_at timestamptz,
  poll_interval_ms integer);
CREATE TABLE public.vehicle_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source_platform text,
  source_url text, metadata jsonb, updated_at timestamptz DEFAULT now());
CREATE TABLE public.external_identities(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text, handle text,
  claimed_by_user_id uuid, user_id uuid, UNIQUE(platform, handle));
CREATE TABLE public.vehicle_user_permissions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, user_id uuid,
  role text, is_active boolean, revoked_at timestamptz, expires_at timestamptz);
CREATE TABLE public.listing_page_snapshots(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text, listing_url text,
  fetched_at timestamptz);
CREATE TABLE public.auction_comments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source_url text,
  bat_comment_id integer, posted_at timestamptz, author_username text, is_seller boolean, has_question boolean,
  comment_text text, mentions text[]);

INSERT INTO public.live_auction_sources VALUES
  ('c8bb42ac-6d09-4453-bb0b-11a8689f5707','bat','{"live_pull": {"lots_per_run": 8, "cadence_minutes": {"over_48h": 1440}}}');
INSERT INTO public.external_identities(platform, handle, claimed_by_user_id) VALUES
  ('bat','our-seller', gen_random_uuid()), ('bat','stranger', NULL);

-- lot -> (seller handle, permission role, revoked, live, ends in, last dispatched ago)
CREATE TEMP TABLE lots(name text, vid uuid DEFAULT gen_random_uuid(), seller text, role text, revoked boolean,
  live boolean, ends interval, synced interval);
INSERT INTO lots(name, seller, role, revoked, live, ends, synced) VALUES
 ('seller-claimed',  'our-seller', NULL,        false, true,  '5 days',     '1 day'),
 ('consigned-fresh', 'stranger',   'consigned', false, true,  '3 days',     '3 minutes'),
 ('consigned-due',   'stranger',   'consigned', false, true,  '3 days',     '11 minutes'),
 ('stranger',        'stranger',   NULL,        false, true,  '5 days',     '1 day'),
 ('contributor',     'stranger',   'contributor', false, true, '5 days',    '1 day'),
 ('revoked',         'stranger',   'owner',     true,  true,  '5 days',     '1 day'),
 ('closing',         'our-seller', NULL,        false, true,  '5 minutes',  '1 day'),
 ('not-live',        'our-seller', NULL,        false, false, '5 days',     '1 day');
INSERT INTO public.monitored_auctions(source_id, external_auction_url, vehicle_id, is_live, auction_end_time, last_synced_at, next_poll_at, poll_interval_ms)
  SELECT 'c8bb42ac-6d09-4453-bb0b-11a8689f5707', 'https://bringatrailer.com/listing/'||name, vid, live, now()+ends,
         now()-synced, now()+interval '1 day', 86400000 FROM lots;
INSERT INTO public.vehicle_events(vehicle_id, source_platform, source_url, metadata)
  SELECT vid, 'bat', 'https://bringatrailer.com/listing/'||name,
         jsonb_build_object('seller_username', seller, 'source_read', jsonb_build_object('at', now()-synced)) FROM lots;
INSERT INTO public.vehicle_user_permissions(vehicle_id, user_id, role, is_active, revoked_at)
  SELECT vid, gen_random_uuid(), role, true, CASE WHEN revoked THEN now() END FROM lots WHERE role IS NOT NULL;

\ir ../migrations/20261202162000_bat_rep_lot_watch.sql
\ir ../migrations/20261202162000_bat_rep_lot_watch.sql

DO $$
DECLARE r jsonb; v_names text[];
BEGIN
  IF (SELECT count(*) FROM cron.job WHERE jobname='bat-rep-lot-watch' AND schedule='2-59/5 * * * *'
        AND command LIKE '%bat_rep_lot_watch_run()%') <> 1
     OR (SELECT count(*) FROM cron.job WHERE jobname='bat-rep-lot-watch-check' AND command LIKE '%bat_rep_lot_watch_check()%') <> 1 THEN
    RAISE EXCEPTION 'jobs not scheduled once';
  END IF;
  IF (SELECT scraping_config #>> '{live_pull,rep_watch,cadence_minutes}' FROM public.live_auction_sources WHERE slug='bat') <> '10'
     OR (SELECT scraping_config #>> '{live_pull,lots_per_run}' FROM public.live_auction_sources WHERE slug='bat') <> '8' THEN
    RAISE EXCEPTION 'rule row not written, or other live_pull keys lost';
  END IF;

  -- the rep'd set: claimed seller handle or an active owner/consigned permission; live and not yet ended
  SELECT array_agg(substring(listing_url from '/listing/(.*)$') ORDER BY listing_url) INTO v_names FROM public.bat_rep_live_lots();
  IF v_names IS DISTINCT FROM ARRAY['closing','consigned-due','consigned-fresh','seller-claimed'] THEN
    RAISE EXCEPTION 'rep''d set wrong: %', v_names;
  END IF;
  IF (SELECT rep_basis FROM public.bat_rep_live_lots() WHERE listing_url LIKE '%/seller-claimed') <> ARRAY['seller_identity_claimed']
     OR (SELECT rep_basis FROM public.bat_rep_live_lots() WHERE listing_url LIKE '%/consigned-due') <> ARRAY['vehicle_permission:consigned'] THEN
    RAISE EXCEPTION 'rep basis wrong';
  END IF;

  -- run: due rep'd lots outside the closing window get one read each; the fresh one and the closing one do not
  r := public.bat_rep_lot_watch_run();
  IF (r->>'dispatched')::int <> 2 OR (SELECT count(*) FROM net.calls) <> 2 THEN RAISE EXCEPTION 'dispatch count wrong: %', r; END IF;
  IF (SELECT array_agg(body->>'url' ORDER BY body->>'url') FROM net.calls)
       IS DISTINCT FROM ARRAY['https://bringatrailer.com/listing/consigned-due','https://bringatrailer.com/listing/seller-claimed']
     OR EXISTS (SELECT 1 FROM net.calls WHERE url <> 'https://fixture.invalid/functions/v1/extract-bat-core'
                  OR body->>'prefer_snapshot' <> 'false') THEN
    RAISE EXCEPTION 'wrong reads posted';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions WHERE external_auction_url LIKE '%/seller-claimed'
               AND NOT (last_synced_at = now() AND next_poll_at = now() + interval '15 minutes' AND poll_interval_ms = 600000)) THEN
    RAISE EXCEPTION 'monitor not stamped';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions WHERE external_auction_url LIKE '%/closing' AND poll_interval_ms <> 86400000) THEN
    RAISE EXCEPTION 'closing lot touched';
  END IF;
  IF (SELECT reading->>'status' FROM public.job_assay_readings WHERE jobname='bat-rep-lot-watch') <> 'passed'
     OR (SELECT (reading->>'rep_lots')::int FROM public.job_assay_readings WHERE jobname='bat-rep-lot-watch') <> 3 THEN
    RAISE EXCEPTION 'gauge wrong: %', (SELECT reading FROM public.job_assay_readings WHERE jobname='bat-rep-lot-watch');
  END IF;

  -- same transaction clock: a second run reads nothing (one fetch per lot per cadence)
  r := public.bat_rep_lot_watch_run();
  IF (r->>'dispatched')::int <> 0 OR (SELECT count(*) FROM net.calls) <> 2 THEN RAISE EXCEPTION 'second run re-read: %', r; END IF;

  -- check passes inside the grace period even with old reads
  PERFORM public.bat_rep_lot_watch_check();
END $$;

-- after the grace period, a lot with no read for stale_after_minutes fails the check
UPDATE public.live_auction_sources SET scraping_config = jsonb_set(scraping_config, '{live_pull,rep_watch,since}', to_jsonb(now() - interval '2 hours')) WHERE slug='bat';
DO $$ BEGIN
  BEGIN
    PERFORM public.bat_rep_lot_watch_check();
    RAISE EXCEPTION 'stale read not caught';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'bat-rep-lot-watch:%stale%' THEN RAISE; END IF;
  END;
END $$;
UPDATE public.vehicle_events SET metadata = jsonb_set(metadata, '{source_read,at}', to_jsonb(now())) WHERE source_url NOT LIKE '%/closing';
DO $$ BEGIN PERFORM public.bat_rep_lot_watch_check(); END $$;

-- a second fetcher (8 snapshots in the hour) fails the budget
INSERT INTO public.listing_page_snapshots(platform, listing_url, fetched_at)
  SELECT 'bat', 'https://bringatrailer.com/listing/consigned-fresh/', now() - make_interval(mins => g*5) FROM generate_series(1,8) g;
DO $$ BEGIN
  BEGIN
    PERFORM public.bat_rep_lot_watch_check();
    RAISE EXCEPTION 'fetch budget overrun not caught';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'bat-rep-lot-watch:%' OR SQLERRM LIKE '%not caught%' THEN RAISE; END IF;
  END;
  IF (public.bat_rep_lot_watch_reading()->>'over_budget')::int <> 1 THEN RAISE EXCEPTION 'over_budget count wrong'; END IF;
END $$;

-- questions: unanswered until a later seller comment replies to the asker
INSERT INTO public.auction_comments(vehicle_id, source_url, bat_comment_id, posted_at, author_username, is_seller, has_question, comment_text, mentions)
SELECT l.vid, 'https://bringatrailer.com/listing/seller-claimed/', c.id, now() - c.ago, c.author, c.seller, c.q, c.txt, c.mentions
FROM lots l, (VALUES
  (1, interval '5 hours', 'asker1',     false, true,  'Gear ratio?',                      NULL::text[]),
  (2, interval '4 hours', 'asker2',     false, true,  'Were the quarters replaced?',      NULL),
  (3, interval '3 hours', 'our-seller', true,  false, '@asker1 3.42 posi',                ARRAY['asker1']),
  (4, interval '2 hours', 'our-seller', true,  true,  'Anyone want a video?',             NULL),
  (5, interval '1 hour',  'asker3',     false, true,  'Any rust?',                        NULL),
  (6, interval '6 hours', 'our-seller', false, false, 'replied before the question @asker3', NULL),
  (7, interval '30 minutes', 'bidder',  false, false, 'USD $30,000 bid placed by bidder', NULL)
) AS c(id, ago, author, seller, q, txt, mentions)
WHERE l.name = 'seller-claimed';
DO $$
DECLARE v jsonb;
BEGIN
  SELECT jsonb_object_agg(author_username, jsonb_build_object('unanswered', unanswered, 'by', answer_bat_comment_id)) INTO v
  FROM public.v_bat_rep_lot_questions;
  IF v IS DISTINCT FROM '{"asker1": {"unanswered": false, "by": 3}, "asker2": {"unanswered": true, "by": null},
                          "asker3": {"unanswered": true, "by": null}}'::jsonb THEN
    RAISE EXCEPTION 'questions view wrong: %', v;
  END IF;
END $$;

-- no grants to anon or authenticated
DO $$ BEGIN
  IF has_function_privilege('anon', 'public.bat_rep_lot_watch_run()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.bat_rep_live_lots()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.bat_rep_lot_watch_reading()', 'EXECUTE')
     OR has_table_privilege('anon', 'public.v_bat_rep_lot_questions', 'SELECT')
     OR has_table_privilege('authenticated', 'public.v_bat_rep_lot_questions', 'SELECT') THEN
    RAISE EXCEPTION 'exposed to anon or authenticated';
  END IF;
END $$;

\echo 'test_bat_rep_lot_watch: ok'
