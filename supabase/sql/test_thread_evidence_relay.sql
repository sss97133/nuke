-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_thread_evidence_relay -f this-file.sql
-- Contract for 20261202221500_thread_evidence_relay.sql. Synthetic rows only; never production.
-- Stubs carry the columns, constraints and grants production held on 2026-12-02 for what the writers touch.
-- Proves: anon and authenticated can execute none of the writers or readers and read none of the tables; an auto basis
-- links and a review basis does not; a rejected link is never revived; evidence carrying text is refused; the witness is
-- the vehicle's one open contributor invite; a photo lands sensitive, URL-less, user-less and private-bucket, once per
-- sha256; a call lands once per call uid; an item is recorded once; the witness binder refuses cross-vehicle and
-- superseded rows and binds once; the vocab carries model, trim, VIN and listing tokens and drops stop tokens; the
-- daily receipt's photo list carries the sensitive-photo predicate. A second apply is a no-op.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.raises(p_sql text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN others THEN RETURN true;
END $$;

-- Stubs ------------------------------------------------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.role', true), '') $$;
CREATE TYPE public.observation_kind AS ENUM ('comment', 'specification', 'provenance', 'media', 'work_record', 'contributor_answer');
CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_personal', 'rejected_misattributed', 'review_needed');
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL,
  supported_observations public.observation_kind[]);
INSERT INTO public.observation_sources (slug, supported_observations) VALUES ('imessage', '{media,work_record}');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year int, make text, model text, trim text,
  vin text, owner_id uuid, user_id uuid, uploaded_by uuid, status text DEFAULT 'active', is_public boolean DEFAULT true);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  user_id uuid, image_url text, storage_path text, file_hash text, file_name text, filename text, file_size bigint,
  mime_type text, source text, is_external boolean, exif_data jsonb, taken_at timestamptz, ingest_kind text,
  image_medium text, photographer_attribution text, is_sensitive boolean DEFAULT false, sensitive_type text,
  ai_processing_status text DEFAULT 'pending', vision_gate_status public.vision_gate_status DEFAULT 'pending',
  vision_gate_agent_reasoning text, is_superseded boolean DEFAULT false, is_duplicate boolean DEFAULT false,
  area text, part text, operation text, fabrication_stage text, image_type text, category text, caption text,
  thumbnail_url text, medium_url text);
CREATE UNIQUE INDEX idx_unique_vehicle_file_hash ON public.vehicle_images (vehicle_id, file_hash)
  WHERE file_hash IS NOT NULL AND vehicle_id IS NOT NULL AND coalesce(is_superseded, false) = false;
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), kind public.observation_kind,
  is_superseded boolean DEFAULT false);
CREATE TABLE public.observation_witnesses (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  observation_id uuid NOT NULL REFERENCES public.vehicle_observations(id) ON DELETE CASCADE,
  image_id uuid NOT NULL REFERENCES public.vehicle_images(id), witness_role text NOT NULL
  CHECK (witness_role IN ('primary', 'context', 'supersession', 'derived')),
  capture_method text CHECK (capture_method IN ('live_streaming', 'photo_with_exif', 'photo_no_exif', 'composite', 'unknown')),
  image_timestamp timestamptz, attestation_notes text, added_by_user_id uuid, added_by_agent_key text,
  added_at timestamptz DEFAULT now(), UNIQUE (observation_id, image_id, witness_role),
  CONSTRAINT attribution_required CHECK (added_by_user_id IS NOT NULL OR added_by_agent_key IS NOT NULL));
CREATE TABLE public.external_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text, handle text, metadata jsonb);
CREATE TABLE public.contributors (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), external_identity_id uuid, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_contributor_invites (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), contributor_id uuid,
  relationship text, created_at timestamptz DEFAULT now(), expires_at timestamptz DEFAULT now() + interval '30 days', revoked_at timestamptz);
