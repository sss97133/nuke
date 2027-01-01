-- Content drafted by a person's own connected agent, owned by that person, public only after they approve it.
--
-- Rows:
--   content_patterns         rule rows: one per post pattern (pattern_key), its hook template and its typed blanks
--                            (blanks: {"name": "number" | "label"}). Written by the service role only. No rows are
--                            seeded here: the pattern library is the owner's to fill.
--   content_source_readers   rule rows: the public readers a number may cite (reader_key), and for a row reader the
--                            table its ids are checked against for public visibility.
--   agent_content_drafts     one row per drafted post: owner_user_id and api_key_id come from the key row, never from
--                            the request; agent (assistant_platforms key via api_key_agent) and model are recorded;
--                            status draft -> approved | withdrawn. vehicle_id names the car a post is about (null for
--                            a market post); the key's person must pass user_can_edit_vehicle on it.
--   agent_content_photos     the photos a draft uses, in order (PK draft_id, position). Each must pass
--                            owner_confirmed_photo(image, car, person): the key's person picked this photo of theirs for
--                            this car, it is still there, and it is neither sensitive nor superseded (the owner photo
--                            intake, 20261217160000, owns that signal; this migration only calls it).
--   agent_content_drafts.sources  the data the post cites, for its comments: an array of {label, url, source, n,
--                            date_from, date_to}; at least one entry whenever the post shows a number (CHECK on the shape,
--                            and the commit-time completeness trigger for the requirement).
--   agent_content_blanks     one row per filled blank (PK draft_id, blank_key). A number carries its reader, its source
--                            row ids or reader arguments, and its sample size; a CHECK refuses a number without them.
-- Writers: submit_agent_content_draft (service role only: the edge function passes the authenticated key's id; the
-- function itself checks the key is active, unexpired, owned by a person and holds draft:content, applies the daily
-- cap from edge_function_caller_caps to the key's person across all their keys, checks every cited row is public and
-- the car and photos are the person's, and derives the owner). Approval makes the draft public and nothing more: it
-- grants no right to repost and adds no credit line; that would be its own permission. The person moves
-- their own draft with approve_agent_content_draft / withdraw_agent_content_draft from their own session (auth.uid());
-- neither is granted to the service role, so no key, agent or job can approve.
-- Readers (RLS): the owner reads all of theirs; anyone else, signed out included, reads a draft only when it is approved
-- and everything it names is public (agent_content_draft_shown). A post about a private car stays the owner's.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $guard$
BEGIN
  IF to_regclass('public.agent_content_drafts') IS NOT NULL OR to_regclass('public.content_patterns') IS NOT NULL THEN
    RAISE EXCEPTION 'agent content tables already exist: rebuild this migration on their live definition';
  END IF;
  -- The photo signal is the owner photo intake's (20261217160000_guest_owner_photo_intake.sql): this lands after it.
  IF to_regprocedure('public.owner_confirmed_photo(uuid,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'owner_confirmed_photo(uuid, uuid, uuid) is not live yet: land the owner photo intake migration first';
  END IF;
  IF to_regprocedure('public.user_can_edit_vehicle(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'user_can_edit_vehicle(uuid, uuid) is missing';
  END IF;
END
$guard$;

CREATE TABLE public.content_patterns (
  pattern_key    text PRIMARY KEY CHECK (pattern_key ~ '^[a-z0-9][a-z0-9_.-]{1,63}$'),
  family         text NOT NULL,
  name           text NOT NULL,
  hook_template  text NOT NULL,
  blanks         jsonb NOT NULL CHECK (jsonb_typeof(blanks) = 'object' AND blanks <> '{}'::jsonb),
  created_at     timestamptz NOT NULL DEFAULT now(),
  retired_at     timestamptz
);
COMMENT ON TABLE public.content_patterns IS
  'Rule rows: one per post pattern an agent may fill (grain: pattern_key). hook_template names its blanks as {name}; '
  'blanks types each one as number (must cite a source) or label. Writer: service role. Read by submit_agent_content_draft.';

CREATE FUNCTION public.content_pattern_blanks_valid(p_template text, p_blanks jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT NOT EXISTS (SELECT 1 FROM jsonb_each_text(p_blanks) b WHERE b.value NOT IN ('number', 'label'))
     AND NOT EXISTS (SELECT 1 FROM regexp_matches(p_template, '\{([a-z_][a-z0-9_]*)\}', 'g') m WHERE NOT p_blanks ? m[1])
     AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(p_blanks) k WHERE position('{' || k || '}' IN p_template) = 0)
$$;
ALTER TABLE public.content_patterns
  ADD CONSTRAINT content_patterns_blanks_match CHECK (public.content_pattern_blanks_valid(hook_template, blanks));

CREATE TABLE public.content_source_readers (
  reader_key    text PRIMARY KEY,
  reader_kind   text NOT NULL CHECK (reader_kind IN ('rows', 'function')),
  source_table  text CHECK (source_table IN ('vehicles', 'vehicle_events')),
  description   text NOT NULL,
  CHECK ((reader_kind = 'rows') = (source_table IS NOT NULL))
);
COMMENT ON TABLE public.content_source_readers IS
  'Rule rows: the public readers a number in agent content may cite (grain: reader_key). A rows reader names the table '
  'its ids are checked against (public, undeleted vehicles only); a function reader is cited by name and arguments.';
INSERT INTO public.content_source_readers (reader_key, reader_kind, source_table, description) VALUES
  ('vehicles', 'rows', 'vehicles', 'Public, undeleted vehicles by id'),
  ('vehicle_events', 'rows', 'vehicle_events', 'Events of public, undeleted vehicles by id'),
  ('get_comps_combined', 'function', NULL, 'Comparable sales reader behind api-v1-comps'),
  ('get_market_trends', 'function', NULL, 'Market trend reader behind api-v1-market-trends');

-- One cited source, as the post's comments show it. url and n may be null or absent; the rest are required.
CREATE FUNCTION public.agent_content_sources_valid(p_sources jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT jsonb_typeof(p_sources) = 'array' AND jsonb_array_length(p_sources) <= 20
     AND NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(p_sources) e
        WHERE NOT coalesce(
              jsonb_typeof(e) = 'object'
          AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(e) k WHERE k NOT IN ('label', 'url', 'source', 'n', 'date_from', 'date_to'))
          AND jsonb_typeof(e -> 'label') = 'string' AND length(btrim(e ->> 'label')) BETWEEN 1 AND 200
          AND jsonb_typeof(e -> 'source') = 'string' AND length(btrim(e ->> 'source')) BETWEEN 1 AND 200
          AND (coalesce(jsonb_typeof(e -> 'url'), 'null') = 'null'
               OR (jsonb_typeof(e -> 'url') = 'string' AND length(e ->> 'url') <= 2000 AND (e ->> 'url') ~ '^https?://[^[:space:]]+$'))
          AND (coalesce(jsonb_typeof(e -> 'n'), 'null') = 'null'
               OR (jsonb_typeof(e -> 'n') = 'number' AND (e ->> 'n') ~ '^[1-9][0-9]{0,11}$'))
          AND jsonb_typeof(e -> 'date_from') = 'string' AND jsonb_typeof(e -> 'date_to') = 'string'
          AND (e ->> 'date_from') ~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
          AND (e ->> 'date_to') ~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
          AND (e ->> 'date_from') <= (e ->> 'date_to'), false))
$$;

CREATE TABLE public.agent_content_drafts (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  api_key_id     uuid REFERENCES public.api_keys (id) ON DELETE SET NULL,
  agent          text NOT NULL,
  model          text,
  pattern_key    text NOT NULL REFERENCES public.content_patterns (pattern_key),
  vehicle_id     uuid REFERENCES public.vehicles (id),
  sources        jsonb NOT NULL DEFAULT '[]'::jsonb CONSTRAINT agent_content_drafts_sources_shape CHECK (public.agent_content_sources_valid(sources)),
  status         text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'approved', 'withdrawn')),
  created_at     timestamptz NOT NULL DEFAULT now(),
  approved_at    timestamptz,
  withdrawn_at   timestamptz,
  CHECK ((status = 'draft' AND approved_at IS NULL) OR (status = 'approved' AND approved_at IS NOT NULL) OR status = 'withdrawn'),
  CHECK ((status = 'withdrawn') = (withdrawn_at IS NOT NULL))
);
COMMENT ON TABLE public.agent_content_drafts IS
  'Posts drafted by a person''s connected agent (grain: one draft). owner_user_id and api_key_id come from the key row '
  'in submit_agent_content_draft, never from the request. Public only when status = approved, set by the owner''s own '
  'session (approve_agent_content_draft).';
