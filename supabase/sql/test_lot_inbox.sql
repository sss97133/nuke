-- Contract for 20261202201500_lot_inbox.sql (empty disposable PG17; dependencies stubbed, fixtures synthetic).
-- A bidder comment on a rep'd lot lands as one inbox row with its kind, clock and topics; a later seller comment closes
-- only the item it addresses; a draft cites only evidence-bundle refs, carries no amount, and raises owner questions;
-- an owner answer goes through record_owner_testimony_v1 and makes the draft due again; the alert digest respects the
-- waking-hours rule row and records what it sent; nothing is readable by anon or authenticated.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.role', true),'') $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job(jobname,schedule,command) VALUES($1,$2,$3) RETURNING jobid $$;
CREATE SCHEMA net; CREATE TABLE net._http_response (id bigint, status_code int, content text, error_msg text);
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): auction_comments.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): receipts.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): receipt_items.receipt_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): work_orders.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_claim_verdicts.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_code_readings.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_images.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_events.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_user_permissions.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): receipt_line_edges.receipt_item_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): fixture_rep_lots.vehicle_id: scratch fixture standing in for bat_rep_live_lots(), not a deployed table
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, owner_id uuid, user_id uuid, year int, make text, model text);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, vehicle_id uuid, source text, outcome text, auction_end_date timestamptz, source_url text);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid, vehicle_id uuid, bat_comment_id int,
  author_username text, comment_text text, posted_at timestamptz DEFAULT now(), source_url text, is_seller boolean DEFAULT false,
  comment_type text, bid_amount numeric, mentions text[], has_media boolean, media_urls text[]);
CREATE TABLE public.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, vendor_name text, receipt_date date, transaction_date date, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.receipt_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), receipt_id uuid, line_number int, description text, part_number text);
CREATE TABLE public.receipt_line_edges (receipt_item_id uuid, classifier text, system_key text);
CREATE TABLE public.work_orders (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid);
CREATE TABLE public.work_order_line_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), work_order_id uuid, line_number int, task_description text);
CREATE TABLE public.vehicle_claim_verdicts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, claim_key text, component text, verdict text, note text, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_code_readings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, kind text, code text, state text, origin_table text, origin_id uuid, confidence numeric);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source text, position int, is_superseded boolean);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source_platform text, source_url text, metadata jsonb);
CREATE TABLE public.external_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text, handle text, user_id uuid, claimed_by_user_id uuid);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid, user_id uuid, role text, is_active boolean, revoked_at timestamptz);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer,
  attempted_at timestamptz, attempt_error text, refresh_every interval, fresh_for interval);
CREATE TABLE public.fixture_rep_lots (vehicle_id uuid, listing_url text, seller_handle text, auction_end_time timestamptz);
CREATE FUNCTION public.bat_rep_live_lots()
RETURNS TABLE(monitor_id uuid, vehicle_id uuid, listing_url text, auction_end_time timestamptz, last_synced_at timestamptz, seller_handle text, rep_basis text[])
LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, f.vehicle_id, f.listing_url, f.auction_end_time, NULL::timestamptz, f.seller_handle, ARRAY[]::text[] FROM public.fixture_rep_lots f $$;

\ir ../migrations/20261202050000_lot_comment_answers.sql
\ir ../migrations/20261202201500_lot_inbox.sql
\ir ../migrations/20261202204000_lot_inbox_media_reply_topics.sql
\ir ../migrations/20261202211000_lot_inbox_postable_drafts.sql

-- 1. Classifier: the kinds the bare "?" test misses ----------------------------------------------------------------------
DO $$
DECLARE r record; k jsonb;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('Please advise if the rear quarters were replaced.', 'question'),
    ('Concerned with fitment of fenders and door gaps. Can you please explain what repairs were done', 'question'),
    ('aftermarket front fenders and spoilers im assuming why there is such poor panel alignment, nice car other than all the issues.', 'objection'),
    ('how about some videos? walk around, going thru the gears', 'request'),
    ('only way your gonna get top dollar is to answer questions and post a couple videos.', 'request'),
    ('Only concern is there is only 11 miles on the build and still needs to be shaken down.', 'objection'),
    ('I''d remove the badge from the hood but otherwise a perfect build.', 'objection'),
    ('This should get interesting since a real restored one in the same color is now live on BAT with two days to go.', 'competitor_mention'),
    ('Any documentation available?', 'question'),
    ('Great job on the transformation to the final product.', NULL),
    ('What an absolutely wonderful build, I love everything about it', NULL)) t(txt, want)
  LOOP
    k := public.classify_lot_comment_v1(r.txt, 'observation', false);
    IF k->>'kind' IS DISTINCT FROM r.want THEN RAISE EXCEPTION 'kind for "%": want %, got %', r.txt, r.want, k; END IF;
  END LOOP;
  IF public.classify_lot_comment_v1('USD $5,000 bid placed by x', 'bid', true)->>'kind' <> 'bid' THEN RAISE EXCEPTION 'bid'; END IF;
  IF (public.classify_lot_comment_v1('how about some videos?', 'question', false)->'kinds') <> '["request","question"]'::jsonb THEN RAISE EXCEPTION 'kinds order'; END IF;