CREATE TABLE public.bat_rep_lot_stub (vehicle_id uuid REFERENCES public.vehicles(id), listing_url text);
CREATE FUNCTION public.bat_rep_live_lots() RETURNS TABLE (monitor_id uuid, vehicle_id uuid, listing_url text)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, vehicle_id, listing_url FROM public.bat_rep_lot_stub $$;
CREATE FUNCTION public.vehicle_user_has_access(uuid, uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT false $$;
CREATE TABLE public.device_attributions (image_id uuid UNIQUE REFERENCES public.vehicle_images(id), contributor_id uuid, updated_at timestamptz);
CREATE FUNCTION public.vehicle_viewer_tied(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.work_sessions (vehicle_id uuid REFERENCES public.vehicles(id), session_date date);
CREATE TABLE public.vehicle_timeline_events (vehicle_id uuid REFERENCES public.vehicles(id), event_date date);
CREATE TABLE public.receipts (id uuid PRIMARY KEY, is_superseded boolean, duplicate_of uuid);
CREATE TABLE public.receipt_vehicle_links (receipt_id uuid REFERENCES public.receipts(id), vehicle_id uuid REFERENCES public.vehicles(id), status text,
  retired_at timestamptz, page_date date);
CREATE FUNCTION public.jsonb_mask_money(jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT $1 $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

-- Apply twice ------------------------------------------------------------------------------------------------------------
\ir ../migrations/20261202221500_thread_evidence_relay.sql
\ir ../migrations/20261202221500_thread_evidence_relay.sql

-- Fixtures ---------------------------------------------------------------------------------------------------------------
INSERT INTO public.vehicles (id, year, make, model, trim, vin, user_id) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 1973, 'Pontiac', 'Firebird', 'TRANS AM', '2S87D3N100001', '00000000-0000-0000-0000-00000000000f'),
  ('00000000-0000-0000-0000-0000000000a2', 1985, 'Chevrolet', 'K5 Blazer', NULL, 'XX000000000000002', '00000000-0000-0000-0000-00000000000f'),
  ('00000000-0000-0000-0000-0000000000a3', 1990, 'Ford', 'Coupe', NULL, NULL, '00000000-0000-0000-0000-00000000000f');
INSERT INTO public.bat_rep_lot_stub VALUES ('00000000-0000-0000-0000-0000000000a1', 'https://bringatrailer.com/listing/1973-pontiac-firebird-99');
INSERT INTO public.contributors (id) VALUES ('00000000-0000-0000-0000-0000000000c1');
INSERT INTO public.vehicle_contributor_invites (vehicle_id, contributor_id, relationship)
  VALUES ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000c1', 'builder');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'specification'),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000a2', 'specification'),
  ('00000000-0000-0000-0000-0000000000b3', '00000000-0000-0000-0000-0000000000a1', 'contributor_answer');
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, is_superseded) VALUES
  ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000a1', 'specification', true);

-- Grants -----------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('imessage source accepts contributor_answer once',
  (SELECT array_length(supported_observations, 1) = 3 AND 'contributor_answer' = ANY (supported_observations)
     FROM public.observation_sources WHERE slug = 'imessage'));
SELECT pg_temp.ok('anon and authenticated read none of the five tables',
  NOT EXISTS (SELECT 1 FROM unnest(ARRAY['thread_relay_rules', 'thread_vehicle_links', 'thread_relay_items', 'thread_calls',
    'thread_relay_runs']) t, unnest(ARRAY['anon', 'authenticated']) r
   WHERE has_table_privilege(r, 'public.' || t, 'SELECT') OR has_table_privilege(r, 'public.' || t, 'INSERT')));
SELECT pg_temp.ok('anon and authenticated execute none of the functions',
  NOT EXISTS (SELECT 1 FROM pg_proc p, unnest(ARRAY['anon', 'authenticated']) r
   WHERE p.pronamespace = 'public'::regnamespace
     AND (p.proname LIKE 'thread_relay%' OR p.proname = 'bind_observation_image_witness_v1')
     AND has_function_privilege(r, p.oid, 'EXECUTE')));
SELECT pg_temp.ok('service_role executes the land writer',
  has_function_privilege('service_role', 'public.thread_relay_land_image_v1(uuid, jsonb)', 'EXECUTE'));

-- Vocab ------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('vocab: trim, model, year_model, VIN and listing tokens for the rep lot',
  (SELECT count(*) FILTER (WHERE token = 'trans am' AND token_kind = 'trim') = 1
      AND count(*) FILTER (WHERE token = 'firebird') = 1 AND count(*) FILTER (WHERE token = '73 firebird') = 1
      AND count(*) FILTER (WHERE token_kind = 'vin') = 1
      AND count(*) FILTER (WHERE token = 'bringatrailer.com/listing/1973-pontiac-firebird-99') = 1
      AND bool_and(rep_lot)
     FROM public.thread_relay_vocab_v1('00000000-0000-0000-0000-00000000000f') WHERE vehicle_id = '00000000-0000-0000-0000-0000000000a1'));