CREATE INDEX agent_content_drafts_owner_idx ON public.agent_content_drafts (owner_user_id, created_at DESC);
CREATE INDEX agent_content_drafts_vehicle_idx ON public.agent_content_drafts (vehicle_id) WHERE vehicle_id IS NOT NULL;
CREATE INDEX agent_content_drafts_key_idx ON public.agent_content_drafts (api_key_id);
CREATE INDEX agent_content_drafts_approved_idx ON public.agent_content_drafts (owner_user_id, approved_at DESC) WHERE status = 'approved';

CREATE TABLE public.agent_content_blanks (
  draft_id        uuid NOT NULL REFERENCES public.agent_content_drafts (id) ON DELETE CASCADE,
  blank_key       text NOT NULL,
  value_number    numeric,
  value_label     text,
  unit            text,
  source_reader   text REFERENCES public.content_source_readers (reader_key),
  source_row_ids  uuid[],
  reader_args     jsonb,
  sample_size     integer,
  PRIMARY KEY (draft_id, blank_key),
  CONSTRAINT agent_content_blanks_one_value CHECK ((value_number IS NULL) <> (value_label IS NULL)),
  -- A number without a source is refused here, whatever wrote it.
  CONSTRAINT agent_content_blanks_number_cited CHECK (value_number IS NULL OR (
    source_reader IS NOT NULL AND coalesce(sample_size, 0) > 0
    AND (coalesce(cardinality(source_row_ids), 0) > 0 OR coalesce(jsonb_typeof(reader_args) = 'object' AND reader_args <> '{}'::jsonb, false)))),
  CONSTRAINT agent_content_blanks_ids_bounded CHECK (coalesce(cardinality(source_row_ids), 0) <= 5000),
  -- A label is words: an amount or a share hidden in one would be an uncited number.
  CONSTRAINT agent_content_blanks_label_words CHECK (value_label IS NULL OR (
    length(value_label) BETWEEN 1 AND 120 AND value_label !~ '[$€£¥%]' AND value_label !~ '[0-9][0-9,.]{4,}'))
);
COMMENT ON TABLE public.agent_content_blanks IS
  'One filled blank of an agent content draft (grain: draft_id, blank_key). A number cites a content_source_readers '
  'reader with its row ids or arguments and a sample size (CHECK agent_content_blanks_number_cited).';