END $$;

-- 2. Fixture lot: seller "seller1", owner user aa ----------------------------------------------------------------------
INSERT INTO public.vehicles VALUES ('10000000-0000-0000-0000-000000000001', NULL, '00000000-0000-0000-0000-0000000000aa', 1973, 'Pontiac', 'Firebird');
INSERT INTO public.auction_events VALUES ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'bat', 'live', now() + interval '5 days', 'https://example.test/lot');
INSERT INTO public.fixture_rep_lots VALUES ('10000000-0000-0000-0000-000000000001', 'https://example.test/lot', 'seller1', now() + interval '5 days');
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, metadata) VALUES
  ('10000000-0000-0000-0000-000000000001', 'bat', 'https://example.test/lot', '{"seller_username":"seller1"}');
INSERT INTO public.external_identities (platform, handle, claimed_by_user_id) VALUES ('bat', 'seller1', '00000000-0000-0000-0000-0000000000aa');
INSERT INTO public.receipts (id, vehicle_id, vendor_name, receipt_date) VALUES
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'Parts House', '2024-09-04');
INSERT INTO public.receipt_items (id, receipt_id, line_number, description) VALUES
  ('31000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000001', 1, 'Outer tail panel $412.00'),
  ('31000000-0000-0000-0000-000000000002', '30000000-0000-0000-0000-000000000001', 2, 'Black lower door panel kit');
INSERT INTO public.receipt_line_edges VALUES ('31000000-0000-0000-0000-000000000001', 'system', 'body'),
  ('31000000-0000-0000-0000-000000000002', 'system', 'interior');
INSERT INTO public.vehicle_images (id, vehicle_id, source, position) VALUES
  ('40000000-0000-0000-0000-000000000470', '10000000-0000-0000-0000-000000000001', 'bat_import', 469),
  ('40000000-0000-0000-0000-000000000471', '10000000-0000-0000-0000-000000000001', 'bat_import', 470);

INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, bid_amount, is_seller) VALUES
  ('50000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 1, 'alice',
   'Please advise if the rear quarters were replaced. Pictures 470 and 471 worry me.', now() - interval '5 hours', 'https://example.test/lot', 'observation', NULL, false),
  ('50000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 2, 'alice',
   'were all of the interior panels dyed from white to black?', now() - interval '4 hours', 'https://example.test/lot/', 'question', NULL, false),
  ('50000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 3, 'bob',
   'I''d remove the badge from the hood.', now() - interval '4 hours', 'https://example.test/lot', 'observation', NULL, false),
  ('50000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 4, 'carol',
   'USD $9,000 bid placed by carol', now() - interval '3 hours', 'https://example.test/lot', 'bid', 9000, false),
  ('50000000-0000-0000-0000-000000000005', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 5, 'dave',
   'Is the original motor still available? Jk jk.', now() - interval '3 hours', 'https://example.test/lot', 'question', NULL, false),
  ('50000000-0000-0000-0000-000000000006', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 6, 'erin',
   'Beautiful car, good luck.', now() - interval '3 hours', 'https://example.test/lot', 'observation', NULL, false),
  ('50000000-0000-0000-0000-000000000007', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 7, 'gus',
   '@erin can you explain why you think so?', now() - interval '3 hours', 'https://example.test/lot', 'question', NULL, false),
  ('50000000-0000-0000-0000-000000000008', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 8, 'hal',
   '@Seller1 can you post a cold start video?', now() - interval '6 hours', 'https://example.test/lot', 'question', NULL, false),
  ('50000000-0000-0000-0000-000000000009', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 9, 'hal',
   'thanks!', now() - interval '20 minutes', 'https://example.test/lot', 'observation', NULL, false);

