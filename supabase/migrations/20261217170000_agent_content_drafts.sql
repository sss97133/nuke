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
--                            status draft -> approved | withdrawn.
--   agent_content_blanks     one row per filled blank (PK draft_id, blank_key). A number carries its reader, its source
--                            row ids or reader arguments, and its sample size; a CHECK refuses a number without them.
-- Writers: submit_agent_content_draft (service role only: the edge function passes the authenticated key's id; the
-- function itself checks the key is active, unexpired, owned by a person and holds draft:content, applies the per-key
-- daily cap from edge_function_caller_caps, checks every cited row is public, and derives the owner). The person moves
-- their own draft with approve_agent_content_draft / withdraw_agent_content_draft from their own session (auth.uid());
-- neither is granted to the service role, so no key, agent or job can approve.
-- Readers (RLS): the owner reads all of theirs; everyone, signed out included, reads approved rows only.
SET statement_timeout = '30s';
SET lock_timeout = '10s';

DO $guard$
BEGIN
  IF to_regclass('public.agent_content_drafts') IS NOT NULL OR to_regclass('public.content_patterns') IS NOT NULL THEN
    RAISE EXCEPTION 'agent content tables already exist: rebuild this migration on their live definition';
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

CREATE TABLE public.agent_content_drafts (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  api_key_id     uuid REFERENCES public.api_keys (id) ON DELETE SET NULL,
  agent          text NOT NULL,
  model          text,
  pattern_key    text NOT NULL REFERENCES public.content_patterns (pattern_key),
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
CREATE INDEX agent_content_drafts_key_day_idx ON public.agent_content_drafts (api_key_id, created_at);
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
    AND (coalesce(cardinality(source_row_ids), 0) > 0 OR (reader_args IS NOT NULL AND jsonb_typeof(reader_args) = 'object')))),
  CONSTRAINT agent_content_blanks_ids_bounded CHECK (coalesce(cardinality(source_row_ids), 0) <= 5000),
  -- A label is words: an amount or a share hidden in one would be an uncited number.
  CONSTRAINT agent_content_blanks_label_words CHECK (value_label IS NULL OR (
    length(value_label) BETWEEN 1 AND 120 AND value_label !~ '[$€£¥%]' AND value_label !~ '[0-9][0-9,.]{4,}'))
);
COMMENT ON TABLE public.agent_content_blanks IS
  'One filled blank of an agent content draft (grain: draft_id, blank_key). A number cites a content_source_readers '
  'reader with its row ids or arguments and a sample size (CHECK agent_content_blanks_number_cited).';

-- Every draft fills exactly its pattern's blanks, each with the type the pattern gives it. Checked at commit, so the
-- draft and its blanks land together.
CREATE FUNCTION public.agent_content_draft_complete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_catalog AS $$
DECLARE
  v_id uuid;
  v_pattern jsonb;
  v_bad text;
BEGIN
  IF TG_TABLE_NAME = 'agent_content_drafts' THEN v_id := NEW.id; ELSE v_id := NEW.draft_id; END IF;
  SELECT p.blanks INTO v_pattern FROM public.agent_content_drafts d JOIN public.content_patterns p USING (pattern_key) WHERE d.id = v_id;
  IF v_pattern IS NULL THEN RETURN NULL; END IF;  -- the draft was removed in the same transaction
  SELECT string_agg(coalesce(e.key, b.blank_key), ', ') INTO v_bad
    FROM jsonb_each_text(v_pattern) e
    FULL JOIN (SELECT * FROM public.agent_content_blanks WHERE draft_id = v_id) b ON b.blank_key = e.key
   WHERE e.key IS NULL OR b.blank_key IS NULL
      OR (e.value = 'number' AND b.value_number IS NULL) OR (e.value = 'label' AND b.value_label IS NULL);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'agent content draft % does not fill its pattern''s blanks: %', v_id, v_bad USING ERRCODE = '23514';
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
  IF TG_TABLE_NAME = 'agent_content_blanks' THEN
    RAISE EXCEPTION 'agent content blanks are immutable; withdraw the draft and submit a new one' USING ERRCODE = '42501';
  END IF;
  IF (NEW.owner_user_id, NEW.api_key_id, NEW.agent, NEW.model, NEW.pattern_key, NEW.created_at)
     IS DISTINCT FROM (OLD.owner_user_id, OLD.api_key_id, OLD.agent, OLD.model, OLD.pattern_key, OLD.created_at)
     AND NOT (NEW.api_key_id IS NULL AND OLD.api_key_id IS NOT NULL
              AND (NEW.owner_user_id, NEW.agent, NEW.model, NEW.pattern_key, NEW.created_at)
                  IS NOT DISTINCT FROM (OLD.owner_user_id, OLD.agent, OLD.model, OLD.pattern_key, OLD.created_at)) THEN
    RAISE EXCEPTION 'an agent content draft''s owner, key, agent and pattern are immutable' USING ERRCODE = '42501';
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

-- The per-key daily cap's rule row. Basis: the tables are new, so there is no traffic to cut.
INSERT INTO public.edge_function_caller_caps (function_name, calls_per_user_per_day, basis, measured_from, measured_to, set_at)
VALUES ('agent-content-drafts', 50,
        'New surface on 2026-12-17: no agent content drafts existed before this migration, so no observed caller is cut. 50 drafts a key a day bounds what one person reviews.',
        '2026-12-16 00:00:00+00', '2026-12-17 00:00:00+00', now())