CREATE TABLE public.agent_content_photos (
  draft_id          uuid NOT NULL REFERENCES public.agent_content_drafts (id) ON DELETE CASCADE,
  position          smallint NOT NULL CHECK (position BETWEEN 1 AND 20),
  vehicle_image_id  uuid NOT NULL REFERENCES public.vehicle_images (id) ON DELETE CASCADE,
  PRIMARY KEY (draft_id, position),
  UNIQUE (draft_id, vehicle_image_id)
);
COMMENT ON TABLE public.agent_content_photos IS
  'The photos an agent content draft uses, in order (grain: draft_id, position). Written only by '
  'submit_agent_content_draft, which admits a photo only when it is on the draft''s car and the key''s person confirmed '
  'it there (owner_confirmed_photo, checked again at approval and on every public read). Deleting the photo removes it '
  'from the draft.';
CREATE INDEX agent_content_photos_image_idx ON public.agent_content_photos (vehicle_image_id);

-- Every draft fills exactly its pattern's blanks, each with the type the pattern gives it. Checked at commit, so the
-- draft and its blanks land together.
CREATE FUNCTION public.agent_content_draft_complete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  v_id uuid;
  v_pattern jsonb;
  v_template text;
  v_sources jsonb;
  v_bad text;
BEGIN
  IF TG_TABLE_NAME = 'agent_content_drafts' THEN v_id := NEW.id; ELSE v_id := NEW.draft_id; END IF;
  SELECT p.blanks, p.hook_template, d.sources INTO v_pattern, v_template, v_sources
    FROM public.agent_content_drafts d JOIN public.content_patterns p USING (pattern_key) WHERE d.id = v_id;
  IF v_pattern IS NULL THEN RETURN NULL; END IF;  -- the draft was removed in the same transaction
  SELECT string_agg(coalesce(e.key, b.blank_key), ', ') INTO v_bad
    FROM jsonb_each_text(v_pattern) e
    FULL JOIN (SELECT * FROM public.agent_content_blanks WHERE draft_id = v_id) b ON b.blank_key = e.key
   WHERE e.key IS NULL OR b.blank_key IS NULL
      OR (e.value = 'number' AND b.value_number IS NULL) OR (e.value = 'label' AND b.value_label IS NULL);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'agent content draft % does not fill its pattern''s blanks: %', v_id, v_bad USING ERRCODE = '23514';
  END IF;
  -- A post that shows a number (a number blank, or a digit in its text) cites at least one source in its comments.
  IF jsonb_array_length(v_sources) = 0
     AND (v_template ~ '[0-9]'
          OR EXISTS (SELECT 1 FROM public.agent_content_blanks b
                      WHERE b.draft_id = v_id AND (b.value_number IS NOT NULL OR b.value_label ~ '[0-9]'))) THEN
    RAISE EXCEPTION 'agent content draft % shows a number and cites no source', v_id USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER agent_content_draft_complete AFTER INSERT ON public.agent_content_drafts
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.agent_content_draft_complete();
CREATE CONSTRAINT TRIGGER agent_content_blanks_complete AFTER INSERT OR UPDATE ON public.agent_content_blanks
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.agent_content_draft_complete();