DO $$ DECLARE r jsonb; BEGIN
  r := public.lot_inbox_sync_v1();
  IF (r->>'new_items')::int <> 6 THEN RAISE EXCEPTION 'want 6 new items: %', r; END IF;
  IF EXISTS (SELECT 1 FROM public.lot_inbox WHERE bat_comment_id = 7) THEN RAISE EXCEPTION 'bidder-to-bidder admitted'; END IF;
  IF (SELECT kind FROM public.lot_inbox WHERE bat_comment_id = 8) <> 'request' THEN RAISE EXCEPTION '@seller request'; END IF;
  IF (SELECT status FROM public.lot_inbox WHERE bat_comment_id = 4) <> 'info' THEN RAISE EXCEPTION 'bid not info'; END IF;
  IF (SELECT status FROM public.lot_inbox WHERE bat_comment_id = 5) <> 'suppressed' THEN RAISE EXCEPTION 'joke not suppressed'; END IF;
  IF (SELECT count(*) FROM public.lot_inbox WHERE status = 'open') <> 4 THEN RAISE EXCEPTION 'want 4 open'; END IF;
  IF (SELECT sla_due_at - opened_at FROM public.lot_inbox WHERE bat_comment_id = 1) <> interval '2 hours' THEN RAISE EXCEPTION 'sla'; END IF;
  IF (public.lot_inbox_sync_v1()->>'new_items')::int <> 0 THEN RAISE EXCEPTION 'sync not idempotent'; END IF;
END $$;

-- 3. Seller replies: one to alice about the interior, one to bob ---------------------------------------------------------
INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, is_seller) VALUES
  ('50000000-0000-0000-0000-000000000011', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 11, 'seller1 (The Seller)',
   '@alice the interior door panels are new in black, not dyed.', now() - interval '1 hour', 'https://example.test/lot', 'seller_response', true),
  ('50000000-0000-0000-0000-000000000012', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 12, 'seller1',
   '@bob easy to do, it is a decal.', now() - interval '50 minutes', 'https://example.test/lot', 'seller_response', false),
  ('50000000-0000-0000-0000-000000000013', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 13, 'seller1',
   '@hal shooting it today.', now() - interval '40 minutes', 'https://example.test/lot', 'seller_response', false),
  ('50000000-0000-0000-0000-000000000014', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 14, 'seller1',
   '@hal here it is.', now() - interval '30 minutes', 'https://example.test/lot', 'seller_response', false);
UPDATE public.auction_comments SET has_media = true WHERE bat_comment_id = 14;
DO $$ DECLARE r jsonb; BEGIN
  r := public.lot_inbox_sync_v1();
  IF (r->>'closed_items')::int <> 3 THEN RAISE EXCEPTION 'want 3 closed: %', r; END IF;
  IF (SELECT close_reason FROM public.lot_inbox WHERE bat_comment_id = 8) <> 'seller_reply_sole_item'
     OR (SELECT answered_by_comment_id FROM public.lot_inbox WHERE bat_comment_id = 8) <> '50000000-0000-0000-0000-000000000014'
    THEN RAISE EXCEPTION 'a media request closed on a promise, or not on the media reply'; END IF;
  IF (SELECT close_reason FROM public.lot_inbox WHERE bat_comment_id = 2) <> 'seller_reply_topic' THEN RAISE EXCEPTION 'interior close'; END IF;
  IF (SELECT status FROM public.lot_inbox WHERE bat_comment_id = 1) <> 'open' THEN RAISE EXCEPTION 'a mention closed a second item'; END IF;
  IF (SELECT close_reason FROM public.lot_inbox WHERE bat_comment_id = 3) <> 'seller_reply_sole_item' THEN RAISE EXCEPTION 'bob close'; END IF;
  IF (SELECT closed_at FROM public.lot_inbox WHERE bat_comment_id = 3) <> (SELECT posted_at FROM public.auction_comments WHERE bat_comment_id = 12) THEN RAISE EXCEPTION 'closed_at clock'; END IF;
END $$;