SELECT pg_temp.ok('vocab: a stop token model is dropped, an operator vehicle is not a rep lot',
  NOT EXISTS (SELECT 1 FROM public.thread_relay_vocab_v1('00000000-0000-0000-0000-00000000000f') WHERE token = 'coupe')
  AND (SELECT bool_and(NOT rep_lot) FROM public.thread_relay_vocab_v1('00000000-0000-0000-0000-00000000000f')
        WHERE vehicle_id = '00000000-0000-0000-0000-0000000000a2'));

-- Links ------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('evidence holding text is refused', pg_temp.raises($q$SELECT public.thread_relay_propose_link_v1(
  '00000000-0000-0000-0000-00000000000f', repeat('a', 64), NULL, '00000000-0000-0000-0000-0000000000a1',
  'operator_opened_thread_on_rep_lot', '{"text":"x"}', now())$q$));
SELECT pg_temp.ok('an unknown basis is refused', pg_temp.raises($q$SELECT public.thread_relay_propose_link_v1(
  '00000000-0000-0000-0000-00000000000f', repeat('a', 64), NULL, '00000000-0000-0000-0000-0000000000a1', 'hunch', '{}', now())$q$));
SELECT pg_temp.ok('a review basis does not link',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('b', 64), NULL,
    '00000000-0000-0000-0000-0000000000a2', 'counterparty_named_vehicle', '{"message_guid":"g0"}', now()) ->> 'status' = 'review');
SELECT pg_temp.ok('naming the rep lot inside an existing thread does not link',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('a', 64), NULL,
    '00000000-0000-0000-0000-0000000000a1', 'operator_named_rep_lot', '{"message_guid":"g9"}', now()) ->> 'status' = 'review');
SELECT pg_temp.ok('a sharing of the listing URL does not link',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('a', 64), NULL,
    '00000000-0000-0000-0000-0000000000a1', 'listing_url_mention', '{"message_guid":"g8"}', now()) ->> 'status' = 'review');
SELECT pg_temp.ok('an operator opening a thread on the one rep lot links, with the open invite as witness',
  (SELECT r ->> 'status' = 'linked' AND r ->> 'witness_contributor_id' = '00000000-0000-0000-0000-0000000000c1'
     FROM public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('a', 64), ARRAY[repeat('c', 64)],
       '00000000-0000-0000-0000-0000000000a1', 'operator_opened_thread_on_rep_lot', '{"message_guid":"g1","token":"trans am"}', now()) r));
SELECT pg_temp.ok('a weaker basis never downgrades a link',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('a', 64), NULL,
    '00000000-0000-0000-0000-0000000000a1', 'ambiguous_name', '{}', now()) ->> 'status' = 'linked');
UPDATE public.thread_vehicle_links SET status = 'rejected' WHERE handle_sha256 = repeat('b', 64);
SELECT pg_temp.ok('a rejected link is never revived',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('b', 64), NULL,
    '00000000-0000-0000-0000-0000000000a2', 'owner_confirmed', '{}', now()) ->> 'status' = 'rejected');
SELECT pg_temp.ok('links reader returns the linked row with its relationship',
  (SELECT count(*) = 1 AND min(relationship) = 'builder' FROM public.thread_relay_links_v1('00000000-0000-0000-0000-00000000000f')
    WHERE status = 'linked'));

-- Images -----------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a public bucket path is refused', pg_temp.raises(format($q$SELECT public.thread_relay_land_image_v1(%L,
  jsonb_build_object('sha256', repeat('d', 64), 'storage_path', 'vehicle-photos/x/' || repeat('d', 64) || '/IMG_1.heic',
  'attachment_guid', 'at-1', 'mime_type', 'image/heic'))$q$,
  (SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)))));
SELECT pg_temp.ok('a photo on a review link is refused', pg_temp.raises(format($q$SELECT public.thread_relay_land_image_v1(%L,
  jsonb_build_object('sha256', repeat('d', 64), 'storage_path', 'user-documents/00000000-0000-0000-0000-00000000000f/thread-relay/'
  || repeat('d', 64) || '/IMG_1.heic', 'attachment_guid', 'at-1', 'mime_type', 'image/heic'))$q$,
  (SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('b', 64)))));