-- A draft's words and numbers never change after it lands; only its status moves, forward.
CREATE FUNCTION public.agent_content_draft_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_catalog AS $$
BEGIN
  IF TG_TABLE_NAME IN ('agent_content_blanks', 'agent_content_photos') THEN
    RAISE EXCEPTION 'a draft''s blanks and photos are immutable; withdraw the draft and submit a new one' USING ERRCODE = '42501';
  END IF;
  IF (NEW.owner_user_id, coalesce(NEW.api_key_id, OLD.api_key_id), NEW.agent, NEW.model, NEW.pattern_key, NEW.vehicle_id,
      NEW.sources, NEW.created_at)
     IS DISTINCT FROM (OLD.owner_user_id, OLD.api_key_id, OLD.agent, OLD.model, OLD.pattern_key, OLD.vehicle_id,
      OLD.sources, OLD.created_at) THEN
    -- (api_key_id may only clear, when its key is deleted.)
    RAISE EXCEPTION 'an agent content draft''s owner, key, agent, pattern, car and sources are immutable' USING ERRCODE = '42501';
  END IF;
  -- Only the owner's own session approves: no key, agent, job or service role can make a draft public.
  IF NEW.status = 'approved' AND OLD.status <> 'approved' AND auth.uid() IS DISTINCT FROM NEW.owner_user_id THEN
    RAISE EXCEPTION 'only the draft''s owner approves it' USING ERRCODE = '42501';
  END IF;
  IF OLD.status <> 'draft' AND NEW.status IS DISTINCT FROM OLD.status AND NOT (OLD.status = 'approved' AND NEW.status = 'withdrawn') THEN
    RAISE EXCEPTION 'agent content draft status % cannot become %', OLD.status, NEW.status USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER agent_content_draft_guard BEFORE UPDATE ON public.agent_content_drafts
  FOR EACH ROW EXECUTE FUNCTION public.agent_content_draft_guard();
CREATE TRIGGER agent_content_blanks_guard BEFORE UPDATE OR DELETE ON public.agent_content_blanks
  FOR EACH ROW WHEN (pg_trigger_depth() = 0) EXECUTE FUNCTION public.agent_content_draft_guard();