-- 4. Evidence and drafts ------------------------------------------------------------------------------------------------
DO $$ DECLARE v_id uuid; ev jsonb; due jsonb; BEGIN
  SELECT id INTO v_id FROM public.lot_inbox WHERE bat_comment_id = 1;
  ev := public.lot_inbox_evidence_v1(v_id);
  IF NOT ev->'items' @> '[{"ref":"receipt_item:31000000-0000-0000-0000-000000000001"}]' THEN RAISE EXCEPTION 'body line missing %', ev; END IF;
  IF ev->'items' @> '[{"ref":"receipt_item:31000000-0000-0000-0000-000000000002"}]' THEN RAISE EXCEPTION 'interior line under body %', ev; END IF;
  IF ev::text ~ '\$\s*[0-9]' THEN RAISE EXCEPTION 'amount in bundle %', ev; END IF;
  IF NOT ev->'items' @> '[{"ref":"image:40000000-0000-0000-0000-000000000470","gallery_number":470}]' THEN RAISE EXCEPTION 'gallery ref %', ev; END IF;
  due := public.lot_inbox_drafts_due_v1(10);
  IF jsonb_array_length(due->'items') <> 1 OR (due->'items'->0->>'inbox_id')::uuid <> v_id THEN RAISE EXCEPTION 'due %', due; END IF;

  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', 'text', ARRAY['receipt_item:99999999-0000-0000-0000-000000000000'], '[]', 'm', 't');
    RAISE EXCEPTION 'invented citation accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, 'stale', 'text', ARRAY[]::text[], '[]', 'm', 't');
    RAISE EXCEPTION 'stale hash accepted'; EXCEPTION WHEN serialization_failure THEN NULL; END;
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice bid is at $9,000', ARRAY[]::text[], '[]', 'm', 't');
    RAISE EXCEPTION 'amount accepted'; EXCEPTION WHEN check_violation THEN NULL; END;

  -- not postable: over 280 characters, a placeholder, two facts to confirm, a slot without its unknown
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice ' || repeat('quarters ', 32), ARRAY[]::text[], '[]', 'm', 't');
    RAISE EXCEPTION 'long draft accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice The quarters are ⟨owner: quarters⟩.', ARRAY[]::text[], '[]', 'm', 't');
    RAISE EXCEPTION 'placeholder accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice Quarters are original. [confirm: quarters original]',
      ARRAY[]::text[], '[{"topic":"body_paint","question":"a?"},{"topic":"interior","question":"b?"}]', 'm', 't');
    RAISE EXCEPTION 'two unknowns accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
  BEGIN PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice Quarters are original. [confirm: quarters original]', ARRAY[]::text[], '[]', 'm', 't');
    RAISE EXCEPTION 'slot without unknown accepted'; EXCEPTION WHEN check_violation THEN NULL; END;

  PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash',
    '@alice Photo 470 shows both quarters in bare metal during the build, and the outer tail panel was bought new. [confirm: quarters repaired, not replaced]',
    ARRAY['image:40000000-0000-0000-0000-000000000470', 'receipt_item:31000000-0000-0000-0000-000000000001'],
    '[{"topic":"body_paint","question":"Rear quarters: original and repaired, or replaced?"}]', 'fixture-model', 'test');
  IF (SELECT cited_receipt_ids FROM public.lot_inbox_draft WHERE inbox_id = v_id AND status = 'current') <> ARRAY['30000000-0000-0000-0000-000000000001'::uuid] THEN RAISE EXCEPTION 'receipt ids'; END IF;
  IF (SELECT count(*) FROM public.owner_questions WHERE status = 'open') <> 1 THEN RAISE EXCEPTION 'owner question'; END IF;
  IF jsonb_array_length(public.lot_inbox_drafts_due_v1(10)->'items') <> 0 THEN RAISE EXCEPTION 'drafted item still due'; END IF;
  -- a second draft with the same topic in other words: still one open question for the topic, linked once
  PERFORM public.lot_inbox_draft_record_v1(v_id, ev->>'hash', '@alice Second try. [confirm: quarters repaired]', ARRAY[]::text[],
    '[{"topic":"body_paint","question":"Were the quarters replaced or repaired?"}]', 'fixture-model', 'test');
  IF (SELECT count(*) FROM public.owner_questions) <> 1 OR (SELECT count(*) FROM public.lot_inbox_draft WHERE inbox_id = v_id) <> 2
     OR (SELECT count(*) FROM public.lot_inbox_draft WHERE inbox_id = v_id AND status = 'current') <> 1 THEN RAISE EXCEPTION 'dedupe / supersede'; END IF;
END $$;

-- 5. Owner answer: a stranger is refused; the owner's answer lands as testimony and the item is due again --------------
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000bb', false), set_config('request.jwt.claim.role', 'authenticated', false);
SET ROLE authenticated;
DO $$ BEGIN
  BEGIN PERFORM public.lot_inbox_drafts_due_v1(10); RAISE EXCEPTION 'authenticated read drafts'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM count(*) FROM public.lot_inbox; RAISE EXCEPTION 'authenticated read inbox'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.owner_question_answer_v1((SELECT '00000000-0000-0000-0000-000000000000'::uuid), 'x');
    RAISE EXCEPTION 'unknown question accepted'; EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
