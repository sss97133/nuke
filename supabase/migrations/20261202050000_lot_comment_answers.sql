-- Commenter-response pipeline for owned live lots (FIR-14).
-- 1) comment_question_rules: versioned, deterministic rule table. kind='question' decides whether a comment asks the
--    seller something (catches imperative / indirect asks: "please advise", "can you explain", "any documentation",
--    "were the X replaced"); kind='topic' tags it (body_paint, drivetrain, documents_title, interior, provenance,
--    video_photos). classify_comment_question_v1(text) reads only this table.
-- 2) owner_testimony: what an owner says about their own vehicle. origin is always 'owner' and evidence_class is always
--    'testimony': it is never proof, never deleted (retire via retired_at), and drafts label it as the owner's word.
--    Written only through record_owner_testimony_v1 (owner of the vehicle, or service_role on the owner's behalf).
-- 3) lot_comment_answer_drafts_v1(auction_event_id): per question, templated evidence-bound text with citations
--    (owner testimony, receipt lines, work-order lines, claim-verifier verdicts), a confidence, and explicit
--    needs-owner prompts. No free text is invented; no LLM, no paid service. Owner (or service_role) only.
-- 4) owned_lot_comment_capture_tick_v1: every 5 min, re-pulls comments (extract-auction-comments, idempotent upsert on
--    vehicle_id+content_hash) for live lots whose vehicle has an owner in Nuke; owned_lot_comment_capture_check_v1
--    reconciles stored counts against the page's comment JSON count returned by the extractor.
-- Revert: supabase/rollbacks/20261202050000_lot_comment_answers_rollback.sql (owner_testimony is kept; testimony is
-- never dropped).