CREATE TRIGGER agent_content_photos_guard BEFORE UPDATE OR DELETE ON public.agent_content_photos
  FOR EACH ROW WHEN (pg_trigger_depth() = 0) EXECUTE FUNCTION public.agent_content_draft_guard();

-- The per-key daily cap's rule row. Basis: the tables are new, so there is no traffic to cut.
INSERT INTO public.edge_function_caller_caps (function_name, calls_per_user_per_day, basis, measured_from, measured_to, set_at)
VALUES ('agent-content-drafts', 50,
        'New surface on 2026-12-17: no agent content drafts existed before this migration, so no observed caller is cut. 50 drafts a person a day, across all their agents'' keys, bounds what one person reviews.',
        '2026-12-16 00:00:00+00', '2026-12-17 00:00:00+00', now())
ON CONFLICT (function_name) DO NOTHING;

-- A photo is in a draft only while owner_confirmed_photo(image, car, person) holds (owner photo intake, 20261217160000):
-- that person picked this photo of theirs for this car, it is still on that car, and it is neither sensitive nor
-- superseded. Called at submit, at approval, and on every public read (agent_content_draft_shown). No account is
-- exempt: a photo the owner has not picked waits for them.

-- A cited row is readable signed out: a public, undeleted vehicle, or an event of one.
CREATE FUNCTION public.agent_content_row_public(p_table text, p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_catalog AS $$
  SELECT CASE p_table
    WHEN 'vehicles' THEN EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_id AND v.is_public AND v.deleted_at IS NULL)
    WHEN 'vehicle_events' THEN EXISTS (SELECT 1 FROM public.vehicle_events e JOIN public.vehicles v ON v.id = e.vehicle_id
                                        WHERE e.id = p_id AND v.is_public AND v.deleted_at IS NULL)
    ELSE false END
$$;

-- An approved draft is shown to people other than its owner only while everything it names is public: its car, every
-- row a number cites, and every photo (still admissible). A post about a private car, or citing one, stays the
-- owner's alone even after approval; nothing here changes a car's is_public.
CREATE FUNCTION public.agent_content_draft_shown(p_draft_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.agent_content_drafts d
     WHERE d.id = p_draft_id AND d.status = 'approved'
       AND (d.vehicle_id IS NULL OR public.agent_content_row_public('vehicles', d.vehicle_id))
       AND NOT EXISTS (SELECT 1 FROM public.agent_content_blanks b JOIN public.content_source_readers r ON r.reader_key = b.source_reader
                         CROSS JOIN LATERAL unnest(b.source_row_ids) x(id)
                        WHERE b.draft_id = d.id AND r.reader_kind = 'rows' AND NOT public.agent_content_row_public(r.source_table, x.id))
       AND NOT EXISTS (SELECT 1 FROM public.agent_content_photos ph
                        WHERE ph.draft_id = d.id AND NOT public.owner_confirmed_photo(ph.vehicle_image_id, d.vehicle_id, d.owner_user_id)))
$$;

