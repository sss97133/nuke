-- Thread evidence relay: a Mac job (launchd ag.nuke.thread-evidence-relay, scripts/thread-relay/) lands evidence from
-- the operator's iMessage threads and call history onto the vehicle a thread is about. Private by construction.
--
-- Reuse, not a parallel:
--   vehicle_observations  each witness message, kind 'contributor_answer' (outside observation_is_public, so only the
--                         vehicle's owner/uploader reads it), source 'imessage', written by ingest-observation
--   vehicle_images        each received photo, is_sensitive + sensitive_type 'private_thread', private bucket
--                         user-documents, image_url '' (the contributor_intake_file rule: a sensitive row never
--                         carries an object URL), GPS only inside exif_data (anon has no column grant on it)
--   contributors          the witness (the vehicle's open contributor invite), never a phone number in clear
--   observation_witnesses a photo bound to an existing claim, through bind_observation_image_witness_v1
-- New, because the grain differs and nothing private holds it (docs/ledger/2026-11-18_message-handling-audit.md §4.5):
--   thread_vehicle_links  handle (sha256 only) x vehicle, with basis, confidence and status (linked / review / rejected)
--   thread_relay_items    one row per message or attachment the relay decided on (idempotency + audit, no text)
--   thread_calls          one row per call on a linked handle: started_at, duration_s, direction, answered
--   thread_relay_runs     one row per launchd run (the job's own health)
--   thread_relay_rules    the rules the job applies: link bases and their confidence, vehicle and personal terms
-- Every table: row security on, no grant to anon or authenticated. Every function: service role only.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- 1. The imessage source accepts a witness's answer --------------------------------------------------------------------
UPDATE public.observation_sources
   SET supported_observations = array_append(supported_observations, 'contributor_answer'::public.observation_kind)
 WHERE slug = 'imessage' AND NOT ('contributor_answer'::public.observation_kind = ANY (supported_observations));

-- 2. Rules ---------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.thread_relay_rules (
  rule_kind  text NOT NULL CHECK (rule_kind IN ('link_basis', 'vehicle_term', 'personal_term', 'stop_token', 'setting')),
  key        text NOT NULL CHECK (key = lower(btrim(key)) AND length(key) BETWEEN 1 AND 80),
  num_value  numeric,
  auto_link  boolean,
  enabled    boolean NOT NULL DEFAULT true,
  note       text,
  PRIMARY KEY (rule_kind, key),
  CHECK ((rule_kind = 'link_basis') = (auto_link IS NOT NULL AND num_value BETWEEN 0 AND 1)),
  CHECK (rule_kind <> 'setting' OR num_value IS NOT NULL)
);
COMMENT ON TABLE public.thread_relay_rules IS
  'thread_relay_v1 rules. link_basis: how a thread came to name a vehicle, its confidence (num_value) and whether it links '
  'without review (auto_link). vehicle_term / personal_term: words that anchor a thread session to the car / hold a message '
  'out. stop_token: vehicle names too generic to link on. setting: numbers the job reads. Read by thread_relay_rules_v1.';

INSERT INTO public.thread_relay_rules (rule_kind, key, num_value, auto_link, note) VALUES
  -- Only a thread OPENED about the car links on its own: the operator's message starts a one-to-one thread (nothing in
  -- it for thread_opening_quiet_days) and names exactly one candidate, a live lot he reps. Sharing a listing or naming
  -- the car inside an existing conversation (a friend, a partner, a shop) goes to review: measured 2026-12-02, two
  -- long-running personal threads named the same car the same day.
  ('link_basis', 'operator_opened_thread_on_rep_lot', 0.92, true,  'the operator opened a one-to-one thread naming exactly one candidate, a live lot he reps'),
  ('link_basis', 'operator_opened_thread_on_vehicle', 0.80, false, 'the operator opened a one-to-one thread naming exactly one of his vehicles (not a live rep lot)'),
  ('link_basis', 'vin_mention',               0.85, false, 'the thread quotes the vehicle VIN'),
  ('link_basis', 'operator_named_rep_lot',    0.70, false, 'inside an existing thread the operator named exactly one candidate, a live rep lot'),
  ('link_basis', 'listing_url_mention',       0.65, false, 'the thread quotes the vehicle listing URL (sharing a link is not a thread about the car)'),
  ('link_basis', 'operator_named_vehicle',    0.60, false, 'inside an existing thread the operator named exactly one of his vehicles'),
  ('link_basis', 'counterparty_named_rep_lot',0.60, false, 'the other party named exactly one live rep lot'),
  ('link_basis', 'counterparty_named_vehicle',0.50, false, 'the other party named exactly one of the operator vehicles'),
  ('link_basis', 'ambiguous_name',            0.40, false, 'a name matched more than one candidate vehicle'),
  ('link_basis', 'owner_confirmed',           1.00, true,  'the owner confirmed the link'),
  ('setting', 'session_gap_minutes',        120,  NULL, 'messages closer than this belong to one session'),
  ('setting', 'lookback_hours_before_link',  24,  NULL, 'messages this long before the link basis message are read'),
  ('setting', 'call_lookback_days',          14,  NULL, 'calls this long before the link are recorded'),
  ('setting', 'thread_opening_quiet_days',   30,  NULL, 'a message opens a thread when nothing was said in it for this long'),
  ('setting', 'max_attachments_per_run',     40,  NULL, 'bound per run'),
  ('setting', 'max_messages_per_run',       400,  NULL, 'bound per run')
ON CONFLICT DO NOTHING;

INSERT INTO public.thread_relay_rules (rule_kind, key)
SELECT 'vehicle_term', t FROM unnest(ARRAY[
  'engine','motor','trans','transmission','fender','fenders','hood','clip','front end','nose','bumper','grille','paint',
  'body','frame','chassis','rust','vin','title','interior','seat','seats','dash','wheel','wheels','tire','tires','axle',
  'rear end','carb','carburetor','exhaust','block','heads','intake','headers','shelf','panel','trunk','door','doors',
  'quarter','floor','floors','original','parts','build','built','restoration','restored','photo','photos','pics',
  'pictures','angles','yard','junkyard','miles','mileage','odometer','spoiler','shaker','decal','decals','stripe',
  'stripes','glass','windshield','brake','brakes','suspension','spring','springs','shocks','radiator','gauge','gauges',
  'console','shifter','clutch','4-speed','4 speed','auto','automatic','manual','455','400','350','ram air','auction',
  'listing','bid','bids','reserve','buyer','sale'
]) t ON CONFLICT DO NOTHING;

INSERT INTO public.thread_relay_rules (rule_kind, key)
SELECT 'personal_term', t FROM unnest(ARRAY[
  'love you','miss you','mom','dad','wife','husband','girlfriend','boyfriend','kids','son','daughter','baby','birthday',
  'dinner','church','doctor','hospital','funeral','wedding','sick','pregnant','divorce','lawyer','court','rent',
  'my family','your family','happy thanksgiving','merry christmas','happy new year','sorry for your loss'
]) t ON CONFLICT DO NOTHING;

INSERT INTO public.thread_relay_rules (rule_kind, key)
SELECT 'stop_token', t FROM unnest(ARRAY[
  'coupe','sedan','truck','pickup','wagon','convertible','base','standard','custom','deluxe','sport','special','classic',
  'style','powered','car','cars','hardtop','fastback','other','unknown','2-door','4-door','2dr','4dr','series','gt'
]) t ON CONFLICT DO NOTHING;

-- 3. Links ---------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.thread_vehicle_links (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  operator_user_id        uuid NOT NULL,
  channel                 text NOT NULL DEFAULT 'imessage' CHECK (channel IN ('imessage')),
  handle_sha256           text NOT NULL CHECK (handle_sha256 ~ '^[0-9a-f]{64}$'),
  vehicle_id              uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  witness_contributor_id  uuid REFERENCES public.contributors(id),
  witness_basis           text CHECK (witness_basis IS NULL OR witness_basis IN ('phone_sha256', 'sole_open_contributor_invite')),
  basis                   text NOT NULL,
  confidence              numeric NOT NULL CHECK (confidence BETWEEN 0 AND 1),
  status                  text NOT NULL CHECK (status IN ('linked', 'review', 'rejected')),
  evidence                jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'object'),
  valid_from              timestamptz NOT NULL,
  created_at              timestamptz NOT NULL DEFAULT now(),
  decided_at              timestamptz,
  decided_by              uuid,
  UNIQUE (handle_sha256, vehicle_id),
  CHECK ((witness_contributor_id IS NULL) = (witness_basis IS NULL))
);
CREATE INDEX IF NOT EXISTS thread_vehicle_links_operator_idx ON public.thread_vehicle_links (operator_user_id, status);
COMMENT ON TABLE public.thread_vehicle_links IS
  'thread_relay_v1: one row per message handle (sha256 of its normalized form, never the handle) x vehicle the thread is '
  'about. basis names a thread_relay_rules link_basis row; status linked = the relay lands evidence, review = a person '
  'decides, rejected = never. evidence locates the basis message by id only (guid, rowid, matched token), no text. '
  'witness_contributor_id = the person speaking for the handle (contributors). Writer: thread_relay_propose_link_v1.';

-- 4. Item ledger ---------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.thread_relay_items (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  link_id         uuid NOT NULL REFERENCES public.thread_vehicle_links(id),
  item_key        text NOT NULL CHECK (item_key ~ '^(msg|att):[A-Za-z0-9:_-]{1,120}$'),
  item_kind       text NOT NULL CHECK (item_kind IN ('text', 'attachment')),
  disposition     text NOT NULL CHECK (disposition IN ('testimony', 'image', 'review_foreign_vehicle', 'skipped_personal',
                    'skipped_out_of_session', 'skipped_operator', 'skipped_reaction', 'skipped_empty', 'skipped_not_image')),
  observation_id  uuid REFERENCES public.vehicle_observations(id),
  reason          text,
  message_at      timestamptz NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (link_id, item_key),
  CHECK ((disposition = 'testimony') = (observation_id IS NOT NULL))
);
COMMENT ON TABLE public.thread_relay_items IS
  'thread_relay_v1: one row per message (msg:<guid>) or attachment (att:<guid>) of a linked thread the relay decided on, and '
  'what it did: testimony (observation_id = the contributor_answer row), image (the vehicle_images row carries '
  'exif_data.thread_relay.attachment_guid), review_foreign_vehicle (names another vehicle; lands nothing on this one) or a '
  'skip. No message text. Writer: thread_relay_record_item_v1.';

-- 5. Calls ---------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.thread_calls (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  link_id      uuid NOT NULL REFERENCES public.thread_vehicle_links(id),
  vehicle_id   uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  call_uid     text NOT NULL UNIQUE CHECK (call_uid ~ '^[A-Za-z0-9-]{8,64}$'),
  started_at   timestamptz NOT NULL,
  duration_s   numeric(10,1) NOT NULL CHECK (duration_s >= 0),
  direction    text NOT NULL CHECK (direction IN ('outgoing', 'incoming')),
  answered     boolean NOT NULL,
  service      text NOT NULL CHECK (service IN ('telephony', 'facetime_audio', 'facetime_video', 'other')),
  recorded_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS thread_calls_vehicle_idx ON public.thread_calls (vehicle_id, started_at DESC);
COMMENT ON TABLE public.thread_calls IS
  'thread_relay_v1: one row per call (macOS CallHistory ZUNIQUE_ID) with a linked handle: when it started, how long it '
  'ran, who placed it and whether it connected. answered = the record says answered, or an outgoing call ran > 0 s. '
  'Writer: thread_relay_record_call_v1.';

-- 6. Runs ----------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.thread_relay_runs (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  started_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz,
  ok           boolean,
  launched_by  text NOT NULL CHECK (launched_by IN ('launchd', 'shell')),
  counts       jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(counts) = 'object'),
  error        text CHECK (error IS NULL OR length(error) <= 500)
);
CREATE INDEX IF NOT EXISTS thread_relay_runs_started_idx ON public.thread_relay_runs (started_at DESC);
COMMENT ON TABLE public.thread_relay_runs IS
  'thread_relay_v1: one row per relay run. counts = rows landed by kind; error names a refusal (fda_denied = macOS Full '
  'Disk Access lost for the launchd node binary). Read by thread_relay_health_v1.';

ALTER TABLE public.thread_relay_rules   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.thread_vehicle_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.thread_relay_items   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.thread_calls         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.thread_relay_runs    ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.thread_relay_rules, public.thread_vehicle_links, public.thread_relay_items, public.thread_calls,
  public.thread_relay_runs FROM PUBLIC, anon, authenticated;

-- 7. Readers for the job -------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.thread_relay_rules_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'link_basis', (SELECT coalesce(jsonb_object_agg(key, jsonb_build_object('confidence', num_value, 'auto_link', auto_link)), '{}')
                     FROM public.thread_relay_rules WHERE rule_kind = 'link_basis' AND enabled),
    'vehicle_terms', (SELECT coalesce(jsonb_agg(key ORDER BY key), '[]') FROM public.thread_relay_rules WHERE rule_kind = 'vehicle_term' AND enabled),
    'personal_terms', (SELECT coalesce(jsonb_agg(key ORDER BY key), '[]') FROM public.thread_relay_rules WHERE rule_kind = 'personal_term' AND enabled),
    'stop_tokens', (SELECT coalesce(jsonb_agg(key ORDER BY key), '[]') FROM public.thread_relay_rules WHERE rule_kind = 'stop_token' AND enabled),
    'settings', (SELECT coalesce(jsonb_object_agg(key, num_value), '{}') FROM public.thread_relay_rules WHERE rule_kind = 'setting' AND enabled))