CREATE TABLE IF NOT EXISTS public.comment_question_rules (
  rule_key    text NOT NULL,
  version     int  NOT NULL DEFAULT 1,
  kind        text NOT NULL CHECK (kind IN ('question','not_question','topic')),
  topic       text CHECK (topic IS NULL OR topic IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')),
  pattern     text NOT NULL,
  weight      numeric NOT NULL DEFAULT 1,
  active      boolean NOT NULL DEFAULT true,
  note        text,
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (rule_key, version)
);
ALTER TABLE public.comment_question_rules ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS comment_question_rules_read ON public.comment_question_rules;
CREATE POLICY comment_question_rules_read ON public.comment_question_rules FOR SELECT USING (true);
GRANT SELECT ON public.comment_question_rules TO anon, authenticated, service_role;

INSERT INTO public.comment_question_rules (rule_key, kind, topic, pattern, note) VALUES
 ('q_mark',            'question', NULL, '\?', 'literal question mark'),
 ('q_please_advise',   'question', NULL, '\mplease\s+(advise|confirm|explain|clarify|share|post|tell|let\s+(us|me)\s+know)\M', 'imperative ask'),
 ('q_can_you',         'question', NULL, '\m(can|could|would|will)\s+(you|the\s+seller)\s+(please\s+)?(explain|share|post|confirm|provide|tell|comment|describe|show|advise|elaborate)\M', 'indirect ask'),
 ('q_any_x',           'question', NULL, '^\s*(any|is\s+there\s+any|are\s+there\s+any)\s+\w+', 'any documentation / any rust'),
 ('q_were_was',        'question', NULL, '^\s*(were|was|is|are|did|does|do|has|have|where|which)\M', 'starts like a question'),
 ('q_how_about',       'question', NULL, '\mhow\s+about\M', 'how about some video'),
 ('q_wondering',       'question', NULL, '\m(i\s+am|i''m|im)\s+(wondering|curious)\M|\mwould\s+like\s+to\s+know\M|\minterested\s+(to\s+know|in\s+knowing)\M', 'indirect'),
 ('q_concerned',       'question', NULL, '\m(concerned|concern)\s+(with|about)\M', 'concern addressed to seller'),
 ('nq_jk',             'not_question', NULL, '\m(jk|j/k|just\s+kidding|lol)\M', 'joke; still listed, low priority'),
 ('t_body',   'topic', 'body_paint',      '\m(quarter|quarters|fender|fenders|panel|panels|gap|gaps|fitment|alignment|rust|filler|bondo|paint|primer|body\s*work|bodywork|hood|nose|header|flare|flares|spoiler|spoilers|door|doors|valance|weld|repairs?)\M', NULL),
 ('t_drive',  'topic', 'drivetrain',      '\m(transmission|trans|gearbox|countershaft|muncie|gear\s+ratio|gears?|rear\s*end|axle|differential|motor|engine|block|cam|carb|carburetor|exhaust|clutch|455|400)\M', NULL),
 ('t_docs',   'topic', 'documents_title', '\m(documentation|documents?|receipts?|records?|title|paperwork|invoices?|phs|build\s+sheet|mileage|miles)\M', NULL),
 ('t_int',    'topic', 'interior',        '\m(interior|seats?|seat\s+panels?|door\s+panels?|dash|carpet|headliner|dyed|died|dye|upholstery|vinyl)\M', NULL),
 ('t_prov',   'topic', 'provenance',      '\m(numbers[\s-]+matching|matching\s+numbers|clone|tribute|super\s+duty|sd[\s-]?455|vin|previous\s+owners?|ownership\s+history)\M', NULL),
 ('t_video',  'topic', 'video_photos',    '\m(video|videos|video''s|walk\s*around|walkaround|cold\s+start|running\s+footage|youtube)\M', NULL)
ON CONFLICT (rule_key, version) DO NOTHING;

-- Deterministic classifier. Returns {is_question, question_rules[], topics[], joke, rule_version}.
CREATE OR REPLACE FUNCTION public.classify_comment_question_v1(p_text text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public','pg_temp' AS $f$
  WITH t AS (SELECT lower(coalesce(p_text,'')) AS s),
  hits AS (
    SELECT r.rule_key, r.kind, r.topic, r.version
      FROM public.comment_question_rules r, t
     WHERE r.active AND t.s ~* r.pattern
       AND r.version = (SELECT max(r2.version) FROM public.comment_question_rules r2 WHERE r2.rule_key = r.rule_key AND r2.active))
  SELECT jsonb_build_object(
    'is_question', EXISTS (SELECT 1 FROM hits WHERE kind = 'question'),
    'question_rules', coalesce((SELECT jsonb_agg(rule_key ORDER BY rule_key) FROM hits WHERE kind = 'question'), '[]'),
    'topics', coalesce((SELECT jsonb_agg(DISTINCT topic) FROM hits WHERE kind = 'topic'), '[]'),
    'joke', EXISTS (SELECT 1 FROM hits WHERE kind = 'not_question'),
    'rule_version', 'comment_question_rules_v1')
$f$;

CREATE TABLE IF NOT EXISTS public.owner_testimony (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id     uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  topic          text NOT NULL CHECK (topic IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')),
  statement      text NOT NULL CHECK (length(btrim(statement)) BETWEEN 3 AND 2000),
  origin         text NOT NULL DEFAULT 'owner' CHECK (origin = 'owner'),
  evidence_class text NOT NULL DEFAULT 'testimony' CHECK (evidence_class = 'testimony'),
  owner_user_id  uuid NOT NULL,
  recorded_via   text NOT NULL DEFAULT 'app',
  cites          jsonb NOT NULL DEFAULT '[]'::jsonb,
  source_comment_id uuid,
  stated_at      timestamptz NOT NULL DEFAULT now(),
  recorded_at    timestamptz NOT NULL DEFAULT now(),
  retired_at     timestamptz
);
CREATE INDEX IF NOT EXISTS owner_testimony_vehicle_idx ON public.owner_testimony (vehicle_id, topic) WHERE retired_at IS NULL;
ALTER TABLE public.owner_testimony ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS owner_testimony_owner_read ON public.owner_testimony;
CREATE POLICY owner_testimony_owner_read ON public.owner_testimony FOR SELECT TO authenticated
  USING (owner_user_id = auth.uid());
REVOKE INSERT, UPDATE, DELETE ON public.owner_testimony FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.vehicle_owner_user_id_v1(p_vehicle_id uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
  SELECT coalesce(v.owner_id, v.user_id) FROM public.vehicles v WHERE v.id = p_vehicle_id
$f$;
REVOKE ALL ON FUNCTION public.vehicle_owner_user_id_v1(uuid) FROM PUBLIC, anon;

-- The only write path. An authenticated owner records their own statement; service_role may record on the owner's
-- behalf (recorded_via must say so). Returns the row id. Testimony, never proof.
CREATE OR REPLACE FUNCTION public.record_owner_testimony_v1(
  p_vehicle_id uuid, p_topic text, p_statement text, p_cites jsonb DEFAULT '[]'::jsonb,
  p_source_comment_id uuid DEFAULT NULL, p_recorded_via text DEFAULT 'app', p_stated_at timestamptz DEFAULT now())
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE v_owner uuid := public.vehicle_owner_user_id_v1(p_vehicle_id); v_id uuid;
BEGIN
  IF v_owner IS NULL THEN RAISE EXCEPTION 'vehicle % has no owner in Nuke', p_vehicle_id USING ERRCODE = '42501'; END IF;
  -- SECURITY DEFINER: current_user is the definer, so gate on the JWT. No JWT at all = a direct database operator.
  IF NOT (coalesce(auth.role(),'') = 'service_role' OR (auth.role() IS NULL AND auth.uid() IS NULL) OR auth.uid() = v_owner) THEN
    RAISE EXCEPTION 'only the vehicle owner can record owner testimony' USING ERRCODE = '42501';
  END IF;
  SELECT id INTO v_id FROM public.owner_testimony
   WHERE vehicle_id = p_vehicle_id AND topic = p_topic AND statement = btrim(p_statement) AND retired_at IS NULL;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;  -- idempotent
  INSERT INTO public.owner_testimony (vehicle_id, topic, statement, owner_user_id, recorded_via, cites, source_comment_id, stated_at)
  VALUES (p_vehicle_id, p_topic, btrim(p_statement), v_owner, coalesce(p_recorded_via,'app'), coalesce(p_cites,'[]'::jsonb), p_source_comment_id, coalesce(p_stated_at, now()))
  RETURNING id INTO v_id;
  RETURN v_id;
END $f$;
REVOKE ALL ON FUNCTION public.record_owner_testimony_v1(uuid,text,text,jsonb,uuid,text,timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_owner_testimony_v1(uuid,text,text,jsonb,uuid,text,timestamptz) TO authenticated, service_role;

-- Per-topic needs-owner prompts and evidence keywords (templated; no invention).
CREATE OR REPLACE FUNCTION public.lot_comment_topic_prompt_v1(p_topic text)
RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE p_topic
    WHEN 'body_paint' THEN 'Which body panels are original, repaired or replaced, and who did the bodywork and paint?'
    WHEN 'drivetrain' THEN 'Where did this drivetrain part come from, was it rebuilt, and what is the ratio or spec?'
    WHEN 'documents_title' THEN 'What documents come with the car (title state, receipts, build records)?'
    WHEN 'interior' THEN 'Which interior pieces are original, dyed or replaced?'
    WHEN 'provenance' THEN 'What is original to this car and what was added in the build?'
    WHEN 'video_photos' THEN 'Can you post a video or point to the gallery photos that show this?'
    ELSE 'Can you answer this from first-hand knowledge?' END
$f$;

CREATE OR REPLACE FUNCTION public.lot_comment_topic_regex_v1(p_topic text)
RETURNS text LANGUAGE sql STABLE SET search_path TO 'public','pg_temp' AS $f$
  SELECT string_agg('(' || pattern || ')', '|') FROM public.comment_question_rules
   WHERE kind = 'topic' AND topic = p_topic AND active
$f$;

CREATE OR REPLACE FUNCTION public.lot_comment_answer_drafts_v1(p_auction_event_id uuid, p_limit int DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE v_vehicle uuid; v_owner uuid; v_out jsonb := '[]'::jsonb; c record; v_cls jsonb; v_topic text;
  v_testimony jsonb; v_receipts jsonb; v_work jsonb; v_verdicts jsonb; v_cites jsonb; v_lines text[]; v_needs jsonb;
  v_codes jsonb := '[]'; v_refs jsonb; v_conf text; v_n_q int := 0; v_n_ev int := 0; v_n_tes int := 0; v_n_need int := 0; v_rx text;
BEGIN
  SELECT e.vehicle_id INTO v_vehicle FROM public.auction_events e WHERE e.id = p_auction_event_id;
  IF v_vehicle IS NULL THEN RAISE EXCEPTION 'auction event not found'; END IF;
  v_owner := public.vehicle_owner_user_id_v1(v_vehicle);
  IF NOT (coalesce(auth.role(),'') = 'service_role' OR (auth.role() IS NULL AND auth.uid() IS NULL)
          OR (v_owner IS NOT NULL AND auth.uid() = v_owner)) THEN
    RAISE EXCEPTION 'drafts are visible to the vehicle owner only' USING ERRCODE = '42501';
  END IF;

  FOR c IN
    SELECT ac.id, ac.bat_comment_id, ac.author_username, ac.comment_text, ac.posted_at, ac.source_url
      FROM public.auction_comments ac
     WHERE ac.auction_event_id = p_auction_event_id AND coalesce(ac.is_seller,false) = false
       AND coalesce(ac.comment_type,'') <> 'bid' AND ac.comment_text IS NOT NULL
     ORDER BY ac.posted_at LIMIT greatest(p_limit, 1) * 4
  LOOP
    v_cls := public.classify_comment_question_v1(c.comment_text);
    CONTINUE WHEN NOT (v_cls->>'is_question')::boolean;
    v_n_q := v_n_q + 1;
    EXIT WHEN v_n_q > p_limit;
    v_cites := '[]'; v_lines := ARRAY[]::text[]; v_needs := '[]';
    -- Gallery photo numbers the commenter refers to ("Pictures 470 and 471"): returned as listing-gallery refs.
    SELECT coalesce(jsonb_agg(DISTINCT m[1]::int), '[]') INTO v_refs
      FROM regexp_matches(coalesce(substring(lower(c.comment_text) FROM '(?:pictures?|pics?|photos?|images?|#)\s*[0-9][0-9 ,&and#]*'),''), '([0-9]{1,4})', 'g') m;
    FOR v_topic IN SELECT jsonb_array_elements_text(CASE WHEN jsonb_array_length(v_cls->'topics') = 0 THEN '["general"]'::jsonb ELSE v_cls->'topics' END)
    LOOP
      v_rx := public.lot_comment_topic_regex_v1(v_topic);
      SELECT coalesce(jsonb_agg(jsonb_build_object('kind','owner_testimony','id',t.id,'statement',t.statement,'stated_at',t.stated_at,'cites',t.cites) ORDER BY t.stated_at), '[]')
        INTO v_testimony FROM public.owner_testimony t
       WHERE t.vehicle_id = v_vehicle AND t.topic = v_topic AND t.retired_at IS NULL;
      SELECT coalesce(jsonb_agg(x), '[]') INTO v_receipts FROM (
        SELECT jsonb_build_object('kind','receipt_line','receipt_id',r.id,'line',ri.line_number,'vendor',r.vendor_name,
                 'date',coalesce(r.receipt_date,r.transaction_date),'text',left(ri.description,160),'part_number',ri.part_number) x
          FROM public.receipts r JOIN public.receipt_items ri ON ri.receipt_id = r.id
         WHERE r.vehicle_id = v_vehicle AND coalesce(r.is_superseded,false) = false AND r.duplicate_of IS NULL
           AND v_rx IS NOT NULL AND ri.description ~* v_rx
         ORDER BY coalesce(r.receipt_date,r.transaction_date) NULLS LAST, ri.line_number LIMIT 6) s;
      SELECT coalesce(jsonb_agg(x), '[]') INTO v_work FROM (
        SELECT jsonb_build_object('kind','work_order_line','work_order_id',w.id,'line',li.line_number,'text',left(li.task_description,160)) x
          FROM public.work_orders w JOIN public.work_order_line_items li ON li.work_order_id = w.id
         WHERE w.vehicle_id = v_vehicle AND v_rx IS NOT NULL AND li.task_description ~* v_rx
         ORDER BY li.line_number LIMIT 6) s;
      v_verdicts := '[]';
      IF v_topic = 'drivetrain' THEN
        -- Cast / stamped numbers read off photos (not keyword hits): trans case, tail housing, block, heads, axle.
        SELECT coalesce(jsonb_agg(jsonb_build_object('kind','code_reading','reading_kind',k.kind,'code',k.code,'reading_id',k.id,
                 'origin_table',k.origin_table,'origin_id',k.origin_id)), '[]')
          INTO v_codes FROM (
            SELECT DISTINCT ON (r.kind, r.code) r.* FROM public.vehicle_code_readings r
             WHERE r.vehicle_id = v_vehicle AND r.state = 'active'
               AND (r.kind ~ '(_casting|_stamp|_stamp_code)$' OR r.kind IN ('axle_ratio','rear_axle_ratio'))
             ORDER BY r.kind, r.code, r.confidence DESC NULLS LAST) k;
      ELSE v_codes := '[]';
      END IF;
      IF v_topic IN ('drivetrain','provenance') THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object('kind','claim_verdict','id',d.id,'claim',d.claim_key,'component',d.component,'verdict',d.verdict,'note',d.note)), '[]')
          INTO v_verdicts FROM (
            SELECT DISTINCT ON (claim_key, component) * FROM public.vehicle_claim_verdicts
             WHERE vehicle_id = v_vehicle ORDER BY claim_key, component, created_at DESC) d
         WHERE d.verdict IN ('proven','likely','contradicts');
      END IF;
      v_cites := v_cites || v_testimony || v_receipts || v_work || v_verdicts || v_codes;
      IF jsonb_array_length(v_testimony) > 0 THEN
        v_lines := v_lines || (SELECT array_agg('Owner states: ' || (e->>'statement')) FROM jsonb_array_elements(v_testimony) e);
      END IF;
      IF jsonb_array_length(v_work) > 0 THEN
        v_lines := v_lines || format('Work orders on file (%s): %s line(s), e.g. "%s".', v_topic, jsonb_array_length(v_work), v_work->0->>'text');
      END IF;
      IF jsonb_array_length(v_receipts) > 0 THEN
        -- A receipt shows a part was bought, not that it was installed; it never makes an answer 'evidenced' alone.
        v_lines := v_lines || format('Parts bought (%s, receipts show purchase, not installation): %s line(s), e.g. "%s".', v_topic,
          jsonb_array_length(v_receipts), v_receipts->0->>'text');
      END IF;
      IF jsonb_array_length(v_codes) > 0 THEN
        v_lines := v_lines || ('Numbers read from photos: ' || (SELECT string_agg(replace(e->>'reading_kind','_',' ') || ' ' || (e->>'code'), ', ')
          FROM jsonb_array_elements(v_codes) e) || '.');
      END IF;
      IF jsonb_array_length(v_verdicts) > 0 THEN
        v_lines := v_lines || (SELECT array_agg(format('Claim check %s / %s: %s.', e->>'claim', e->>'component', e->>'verdict')) FROM jsonb_array_elements(v_verdicts) e);
      END IF;
      IF jsonb_array_length(v_testimony) = 0 THEN
        v_needs := v_needs || jsonb_build_array(jsonb_build_object('topic', v_topic, 'prompt', public.lot_comment_topic_prompt_v1(v_topic)));
      END IF;
    END LOOP;
    -- 'evidenced' needs documentary evidence (work order, claim verdict, numbers read from photos) for every topic
    -- the owner has not covered; receipts are purchase records and only ever count as partial.
    v_conf := CASE
      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_cites) e WHERE e->>'kind' IN ('work_order_line','claim_verdict','code_reading'))
           AND jsonb_array_length(v_needs) = 0 THEN 'evidenced'
      WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_cites) e WHERE e->>'kind' <> 'owner_testimony') THEN 'partial_needs_owner'
      WHEN jsonb_array_length(v_cites) > 0 AND jsonb_array_length(v_needs) = 0 THEN 'owner_testimony_only'
      ELSE 'needs_owner' END;
    IF v_conf = 'evidenced' THEN v_n_ev := v_n_ev + 1; ELSIF v_conf = 'owner_testimony_only' THEN v_n_tes := v_n_tes + 1; ELSE v_n_need := v_n_need + 1; END IF;
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'comment_id', c.id, 'bat_comment_id', c.bat_comment_id, 'author', c.author_username, 'posted_at', c.posted_at,
      'question', c.comment_text,
      'comment_url', CASE WHEN c.bat_comment_id IS NOT NULL THEN rtrim(coalesce(c.source_url,''),'/') || '/#comment-' || c.bat_comment_id END,
      'gallery_photo_refs', v_refs, 'topics', v_cls->'topics', 'joke', v_cls->'joke', 'question_rules', v_cls->'question_rules',
      'draft', CASE WHEN array_length(v_lines,1) IS NULL THEN NULL
                    ELSE '@' || c.author_username || ' ' || array_to_string(v_lines, ' ') END,
      'confidence', v_conf, 'citations', v_cites, 'needs_owner', v_needs));
  END LOOP;
  RETURN jsonb_build_object('auction_event_id', p_auction_event_id, 'vehicle_id', v_vehicle,
    'logic_version', 'lot_comment_answer_drafts_v1', 'rule_version', 'comment_question_rules_v1',
    'questions', least(v_n_q, p_limit), 'evidenced', v_n_ev, 'owner_testimony_only', v_n_tes, 'needs_owner', v_n_need,
    'items', v_out);