-- The one writer. p_api_key_id is the key the edge function authenticated; everything else about the caller is read
-- from that key row here. Error codes: 42501 refused key, P0001 cap, 22023 bad input.
CREATE FUNCTION public.submit_agent_content_draft(p_api_key_id uuid, p_pattern_key text, p_blanks jsonb, p_model text DEFAULT NULL,
                                                   p_vehicle_id uuid DEFAULT NULL, p_image_ids uuid[] DEFAULT NULL,
                                                   p_sources jsonb DEFAULT '[]'::jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_key     public.api_keys%ROWTYPE;
  v_pattern public.content_patterns%ROWTYPE;
  v_cap     integer;
  v_today   integer;
  v_id      uuid;
  v_blank   record;
  v_type    text;
  v_reader  public.content_source_readers%ROWTYPE;
  v_ids     uuid[];
  v_public  integer;
  v_agent   text;
  v_bad_img integer;
BEGIN
  SELECT * INTO v_key FROM public.api_keys WHERE id = p_api_key_id;
  IF NOT FOUND OR v_key.is_active IS NOT TRUE OR (v_key.expires_at IS NOT NULL AND v_key.expires_at <= now()) THEN
    RAISE EXCEPTION 'api key is not active' USING ERRCODE = '42501';
  END IF;
  IF v_key.user_id IS NULL THEN
    RAISE EXCEPTION 'a key that belongs to no person can read and stage, not draft content' USING ERRCODE = '42501';
  END IF;
  IF NOT coalesce(v_key.scopes, '{}') @> ARRAY['draft:content'] THEN
    RAISE EXCEPTION 'api key lacks the draft:content scope' USING ERRCODE = '42501';
  END IF;

  -- The cap counts every draft of the key's person today, across all their keys: an OAuth connection mints a new
  -- key every hour, so a count per key alone would reset with each token. The lock serialises one person's
  -- submissions, so two at once cannot both pass it.
  PERFORM pg_advisory_xact_lock(hashtextextended('agent_content_drafts:' || v_key.user_id::text, 0));
  SELECT calls_per_user_per_day INTO v_cap FROM public.edge_function_caller_caps WHERE function_name = 'agent-content-drafts';
  IF v_cap IS NULL OR v_cap <= 0 THEN
    RAISE EXCEPTION 'no daily cap rule row for agent-content-drafts' USING ERRCODE = 'P0001';
  END IF;
  SELECT count(*) INTO v_today FROM public.agent_content_drafts
   WHERE owner_user_id = v_key.user_id AND created_at >= date_trunc('day', now());
  IF v_today >= v_cap THEN
    RAISE EXCEPTION 'daily draft cap of % reached for this person''s agents', v_cap USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_pattern FROM public.content_patterns WHERE pattern_key = p_pattern_key AND retired_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'unknown pattern %', p_pattern_key USING ERRCODE = '22023'; END IF;
  IF p_blanks IS NULL OR jsonb_typeof(p_blanks) <> 'object' THEN
    RAISE EXCEPTION 'blanks must be an object keyed by blank name' USING ERRCODE = '22023';
  END IF;
  IF p_model IS NOT NULL AND length(p_model) > 120 THEN RAISE EXCEPTION 'model name too long' USING ERRCODE = '22023'; END IF;
  -- A post about one car: the key's person must be able to edit that car (the check the connector uses before anything
  -- lands on a vehicle, mcp-connector/callerRelay.ts).
  IF p_vehicle_id IS NOT NULL AND (public.user_can_edit_vehicle(p_vehicle_id, v_key.user_id) IS NOT TRUE
     OR NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL)) THEN
    RAISE EXCEPTION 'the key''s person does not own or manage that vehicle' USING ERRCODE = '42501';
  END IF;
  IF coalesce(cardinality(p_image_ids), 0) > 0 THEN
    IF p_vehicle_id IS NULL THEN RAISE EXCEPTION 'photos need the draft''s vehicle_id' USING ERRCODE = '22023'; END IF;
    IF cardinality(p_image_ids) > 20 OR cardinality(p_image_ids) <> (SELECT count(DISTINCT x) FROM unnest(p_image_ids) x) THEN
      RAISE EXCEPTION 'photos must be at most 20 distinct ids' USING ERRCODE = '22023';
    END IF;
    SELECT count(*) INTO v_bad_img FROM unnest(p_image_ids) x(id)
     WHERE NOT public.owner_confirmed_photo(x.id, p_vehicle_id, v_key.user_id);
    IF v_bad_img > 0 THEN
      RAISE EXCEPTION '% photo(s) are not confirmed by you on this vehicle', v_bad_img USING ERRCODE = '42501';
    END IF;
  END IF;

  v_agent := coalesce(public.api_key_agent(v_key.id), 'api');
  INSERT INTO public.agent_content_drafts (owner_user_id, api_key_id, agent, model, pattern_key, vehicle_id, sources)
  VALUES (v_key.user_id, v_key.id, v_agent, p_model, v_pattern.pattern_key, p_vehicle_id, coalesce(p_sources, '[]'::jsonb))
  RETURNING id INTO v_id;
  INSERT INTO public.agent_content_photos (draft_id, position, vehicle_image_id)
  SELECT v_id, x.ord, x.id FROM unnest(p_image_ids) WITH ORDINALITY x(id, ord);

  FOR v_blank IN SELECT key, value FROM jsonb_each(p_blanks) LOOP
    v_type := v_pattern.blanks ->> v_blank.key;
    IF v_type IS NULL THEN RAISE EXCEPTION 'pattern % has no blank %', p_pattern_key, v_blank.key USING ERRCODE = '22023'; END IF;
    IF jsonb_typeof(v_blank.value) <> 'object' THEN
      RAISE EXCEPTION 'blank % must be an object', v_blank.key USING ERRCODE = '22023';
    END IF;
    v_ids := NULL;
    IF v_type = 'number' THEN
      SELECT * INTO v_reader FROM public.content_source_readers WHERE reader_key = v_blank.value ->> 'source_reader';
      IF NOT FOUND THEN
        RAISE EXCEPTION 'blank % needs source_reader, one of the public readers', v_blank.key USING ERRCODE = '22023';
      END IF;
      IF jsonb_typeof(v_blank.value -> 'source_row_ids') = 'array' THEN
        SELECT array_agg(DISTINCT x::uuid) INTO v_ids FROM jsonb_array_elements_text(v_blank.value -> 'source_row_ids') x;
      END IF;
      IF v_reader.reader_kind = 'rows' THEN
        IF coalesce(cardinality(v_ids), 0) = 0 THEN
          RAISE EXCEPTION 'blank % cites reader % without row ids', v_blank.key, v_reader.reader_key USING ERRCODE = '23514';
        END IF;
        -- Every cited row is public, or is on an undeleted car the key's person owns or manages (their own private car
        -- may be cited; the draft is then shown to no one else, agent_content_draft_shown).
        IF v_reader.source_table = 'vehicles' THEN
          SELECT count(*) INTO v_public FROM public.vehicles v WHERE v.id = ANY (v_ids) AND v.deleted_at IS NULL
             AND (v.is_public OR public.user_can_edit_vehicle(v.id, v_key.user_id));
        ELSE
          SELECT count(*) INTO v_public FROM public.vehicle_events e JOIN public.vehicles v ON v.id = e.vehicle_id
           WHERE e.id = ANY (v_ids) AND v.deleted_at IS NULL AND (v.is_public OR public.user_can_edit_vehicle(v.id, v_key.user_id));
        END IF;
        IF v_public <> cardinality(v_ids) THEN
          RAISE EXCEPTION 'blank % cites % row(s) that are neither public nor yours', v_blank.key, cardinality(v_ids) - v_public USING ERRCODE = '42501';
        END IF;
      END IF;
    END IF;
    INSERT INTO public.agent_content_blanks (draft_id, blank_key, value_number, value_label, unit, source_reader, source_row_ids, reader_args, sample_size)
    VALUES (v_id, v_blank.key,
            CASE WHEN v_type = 'number' THEN (v_blank.value ->> 'value')::numeric END,
            CASE WHEN v_type = 'label' THEN v_blank.value ->> 'value' END,
            v_blank.value ->> 'unit',
            CASE WHEN v_type = 'number' THEN v_blank.value ->> 'source_reader' END,
            v_ids,
            CASE WHEN v_type = 'number' AND jsonb_typeof(v_blank.value -> 'reader_args') = 'object' THEN v_blank.value -> 'reader_args' END,
            CASE WHEN v_type = 'number' THEN (v_blank.value ->> 'sample_size')::integer END);
  END LOOP;
  SET CONSTRAINTS public.agent_content_draft_complete, public.agent_content_blanks_complete IMMEDIATE;
  RETURN v_id;