$$;

-- Names a thread can use for each candidate vehicle: the live lots the operator reps and his active vehicles.
-- The job matches them on the Mac, so a thread that names no candidate never leaves the machine.
CREATE OR REPLACE FUNCTION public.thread_relay_vocab_v1(p_operator uuid)
RETURNS TABLE (vehicle_id uuid, token text, token_kind text, rep_lot boolean, vehicle_year integer, vehicle_make text, vehicle_model text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  WITH cand AS (
    SELECT r.vehicle_id, true AS rep_lot, r.listing_url FROM public.bat_rep_live_lots() r
    UNION
    SELECT v.id, false, NULL FROM public.vehicles v
     WHERE (v.owner_id = p_operator OR v.user_id = p_operator) AND v.status = 'active'
  ), c AS (
    SELECT DISTINCT ON (cand.vehicle_id) cand.vehicle_id, cand.rep_lot, cand.listing_url, v.year, v.make, v.model, v.trim, v.vin
      FROM cand JOIN public.vehicles v ON v.id = cand.vehicle_id
     ORDER BY cand.vehicle_id, cand.rep_lot DESC
  ), stop AS (SELECT key FROM public.thread_relay_rules WHERE rule_kind = 'stop_token' AND enabled),
  t AS (
    SELECT c.vehicle_id, c.rep_lot, c.year, c.make, c.model, x.token, x.kind
      FROM c CROSS JOIN LATERAL (VALUES
        (lower(nullif(btrim(c.vin), '')), 'vin'),
        (lower(regexp_replace(c.listing_url, '^https?://(www[.])?', '')), 'listing_url'),
        (lower(btrim(c.model)), 'model'),
        (lower(btrim(c.trim)), 'trim'),
        (lower(btrim(c.make) || ' ' || btrim(c.model)), 'make_model'),
        (c.year::text || ' ' || lower(btrim(c.model)), 'year_model'),
        (right(c.year::text, 2) || ' ' || lower(btrim(c.model)), 'year_model')
      ) x(token, kind)
  )
  SELECT t.vehicle_id, t.token, t.kind, t.rep_lot, t.year, t.make, t.model
    FROM t
   WHERE t.token IS NOT NULL
     AND CASE t.kind
           WHEN 'vin' THEN length(t.token) >= 11
           WHEN 'listing_url' THEN true
           ELSE length(t.token) >= 3 AND t.token ~ '[a-z]' AND t.token NOT IN (SELECT key FROM stop)
         END
$$;

-- 8. Link writer ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.thread_relay_propose_link_v1(p_operator uuid, p_handle_sha256 text, p_identity_sha256s text[],
  p_vehicle_id uuid, p_basis text, p_evidence jsonb, p_valid_from timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r public.thread_relay_rules;
  v_status text;
  v_witness uuid;
  v_witness_basis text;
  v_row public.thread_vehicle_links;
BEGIN
  IF p_handle_sha256 !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'thread_relay: handle_sha256 must be 64 hex' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM public.thread_relay_rules WHERE rule_kind = 'link_basis' AND key = p_basis AND enabled;
  IF r.key IS NULL THEN RAISE EXCEPTION 'thread_relay: unknown link basis %', p_basis USING ERRCODE = '22023'; END IF;
  IF p_evidence IS NULL OR jsonb_typeof(p_evidence) <> 'object' OR p_evidence ? 'text' THEN
    RAISE EXCEPTION 'thread_relay: evidence locates the message by id only' USING ERRCODE = '22023';
  END IF;
  v_status := CASE WHEN r.auto_link THEN 'linked' ELSE 'review' END;

  -- The person speaking for the handle: an identity already keyed by this phone, else the vehicle's one open invite.
  SELECT c.id, 'phone_sha256' INTO v_witness, v_witness_basis
    FROM public.external_identities e JOIN public.contributors c ON c.external_identity_id = e.id
   WHERE e.platform = 'contributor' AND e.metadata ->> 'phone_sha256' = ANY (coalesce(p_identity_sha256s, ARRAY[]::text[]))
   ORDER BY c.created_at LIMIT 1;
  IF v_witness IS NULL THEN
    SELECT min(i.contributor_id::text)::uuid, 'sole_open_contributor_invite' INTO v_witness, v_witness_basis
      FROM public.vehicle_contributor_invites i
     WHERE i.vehicle_id = p_vehicle_id AND i.revoked_at IS NULL AND i.expires_at > now()
    HAVING count(DISTINCT i.contributor_id) = 1;
  END IF;

  INSERT INTO public.thread_vehicle_links AS l (operator_user_id, handle_sha256, vehicle_id, witness_contributor_id,
    witness_basis, basis, confidence, status, evidence, valid_from, decided_at)
  VALUES (p_operator, p_handle_sha256, p_vehicle_id, v_witness, CASE WHEN v_witness IS NOT NULL THEN v_witness_basis END,
    p_basis, r.num_value, v_status, p_evidence, coalesce(p_valid_from, now()), CASE WHEN v_status = 'linked' THEN now() END)
  ON CONFLICT (handle_sha256, vehicle_id) DO UPDATE
     SET basis = EXCLUDED.basis, confidence = EXCLUDED.confidence, status = EXCLUDED.status, evidence = EXCLUDED.evidence,
         valid_from = least(l.valid_from, EXCLUDED.valid_from), decided_at = EXCLUDED.decided_at,
         witness_contributor_id = coalesce(l.witness_contributor_id, EXCLUDED.witness_contributor_id),
         witness_basis = coalesce(l.witness_basis, EXCLUDED.witness_basis)
   WHERE l.status <> 'rejected' AND EXCLUDED.confidence > l.confidence  -- never undo a rejection, never downgrade
  RETURNING * INTO v_row;
  IF v_row.id IS NULL THEN
    SELECT * INTO v_row FROM public.thread_vehicle_links WHERE handle_sha256 = p_handle_sha256 AND vehicle_id = p_vehicle_id;
  END IF;
  RETURN jsonb_build_object('link_id', v_row.id, 'status', v_row.status, 'basis', v_row.basis, 'confidence', v_row.confidence,
    'witness_contributor_id', v_row.witness_contributor_id);
END $$;

CREATE OR REPLACE FUNCTION public.thread_relay_links_v1(p_operator uuid)
RETURNS TABLE (link_id uuid, handle_sha256 text, vehicle_id uuid, status text, valid_from timestamptz,
  witness_contributor_id uuid, witness_external_identity_id uuid, relationship text, vehicle_year integer, vehicle_make text, vehicle_model text,
  vehicle_trim text, seen_item_keys text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT l.id, l.handle_sha256, l.vehicle_id, l.status, l.valid_from, l.witness_contributor_id, c.external_identity_id,
         (SELECT i.relationship FROM public.vehicle_contributor_invites i
           WHERE i.vehicle_id = l.vehicle_id AND i.contributor_id = l.witness_contributor_id ORDER BY i.created_at DESC LIMIT 1),
         v.year, v.make, v.model, v.trim,
         ARRAY(SELECT it.item_key FROM public.thread_relay_items it WHERE it.link_id = l.id)
    FROM public.thread_vehicle_links l
    JOIN public.vehicles v ON v.id = l.vehicle_id
    LEFT JOIN public.contributors c ON c.id = l.witness_contributor_id
   WHERE l.operator_user_id = p_operator AND l.status IN ('linked', 'review')
$$;

-- 9. Landing writers -----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.thread_relay_record_item_v1(p_link_id uuid, p_item_key text, p_item_kind text,
  p_disposition text, p_message_at timestamptz, p_observation_id uuid DEFAULT NULL, p_reason text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  IF p_observation_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.vehicle_observations o JOIN public.thread_vehicle_links l ON l.id = p_link_id
       WHERE o.id = p_observation_id AND o.vehicle_id = l.vehicle_id AND o.kind = 'contributor_answer') THEN
    RAISE EXCEPTION 'thread_relay: observation % is not a contributor_answer on the linked vehicle', p_observation_id USING ERRCODE = '23514';
  END IF;
  INSERT INTO public.thread_relay_items (link_id, item_key, item_kind, disposition, observation_id, reason, message_at)
  VALUES (p_link_id, p_item_key, p_item_kind, p_disposition, p_observation_id, left(p_reason, 200), p_message_at)
  ON CONFLICT (link_id, item_key) DO NOTHING
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

-- guardrail-allow(testimony-write): thread_relay_land_image_v1: ingest-observation writes no image rows; this is the
-- contributor_intake_file shape for a received file (dedup on vehicle_id + file_hash, never an update), held private
-- (sensitive, URL-less, review_needed) so the gate and a person decide publication, not this writer.
-- A received photo lands private: sensitive, in the private user-documents bucket, no object URL, GPS only in exif_data,
-- no user_id (so no activity bump and no uploader read), no pixel reading until a person publishes it.
CREATE OR REPLACE FUNCTION public.thread_relay_land_image_v1(p_link_id uuid, p_file jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  l public.thread_vehicle_links;
  v_sha text := lower(p_file ->> 'sha256');
  v_path text := p_file ->> 'storage_path';
  v_att text := p_file ->> 'attachment_guid';
  v_exif jsonb := CASE WHEN jsonb_typeof(p_file -> 'exif') = 'object' THEN p_file -> 'exif' ELSE '{}'::jsonb END;
  v_id uuid;
  v_dup boolean := false;
BEGIN
  SELECT * INTO l FROM public.thread_vehicle_links WHERE id = p_link_id;
  IF l.id IS NULL OR l.status <> 'linked' THEN RAISE EXCEPTION 'thread_relay: link % is not linked', p_link_id USING ERRCODE = '42501'; END IF;
  IF v_sha IS NULL OR v_sha !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'thread_relay: sha256' USING ERRCODE = '22023'; END IF;
  IF v_path IS NULL OR v_path !~ ('^user-documents/' || l.operator_user_id || '/thread-relay/' || v_sha || '/[A-Za-z0-9._ -]{1,120}$') THEN
    RAISE EXCEPTION 'thread_relay: storage_path must be user-documents/<operator>/thread-relay/<sha256>/<file>' USING ERRCODE = '22023';
  END IF;
  IF v_att IS NULL OR v_att !~ '^[A-Za-z0-9:_-]{1,120}$' THEN RAISE EXCEPTION 'thread_relay: attachment_guid' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_file ->> 'mime_type', '') !~ '^image/' THEN RAISE EXCEPTION 'thread_relay: images only' USING ERRCODE = '22023'; END IF;

  SELECT id INTO v_id FROM public.vehicle_images
   WHERE vehicle_id = l.vehicle_id AND file_hash = v_sha AND coalesce(is_superseded, false) = false LIMIT 1;
  IF v_id IS NOT NULL THEN
    v_dup := true;
  ELSE
    INSERT INTO public.vehicle_images (vehicle_id, image_url, storage_path, file_hash, file_name, filename, file_size,
      mime_type, source, is_external, exif_data, taken_at, ingest_kind, image_medium, photographer_attribution,
      is_sensitive, sensitive_type, ai_processing_status, vision_gate_status, vision_gate_agent_reasoning)
    VALUES (l.vehicle_id, '', v_path, v_sha, left(p_file ->> 'file_name', 120), left(p_file ->> 'file_name', 120),
      nullif(p_file ->> 'size_bytes', '')::bigint, left(p_file ->> 'mime_type', 64), 'imessage_thread', true,
      v_exif || jsonb_build_object('thread_relay', jsonb_build_object('link_id', l.id, 'attachment_guid', v_att,
        'message_guid', p_file ->> 'message_guid', 'received_at', p_file ->> 'received_at', 'taken_at_basis', p_file ->> 'taken_at_basis')),
      nullif(p_file ->> 'taken_at', '')::timestamptz, 'import', 'received',
      CASE WHEN l.witness_contributor_id IS NOT NULL THEN 'contributor:' || l.witness_contributor_id ELSE 'thread:' || l.id END,
      true, 'private_thread', 'skipped', 'review_needed',
      'thread_relay_v1: received in a private message thread; held private until a person publishes it')
    RETURNING id INTO v_id;
  END IF;
  PERFORM public.thread_relay_record_item_v1(l.id, 'att:' || v_att, 'attachment', 'image',
    coalesce(nullif(p_file ->> 'received_at', '')::timestamptz, now()), NULL, CASE WHEN v_dup THEN 'duplicate:' || v_id END);
  RETURN jsonb_build_object('image_id', v_id, 'duplicate', v_dup);
END $$;

CREATE OR REPLACE FUNCTION public.thread_relay_record_call_v1(p_link_id uuid, p_call jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE l public.thread_vehicle_links; v_id uuid;
BEGIN
  SELECT * INTO l FROM public.thread_vehicle_links WHERE id = p_link_id;
  IF l.id IS NULL OR l.status <> 'linked' THEN RAISE EXCEPTION 'thread_relay: link % is not linked', p_link_id USING ERRCODE = '42501'; END IF;
  INSERT INTO public.thread_calls (link_id, vehicle_id, call_uid, started_at, duration_s, direction, answered, service)
  VALUES (l.id, l.vehicle_id, p_call ->> 'call_uid', (p_call ->> 'started_at')::timestamptz, (p_call ->> 'duration_s')::numeric,
    p_call ->> 'direction', (p_call ->> 'answered')::boolean, coalesce(p_call ->> 'service', 'other'))
  ON CONFLICT (call_uid) DO NOTHING
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('call_id', v_id, 'duplicate', v_id IS NULL);
END $$;

CREATE OR REPLACE FUNCTION public.thread_relay_run_v1(p_run_id uuid, p_launched_by text, p_ok boolean DEFAULT NULL,
  p_counts jsonb DEFAULT NULL, p_error text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid := p_run_id;
BEGIN
  IF v_id IS NULL THEN
    INSERT INTO public.thread_relay_runs (launched_by) VALUES (p_launched_by) RETURNING id INTO v_id;
  ELSE
    UPDATE public.thread_relay_runs SET finished_at = now(), ok = p_ok, counts = coalesce(p_counts, '{}'::jsonb),
      error = left(p_error, 500) WHERE id = v_id;
  END IF;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.thread_relay_health_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'runs_24h', (SELECT count(*) FROM public.thread_relay_runs WHERE started_at > now() - interval '24 hours'),
    'failed_24h', (SELECT count(*) FROM public.thread_relay_runs WHERE started_at > now() - interval '24 hours' AND ok IS FALSE),
    'newest_run', (SELECT max(started_at) FROM public.thread_relay_runs),
    'newest_ok_launchd_run', (SELECT max(started_at) FROM public.thread_relay_runs WHERE ok AND launched_by = 'launchd'),
    'last_error', (SELECT error FROM public.thread_relay_runs WHERE error IS NOT NULL ORDER BY started_at DESC LIMIT 1),
    'links', (SELECT coalesce(jsonb_object_agg(status, n), '{}') FROM (SELECT status, count(*) n FROM public.thread_vehicle_links GROUP BY 1) s),
    'items_24h', (SELECT coalesce(jsonb_object_agg(disposition, n), '{}') FROM (SELECT disposition, count(*) n FROM public.thread_relay_items
                   WHERE created_at > now() - interval '24 hours' GROUP BY 1) s),
    'calls_24h', (SELECT count(*) FROM public.thread_calls WHERE recorded_at > now() - interval '24 hours'),
    'newest_item', (SELECT max(created_at) FROM public.thread_relay_items),
    'newest_call', (SELECT max(recorded_at) FROM public.thread_calls))
$$;

-- 10. Bind a photo to a claim it witnesses ---------------------------------------------------------------------------------
-- The insert projection (project_observation_image_witness) only binds a NEW observation's own structured_data.image_id.
-- This binds an existing claim to a photo that shows it, same vehicle, both current, attributed to the binding agent.
CREATE OR REPLACE FUNCTION public.bind_observation_image_witness_v1(p_observation_id uuid, p_image_id uuid,
  p_witness_role text, p_agent_key text, p_notes text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o record; i record; v_id uuid;
BEGIN
  IF p_witness_role NOT IN ('primary', 'context') THEN RAISE EXCEPTION 'witness role must be primary or context' USING ERRCODE = '22023'; END IF;
  IF nullif(btrim(p_agent_key), '') IS NULL OR nullif(btrim(p_notes), '') IS NULL THEN
    RAISE EXCEPTION 'a binding names its agent and why' USING ERRCODE = '22023';
  END IF;
  SELECT id, vehicle_id, is_superseded INTO o FROM public.vehicle_observations WHERE id = p_observation_id;
  SELECT id, vehicle_id, is_superseded, taken_at, exif_data INTO i FROM public.vehicle_images WHERE id = p_image_id;
  IF o.id IS NULL OR i.id IS NULL THEN RAISE EXCEPTION 'observation or image not found' USING ERRCODE = '23503'; END IF;
  IF o.vehicle_id IS DISTINCT FROM i.vehicle_id OR o.vehicle_id IS NULL THEN
    RAISE EXCEPTION 'observation_image_vehicle_mismatch' USING ERRCODE = '23514';
  END IF;
  IF coalesce(o.is_superseded, false) OR coalesce(i.is_superseded, false) THEN
    RAISE EXCEPTION 'a superseded row cannot witness or be witnessed' USING ERRCODE = '23514';
  END IF;
  INSERT INTO public.observation_witnesses (observation_id, image_id, witness_role, capture_method, image_timestamp,
    attestation_notes, added_by_agent_key)
  VALUES (o.id, i.id, p_witness_role,
    CASE WHEN i.taken_at IS NOT NULL AND coalesce(i.exif_data, '{}'::jsonb) ? 'DateTimeOriginal' THEN 'photo_with_exif' ELSE 'photo_no_exif' END,
    i.taken_at, left(p_notes, 500), left(p_agent_key, 120))
  ON CONFLICT (observation_id, image_id, witness_role) DO NOTHING
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

REVOKE ALL ON FUNCTION public.thread_relay_rules_v1(), public.thread_relay_vocab_v1(uuid),
  public.thread_relay_propose_link_v1(uuid, text, text[], uuid, text, jsonb, timestamptz), public.thread_relay_links_v1(uuid),
  public.thread_relay_record_item_v1(uuid, text, text, text, timestamptz, uuid, text), public.thread_relay_land_image_v1(uuid, jsonb),
  public.thread_relay_record_call_v1(uuid, jsonb), public.thread_relay_run_v1(uuid, text, boolean, jsonb, text),
  public.thread_relay_health_v1(), public.bind_observation_image_witness_v1(uuid, uuid, text, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.thread_relay_rules_v1(), public.thread_relay_vocab_v1(uuid),
  public.thread_relay_propose_link_v1(uuid, text, text[], uuid, text, jsonb, timestamptz), public.thread_relay_links_v1(uuid),
  public.thread_relay_record_item_v1(uuid, text, text, text, timestamptz, uuid, text), public.thread_relay_land_image_v1(uuid, jsonb),
  public.thread_relay_record_call_v1(uuid, jsonb), public.thread_relay_run_v1(uuid, text, boolean, jsonb, text),
  public.thread_relay_health_v1(), public.bind_observation_image_witness_v1(uuid, uuid, text, text, text)
  TO service_role;

-- 11. get_daily_work_receipt (anon-executable) listed every photo of a public vehicle's day with its file name and
-- caption, sensitive or not. Live body (read 2026-12-02 19:30Z) with one predicate added.
CREATE OR REPLACE FUNCTION public.get_daily_work_receipt(p_vehicle_id uuid, p_date date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
  v_uid uuid := auth.uid();
  v_money boolean := false;
  v_visible boolean := false;
  v_session_id uuid;
  v_vehicle_info jsonb;
  v_photos jsonb;
  v_receipts jsonb;
  v_events jsonb;
  v_line_items jsonb;
  v_session_info jsonb;
BEGIN
  -- Get vehicle info
  SELECT jsonb_build_object(
    'id', v.id,
    'year', v.year,
    'make', v.make,
    'model', v.model,
    'vin', v.vin,
    'trim', v.trim
  ) INTO v_vehicle_info
  FROM vehicles v WHERE v.id = p_vehicle_id;

  IF v_vehicle_info IS NULL THEN
    RETURN jsonb_build_object('error', 'Vehicle not found');
  END IF;

  -- Money is the owner's (owner rule, 2026-09-28): costs, receipts and line-item prices reach the
  -- signed-in owner, uploader or a contributor with access; every other caller gets the same record
  -- with its money masked. A private vehicle reads as NULL for anyone its policies exclude.
  SELECT v_uid IS NOT NULL AND (v.user_id = v_uid OR v.owner_id = v_uid OR v.uploaded_by = v_uid
           OR public.vehicle_user_has_access(v.id, v_uid)),
         coalesce(v.is_public, false)
    INTO v_money, v_visible
  FROM vehicles v WHERE v.id = p_vehicle_id;
  IF NOT (coalesce(v_visible, false) OR coalesce(v_money, false)) THEN
    RETURN NULL;
  END IF;

  -- Get work session for this date (if exists)
  SELECT id INTO v_session_id
  FROM work_sessions
  WHERE vehicle_id = p_vehicle_id
  AND session_date = p_date
  LIMIT 1;

  -- Get session info
  SELECT jsonb_build_object(
    'id', ws.id,
    'title', ws.title,
    'session_date', ws.session_date,
    'start_time', ws.start_time,
    'end_time', ws.end_time,
    'duration_minutes', ws.duration_minutes,
    'work_type', ws.work_type,
    'work_description', ws.work_description,
    'status', ws.status,
    'total_parts_cost', ws.total_parts_cost,
    'total_labor_cost', ws.total_labor_cost,
    'total_job_cost', ws.total_job_cost,
    'image_count', ws.image_count
  ) INTO v_session_info
  FROM work_sessions ws
  WHERE ws.id = v_session_id;

  -- Get photos for this date (with thumbnails)
  -- FILTER: exclude gate-rejected, personal, duplicate, and superseded images.
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', vi.id,
      'image_url', vi.image_url,
      'thumbnail_url', COALESCE(vi.thumbnail_url, vi.image_url),
      'taken_at', vi.taken_at,
      'source', vi.source,
      'file_name', vi.file_name,
      'area', vi.area,
      'part', vi.part,
      'operation', vi.operation,
      'fabrication_stage', vi.fabrication_stage,
      'image_type', vi.image_type,
      'category', vi.category,
      'caption', vi.caption
    ) ORDER BY vi.taken_at
  ), '[]'::jsonb) INTO v_photos
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
  AND vi.taken_at::date = p_date
  AND (vi.vision_gate_status IS NULL OR vi.vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
  AND vi.is_duplicate IS NOT TRUE
  AND vi.is_superseded IS NOT TRUE
  -- A sensitive photo (a document, a private thread photo) reaches only the tied viewers (20261202221500).
  AND (vi.is_sensitive IS NOT TRUE OR v_money);

  -- Get receipts/parts for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', r.id,
      'vendor_name', r.vendor_name,
      'receipt_date', r.receipt_date,
      'total', r.total,
      'total_amount', r.total_amount,
      'items', r.raw_json->'items',
      'order_number', COALESCE(r.raw_json->>'order_number', r.invoice_number),
      'payment_method', r.payment_method
    ) ORDER BY r.vendor_name
  ), '[]'::jsonb) INTO v_receipts
  FROM receipts r
  WHERE r.vehicle_id = p_vehicle_id
  AND r.receipt_date = p_date;

  -- Get component events for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', ce.id,
      'event_type', ce.event_type,
      'event_date', ce.event_date,
      'description', ce.description,
      'component_table', ce.component_table,
      'cost_cents', ce.cost_cents,
      'work_order_id', ce.work_order_id
    ) ORDER BY ce.event_date
  ), '[]'::jsonb) INTO v_events
  FROM component_events ce
  WHERE ce.work_order_id IN (
    SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
  )
  AND ce.event_date = p_date;

  -- Get work order line items that are relevant to this date's events
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'line_number', li.line_number,
      'task_type', li.task_type,
      'task_description', li.task_description,
      'hours_labor', li.hours_labor,
      'parts_cost_cents', li.parts_cost_cents,
      'total_cost_cents', li.total_cost_cents,
      'status', li.status,
      'notes', li.notes
    ) ORDER BY li.line_number
  ), '[]'::jsonb) INTO v_line_items
  FROM work_order_line_items li
  WHERE li.component_event_id IN (
    SELECT ce.id FROM component_events ce
    WHERE ce.work_order_id IN (
      SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
    )
    AND ce.event_date = p_date
  );

  -- Build the final receipt
  result := jsonb_build_object(
    'receipt_date', p_date,
    'vehicle', v_vehicle_info,
    'work_session', COALESCE(v_session_info, 'null'::jsonb),
    'photos', v_photos,
    'photo_count', jsonb_array_length(v_photos),
    'receipts', v_receipts,
    'parts_count', (
      SELECT COALESCE(sum(jsonb_array_length(r.raw_json->'items')), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'parts_total', (
      SELECT COALESCE(sum(r.total::numeric), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'component_events', v_events,
    'line_items', v_line_items,
    'summary', jsonb_build_object(
      'has_photos', jsonb_array_length(v_photos) > 0,
      'has_parts', jsonb_array_length(v_receipts) > 0,
      'has_events', jsonb_array_length(v_events) > 0,
      'has_session', v_session_id IS NOT NULL,
      'activity_level', CASE
        WHEN jsonb_array_length(v_photos) > 20 THEN 'heavy'
        WHEN jsonb_array_length(v_photos) > 5 THEN 'moderate'
        WHEN jsonb_array_length(v_photos) > 0 THEN 'light'
        WHEN jsonb_array_length(v_receipts) > 0 THEN 'parts_only'
        ELSE 'no_activity'
      END
    )
  );

  IF NOT coalesce(v_money, false) THEN
    result := public.jsonb_mask_money(result);
  END IF;
  RETURN result || jsonb_build_object('money_masked', NOT coalesce(v_money, false));
END;
$function$;

-- 12. auto_group_photos_into_events (BEFORE INSERT on vehicle_images) put every dated photo into a timeline_events row
-- ("N photos from <date>", public read). Live body (read 2026-12-02 19:40Z) with one early return added for sensitive rows.
CREATE OR REPLACE FUNCTION public.auto_group_photos_into_events()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ev uuid; photo_date date; existing_count int; nb uuid;
begin
  -- An explicit source capture awaiting a supplied review is not a work event.
  if NEW.ai_scan_metadata#>>'{processing_policy,mode}'='subscription_review' then return NEW; end if;
  if NEW.taken_at is null then return NEW; end if;
  -- A sensitive photo (a document, a private thread photo) is not a public work event (20261202221500).
  if coalesce(NEW.is_sensitive, false) then return NEW; end if;
  photo_date := date(NEW.taken_at);

  if NEW.vehicle_id is null then
    -- session grouping: nearest same-user unfiled neighbour within 20 min that already has a pending event
    select vi.timeline_event_id into nb
      from vehicle_images vi
     where NEW.user_id is not null and vi.user_id = NEW.user_id and vi.vehicle_id is null and vi.timeline_event_id is not null
       and vi.taken_at between NEW.taken_at - interval '20 minutes' and NEW.taken_at + interval '20 minutes'
     order by abs(extract(epoch from vi.taken_at - NEW.taken_at)) limit 1;
    if nb is not null then
      select te.id into ev from timeline_events te where te.id = nb and te.vehicle_id is null and te.event_type = 'pending_analysis';
    end if;
  else
    select id into ev from timeline_events where vehicle_id = NEW.vehicle_id and event_date = photo_date limit 1;
  end if;

  if ev is not null then
    select coalesce(array_length(coalesce(image_urls, array[]::text[]), 1), 0) into existing_count from timeline_events where id = ev;
    update timeline_events set
      image_urls = coalesce(image_urls, array[]::text[]) || array[NEW.image_url],
      metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object('photo_count', existing_count + 1, 'last_photo_added', now(),
                   'session_start', least(coalesce((metadata->>'session_start')::timestamptz, NEW.taken_at), NEW.taken_at),
                   'session_end', greatest(coalesce((metadata->>'session_end')::timestamptz, NEW.taken_at), NEW.taken_at)),
      title = (existing_count + 1) || ' photos from ' || to_char(photo_date, 'Mon DD, YYYY')
    where id = ev;
    NEW.timeline_event_id := ev;
  else
    insert into timeline_events (vehicle_id, user_id, event_type, source, event_date, title, description, image_urls, metadata)
    values (NEW.vehicle_id, NEW.user_id, 'pending_analysis', 'photo_upload', photo_date,
            '1 photo from ' || to_char(photo_date, 'Mon DD, YYYY'), 'AI analysis pending', array[NEW.image_url],
            jsonb_build_object('photo_count', 1, 'needs_ai_analysis', true, 'device_fingerprint', NEW.exif_data->'camera', 'created_at', now(),
                               'session_start', NEW.taken_at, 'session_end', NEW.taken_at,
                               'unresolved', NEW.vehicle_id is null))
    returning id into ev;
    NEW.timeline_event_id := ev;
  end if;
  return NEW;
end $function$;

-- 13. get_vehicle_contribution_days (anon-executable, no visibility test of its own) counted every dated photo by day,
-- sensitive or not. Live body (read 2026-12-02 19:55Z) with one predicate added.
CREATE OR REPLACE FUNCTION public.get_vehicle_contribution_days(p_vehicle_id uuid)
 RETURNS TABLE(day date, kind text, n integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT vi.taken_at::date AS day, 'photo'::text AS kind, count(*)::int AS n
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
    AND vi.taken_at IS NOT NULL
    AND vi.taken_at >= '2000-01-01'          -- bogus-EXIF floor
    AND COALESCE(vi.is_duplicate, false) = false
    -- a sensitive photo (a document, a private thread photo) is not a public day (20261202221500)
    AND (COALESCE(vi.is_sensitive, false) = false OR public.vehicle_viewer_tied(p_vehicle_id))
  GROUP BY 1
  UNION ALL
  SELECT ws.session_date, 'work', count(*)::int
  FROM work_sessions ws
  WHERE ws.vehicle_id = p_vehicle_id AND ws.session_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT vte.event_date, 'event', count(*)::int
  FROM vehicle_timeline_events vte
  WHERE vte.vehicle_id = p_vehicle_id AND vte.event_date >= '2000-01-01'
  GROUP BY 1
  UNION ALL
  SELECT l.page_date, 'document', count(*)::int
  FROM receipt_vehicle_links l
  JOIN receipts r ON r.id = l.receipt_id
  WHERE l.vehicle_id = p_vehicle_id AND l.status = 'linked' AND l.retired_at IS NULL
    AND l.page_date IS NOT NULL AND l.page_date >= '2000-01-01'
    AND COALESCE(r.is_superseded, false) = false AND r.duplicate_of IS NULL
  GROUP BY 1;
$function$;

-- 14. get_vehicle_work_dates (anon-executable) counted every photo in the range, sensitive or not. Live body (read
-- 2026-12-02 19:55Z) with one predicate added.
CREATE OR REPLACE FUNCTION public.get_vehicle_work_dates(p_vehicle_id uuid, p_start_date date DEFAULT '2026-02-27'::date, p_end_date date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
  v_out jsonb;
  v_uid uuid := auth.uid();
  v_money boolean := false;
  v_visible boolean := false;
BEGIN
  -- Money is the owner's (owner rule, 2026-09-28): costs, receipts and line-item prices reach the
  -- signed-in owner, uploader or a contributor with access; every other caller gets the same record
  -- with its money masked. A private vehicle reads as NULL for anyone its policies exclude.
  SELECT v_uid IS NOT NULL AND (v.user_id = v_uid OR v.owner_id = v_uid OR v.uploaded_by = v_uid
           OR public.vehicle_user_has_access(v.id, v_uid)),
         coalesce(v.is_public, false)
    INTO v_money, v_visible
  FROM vehicles v WHERE v.id = p_vehicle_id;
  IF NOT (coalesce(v_visible, false) OR coalesce(v_money, false)) THEN
    RETURN NULL;
  END IF;

  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'date', ws.session_date,
      'title', ws.title,
      'work_type', ws.work_type,
      'image_count', ws.image_count,
      'duration_minutes', ws.duration_minutes,
      'total_parts_cost', ws.total_parts_cost,
      'has_receipts', ws.total_parts_cost > 0,
      'work_description', ws.work_description,
      'status', ws.status
    ) ORDER BY ws.session_date
  ), '[]'::jsonb) INTO result
  FROM work_sessions ws
  WHERE ws.vehicle_id = p_vehicle_id
  AND ws.session_date BETWEEN p_start_date AND p_end_date;

  v_out := jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'date_range', jsonb_build_object('start', p_start_date, 'end', p_end_date),
    'total_sessions', jsonb_array_length(result),
    'total_photos', (
      SELECT count(*) FROM vehicle_images
      WHERE vehicle_id = p_vehicle_id
      AND taken_at::date BETWEEN p_start_date AND p_end_date
      AND (vision_gate_status IS NULL OR vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
      AND is_duplicate IS NOT TRUE
      AND is_superseded IS NOT TRUE
      AND (is_sensitive IS NOT TRUE OR v_money)
    ),
    'total_parts_spend', (
      SELECT COALESCE(sum(total::numeric), 0)
      FROM receipts
      WHERE vehicle_id = p_vehicle_id
      AND receipt_date BETWEEN p_start_date AND p_end_date AND NOT public.receipt_doc_kind_quoted(document_kind)
    ),
    'sessions', result
  );
  IF NOT coalesce(v_money, false) THEN
    v_out := public.jsonb_mask_money(v_out);
  END IF;
  RETURN v_out || jsonb_build_object('money_masked', NOT coalesce(v_money, false));
END;
$function$;