SELECT public.thread_relay_land_image_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
  jsonb_build_object('sha256', repeat('d', 64), 'storage_path', 'user-documents/00000000-0000-0000-0000-00000000000f/thread-relay/'
  || repeat('d', 64) || '/IMG_1.heic', 'attachment_guid', 'at-1', 'message_guid', 'm-1', 'mime_type', 'image/heic',
  'file_name', 'IMG_1.heic', 'size_bytes', 123, 'taken_at', '2026-12-02T09:55:00-08:00', 'received_at', '2026-12-02T17:58:34Z',
  'exif', jsonb_build_object('DateTimeOriginal', '2026:12:02 09:55:00', 'gps', jsonb_build_object('lat', 1, 'lon', 2))));
SELECT pg_temp.ok('the photo lands private: sensitive, no URL, no user, no coordinates, skipped, review_needed',
  (SELECT count(*) = 1 AND bool_and(is_sensitive AND sensitive_type = 'private_thread' AND image_url = '' AND user_id IS NULL
      AND ai_processing_status = 'skipped' AND vision_gate_status = 'review_needed' AND source = 'imessage_thread'
      AND photographer_attribution = 'contributor:00000000-0000-0000-0000-0000000000c1'
      AND taken_at = '2026-12-02 17:55:00+00' AND exif_data -> 'thread_relay' ->> 'attachment_guid' = 'at-1')
     FROM public.vehicle_images WHERE file_hash = repeat('d', 64)));
SELECT pg_temp.ok('the same sha256 again is a duplicate, no second row',
  (public.thread_relay_land_image_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
    jsonb_build_object('sha256', repeat('d', 64), 'storage_path', 'user-documents/00000000-0000-0000-0000-00000000000f/thread-relay/'
    || repeat('d', 64) || '/IMG_1.heic', 'attachment_guid', 'at-2', 'mime_type', 'image/heic')) ->> 'duplicate')::boolean
);
SELECT pg_temp.ok('one row for the sha256, one ledger item per attachment',
  (SELECT count(*) FROM public.vehicle_images WHERE file_hash = repeat('d', 64)) = 1
  AND (SELECT count(*) FROM public.thread_relay_items WHERE disposition = 'image') = 2);

-- Items and calls --------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a testimony item must cite a contributor_answer on the linked vehicle', pg_temp.raises(format(
  $q$SELECT public.thread_relay_record_item_v1(%L, 'msg:m-2', 'text', 'testimony', now(), '00000000-0000-0000-0000-0000000000b2')$q$,
  (SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)))));
SELECT public.thread_relay_record_item_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
  'msg:m-2', 'text', 'testimony', now(), '00000000-0000-0000-0000-0000000000b3');
SELECT pg_temp.ok('an item is recorded once',
  public.thread_relay_record_item_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
    'msg:m-2', 'text', 'skipped_empty', now()) IS NULL);
SELECT pg_temp.ok('the first disposition stands', (SELECT disposition FROM public.thread_relay_items WHERE item_key = 'msg:m-2') = 'testimony');
SELECT public.thread_relay_record_call_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
  '{"call_uid":"ABCDEF01-0000-0000-0000-000000000001","started_at":"2026-12-02T16:51:19Z","duration_s":1347.1,"direction":"outgoing","answered":true,"service":"telephony"}');
SELECT pg_temp.ok('a call lands once',
  (public.thread_relay_record_call_v1((SELECT id FROM public.thread_vehicle_links WHERE handle_sha256 = repeat('a', 64)),
    '{"call_uid":"ABCDEF01-0000-0000-0000-000000000001","started_at":"2026-12-02T16:51:19Z","duration_s":1347.1,"direction":"outgoing","answered":true}')
    ->> 'duplicate')::boolean);
SELECT pg_temp.ok('one call row with its duration', (SELECT count(*) = 1 AND min(duration_s) = 1347.1 FROM public.thread_calls));

-- Witness binder ---------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('binder refuses another vehicle''s claim', pg_temp.raises($q$SELECT public.bind_observation_image_witness_v1(
  '00000000-0000-0000-0000-0000000000b2', (SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64)), 'primary', 'agent:x', 'n')$q$));
SELECT pg_temp.ok('binder refuses a superseded claim', pg_temp.raises($q$SELECT public.bind_observation_image_witness_v1(
  '00000000-0000-0000-0000-0000000000b4', (SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64)), 'primary', 'agent:x', 'n')$q$));
SELECT pg_temp.ok('binder refuses the derived role', pg_temp.raises($q$SELECT public.bind_observation_image_witness_v1(
  '00000000-0000-0000-0000-0000000000b1', (SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64)), 'derived', 'agent:x', 'n')$q$));