END;
$$;

-- The owner's own moves. auth.uid() is the person's session; neither function is granted to the service role.
CREATE FUNCTION public.approve_agent_content_draft(p_draft_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in to approve your own drafts' USING ERRCODE = '42501'; END IF;
  IF EXISTS (SELECT 1 FROM public.agent_content_photos ph JOIN public.agent_content_drafts d ON d.id = ph.draft_id
              WHERE d.id = p_draft_id AND d.owner_user_id = auth.uid()
                AND NOT public.owner_confirmed_photo(ph.vehicle_image_id, d.vehicle_id, d.owner_user_id)) THEN
    RAISE EXCEPTION 'a photo in this draft is no longer confirmed on its car' USING ERRCODE = '42501';
  END IF;
  UPDATE public.agent_content_drafts SET status = 'approved', approved_at = now()
   WHERE id = p_draft_id AND owner_user_id = auth.uid() AND status = 'draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'no draft of yours with that id is waiting' USING ERRCODE = '42501'; END IF;
END;
$$;

CREATE FUNCTION public.withdraw_agent_content_draft(p_draft_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in to withdraw your own drafts' USING ERRCODE = '42501'; END IF;
  UPDATE public.agent_content_drafts SET status = 'withdrawn', withdrawn_at = now()
   WHERE id = p_draft_id AND owner_user_id = auth.uid() AND status IN ('draft', 'approved');
  IF NOT FOUND THEN RAISE EXCEPTION 'no draft of yours with that id' USING ERRCODE = '42501'; END IF;
END;
$$;

-- Grants and row security. No API role writes these tables directly, the service role included: rows land only
-- through submit_agent_content_draft and move only through the two owner functions (all SECURITY DEFINER).
ALTER TABLE public.content_patterns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.content_source_readers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_content_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_content_blanks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agent_content_photos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.content_patterns, public.content_source_readers, public.agent_content_drafts, public.agent_content_blanks,
  public.agent_content_photos FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.content_patterns, public.content_source_readers, public.agent_content_drafts, public.agent_content_blanks,
  public.agent_content_photos TO anon, authenticated;
REVOKE ALL ON public.agent_content_drafts, public.agent_content_blanks, public.agent_content_photos FROM service_role;
GRANT SELECT ON public.agent_content_drafts, public.agent_content_blanks, public.agent_content_photos TO service_role;
GRANT ALL ON public.content_patterns, public.content_source_readers TO service_role;

CREATE POLICY content_patterns_read ON public.content_patterns FOR SELECT TO anon, authenticated USING (retired_at IS NULL);
CREATE POLICY content_source_readers_read ON public.content_source_readers FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY agent_content_drafts_read ON public.agent_content_drafts FOR SELECT TO anon, authenticated
  USING (owner_user_id = (SELECT auth.uid()) OR (status = 'approved' AND public.agent_content_draft_shown(id)));
CREATE POLICY agent_content_blanks_read ON public.agent_content_blanks FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.agent_content_drafts d WHERE d.id = draft_id
                  AND (d.owner_user_id = (SELECT auth.uid()) OR (d.status = 'approved' AND public.agent_content_draft_shown(d.id)))));