RESET ROLE;
DO $$ DECLARE q uuid := (SELECT id FROM public.owner_questions LIMIT 1); BEGIN
  PERFORM set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000bb', false);
  BEGIN PERFORM public.owner_question_answer_v1(q, 'Quarters are original.'); RAISE EXCEPTION 'stranger answered';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', false);
  PERFORM public.owner_question_answer_v1(q, 'Both quarters are original, repaired at the arches.');
  PERFORM set_config('request.jwt.claim.sub', '', false), set_config('request.jwt.claim.role', '', false);
  IF (SELECT status FROM public.owner_questions WHERE id = q) <> 'answered' THEN RAISE EXCEPTION 'not answered'; END IF;
  IF (SELECT d.status FROM public.lot_inbox_draft d JOIN public.lot_inbox i ON i.id = d.inbox_id WHERE i.bat_comment_id = 1 AND d.status <> 'superseded') <> 'stale' THEN RAISE EXCEPTION 'draft not stale'; END IF;
  IF (public.lot_inbox_drafts_due_v1(10)->'items'->0->>'redraft_reason') <> 'owner_answered' THEN RAISE EXCEPTION 'redraft not due %', public.lot_inbox_drafts_due_v1(10); END IF;
  IF NOT (public.lot_inbox_drafts_due_v1(10)->'items'->0->'evidence'->'items') @> '[{"kind":"owner_testimony"}]' THEN RAISE EXCEPTION 'testimony not in bundle'; END IF;
END $$;

-- 6. Alert digest ------------------------------------------------------------------------------------------------------
UPDATE public.lot_inbox_alert_policy SET timezone = 'UTC', wake_start = '00:00', wake_end = '23:59:59';
DO $$ DECLARE d jsonb; BEGIN
  d := public.lot_inbox_alert_due_v1();
  IF NOT (d->>'send')::boolean OR (d->>'recipient_user_id')::uuid <> '00000000-0000-0000-0000-0000000000aa' THEN RAISE EXCEPTION 'digest %', d; END IF;
  IF jsonb_array_length(d->'items') <> 1 OR d->'items'->0->>'reason' <> 'open_over_sla' THEN RAISE EXCEPTION 'digest items %', d; END IF;
  IF d::text ~ '\$\s*[0-9]' THEN RAISE EXCEPTION 'amount in digest'; END IF;
  PERFORM public.lot_inbox_alert_record_v1(ARRAY(SELECT (e->>'inbox_id')::uuid FROM jsonb_array_elements(d->'items') e), d->'items', 'email', 'held');
  IF EXISTS (SELECT 1 FROM public.lot_inbox WHERE alerted_at IS NOT NULL) THEN RAISE EXCEPTION 'held digest stamped items'; END IF;
  IF public.lot_inbox_alert_due_v1()->>'reason' <> 'min_gap' THEN RAISE EXCEPTION 'gap'; END IF;
  UPDATE public.lot_inbox_alerts SET created_at = now() - interval '2 hours';
  d := public.lot_inbox_alert_due_v1();
  IF NOT (d->>'send')::boolean THEN RAISE EXCEPTION 'held item not retried %', d; END IF;
  PERFORM public.lot_inbox_alert_record_v1(ARRAY(SELECT (e->>'inbox_id')::uuid FROM jsonb_array_elements(d->'items') e), d->'items', 'email', 'sent');
  IF public.lot_inbox_alert_due_v1()->>'reason' <> 'min_gap' THEN RAISE EXCEPTION 'gap after sent'; END IF;
  UPDATE public.lot_inbox_alerts SET created_at = now() - interval '2 hours';
  IF public.lot_inbox_alert_due_v1()->>'reason' <> 'nothing_due' THEN RAISE EXCEPTION 'realerted inside 4 h: %', public.lot_inbox_alert_due_v1(); END IF;
  -- final window: the lot ends in 10 h, a new bid lands -> due
  UPDATE public.fixture_rep_lots SET auction_end_time = now() + interval '10 hours';
  INSERT INTO public.auction_comments (auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, bid_amount)
  VALUES ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 20, 'frank', 'USD $10,000 bid placed by frank', now(), 'https://example.test/lot', 'bid', 10000);
  PERFORM public.lot_inbox_sync_v1();
  d := public.lot_inbox_alert_due_v1();
  IF NOT d->'items' @> '[{"reason":"new_in_final_window","kind":"bid","comment":"new bid"}]' THEN RAISE EXCEPTION 'final window %', d; END IF;
  UPDATE public.lot_inbox_alert_policy SET wake_start = (now() AT TIME ZONE 'UTC')::time + interval '1 minute', wake_end = (now() AT TIME ZONE 'UTC')::time + interval '2 minutes';
  IF public.lot_inbox_alert_due_v1()->>'reason' <> 'outside_waking_hours' THEN RAISE EXCEPTION 'waking hours'; END IF;
END $$;