END $f$;
REVOKE ALL ON FUNCTION public.lot_comment_answer_drafts_v1(uuid,int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lot_comment_answer_drafts_v1(uuid,int) TO authenticated, service_role;

-- Live capture for owned lots.
CREATE TABLE IF NOT EXISTS public.owned_lot_comment_capture_runs (
  id bigserial PRIMARY KEY,
  auction_event_id uuid NOT NULL,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  request_id bigint,
  stored_before int,
  requested_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS owned_lot_comment_capture_runs_event_idx ON public.owned_lot_comment_capture_runs (auction_event_id, requested_at DESC);
ALTER TABLE public.owned_lot_comment_capture_runs ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.owned_lot_comment_capture_tick_v1(p_limit int DEFAULT 10, p_dry_run boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE r record; v_req bigint; v_n int := 0; v_lots jsonb := '[]';
BEGIN
  FOR r IN
    SELECT e.id, e.vehicle_id, e.source_url,
           (SELECT count(*) FROM public.auction_comments ac WHERE ac.auction_event_id = e.id)::int AS stored
      FROM public.auction_events e JOIN public.vehicles v ON v.id = e.vehicle_id
     WHERE e.source = 'bat' AND e.outcome = 'live' AND e.auction_end_date > now() - interval '30 minutes'
       AND coalesce(v.owner_id, v.user_id) IS NOT NULL AND e.source_url IS NOT NULL
     ORDER BY (SELECT max(requested_at) FROM public.owned_lot_comment_capture_runs x WHERE x.auction_event_id = e.id) NULLS FIRST
     LIMIT greatest(p_limit, 1)
  LOOP
    v_lots := v_lots || jsonb_build_array(jsonb_build_object('auction_event_id', r.id, 'stored', r.stored));
    CONTINUE WHEN p_dry_run;
    SELECT net.http_post(
      url := public.get_service_url() || '/functions/v1/extract-auction-comments',
      headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || public.get_service_role_key_for_cron()),
      body := jsonb_build_object('auction_url', r.source_url, 'auction_event_id', r.id, 'vehicle_id', r.vehicle_id),
      timeout_milliseconds := 120000) INTO v_req;
    INSERT INTO public.owned_lot_comment_capture_runs (auction_event_id, vehicle_id, request_id, stored_before)
    VALUES (r.id, r.vehicle_id, v_req, r.stored);
    v_n := v_n + 1;
  END LOOP;
  RETURN jsonb_build_object('dry_run', p_dry_run, 'requested', v_n, 'lots', v_lots);
END $f$;
REVOKE ALL ON FUNCTION public.owned_lot_comment_capture_tick_v1(int, boolean) FROM PUBLIC, anon, authenticated;

-- Reconcile: page comment count (extractor response) vs rows stored now. complete = stored >= page count.
CREATE OR REPLACE FUNCTION public.owned_lot_comment_capture_check_v1(p_auction_event_id uuid DEFAULT NULL)
RETURNS TABLE (auction_event_id uuid, requested_at timestamptz, http_status int, page_comments int, stored_now int, complete boolean, error text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
  SELECT DISTINCT ON (x.auction_event_id) x.auction_event_id, x.requested_at, h.status_code,
         nullif(h.content::jsonb->>'comments_extracted','')::int,
         (SELECT count(*) FROM public.auction_comments ac WHERE ac.auction_event_id = x.auction_event_id)::int,
         (SELECT count(*) FROM public.auction_comments ac WHERE ac.auction_event_id = x.auction_event_id)
           >= coalesce(nullif(h.content::jsonb->>'comments_extracted','')::int, 2147483647),
         coalesce(h.error_msg, CASE WHEN h.status_code >= 400 THEN left(h.content, 300) END)
    FROM public.owned_lot_comment_capture_runs x
    LEFT JOIN net._http_response h ON h.id = x.request_id
   WHERE p_auction_event_id IS NULL OR x.auction_event_id = p_auction_event_id
   ORDER BY x.auction_event_id, (h.id IS NULL), x.requested_at DESC
$f$;
REVOKE ALL ON FUNCTION public.owned_lot_comment_capture_check_v1(uuid) FROM PUBLIC, anon, authenticated;

DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND to_regnamespace('net') IS NOT NULL THEN
    PERFORM cron.schedule('owned-lot-comment-capture', '*/5 * * * *',
      $c$SET statement_timeout = '30s'; SELECT public.owned_lot_comment_capture_tick_v1(10, false);$c$);
  END IF;
END $$;