CREATE POLICY agent_content_photos_read ON public.agent_content_photos FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.agent_content_drafts d WHERE d.id = draft_id
                  AND (d.owner_user_id = (SELECT auth.uid()) OR (d.status = 'approved' AND public.agent_content_draft_shown(d.id)))));

REVOKE ALL ON FUNCTION public.submit_agent_content_draft(uuid, text, jsonb, text, uuid, uuid[], jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_agent_content_draft(uuid, text, jsonb, text, uuid, uuid[], jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.approve_agent_content_draft(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.withdraw_agent_content_draft(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.approve_agent_content_draft(uuid), public.withdraw_agent_content_draft(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.agent_content_draft_complete(), public.agent_content_draft_guard() FROM PUBLIC, anon, authenticated;
COMMENT ON COLUMN public.agent_content_drafts.sources IS
  'The data the post cites, shown in its comments: [{label, url|null, source, n|null, date_from, date_to}] (ISO dates). '
  'At least one entry whenever the post shows a number. Set by submit_agent_content_draft; never changes.';
REVOKE ALL ON FUNCTION public.agent_content_row_public(text, uuid) FROM PUBLIC, anon, authenticated;
-- The read policies call it for every reader; it answers one boolean per draft id.
REVOKE ALL ON FUNCTION public.agent_content_draft_shown(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.agent_content_draft_shown(uuid) TO anon, authenticated, service_role;