DO $$ BEGIN
  IF has_table_privilege('anon', 'public.lot_inbox', 'SELECT') OR has_table_privilege('anon', 'public.lot_inbox_draft', 'SELECT')
     OR has_table_privilege('anon', 'public.owner_questions', 'SELECT') OR has_table_privilege('authenticated', 'public.v_owner_questions_open', 'SELECT')
     OR has_function_privilege('anon', 'public.lot_inbox_sync_v1()', 'EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname IN ('lot-inbox-sync','lot-inbox-alert')) <> 2 THEN RAISE EXCEPTION 'jobs'; END IF;
  RAISE NOTICE 'lot_inbox contract OK';
END $$;
-- 8b. A bare "@handle" reply carrying a video closes the author's media request, not her objection (BaT 23467246);
--     a no-media promise first closes nothing, and the media request still counts as one of her open items.
INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, is_seller) VALUES
  ('50000000-0000-0000-0000-000000000021', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 21, 'ivy',
   'aftermarket front fenders and spoilers im assuming why there is such poor panel alignment, nice car other than all the issues.', now() - interval '2 hours', 'https://example.test/lot', 'observation', false),
  ('50000000-0000-0000-0000-000000000022', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 22, 'ivy',
   'how about some videos? walk around, going thru the gears', now() - interval '2 hours', 'https://example.test/lot', 'question', false),
  ('50000000-0000-0000-0000-000000000023', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 23, 'seller1',
   '@ivy will post a video tonight', now() - interval '90 minutes', 'https://example.test/lot', 'seller_response', true),
  ('50000000-0000-0000-0000-000000000024', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 24, 'seller1',
   '@ivy', now() - interval '10 minutes', 'https://example.test/lot', 'seller_response', true);
UPDATE public.auction_comments SET has_media = true, media_urls = ARRAY['https://www.youtube.com/embed/x'] WHERE bat_comment_id = 24;
DO $$ DECLARE r jsonb; BEGIN
  r := public.lot_inbox_sync_v1();
  IF (r->>'new_items')::int <> 2 OR (r->>'closed_items')::int <> 1 THEN RAISE EXCEPTION 'want 2 new, 1 closed: %', r; END IF;
  IF (SELECT kind FROM public.lot_inbox WHERE bat_comment_id = 22) <> 'request' THEN RAISE EXCEPTION 'ivy video request kind'; END IF;
  IF (SELECT close_reason FROM public.lot_inbox WHERE bat_comment_id = 22) IS DISTINCT FROM 'seller_reply_topic'
     OR (SELECT answered_by_comment_id FROM public.lot_inbox WHERE bat_comment_id = 22) <> '50000000-0000-0000-0000-000000000024'
    THEN RAISE EXCEPTION 'media reply did not close the video request by topic'; END IF;
  IF (SELECT status FROM public.lot_inbox WHERE bat_comment_id = 21) <> 'open' THEN RAISE EXCEPTION 'a promise or a video closed the objection'; END IF;
  IF (SELECT status FROM public.lot_inbox WHERE bat_comment_id = 1) <> 'open' THEN RAISE EXCEPTION 'a spent reply closed alice''s remaining item on a later run'; END IF;
  IF (public.lot_inbox_sync_v1()->>'closed_items')::int <> 0 THEN RAISE EXCEPTION 'third run closed more'; END IF;
END $$;

