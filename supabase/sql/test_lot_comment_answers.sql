-- Contract for 20261202050000_lot_comment_answers (empty disposable PG17; dependencies stubbed, fixtures synthetic).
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
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): receipts.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): receipt_items.receipt_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): work_orders.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_claim_verdicts.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
-- guardrail-allow(center-key-fk): vehicle_code_readings.vehicle_id: scratch fixture stub in a throwaway test schema, not a deployed table
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, owner_id uuid, user_id uuid);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, vehicle_id uuid, source text, outcome text, auction_end_date timestamptz, source_url text);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid, bat_comment_id int, author_username text,
  comment_text text, posted_at timestamptz DEFAULT now(), source_url text, is_seller boolean DEFAULT false, comment_type text);
CREATE TABLE public.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, vendor_name text, receipt_date date, transaction_date date, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.receipt_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), receipt_id uuid, line_number int, description text, part_number text);
CREATE TABLE public.work_orders (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid);
CREATE TABLE public.work_order_line_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), work_order_id uuid, line_number int, task_description text);
CREATE TABLE public.vehicle_claim_verdicts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, claim_key text, component text, verdict text, note text, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_code_readings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, kind text, code text, state text, origin_table text, origin_id uuid, confidence numeric);
CREATE SCHEMA net; CREATE TABLE net._http_response (id bigint, status_code int, content text, error_msg text);
\ir ../migrations/20261202050000_lot_comment_answers.sql

DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('Please advise if the rear quarters were replaced.', true, 'body_paint'),
    ('Concerned with fitment of fender''s and door gaps. Can you please explain what repairs have been done', true, 'body_paint'),
    ('Any documentation available?', true, 'documents_title'),
    ('were all of the interior panels died from white to black', true, 'interior'),
    ('how about some video''s? walk around', true, 'video_photos'),
    ('Transmission appears to have a 7/8 inch countershaft. do you have information on the transmission?', true, 'drivetrain'),
    ('What an absolutely wonderful build, I love everything about it', false, NULL),
    ('Great job on the transformation to the final product.', false, NULL),
    ('Bad to the bone clone!', false, NULL)) t(txt, want, topic)
  LOOP
    IF (public.classify_comment_question_v1(r.txt)->>'is_question')::boolean IS DISTINCT FROM r.want THEN
      RAISE EXCEPTION 'is_question wrong for %: %', r.txt, public.classify_comment_question_v1(r.txt); END IF;
    IF r.topic IS NOT NULL AND NOT (public.classify_comment_question_v1(r.txt)->'topics') ? r.topic THEN
      RAISE EXCEPTION 'topic % missing for %', r.topic, r.txt; END IF;
  END LOOP;
END $$;

INSERT INTO public.vehicles VALUES ('10000000-0000-0000-0000-000000000001', NULL, '00000000-0000-0000-0000-0000000000aa');
INSERT INTO public.auction_events VALUES ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'bat', 'live', now() + interval '1 day', 'https://example.test/lot/');
INSERT INTO public.auction_comments (auction_event_id, bat_comment_id, author_username, comment_text) VALUES
  ('20000000-0000-0000-0000-000000000001', 1, 'a', 'Please advise if the rear quarters were replaced.'),
  ('20000000-0000-0000-0000-000000000001', 2, 'b', 'were all of the interior panels died from white to black?'),
  ('20000000-0000-0000-0000-000000000001', 3, 'c', 'Nice build.'),
  ('20000000-0000-0000-0000-000000000001', 4, 'd', 'Pictures 470 and 471 worry me, please advise on the transmission.');
INSERT INTO public.vehicle_code_readings (vehicle_id, kind, code, state, origin_table) VALUES
  ('10000000-0000-0000-0000-000000000001', 'trans_case_casting', '3851325', 'active', 'vehicle_observations'),
  ('10000000-0000-0000-0000-000000000001', 'trans_model', 'M22', 'active', 'vehicle_observations');
INSERT INTO public.receipts (id, vehicle_id, vendor_name) VALUES ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'v');
INSERT INTO public.receipt_items (receipt_id, line_number, description) VALUES ('30000000-0000-0000-0000-000000000001', 1, 'Black door panel set');

SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000bb', false), set_config('request.jwt.claim.role', 'authenticated', false);
SET ROLE authenticated;
DO $$ BEGIN
  BEGIN PERFORM public.record_owner_testimony_v1('10000000-0000-0000-0000-000000000001', 'body_paint', 'not mine');
    RAISE EXCEPTION 'non-owner wrote testimony'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.lot_comment_answer_drafts_v1('20000000-0000-0000-0000-000000000001');
    RAISE EXCEPTION 'non-owner read drafts'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', false);
DO $$ DECLARE d jsonb; BEGIN
  IF public.record_owner_testimony_v1('10000000-0000-0000-0000-000000000001', 'interior', 'Original seat panels were SEM-dyed.')
     IS DISTINCT FROM public.record_owner_testimony_v1('10000000-0000-0000-0000-000000000001', 'interior', 'Original seat panels were SEM-dyed.') THEN
    RAISE EXCEPTION 'testimony not idempotent'; END IF;
  d := public.lot_comment_answer_drafts_v1('20000000-0000-0000-0000-000000000001');
  IF (SELECT e->>'confidence' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '2') = 'evidenced' THEN RAISE EXCEPTION 'receipt alone made evidenced %', d; END IF;
  IF (SELECT e->'gallery_photo_refs' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '4') <> '[470, 471]'::jsonb THEN RAISE EXCEPTION 'gallery refs %', d; END IF;
  IF position('trans case casting 3851325' IN (SELECT e->>'draft' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '4')) = 0
     OR position('M22' IN (SELECT e->>'draft' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '4')) > 0 THEN RAISE EXCEPTION 'code readings %', d; END IF;
  IF (public.classify_comment_question_v1('You have pics before primer in original paint')->'topics') ?| array['video_photos','provenance'] THEN RAISE EXCEPTION 'topic over-tag'; END IF;
  IF (d->>'questions')::int <> 3 THEN RAISE EXCEPTION 'want 3 questions: %', d; END IF;
  IF NOT (SELECT e->'needs_owner' @> '[{"topic":"body_paint"}]' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '1') THEN RAISE EXCEPTION 'q1 %', d; END IF;
  IF position('Owner states: Original seat panels were SEM-dyed.' IN (SELECT e->>'draft' FROM jsonb_array_elements(d->'items') e WHERE e->>'bat_comment_id' = '2')) = 0 THEN RAISE EXCEPTION 'testimony not in draft %', d; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
  IF (SELECT count(*) FROM public.owner_testimony WHERE origin <> 'owner' OR evidence_class <> 'testimony') > 0 THEN RAISE EXCEPTION 'origin'; END IF;
  IF (public.owned_lot_comment_capture_tick_v1(10, true)->'lots'->0->>'auction_event_id') <> '20000000-0000-0000-0000-000000000001' THEN RAISE EXCEPTION 'tick'; END IF;
  RAISE NOTICE 'lot_comment_answers contract OK';
END $$;

-- 20261202200500: a lot bat-rep-lot-watch reads (a row of bat_rep_live_lots()) is skipped; an owned lot it does not read is kept.
CREATE TABLE public.fixture_rep_lots (vehicle_id uuid, listing_url text);
CREATE FUNCTION public.bat_rep_live_lots()
RETURNS TABLE(monitor_id uuid, vehicle_id uuid, listing_url text, auction_end_time timestamptz, last_synced_at timestamptz, seller_handle text, rep_basis text[])
LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, f.vehicle_id, f.listing_url, now() + interval '1 day', NULL::timestamptz, NULL::text, ARRAY[]::text[] FROM public.fixture_rep_lots f $$;
\ir ../migrations/20261202200500_owned_lot_capture_skip_rep_lots.sql
DO $$ BEGIN
  IF jsonb_array_length(public.owned_lot_comment_capture_tick_v1(10, true)->'lots') <> 1 THEN RAISE EXCEPTION 'unrep''d owned lot dropped'; END IF;
  INSERT INTO public.fixture_rep_lots VALUES ('10000000-0000-0000-0000-000000000001', 'https://example.test/lot');
  IF jsonb_array_length(public.owned_lot_comment_capture_tick_v1(10, true)->'lots') <> 0 THEN RAISE EXCEPTION 'rep''d lot fetched twice'; END IF;
  RAISE NOTICE 'owned_lot_capture_skip_rep contract OK';
END $$;