SELECT pg_temp.ok('binder binds once',
  public.bind_observation_image_witness_v1('00000000-0000-0000-0000-0000000000b1',
    (SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64)), 'primary', 'agent:x', 'shows the part') IS NOT NULL
  AND public.bind_observation_image_witness_v1('00000000-0000-0000-0000-0000000000b1',
    (SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64)), 'primary', 'agent:x', 'shows the part') IS NULL);
SELECT pg_temp.ok('the binding carries capture method and time', (SELECT capture_method = 'photo_with_exif' AND image_timestamp = '2026-12-02 17:55:00+00' FROM public.observation_witnesses));

-- Runs and health --------------------------------------------------------------------------------------------------------
SELECT public.thread_relay_run_v1(public.thread_relay_run_v1(NULL, 'launchd'), 'launchd', true, '{"images":1}');
SELECT pg_temp.ok('health reads the launchd run, links by status and today''s items',
  (SELECT (h ->> 'runs_24h')::int = 1 AND h -> 'newest_ok_launchd_run' IS NOT NULL AND (h -> 'links' ->> 'linked')::int = 1
      AND (h -> 'items_24h' ->> 'image')::int = 2 FROM public.thread_relay_health_v1() h));

-- Daily receipt ----------------------------------------------------------------------------------------------------------
-- Its body reads a dozen tables this contract does not stub; the predicate is checked in the stored body.
SELECT pg_temp.ok('the daily receipt photo list hides a sensitive photo from a caller without money access',
  (SELECT prosrc LIKE '%AND (vi.is_sensitive IS NOT TRUE OR v_money);%' FROM pg_proc WHERE proname = 'get_daily_work_receipt'));
SELECT pg_temp.ok('a sensitive photo makes no timeline event',
  (SELECT prosrc LIKE '%if coalesce(NEW.is_sensitive, false) then return NEW; end if;%' FROM pg_proc WHERE proname = 'auto_group_photos_into_events'));
SELECT pg_temp.ok('contribution days and work dates leave sensitive photos to tied viewers',
  (SELECT prosrc LIKE '%OR public.vehicle_viewer_tied(p_vehicle_id))%' FROM pg_proc WHERE proname = 'get_vehicle_contribution_days')
  AND (SELECT prosrc LIKE '%AND (is_sensitive IS NOT TRUE OR v_money)%' FROM pg_proc WHERE proname = 'get_vehicle_work_dates'));
SELECT pg_temp.ok('a received photo is external, like a contributor upload',
  (SELECT bool_and(is_external) FROM public.vehicle_images WHERE source = 'imessage_thread'));

-- 20261202233700: the witness is named only on a linked thread; device rows point at the witness ---------------------------
UPDATE public.thread_vehicle_links SET witness_contributor_id = '00000000-0000-0000-0000-0000000000c1', witness_basis = 'sole_open_contributor_invite'
 WHERE handle_sha256 = repeat('b', 64);
INSERT INTO public.device_attributions (image_id) SELECT id FROM public.vehicle_images WHERE file_hash = repeat('d', 64);
\ir ../migrations/20261202233700_thread_relay_witness_on_link.sql
\ir ../migrations/20261202233700_thread_relay_witness_on_link.sql
SELECT pg_temp.ok('a review or rejected link names no witness',
  NOT EXISTS (SELECT 1 FROM public.thread_vehicle_links WHERE status <> 'linked' AND witness_contributor_id IS NOT NULL));
SELECT pg_temp.ok('a new review proposal names no witness',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('f', 64), NULL,
    '00000000-0000-0000-0000-0000000000a1', 'operator_named_rep_lot', '{"message_guid":"g7"}', now()) ->> 'witness_contributor_id' IS NULL);
SELECT pg_temp.ok('upgraded to linked, it gains the witness',
  public.thread_relay_propose_link_v1('00000000-0000-0000-0000-00000000000f', repeat('f', 64), NULL,
    '00000000-0000-0000-0000-0000000000a1', 'operator_opened_thread_on_rep_lot', '{"message_guid":"g6"}', now()) ->> 'witness_contributor_id'
    = '00000000-0000-0000-0000-0000000000c1');
SELECT pg_temp.ok('a landed photo''s device row points at the witness',
  (SELECT contributor_id = '00000000-0000-0000-0000-0000000000c1' FROM public.device_attributions));