-- 8c. Owner questions: duplicates fold to one open row per vehicle and topic; a question whose items all closed is moot;
--     a folded or moot question cannot be answered; the digest channel is text.
DO $$ BEGIN IF (SELECT channel FROM public.lot_inbox_alert_policy) <> 'sms' THEN RAISE EXCEPTION 'digest channel'; END IF; END $$;
-- the state before 20261202211000: two open drivetrain questions (as the per-wording key allowed)
DROP INDEX public.owner_questions_one_open_per_topic;
INSERT INTO public.owner_questions (id, vehicle_id, listing_url, topic, question, question_key, asked_at) VALUES
  ('60000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'https://example.test/lot', 'drivetrain', 'What is the rear axle ratio?', 'k1', now() - interval '3 hours'),
  ('60000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 'https://example.test/lot', 'drivetrain', 'Which transmission is in it?', 'k2', now() - interval '2 hours');
INSERT INTO public.owner_question_items (question_id, inbox_id)
SELECT '60000000-0000-0000-0000-000000000001'::uuid, id FROM public.lot_inbox WHERE bat_comment_id = 1
UNION ALL SELECT '60000000-0000-0000-0000-000000000002'::uuid, id FROM public.lot_inbox WHERE bat_comment_id IN (1, 21);
\ir ../migrations/20261202211000_lot_inbox_postable_drafts.sql
DO $$ DECLARE v21 uuid := (SELECT id FROM public.lot_inbox WHERE bat_comment_id = 21); ev jsonb; mq uuid; BEGIN
  -- the later question raised by more open items survives; the other points at it and its link is copied
  IF (SELECT status FROM public.owner_questions WHERE id = '60000000-0000-0000-0000-000000000002') <> 'open'
     OR (SELECT superseded_by FROM public.owner_questions WHERE id = '60000000-0000-0000-0000-000000000001') <> '60000000-0000-0000-0000-000000000002'
     OR (SELECT close_reason FROM public.owner_questions WHERE id = '60000000-0000-0000-0000-000000000001') <> 'folded_by_topic'
    THEN RAISE EXCEPTION 'fold'; END IF;
  IF (SELECT count(*) FROM public.owner_questions WHERE status = 'open' AND topic = 'drivetrain') <> 1 THEN RAISE EXCEPTION 'one open per topic'; END IF;
  BEGIN INSERT INTO public.owner_questions (vehicle_id, listing_url, topic, question, question_key)
        VALUES ('10000000-0000-0000-0000-000000000001', 'https://example.test/lot', 'drivetrain', 'Another drivetrain ask?', 'k3');
    RAISE EXCEPTION 'second open drivetrain question accepted'; EXCEPTION WHEN unique_violation THEN NULL; END;
  BEGIN PERFORM public.owner_question_answer_v1('60000000-0000-0000-0000-000000000001', 'Ratio is stock.');
    RAISE EXCEPTION 'folded question answered'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- ivy's objection raises an interior question; the seller answers ivy, the item closes, the question goes moot
  ev := public.lot_inbox_evidence_v1(v21);
  PERFORM public.lot_inbox_draft_record_v1(v21, ev->>'hash', '@ivy The fenders are reproduction parts. [confirm: interior panels dyed]',
    ARRAY[]::text[], '[{"topic":"interior","question":"Were the interior panels dyed?"}]', 'fixture-model', 'test');
  SELECT id INTO mq FROM public.owner_questions WHERE status = 'open' AND topic = 'interior';
  INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, is_seller)
  VALUES ('50000000-0000-0000-0000-000000000025', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 25, 'seller1',
          '@ivy the fenders are reproduction steel, aligned at the body shop.', now(), 'https://example.test/lot', 'seller_response', true);
  PERFORM public.lot_inbox_sync_v1();
  IF (SELECT status FROM public.lot_inbox WHERE id = v21) <> 'answered' THEN RAISE EXCEPTION 'ivy objection not closed'; END IF;
  IF (SELECT status || '/' || close_reason FROM public.owner_questions WHERE id = mq) <> 'moot/items_closed' THEN RAISE EXCEPTION 'not moot'; END IF;
  IF (SELECT status FROM public.owner_questions WHERE id = '60000000-0000-0000-0000-000000000002') <> 'open' THEN RAISE EXCEPTION 'survivor with an open item went moot'; END IF;
  BEGIN PERFORM public.owner_question_answer_v1(mq, 'x');
    RAISE EXCEPTION 'moot question answered'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  RAISE NOTICE 'lot_inbox owner questions OK';
END $$;

\ir ../migrations/20261202201500_lot_inbox.sql
\ir ../migrations/20261202204000_lot_inbox_media_reply_topics.sql
\ir ../migrations/20261202211000_lot_inbox_postable_drafts.sql
DO $$ BEGIN IF (SELECT count(*) FROM cron.job) <> 3 THEN RAISE EXCEPTION 're-apply changed jobs'; END IF; RAISE NOTICE 'lot_inbox re-apply OK'; END $$;

-- 20261203042700: an identity-tag doubt opens an objection item, and every open item shows in the rep's app -------------
CREATE TABLE public.user_notifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, type text NOT NULL,
  title text NOT NULL, message text NOT NULL, metadata jsonb DEFAULT '{}'::jsonb, is_read boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(), notification_type text, vehicle_id uuid, action_url text, read_at timestamptz);