ON CONFLICT (function_name) DO NOTHING;

-- The one writer. p_api_key_id is the key the edge function authenticated; everything else about the caller is read
-- from that key row here. Error codes: 42501 refused key, P0001 cap, 22023 bad input.
CREATE FUNCTION public.submit_agent_content_draft(p_api_key_id uuid, p_pattern_key text, p_blanks jsonb, p_model text DEFAULT NULL)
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
BEGIN
  -- FOR UPDATE serialises one key's submissions, so two at once cannot both pass the cap.
  SELECT * INTO v_key FROM public.api_keys WHERE id = p_api_key_id FOR UPDATE;
  IF NOT FOUND OR v_key.is_active IS NOT TRUE OR (v_key.expires_at IS NOT NULL AND v_key.expires_at <= now()) THEN
    RAISE EXCEPTION 'api key is not active' USING ERRCODE = '42501';
  END IF;
  IF v_key.user_id IS NULL THEN
    RAISE EXCEPTION 'a key that belongs to no person can read and stage, not draft content' USING ERRCODE = '42501';
  END IF;
  IF NOT coalesce(v_key.scopes, '{}') @> ARRAY['draft:content'] THEN
    RAISE EXCEPTION 'api key lacks the draft:content scope' USING ERRCODE = '42501';
  END IF;

  SELECT calls_per_user_per_day INTO v_cap FROM public.edge_function_caller_caps WHERE function_name = 'agent-content-drafts';
  IF v_cap IS NULL OR v_cap <= 0 THEN
    RAISE EXCEPTION 'no daily cap rule row for agent-content-drafts' USING ERRCODE = 'P0001';
  END IF;
  SELECT count(*) INTO v_today FROM public.agent_content_drafts
   WHERE api_key_id = v_key.id AND created_at >= date_trunc('day', now());
  IF v_today >= v_cap THEN
    RAISE EXCEPTION 'daily draft cap of % reached for this key', v_cap USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_pattern FROM public.content_patterns WHERE pattern_key = p_pattern_key AND retired_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'unknown pattern %', p_pattern_key USING ERRCODE = '22023'; END IF;
  IF p_blanks IS NULL OR jsonb_typeof(p_blanks) <> 'object' THEN
    RAISE EXCEPTION 'blanks must be an object keyed by blank name' USING ERRCODE = '22023';
  END IF;
  IF p_model IS NOT NULL AND length(p_model) > 120 THEN RAISE EXCEPTION 'model name too long' USING ERRCODE = '22023'; END IF;

  v_agent := coalesce(public.api_key_agent(v_key.id), 'api');
  INSERT INTO public.agent_content_drafts (owner_user_id, api_key_id, agent, model, pattern_key)
  VALUES (v_key.user_id, v_key.id, v_agent, p_model, v_pattern.pattern_key)
  RETURNING id INTO v_id;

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
        -- Public data only: every cited row must be readable signed out.
        IF v_reader.source_table = 'vehicles' THEN
          SELECT count(*) INTO v_public FROM public.vehicles v WHERE v.id = ANY (v_ids) AND v.is_public AND v.deleted_at IS NULL;
        ELSE
          SELECT count(*) INTO v_public FROM public.vehicle_events e JOIN public.vehicles v ON v.id = e.vehicle_id
           WHERE e.id = ANY (v_ids) AND v.is_public AND v.deleted_at IS NULL;
        END IF;
        IF v_public <> cardinality(v_ids) THEN
          RAISE EXCEPTION 'blank % cites % row(s) that are not public', v_blank.key, cardinality(v_ids) - v_public USING ERRCODE = '42501';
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
REVOKE ALL ON public.content_patterns, public.content_source_readers, public.agent_content_drafts, public.agent_content_blanks
  FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.content_patterns, public.content_source_readers, public.agent_content_drafts, public.agent_content_blanks
  TO anon, authenticated;
REVOKE ALL ON public.agent_content_drafts, public.agent_content_blanks FROM service_role;
GRANT SELECT ON public.agent_content_drafts, public.agent_content_blanks TO service_role;
GRANT ALL ON public.content_patterns, public.content_source_readers TO service_role;

CREATE POLICY content_patterns_read ON public.content_patterns FOR SELECT TO anon, authenticated USING (retired_at IS NULL);
CREATE POLICY content_source_readers_read ON public.content_source_readers FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY agent_content_drafts_read ON public.agent_content_drafts FOR SELECT TO anon, authenticated
  USING (status = 'approved' OR owner_user_id = (SELECT auth.uid()));
CREATE POLICY agent_content_blanks_read ON public.agent_content_blanks FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.agent_content_drafts d WHERE d.id = draft_id
                  AND (d.status = 'approved' OR d.owner_user_id = (SELECT auth.uid()))));

REVOKE ALL ON FUNCTION public.submit_agent_content_draft(uuid, text, jsonb, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_agent_content_draft(uuid, text, jsonb, text) TO service_role;
REVOKE ALL ON FUNCTION public.approve_agent_content_draft(uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.withdraw_agent_content_draft(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.approve_agent_content_draft(uuid), public.withdraw_agent_content_draft(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.agent_content_draft_complete(), public.agent_content_draft_guard() FROM PUBLIC, anon, authenticated;