\ir ../migrations/20261203042700_lot_inbox_identity_rule_and_notifications.sql
DO $$
DECLARE k jsonb; v uuid; n public.user_notifications; ev jsonb; c0 int;
BEGIN
  -- BaT comment 23473691, verbatim: no "?", no concern word; it classified kind null / topics [] before this rule
  k := public.classify_lot_comment_v1('Just weird to see a trim tag held in with rivets when screws were being used at that point in time.  I think someone will get a good car if bid is high enough.', 'comment', false);
  IF k->>'kind' IS DISTINCT FROM 'objection' OR NOT (k->'topics') ? 'provenance' OR NOT (k->'rules') ? 'o_identity_altered' THEN
    RAISE EXCEPTION 'identity doubt: %', k; END IF;
  IF public.classify_lot_comment_v1('Is the VIN plate attached with pop rivets?', 'comment', false)->'kinds' <> '["question","objection"]'::jsonb THEN
    RAISE EXCEPTION 'vin plate rivets: %', public.classify_lot_comment_v1('Is the VIN plate attached with pop rivets?', 'comment', false); END IF;
  FOR k IN SELECT public.classify_lot_comment_v1(t, 'comment', false) FROM unnest(ARRAY[
      'Love the trim tag decode, great color combo.',
      'What an absolutely wonderful build, screws and all.',
      'The build sheet is a great find.']) t LOOP
    IF k->>'kind' IS NOT NULL THEN RAISE EXCEPTION 'false objection: %', k; END IF;
  END LOOP;

  -- lands as an open item with one unread notification for the rep (user aa), opening the vehicle
  SELECT count(*) INTO c0 FROM public.user_notifications WHERE type = 'lot_inbox';
  INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, is_seller)
  VALUES ('50000000-0000-0000-0000-000000000031', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 31, 'HeldForRansom',
          'Just weird to see a trim tag held in with rivets when screws were being used at that point in time.', now() - interval '10 minutes',
          'https://example.test/lot/', 'comment', false);
  PERFORM public.lot_inbox_sync_v1();
  SELECT id INTO v FROM public.lot_inbox WHERE bat_comment_id = 31 AND status = 'open' AND kind = 'objection';
  IF v IS NULL THEN RAISE EXCEPTION 'no open objection item for comment 31'; END IF;
  SELECT * INTO n FROM public.user_notifications WHERE type = 'lot_inbox' AND metadata->>'lot_inbox_id' = v::text;
  IF n.id IS NULL OR n.user_id <> '00000000-0000-0000-0000-0000000000aa' OR n.is_read
     OR n.action_url <> '/vehicle/10000000-0000-0000-0000-000000000001' OR n.vehicle_id <> '10000000-0000-0000-0000-000000000001'
     OR n.metadata->>'bat_comment_url' <> 'https://example.test/lot/#comment-31' OR n.title <> 'BaT objection from @HeldForRansom'
     OR n.message NOT LIKE '"Just weird to see a trim tag%' OR n.message NOT LIKE '%Draft: being written%' THEN
    RAISE EXCEPTION 'open notification: %', row_to_json(n); END IF;

  -- a draft rewrites the same row and marks it unread again
  UPDATE public.user_notifications SET is_read = true, read_at = now() WHERE id = n.id;
  ev := public.lot_inbox_evidence_v1(v);
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(ev->'items') e WHERE e->>'ref' = 'receipt_item:31000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'provenance bundle lacks the sheetmetal line: %', ev; END IF;
  PERFORM public.lot_inbox_draft_record_v1(v, ev->>'hash', '@HeldForRansom Good eye, the tag moved to a new cowl panel.',
    ARRAY['receipt_item:31000000-0000-0000-0000-000000000001'], '[]', 'fixture-model', 'test');
  SELECT * INTO n FROM public.user_notifications WHERE id = n.id;
  IF n.is_read OR n.message NOT LIKE '%Draft: @HeldForRansom Good eye%' OR n.metadata->>'draft_text' IS NULL
     OR (SELECT count(*) FROM public.user_notifications WHERE type = 'lot_inbox' AND metadata->>'lot_inbox_id' = v::text) <> 1 THEN
    RAISE EXCEPTION 'draft notification: %', row_to_json(n); END IF;

  -- the seller's reply closes the item and marks the notification read
  INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, bat_comment_id, author_username, comment_text, posted_at, source_url, comment_type, is_seller)
  VALUES ('50000000-0000-0000-0000-000000000032', '20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 32, 'seller1',
          '@HeldForRansom good eye, the tag moved to the new cowl panel.', now(), 'https://example.test/lot', 'seller_response', true);
  PERFORM public.lot_inbox_sync_v1();
  SELECT * INTO n FROM public.user_notifications WHERE id = n.id;
  IF (SELECT status FROM public.lot_inbox WHERE id = v) <> 'answered' OR NOT n.is_read OR n.metadata->>'status' <> 'answered' THEN
    RAISE EXCEPTION 'close notification: %', row_to_json(n); END IF;

  -- nothing readable or callable by anon/authenticated
  IF has_function_privilege('authenticated', 'public.lot_inbox_notify_v1(uuid, boolean)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.lot_inbox_rep_user_v1(uuid)', 'EXECUTE') THEN RAISE EXCEPTION 'grants'; END IF;
  RAISE NOTICE 'lot_inbox identity rule + notifications OK (% open-item notifications backfilled)', c0;
END $$;
\ir ../migrations/20261203042700_lot_inbox_identity_rule_and_notifications.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.user_notifications WHERE type = 'lot_inbox' AND metadata->>'bat_comment_id' = '31') <> 1 THEN RAISE EXCEPTION 're-apply duplicated'; END IF;
  RAISE NOTICE 'lot_inbox notifications re-apply OK';
END $$;
