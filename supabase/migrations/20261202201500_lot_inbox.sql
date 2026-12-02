-- lot_inbox_v1: the seller's rep stays present in the comment thread of a live BaT lot we rep. Every bidder comment
-- that needs the seller becomes a tracked row with a clock; each row gets an evidence-bound draft reply (written by a
-- model on the owner's subscription, cited by key, never posted anywhere); the unknowns only the owner can answer are
-- batched per lot; and an alert digest goes out when an item goes stale. Nothing here posts to BaT or fetches a page.
--
-- Builds on, does not replace:
--   * 20261202162000 bat_rep_live_lots(): which live lots are ours. bat-rep-lot-watch lands their comments every 10 min.
--   * 20261202050000 comment_question_rules + classify_comment_question_v1: the rule table of patterns. This migration
--     adds three kinds to the same table (objection, request, competitor_mention) instead of a second rule table, and
--     reads question / not_question / topic rows exactly as that classifier does.
--   * 20261202050000 owner_testimony + record_owner_testimony_v1: the owner's word, the answer store for owner_questions.
--
-- Rows (grain, keys, writer, clocks):
--   lot_inbox_kind_policy      one row per kind: precedence, priority, needs_reply, sla_minutes. Rule rows.
--   lot_inbox_topic_evidence   one row per (topic, evidence source, selector): where a topic's evidence lives
--                              (receipt lines by receipt_line_edges.system_key, code readings by kind regex, receipt
--                              summary, gallery photo refs). Rule rows; the evidence reader runs no stored SQL.
--   lot_inbox                  one row per bidder comment on a rep'd lot that matched a kind. Key comment_id ->
--                              auction_comments; unique (vehicle_id, bat_comment_id). opened_at = comment posted_at,
--                              sla_due_at = opened_at + policy minutes, closed by a later seller comment that addresses
--                              the author (answered_by_comment_id, closed_at = that comment's posted_at, close_reason).
--                              Writer: lot_inbox_sync_v1() only (cron lot-inbox-sync, every 5 min).
--   lot_inbox_draft            one row per draft of one inbox row; one 'current' per inbox row. Typed cited-id arrays
--                              (receipt_items, receipts, vehicle_code_readings, vehicle_observations, vehicle_images,
--                              owner_testimony) and an unknowns list. Writer: lot_inbox_draft_record_v1() only, which
--                              refuses a citation that is not in the evidence bundle and a stale bundle hash.
--   owner_questions            one row per unknown only the owner or rep can answer, per lot and topic, deduped by
--                              question text. owner_question_items links it to the inbox rows that raised it.
--                              Answered through owner_question_answer_v1 -> record_owner_testimony_v1; the answer key
--                              marks the linked drafts stale (trigger), and the testimony changes the bundle hash, so
--                              the drafter re-drafts.
--   lot_inbox_alert_policy     one row: waking hours (timezone), stale minutes, final-window hours, gap between digests.
--   lot_inbox_alerts           one row per digest attempt: item ids, outbound status, outbox id.
--
-- Privacy: every table has row security on and no grant to anon or authenticated. No bid amount, price or reserve is
-- copied into any of them; a draft containing a dollar figure or the word reserve is refused by a CHECK.
-- Revert: cron.unschedule lot-inbox-sync and lot-inbox-alert; drop the functions, view and tables below; delete the
-- comment_question_rules rows whose kind is objection, request or competitor_mention and restore its kind CHECK.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- 1. Kinds on the existing rule table --------------------------------------------------------------------------------
ALTER TABLE public.comment_question_rules DROP CONSTRAINT IF EXISTS comment_question_rules_kind_check;
ALTER TABLE public.comment_question_rules ADD CONSTRAINT comment_question_rules_kind_check
  CHECK (kind IN ('question','not_question','topic','objection','request','competitor_mention'));

-- Patterns are lower-case POSIX regex matched against lower(comment_text), as classify_comment_question_v1 does.
INSERT INTO public.comment_question_rules (rule_key, kind, topic, pattern, note) VALUES
 ('o_concern',        'objection', NULL, '\m(concern|concerns|concerned|worry|worried|worries|worrisome)\M', 'states a concern'),
 ('o_poor_work',      'objection', NULL, '\m(poor|bad|sloppy|rough|wavy|uneven|misaligned|crooked|terrible)\s+(panel|panels|gap|gaps|fit|fitment|alignment|paint|paint\s*job|body\s*work|bodywork|work|welds?|workmanship)\M', 'criticises the work'),
 ('o_not_original',   'objection', NULL, '\m(aftermarket|reproduction|repop|not\s+original|non[\s-]?original|fake|clone)\M.{0,80}\m(why|issue|issues|problem|poor|bad|assum\w*)\M', 'non-original part tied to a fault'),
 ('o_would_change',   'objection', NULL, '\mi[''’]?d\s+(remove|change|lose|ditch|delete|swap|replace|redo)\M|\mi\s+would\s+(remove|change|lose|ditch|delete|swap|replace|redo)\M', 'says what they would change'),
 ('o_shakedown',      'objection', NULL, '\monly\s+[0-9][0-9,]*\s+miles\M|\mneeds?\s+to\s+be\s+(shaken\s+down|sorted|gone\s+through|dialed\s+in)\M|\mshake\s*down\M', 'unproven since the build'),
 ('o_many_issues',    'objection', NULL, '\m(all|many|lots\s+of|so\s+many)\s+(the\s+|of\s+the\s+)?(issues|problems|flaws)\M', 'sums up faults'),
 ('r_media',          'request',   NULL, '\m(post|share|upload|add|provide|shoot|take|see|show)\M.{0,40}\m(video|videos|video''s|walk\s*around|walkaround|cold\s+start|photos?|pics?|pictures?|close[\s-]?ups?|footage)\M', 'asks for media'),
 ('r_some_media',     'request',   NULL, '\m(how\s+about|any|need|needs|would\s+love|would\s+like|like\s+to\s+see)\s+(some\s+|a\s+|more\s+|a\s+few\s+|a\s+couple\s+)?(video|videos|video''s|walk\s*around|walkaround|photos?|pics|pictures|close[\s-]?ups?|footage)\M', 'asks for media'),
 ('r_answer',         'request',   NULL, '\manswer(ing)?\s+(the\s+|some\s+|these\s+|more\s+)?questions\M', 'asks the seller to answer'),
 ('c_other_lot',      'competitor_mention', NULL, '\m(another|other|a\s+real|the\s+real|genuine|actual|real\s+restored)\M.{0,60}\m(live|listed|for\s+sale|up|selling)\s+(on|at)\s+(bat|bring\s*a\s*trailer|mecum|barrett|cars\s*(and|&)\s*bids|c&b)\M', 'points at another lot'),
 ('c_other_link',     'competitor_mention', NULL, 'bringatrailer\.com/listing/|carsandbids\.com/auctions/', 'links another lot')
ON CONFLICT (rule_key, version) DO NOTHING;

-- 2. Rule rows: kinds and topic evidence ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lot_inbox_kind_policy (
  kind        text PRIMARY KEY CHECK (kind IN ('request','question','objection','competitor_mention','bid')),
  precedence  smallint NOT NULL UNIQUE,
  priority    smallint NOT NULL CHECK (priority BETWEEN 1 AND 5),
  needs_reply boolean NOT NULL,
  sla_minutes integer CHECK (sla_minutes IS NULL OR sla_minutes BETWEEN 5 AND 10080),
  close_needs_media_on text[] NOT NULL DEFAULT '{}',
  basis       text NOT NULL,
  CHECK (needs_reply = (sla_minutes IS NOT NULL))
);
INSERT INTO public.lot_inbox_kind_policy (kind, precedence, priority, needs_reply, sla_minutes, basis) VALUES
 ('request',            1, 1, true,  120, 'a bidder asking for video, photos or answers; the 2 h clock is the alert rule; a request on video_photos closes only on a seller reply that carries media (close_needs_media_on)'),
 ('question',           2, 1, true,  120, 'a bidder question to the seller'),
 ('objection',          3, 2, true,  120, 'a stated concern or criticism the seller can answer with evidence'),
 ('competitor_mention', 4, 3, true,  240, 'another lot named in the thread; answer once, not urgently'),
 ('bid',                5, 4, false, NULL, 'a bid: tracked for the final-window alert, needs no reply')
ON CONFLICT (kind) DO NOTHING;
UPDATE public.lot_inbox_kind_policy SET close_needs_media_on = ARRAY['video_photos'] WHERE kind = 'request' AND close_needs_media_on = '{}';

CREATE TABLE IF NOT EXISTS public.lot_inbox_topic_evidence (
  topic           text NOT NULL CHECK (topic IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')),
  evidence_source text NOT NULL CHECK (evidence_source IN ('receipt_line_system','code_reading','receipt_summary','owner_testimony')),
  selector        text NOT NULL,
  max_rows        smallint NOT NULL DEFAULT 8 CHECK (max_rows BETWEEN 1 AND 40),
  active          boolean NOT NULL DEFAULT true,
  basis           text NOT NULL,
  PRIMARY KEY (topic, evidence_source, selector)
);
-- receipt_line_system selector = receipt_line_edges.system_key (classifier 'system');
-- code_reading selector = regex on vehicle_code_readings.kind; receipt_summary / owner_testimony selector = '*'.
INSERT INTO public.lot_inbox_topic_evidence (topic, evidence_source, selector, max_rows, basis) VALUES
 ('body_paint','receipt_line_system','body',8,'sheetmetal and body panels bought'),
 ('body_paint','receipt_line_system','trim',6,'exterior trim, spoilers, hood'),
 ('body_paint','receipt_line_system','glass',3,'glass and seals'),
 ('drivetrain','receipt_line_system','engine',6,'engine parts'),
 ('drivetrain','receipt_line_system','machining',6,'machine shop work orders on paper'),
 ('drivetrain','receipt_line_system','transmission',6,'gearbox and conversion parts'),
 ('drivetrain','receipt_line_system','axle',4,'rear axle work'),
 ('drivetrain','code_reading','(_casting|_stamp|_stamp_code)$|^(axle_ratio|rear_axle_ratio)$',12,'cast and stamped numbers read off photos (the #4222 selector; model/type/cid guesses excluded)'),
 ('interior','receipt_line_system','interior',10,'interior pieces bought'),
 ('documents_title','receipt_summary','*',1,'how much paper exists: receipts, lines, span, vendors'),
 ('provenance','code_reading','^(rpo_code|cowl_|vin)',8,'body tag and VIN decode readings'),
 ('provenance','receipt_summary','*',1,'how much paper exists'),
 ('general','receipt_summary','*',1,'how much paper exists'),
 ('body_paint','owner_testimony','*',6,'owner statements on the topic'),
 ('drivetrain','owner_testimony','*',6,'owner statements on the topic'),
 ('documents_title','owner_testimony','*',6,'owner statements on the topic'),
 ('interior','owner_testimony','*',6,'owner statements on the topic'),
 ('provenance','owner_testimony','*',6,'owner statements on the topic'),
 ('video_photos','owner_testimony','*',6,'owner statements on the topic'),
 ('general','owner_testimony','*',6,'owner statements on the topic')
ON CONFLICT (topic, evidence_source, selector) DO NOTHING;

-- 3. Classifier: kinds from the rule table, bids from the comment's own type --------------------------------------------
CREATE OR REPLACE FUNCTION public.classify_lot_comment_v1(p_text text, p_comment_type text, p_is_bid boolean)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public','pg_temp' AS $f$
  WITH q AS (SELECT public.classify_comment_question_v1(p_text) AS c),
  t AS (SELECT lower(coalesce(p_text,'')) AS s),
  hits AS (
    SELECT r.rule_key, r.kind FROM public.comment_question_rules r, t
     WHERE r.active AND r.kind IN ('objection','request','competitor_mention') AND t.s ~* r.pattern
       AND r.version = (SELECT max(r2.version) FROM public.comment_question_rules r2 WHERE r2.rule_key = r.rule_key AND r2.active)
  ),
  kinds AS (
    SELECT 'bid'::text AS kind WHERE coalesce(p_is_bid,false) OR p_comment_type = 'bid'
    UNION SELECT 'question' FROM q WHERE NOT (coalesce(p_is_bid,false) OR p_comment_type = 'bid') AND (q.c->>'is_question')::boolean
    UNION SELECT DISTINCT kind FROM hits WHERE NOT (coalesce(p_is_bid,false) OR p_comment_type = 'bid')
  )
  SELECT jsonb_build_object(
    'kind', (SELECT k.kind FROM kinds k JOIN public.lot_inbox_kind_policy p USING (kind) ORDER BY p.precedence LIMIT 1),
    'kinds', coalesce((SELECT jsonb_agg(k.kind ORDER BY p.precedence) FROM kinds k JOIN public.lot_inbox_kind_policy p USING (kind)), '[]'),
    'rules', (SELECT q.c->'question_rules' FROM q) || coalesce((SELECT jsonb_agg(rule_key ORDER BY rule_key) FROM hits), '[]'),
    'topics', (SELECT q.c->'topics' FROM q),
    'joke', (SELECT q.c->'joke' FROM q),
    'rule_version', 'comment_question_rules_v1+lot_inbox_v1')
  FROM q
$f$;

-- 4. The inbox -------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lot_inbox (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  comment_id             uuid NOT NULL UNIQUE REFERENCES public.auction_comments(id) ON DELETE RESTRICT,
  vehicle_id             uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  auction_event_id       uuid REFERENCES public.auction_events(id) ON DELETE RESTRICT,
  listing_url            text NOT NULL,
  bat_comment_id         integer,
  author_username        text,
  kind                   text NOT NULL REFERENCES public.lot_inbox_kind_policy(kind),
  kinds                  text[] NOT NULL,
  topics                 text[] NOT NULL DEFAULT '{}',
  matched_rules          text[] NOT NULL DEFAULT '{}',
  priority               smallint NOT NULL,
  needs_reply            boolean NOT NULL,
  status                 text NOT NULL CHECK (status IN ('open','answered','info','suppressed')),
  opened_at              timestamptz NOT NULL,
  detected_at            timestamptz NOT NULL DEFAULT now(),
  sla_due_at             timestamptz,
  answered_by_comment_id uuid REFERENCES public.auction_comments(id) ON DELETE RESTRICT,
  closed_at              timestamptz,
  close_reason           text CHECK (close_reason IS NULL OR close_reason IN
                           ('seller_reply_sole_item','seller_reply_topic','seller_reply_latest','joke','no_reply_needed')),
  alerted_at             timestamptz,
  rule_version           text NOT NULL,
  CHECK ((status = 'open') = (closed_at IS NULL AND needs_reply AND close_reason IS NULL)),
  CHECK (status <> 'answered' OR answered_by_comment_id IS NOT NULL),
  CHECK (needs_reply = (sla_due_at IS NOT NULL) OR status = 'suppressed')
);
CREATE UNIQUE INDEX IF NOT EXISTS lot_inbox_vehicle_bat_comment_key ON public.lot_inbox (vehicle_id, bat_comment_id) WHERE bat_comment_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS lot_inbox_open_idx ON public.lot_inbox (vehicle_id, opened_at) WHERE status = 'open';
ALTER TABLE public.lot_inbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lot_inbox FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.lot_inbox IS
  'lot_inbox_v1: one row per bidder comment on a live BaT lot we rep that matched a kind (request, question, objection, competitor_mention, bid). opened_at = comment posted_at; sla_due_at from lot_inbox_kind_policy; closed by a later seller comment addressing the author. Writer: lot_inbox_sync_v1 (cron lot-inbox-sync). Private: no anon/authenticated grant, no amounts.';

-- 5. Drafts ----------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lot_inbox_draft (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inbox_id                uuid NOT NULL REFERENCES public.lot_inbox(id) ON DELETE RESTRICT,
  status                  text NOT NULL DEFAULT 'current' CHECK (status IN ('current','stale','superseded')),
  draft_text              text NOT NULL CHECK (length(btrim(draft_text)) BETWEEN 2 AND 2000
                            AND draft_text !~ '\$\s*[0-9]' AND draft_text !~* '\mreserve\M'),
  evidence_hash           text NOT NULL,
  cited_refs              text[] NOT NULL DEFAULT '{}',
  cited_receipt_item_ids  uuid[] NOT NULL DEFAULT '{}',
  cited_receipt_ids       uuid[] NOT NULL DEFAULT '{}',
  cited_code_reading_ids  uuid[] NOT NULL DEFAULT '{}',
  cited_observation_ids   uuid[] NOT NULL DEFAULT '{}',
  cited_image_ids         uuid[] NOT NULL DEFAULT '{}',
  cited_testimony_ids     uuid[] NOT NULL DEFAULT '{}',
  unknowns                jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(unknowns) = 'array'),
  model                   text NOT NULL,
  drafted_by              text NOT NULL,
  created_at              timestamptz NOT NULL DEFAULT now(),
  superseded_at           timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS lot_inbox_draft_one_current ON public.lot_inbox_draft (inbox_id) WHERE status <> 'superseded';
ALTER TABLE public.lot_inbox_draft ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lot_inbox_draft FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.lot_inbox_draft IS
  'lot_inbox_v1: drafts of a reply to one lot_inbox row; one current (or stale) per row, older ones superseded. Cited ids are typed arrays checked against lot_inbox_evidence_v1 at write. Never posted anywhere. Writer: lot_inbox_draft_record_v1.';

-- 6. Owner questions -------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.owner_questions (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id           uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  auction_event_id     uuid REFERENCES public.auction_events(id) ON DELETE RESTRICT,
  listing_url          text NOT NULL,
  topic                text NOT NULL CHECK (topic IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')),
  question             text NOT NULL CHECK (length(btrim(question)) BETWEEN 5 AND 500),
  question_key         text NOT NULL,
  status               text NOT NULL DEFAULT 'open' CHECK (status IN ('open','answered','withdrawn')),
  answer_testimony_id  uuid REFERENCES public.owner_testimony(id) ON DELETE RESTRICT,
  asked_at             timestamptz NOT NULL DEFAULT now(),
  answered_at          timestamptz,
  CHECK ((status = 'answered') = (answer_testimony_id IS NOT NULL AND answered_at IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS owner_questions_lot_key ON public.owner_questions (vehicle_id, listing_url, question_key);
CREATE TABLE IF NOT EXISTS public.owner_question_items (
  question_id uuid NOT NULL REFERENCES public.owner_questions(id) ON DELETE RESTRICT,
  inbox_id    uuid NOT NULL REFERENCES public.lot_inbox(id) ON DELETE RESTRICT,
  linked_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (question_id, inbox_id)
);
ALTER TABLE public.owner_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_question_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.owner_questions, public.owner_question_items FROM PUBLIC, anon, authenticated;
COMMENT ON TABLE public.owner_questions IS
  'lot_inbox_v1: an unknown only the owner or rep can answer, per lot and topic (question_key = md5 of the normalised question). Raised by lot_inbox_draft_record_v1 from a draft''s unknowns; answered by owner_question_answer_v1 through record_owner_testimony_v1.';

-- 7. Alert policy and log ---------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lot_inbox_alert_policy (
  id                  boolean PRIMARY KEY DEFAULT true CHECK (id),
  timezone            text NOT NULL CHECK (length(timezone) > 0),
  wake_start          time NOT NULL,
  wake_end            time NOT NULL,
  stale_after_minutes integer NOT NULL CHECK (stale_after_minutes BETWEEN 15 AND 1440),
  final_window_hours  integer NOT NULL CHECK (final_window_hours BETWEEN 1 AND 72),
  min_gap_minutes     integer NOT NULL CHECK (min_gap_minutes BETWEEN 5 AND 1440),
  realert_minutes     integer NOT NULL CHECK (realert_minutes BETWEEN 30 AND 1440),
  channel             text NOT NULL CHECK (channel IN ('email','sms','imessage')),
  basis               text NOT NULL
);
INSERT INTO public.lot_inbox_alert_policy (timezone, wake_start, wake_end, stale_after_minutes, final_window_hours,
                                           min_gap_minutes, realert_minutes, channel, basis)
VALUES ('America/Puerto_Rico', '08:00', '23:00', 120, 24, 30, 240, 'email',
        'His Mac clock read AST on 2026-12-02; change timezone here when he moves. Items open 2 h, or new in the final 24 h, go out as one digest; no digest within 30 min of the last; a stale item repeats after 4 h. Email through the outbound gate (_shared/outbound.ts) is the only send path the repo has.')
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.lot_inbox_alerts (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at   timestamptz NOT NULL DEFAULT now(),
  item_ids     uuid[] NOT NULL,
  reasons      jsonb NOT NULL,
  channel      text NOT NULL,
  status       text NOT NULL CHECK (status IN ('sent','held','suppressed','failed')),
  outbox_id    uuid,
  error        text
);
ALTER TABLE public.lot_inbox_kind_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lot_inbox_topic_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lot_inbox_alert_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lot_inbox_alerts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lot_inbox_kind_policy, public.lot_inbox_topic_evidence, public.lot_inbox_alert_policy,
              public.lot_inbox_alerts FROM PUBLIC, anon, authenticated;

-- 8. Sync: land new items, close answered ones ------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_sync_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE v_new int := 0; v_closed int := 0; v_started timestamptz := clock_timestamp(); v_reading jsonb;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS pg_temp.lot_inbox_lots ON COMMIT DROP AS
    SELECT l.vehicle_id, l.listing_url, l.seller_handle FROM public.bat_rep_live_lots() l WITH NO DATA;
  TRUNCATE pg_temp.lot_inbox_lots;
  INSERT INTO pg_temp.lot_inbox_lots SELECT l.vehicle_id, l.listing_url, l.seller_handle FROM public.bat_rep_live_lots() l;

  -- New items: bidder comments (not the seller) on a rep'd lot that matched a kind.
  WITH c AS (
    SELECT ac.id, ac.vehicle_id, ac.auction_event_id, l.listing_url, ac.bat_comment_id, ac.author_username, ac.posted_at,
           public.classify_lot_comment_v1(ac.comment_text, ac.comment_type, coalesce(ac.bid_amount, 0) > 0) AS k
      FROM pg_temp.lot_inbox_lots l
      JOIN public.auction_comments ac ON ac.vehicle_id = l.vehicle_id AND ac.source_url IN (l.listing_url, l.listing_url || '/')
     WHERE ac.is_seller IS NOT TRUE
       AND (l.seller_handle IS NULL OR lower(coalesce(ac.author_username,'')) <> lower(l.seller_handle))
       AND ac.posted_at IS NOT NULL
       -- a reply that opens by addressing another commenter is bidder-to-bidder talk, not a question for the seller
       AND (substring(lower(coalesce(ac.comment_text,'')) FROM '^\s*@\s?([^\s,:;.!?]+)') IS NULL
            OR (l.seller_handle IS NOT NULL
                AND substring(lower(ac.comment_text) FROM '^\s*@\s?([^\s,:;.!?]+)') = lower(l.seller_handle)))
       AND NOT EXISTS (SELECT 1 FROM public.lot_inbox i WHERE i.comment_id = ac.id)
  ), ins AS (
    INSERT INTO public.lot_inbox (comment_id, vehicle_id, auction_event_id, listing_url, bat_comment_id, author_username,
                                  kind, kinds, topics, matched_rules, priority, needs_reply, status, opened_at, sla_due_at,
                                  closed_at, close_reason, rule_version)
    SELECT c.id, c.vehicle_id, c.auction_event_id, c.listing_url, c.bat_comment_id, c.author_username,
           c.k->>'kind', ARRAY(SELECT jsonb_array_elements_text(c.k->'kinds')),
           ARRAY(SELECT jsonb_array_elements_text(c.k->'topics')), ARRAY(SELECT jsonb_array_elements_text(c.k->'rules')),
           p.priority, p.needs_reply,
           CASE WHEN (c.k->>'joke')::boolean AND c.k->>'kind' = 'question' THEN 'suppressed'
                WHEN NOT p.needs_reply THEN 'info' ELSE 'open' END,
           c.posted_at,
           CASE WHEN p.needs_reply THEN c.posted_at + make_interval(mins => p.sla_minutes) END,
           CASE WHEN ((c.k->>'joke')::boolean AND c.k->>'kind' = 'question') OR NOT p.needs_reply THEN c.posted_at END,
           CASE WHEN (c.k->>'joke')::boolean AND c.k->>'kind' = 'question' THEN 'joke'
                WHEN NOT p.needs_reply THEN 'no_reply_needed' END,
           c.k->>'rule_version'
      FROM c JOIN public.lot_inbox_kind_policy p ON p.kind = c.k->>'kind'
     WHERE c.k->>'kind' IS NOT NULL
    ON CONFLICT DO NOTHING
    RETURNING 1)
  SELECT count(*) INTO v_new FROM ins;

  -- Close: a later seller comment that addresses the author (@handle in its text, or BaT's mention list) closes
  --   (a) the author's only open item older than the reply                         -> seller_reply_sole_item;
  --   (b) else the author's open items sharing the most topics with the reply (ties all close) -> seller_reply_topic;
  --   (c) else, when no item shares a topic, the author's newest item if it carries no topic -> seller_reply_latest.
  -- A mention alone never closes a second item; the earliest qualifying reply is the answer.
  WITH s AS (
    SELECT ac.id, ac.vehicle_id, ac.posted_at, lower(coalesce(ac.comment_text,'')) AS txt, ac.mentions,
           ARRAY(SELECT jsonb_array_elements_text(public.classify_comment_question_v1(ac.comment_text)->'topics')) AS topics,
           (coalesce(ac.has_media, false) OR cardinality(coalesce(ac.media_urls, ARRAY[]::text[])) > 0) AS has_media,
           l.listing_url
      FROM pg_temp.lot_inbox_lots l
      JOIN public.auction_comments ac ON ac.vehicle_id = l.vehicle_id AND ac.source_url IN (l.listing_url, l.listing_url || '/')
     WHERE ac.is_seller IS TRUE OR (l.seller_handle IS NOT NULL AND lower(coalesce(ac.author_username,'')) = lower(l.seller_handle))
  ), cand AS (
    SELECT i.id, i.opened_at, i.topics, s.id AS reply_id, s.posted_at, lower(i.author_username) AS who,
           cardinality(ARRAY(SELECT unnest(i.topics) INTERSECT SELECT unnest(s.topics))) AS score
      FROM public.lot_inbox i
      JOIN s ON s.vehicle_id = i.vehicle_id AND s.listing_url = i.listing_url AND s.posted_at > i.opened_at
     WHERE i.status = 'open' AND i.author_username IS NOT NULL
       AND (position('@' || lower(i.author_username) IN s.txt) > 0
            OR lower(i.author_username) IN (SELECT lower(x) FROM unnest(coalesce(s.mentions, ARRAY[]::text[])) x))
       -- a request for media on a listed topic stays open until the seller's reply carries media; a promise is not delivery
       AND (s.has_media OR NOT EXISTS (
             SELECT 1 FROM public.lot_inbox_kind_policy p
              WHERE p.kind = ANY (i.kinds) AND i.topics && p.close_needs_media_on))
  ), ranked AS (
    SELECT cand.*, count(*) OVER w AS n_open, max(score) OVER w AS best,
           row_number() OVER (PARTITION BY reply_id, who ORDER BY opened_at DESC) AS newest_rank
      FROM cand WINDOW w AS (PARTITION BY reply_id, who)
  ), m AS (
    SELECT DISTINCT ON (id) id, reply_id, posted_at,
           CASE WHEN n_open = 1 THEN 'seller_reply_sole_item' WHEN score > 0 THEN 'seller_reply_topic' ELSE 'seller_reply_latest' END AS reason
      FROM ranked
     WHERE n_open = 1
        OR (score > 0 AND score = best)
        OR (best = 0 AND newest_rank = 1 AND cardinality(topics) = 0)
     ORDER BY id, posted_at
  ), upd AS (
    UPDATE public.lot_inbox i
       SET status = 'answered', answered_by_comment_id = m.reply_id, closed_at = m.posted_at, close_reason = m.reason
      FROM m WHERE i.id = m.id AND i.status = 'open'
    RETURNING 1)
  SELECT count(*) INTO v_closed FROM upd;

  v_reading := jsonb_build_object(
    'status', 'passed', 'new_items', v_new, 'closed_items', v_closed,
    'rep_lots', (SELECT count(*) FROM pg_temp.lot_inbox_lots),
    'open_items', (SELECT count(*) FROM public.lot_inbox i JOIN pg_temp.lot_inbox_lots l USING (vehicle_id, listing_url) WHERE i.status = 'open'),
    'overdue_items', (SELECT count(*) FROM public.lot_inbox i JOIN pg_temp.lot_inbox_lots l USING (vehicle_id, listing_url)
                       WHERE i.status = 'open' AND i.sla_due_at < now()),
    'newest_opened_at', (SELECT max(i.opened_at) FROM public.lot_inbox i JOIN pg_temp.lot_inbox_lots l USING (vehicle_id, listing_url)),
    -- the drafter runs on the owner's Mac: an open item with no draft 30 min after it landed means the drafter is down
    'undrafted_30m', (SELECT count(*) FROM public.lot_inbox i JOIN pg_temp.lot_inbox_lots l USING (vehicle_id, listing_url)
                       WHERE i.status = 'open' AND i.detected_at < now() - interval '30 minutes'
                         AND NOT EXISTS (SELECT 1 FROM public.lot_inbox_draft d WHERE d.inbox_id = i.id AND d.status <> 'superseded')),
    'run_at', now());
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('lot-inbox-sync', v_reading, now(), greatest(0, round(extract(epoch FROM clock_timestamp() - v_started) * 1000))::integer,
          now(), NULL, interval '5 minutes', interval '20 minutes')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END $f$;

-- 9. Evidence bundle: what a draft may cite. No amounts leave this function. -------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_evidence_v1(p_inbox_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE i public.lot_inbox; v_text text; v_items jsonb := '[]'; v_topics text[]; r record; v_refs int[];
BEGIN
  SELECT * INTO i FROM public.lot_inbox WHERE id = p_inbox_id;
  IF i.id IS NULL THEN RAISE EXCEPTION 'lot_inbox row % not found', p_inbox_id; END IF;
  SELECT comment_text INTO v_text FROM public.auction_comments WHERE id = i.comment_id;
  v_topics := CASE WHEN cardinality(i.topics) = 0 THEN ARRAY['general'] ELSE i.topics END;

  FOR r IN SELECT e.* FROM public.lot_inbox_topic_evidence e WHERE e.active AND e.topic = ANY (v_topics)
           ORDER BY e.topic, e.evidence_source, e.selector
  LOOP
    IF r.evidence_source = 'receipt_line_system' THEN
      v_items := v_items || coalesce((SELECT jsonb_agg(x ORDER BY x->>'date', x->>'ref') FROM (
        SELECT jsonb_build_object('ref', 'receipt_item:' || ri.id, 'kind', 'receipt_line', 'topic', r.topic,
                 'system_key', r.selector, 'receipt_id', rc.id, 'vendor', rc.vendor_name,
                 'date', coalesce(rc.receipt_date, rc.transaction_date),
                 'text', regexp_replace(left(ri.description, 160), '\$\s*[0-9][0-9,.]*', '[amount]', 'g'),
                 'part_number', ri.part_number,
                 'note', 'a receipt shows the part was bought, not that it was installed') AS x
          FROM public.receipts rc
          JOIN public.receipt_items ri ON ri.receipt_id = rc.id
         WHERE rc.vehicle_id = i.vehicle_id AND coalesce(rc.is_superseded,false) = false AND rc.duplicate_of IS NULL
           AND EXISTS (SELECT 1 FROM public.receipt_line_edges ed
                        WHERE ed.receipt_item_id = ri.id AND ed.classifier = 'system' AND ed.system_key = r.selector)
         ORDER BY coalesce(rc.receipt_date, rc.transaction_date) NULLS LAST, ri.line_number NULLS LAST, ri.id LIMIT r.max_rows) s), '[]');
    ELSIF r.evidence_source = 'code_reading' THEN
      v_items := v_items || coalesce((SELECT jsonb_agg(x ORDER BY x->>'ref') FROM (
        SELECT DISTINCT ON (k.kind, k.code) jsonb_build_object('ref', 'code_reading:' || k.id, 'kind', 'code_reading', 'topic', r.topic,
                 'reading_kind', k.kind, 'code', k.code, 'origin_table', k.origin_table, 'origin_id', k.origin_id,
                 'note', 'read off a photo or document by a reader; a reading, not a verdict') AS x
          FROM public.vehicle_code_readings k
         WHERE k.vehicle_id = i.vehicle_id AND k.state = 'active' AND k.kind ~ r.selector
         ORDER BY k.kind, k.code, k.confidence DESC NULLS LAST, k.id LIMIT r.max_rows) s), '[]');
    ELSIF r.evidence_source = 'receipt_summary' THEN
      v_items := v_items || coalesce((SELECT jsonb_build_array(jsonb_build_object('ref', 'receipt_summary:' || i.vehicle_id,
                 'kind', 'receipt_summary', 'topic', r.topic, 'receipts', count(DISTINCT rc.id), 'lines', count(ri.id),
                 'first_date', min(coalesce(rc.receipt_date, rc.transaction_date)), 'last_date', max(coalesce(rc.receipt_date, rc.transaction_date)),
                 'vendors', (SELECT jsonb_agg(v ORDER BY n DESC, v) FROM (SELECT rc2.vendor_name v, count(*) n FROM public.receipts rc2
                              WHERE rc2.vehicle_id = i.vehicle_id AND coalesce(rc2.is_superseded,false) = false AND rc2.duplicate_of IS NULL
                                AND rc2.vendor_name IS NOT NULL GROUP BY 1 ORDER BY 2 DESC, 1 LIMIT 10) t)))
          FROM public.receipts rc LEFT JOIN public.receipt_items ri ON ri.receipt_id = rc.id
         WHERE rc.vehicle_id = i.vehicle_id AND coalesce(rc.is_superseded,false) = false AND rc.duplicate_of IS NULL
         HAVING count(DISTINCT rc.id) > 0), '[]');
    ELSIF r.evidence_source = 'owner_testimony' THEN
      v_items := v_items || coalesce((SELECT jsonb_agg(jsonb_build_object('ref', 'owner_testimony:' || t.id, 'kind', 'owner_testimony',
                 'topic', t.topic, 'statement', regexp_replace(t.statement, '\$\s*[0-9][0-9,.]*', '[amount]', 'g'), 'stated_at', t.stated_at,
                 'note', 'the owner''s word, not proof') ORDER BY t.stated_at)
          FROM (SELECT * FROM public.owner_testimony t WHERE t.vehicle_id = i.vehicle_id AND t.topic = r.topic AND t.retired_at IS NULL
                 ORDER BY t.stated_at DESC, t.id LIMIT r.max_rows) t), '[]');
    END IF;
  END LOOP;

  -- Gallery photos the commenter cites by number ("pictures 470 and 471"): the lot's BaT gallery is 1-based on the page,
  -- vehicle_images.position is 0-based for source bat_import.
  SELECT array_agg(DISTINCT m[1]::int) INTO v_refs
    FROM regexp_matches(coalesce(substring(lower(v_text) FROM '(?:pictures?|pics?|photos?|images?)\s*#?\s*[0-9][0-9 ,&and#]*'), ''), '([0-9]{1,4})', 'g') m;
  IF v_refs IS NOT NULL THEN
    v_items := v_items || coalesce((SELECT jsonb_agg(jsonb_build_object('ref', 'image:' || vi.id, 'kind', 'gallery_photo',
                 'gallery_number', vi.position + 1, 'note', 'the photo the commenter cites') ORDER BY vi.position)
        FROM public.vehicle_images vi
       WHERE vi.vehicle_id = i.vehicle_id AND vi.source = 'bat_import' AND vi.position = ANY (SELECT n - 1 FROM unnest(v_refs) n)
         AND vi.is_superseded IS NOT TRUE), '[]');
  END IF;

  RETURN jsonb_build_object('inbox_id', i.id, 'topics', to_jsonb(v_topics), 'items', v_items,
                            'hash', md5(v_items::text), 'logic_version', 'lot_inbox_evidence_v1');
END $f$;

-- 10. What the drafter reads: open items with no current draft, or whose evidence changed --------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_drafts_due_v1(p_limit int DEFAULT 10)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE v_out jsonb := '[]'; r record; v_ev jsonb;
BEGIN
  FOR r IN
    SELECT i.*, ac.comment_text, d.evidence_hash AS draft_hash, d.status AS draft_status,
           v.year, v.make, v.model
      FROM public.lot_inbox i
      JOIN public.auction_comments ac ON ac.id = i.comment_id
      JOIN public.vehicles v ON v.id = i.vehicle_id
      LEFT JOIN public.lot_inbox_draft d ON d.inbox_id = i.id AND d.status <> 'superseded'
     WHERE i.status = 'open'
     ORDER BY i.priority, i.opened_at
  LOOP
    v_ev := public.lot_inbox_evidence_v1(r.id);
    CONTINUE WHEN r.draft_status = 'current' AND r.draft_hash = v_ev->>'hash';
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'inbox_id', r.id, 'kind', r.kind, 'kinds', r.kinds, 'topics', r.topics, 'author', r.author_username,
      'posted_at', r.opened_at, 'comment', r.comment_text, 'listing_url', r.listing_url,
      'vehicle', jsonb_build_object('year', r.year, 'make', r.make, 'model', r.model),
      'redraft_reason', CASE WHEN r.draft_status IS NULL THEN 'no_draft' WHEN r.draft_status = 'stale' THEN 'owner_answered' ELSE 'evidence_changed' END,
      'seller_replies', coalesce((SELECT jsonb_agg(jsonb_build_object('posted_at', s.posted_at, 'text', s.comment_text) ORDER BY s.posted_at)
                         FROM public.auction_comments s
                        WHERE s.vehicle_id = r.vehicle_id AND s.source_url IN (r.listing_url, r.listing_url || '/') AND s.is_seller IS TRUE), '[]'),
      'answered_owner_questions', coalesce((SELECT jsonb_agg(jsonb_build_object('topic', q.topic, 'question', q.question,
                         'answer_ref', 'owner_testimony:' || q.answer_testimony_id))
                         FROM public.owner_questions q WHERE q.vehicle_id = r.vehicle_id AND q.listing_url = r.listing_url AND q.status = 'answered'), '[]'),
      'evidence', v_ev));
    EXIT WHEN jsonb_array_length(v_out) >= greatest(p_limit, 1);
  END LOOP;
  RETURN jsonb_build_object('items', v_out, 'as_of', now());
END $f$;

-- 11. Draft writer -----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_draft_record_v1(
  p_inbox_id uuid, p_evidence_hash text, p_draft_text text, p_cited_refs text[], p_unknowns jsonb, p_model text, p_drafted_by text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE i public.lot_inbox; v_ev jsonb; v_refs text[]; v_bad text[]; v_id uuid; u jsonb; v_q uuid; v_qs int := 0;
        v_cited text[] := ARRAY(SELECT DISTINCT x FROM unnest(coalesce(p_cited_refs, '{}')) x WHERE x IS NOT NULL);
BEGIN
  SELECT * INTO i FROM public.lot_inbox WHERE id = p_inbox_id FOR UPDATE;
  IF i.id IS NULL THEN RAISE EXCEPTION 'lot_inbox row % not found', p_inbox_id; END IF;
  v_ev := public.lot_inbox_evidence_v1(p_inbox_id);
  IF p_evidence_hash IS DISTINCT FROM v_ev->>'hash' THEN
    RAISE EXCEPTION 'evidence changed since the draft was written (have %, now %)', p_evidence_hash, v_ev->>'hash' USING ERRCODE = '40001';
  END IF;
  v_refs := ARRAY(SELECT e->>'ref' FROM jsonb_array_elements(v_ev->'items') e);
  v_bad := ARRAY(SELECT x FROM unnest(v_cited) x WHERE NOT x = ANY (v_refs));
  IF cardinality(v_bad) > 0 THEN RAISE EXCEPTION 'cited refs not in the evidence bundle: %', v_bad USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(coalesce(p_unknowns, '[]')) <> 'array' OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(p_unknowns, '[]')) uu(v)
        WHERE jsonb_typeof(uu.v) <> 'object' OR coalesce(btrim(uu.v->>'question'), '') = ''
           OR coalesce(uu.v->>'topic','') NOT IN ('body_paint','drivetrain','documents_title','interior','provenance','video_photos','general')) THEN
    RAISE EXCEPTION 'unknowns must be [{topic, question}] with a known topic' USING ERRCODE = '22023';
  END IF;

  UPDATE public.lot_inbox_draft SET status = 'superseded', superseded_at = now() WHERE inbox_id = p_inbox_id AND status <> 'superseded';
  INSERT INTO public.lot_inbox_draft (inbox_id, draft_text, evidence_hash, cited_refs, cited_receipt_item_ids, cited_receipt_ids,
                                      cited_code_reading_ids, cited_observation_ids, cited_image_ids, cited_testimony_ids,
                                      unknowns, model, drafted_by)
  SELECT p_inbox_id, btrim(p_draft_text), p_evidence_hash, v_cited,
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'receipt_item:%'),
         ARRAY(SELECT DISTINCT (e->>'receipt_id')::uuid FROM jsonb_array_elements(v_ev->'items') e WHERE e->>'ref' = ANY (v_cited) AND e ? 'receipt_id'),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'code_reading:%'),
         ARRAY(SELECT DISTINCT (e->>'origin_id')::uuid FROM jsonb_array_elements(v_ev->'items') e
                WHERE e->>'ref' = ANY (v_cited) AND e->>'origin_table' = 'vehicle_observations' AND e->>'origin_id' IS NOT NULL),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'image:%'),
         ARRAY(SELECT split_part(x, ':', 2)::uuid FROM unnest(v_cited) x WHERE x LIKE 'owner_testimony:%'),
         coalesce(p_unknowns, '[]'), p_model, p_drafted_by
  RETURNING id INTO v_id;

  FOR u IN SELECT * FROM jsonb_array_elements(coalesce(p_unknowns, '[]')) LOOP
    INSERT INTO public.owner_questions (vehicle_id, auction_event_id, listing_url, topic, question, question_key)
    VALUES (i.vehicle_id, i.auction_event_id, i.listing_url, u->>'topic', btrim(u->>'question'),
            md5(regexp_replace(lower(btrim(u->>'question')), '[^a-z0-9]+', ' ', 'g')))
    ON CONFLICT (vehicle_id, listing_url, question_key) DO UPDATE SET topic = public.owner_questions.topic
    RETURNING id INTO v_q;
    INSERT INTO public.owner_question_items (question_id, inbox_id) VALUES (v_q, p_inbox_id) ON CONFLICT DO NOTHING;
    v_qs := v_qs + 1;
  END LOOP;
  RETURN jsonb_build_object('draft_id', v_id, 'cited', cardinality(v_cited), 'unknowns', v_qs);
END $f$;

-- 12. Owner answers: through record_owner_testimony_v1; the answer key marks linked drafts stale --------------------------
CREATE OR REPLACE FUNCTION public.owner_question_answer_v1(p_question_id uuid, p_statement text, p_recorded_via text DEFAULT 'app')
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE q public.owner_questions; v_t uuid; v_comment uuid;
BEGIN
  SELECT * INTO q FROM public.owner_questions WHERE id = p_question_id FOR UPDATE;
  IF q.id IS NULL THEN RAISE EXCEPTION 'owner question % not found', p_question_id; END IF;
  SELECT i.comment_id INTO v_comment FROM public.owner_question_items x JOIN public.lot_inbox i ON i.id = x.inbox_id
   WHERE x.question_id = q.id ORDER BY i.opened_at LIMIT 1;
  -- record_owner_testimony_v1 holds the gate: the vehicle's owner (by JWT), or service_role recording on the owner's behalf.
  v_t := public.record_owner_testimony_v1(q.vehicle_id, q.topic, p_statement,
           jsonb_build_array(jsonb_build_object('kind', 'owner_question', 'id', q.id, 'question', q.question)),
           v_comment, coalesce(p_recorded_via, 'app'), now());
  UPDATE public.owner_questions SET status = 'answered', answer_testimony_id = v_t, answered_at = now() WHERE id = q.id;
  RETURN v_t;
END $f$;

CREATE OR REPLACE FUNCTION public.owner_questions_redraft_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
BEGIN
  UPDATE public.lot_inbox_draft d SET status = 'stale'
    FROM public.owner_question_items x
   WHERE x.question_id = NEW.id AND d.inbox_id = x.inbox_id AND d.status = 'current';
  RETURN NULL;
END $f$;
DROP TRIGGER IF EXISTS owner_questions_redraft ON public.owner_questions;
CREATE TRIGGER owner_questions_redraft AFTER UPDATE OF answer_testimony_id ON public.owner_questions
  FOR EACH ROW WHEN (NEW.answer_testimony_id IS DISTINCT FROM OLD.answer_testimony_id) EXECUTE FUNCTION public.owner_questions_redraft_trg();

-- Batched per lot: what to ask the owner, in one message.
CREATE OR REPLACE VIEW public.v_owner_questions_open WITH (security_invoker = true) AS
SELECT q.vehicle_id, q.listing_url, count(*) AS open_questions, min(q.asked_at) AS oldest_asked_at,
       jsonb_agg(jsonb_build_object('id', q.id, 'topic', q.topic, 'question', q.question,
                 'raised_by_items', (SELECT count(*) FROM public.owner_question_items x WHERE x.question_id = q.id))
                 ORDER BY q.topic, q.asked_at) AS questions
  FROM public.owner_questions q
 WHERE q.status = 'open'
 GROUP BY q.vehicle_id, q.listing_url;
REVOKE ALL ON public.v_owner_questions_open FROM PUBLIC, anon, authenticated;

-- 13. Alert digest: what to send now, and the record of what was sent ----------------------------------------------------
CREATE OR REPLACE FUNCTION public.lot_inbox_alert_due_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE p public.lot_inbox_alert_policy; v_local time; v_items jsonb; v_last timestamptz; v_user uuid;
BEGIN
  SELECT * INTO p FROM public.lot_inbox_alert_policy WHERE id;
  IF p.id IS NULL THEN RETURN jsonb_build_object('send', false, 'reason', 'no_policy'); END IF;
  v_local := (now() AT TIME ZONE p.timezone)::time;
  IF NOT (v_local >= p.wake_start AND v_local < p.wake_end) THEN
    RETURN jsonb_build_object('send', false, 'reason', 'outside_waking_hours', 'local_time', v_local, 'timezone', p.timezone);
  END IF;
  SELECT max(created_at) INTO v_last FROM public.lot_inbox_alerts WHERE status IN ('sent','held');
  IF v_last > now() - make_interval(mins => p.min_gap_minutes) THEN
    RETURN jsonb_build_object('send', false, 'reason', 'min_gap', 'last_digest_at', v_last);
  END IF;

  WITH lots AS (SELECT l.vehicle_id, l.listing_url, l.auction_end_time FROM public.bat_rep_live_lots() l),
  due AS (
    SELECT i.*, lots.auction_end_time,
           CASE WHEN i.status = 'open' AND i.opened_at < now() - make_interval(mins => p.stale_after_minutes)
                     AND (i.alerted_at IS NULL OR i.alerted_at < now() - make_interval(mins => p.realert_minutes)) THEN 'open_over_sla'
                WHEN lots.auction_end_time - now() <= make_interval(hours => p.final_window_hours)
                     AND i.alerted_at IS NULL AND i.detected_at > lots.auction_end_time - make_interval(hours => p.final_window_hours)
                     AND i.status IN ('open','info') THEN 'new_in_final_window' END AS reason
      FROM public.lot_inbox i JOIN lots USING (vehicle_id, listing_url)
  )
  SELECT jsonb_agg(jsonb_build_object('inbox_id', d.id, 'reason', d.reason, 'kind', d.kind, 'author', d.author_username,
           'opened_at', d.opened_at, 'minutes_open', (extract(epoch FROM now() - d.opened_at) / 60)::int,
           'listing_url', d.listing_url, 'ends_at', d.auction_end_time,
           'comment', CASE WHEN d.kind = 'bid' THEN 'new bid' ELSE left(ac.comment_text, 240) END,
           'draft', (SELECT dr.draft_text FROM public.lot_inbox_draft dr WHERE dr.inbox_id = d.id AND dr.status = 'current'))
           ORDER BY d.priority, d.opened_at)
    INTO v_items
    FROM due d JOIN public.auction_comments ac ON ac.id = d.comment_id
   WHERE d.reason IS NOT NULL;

  IF v_items IS NULL THEN RETURN jsonb_build_object('send', false, 'reason', 'nothing_due'); END IF;

  -- The rep: the claimed user behind the seller identity, else the permission holder (bat_rep_live_lots' two rules).
  SELECT coalesce(x.claimed_by_user_id, x.user_id) INTO v_user
    FROM public.lot_inbox i
    JOIN public.vehicle_events e ON e.vehicle_id = i.vehicle_id AND e.source_platform = 'bat' AND e.source_url IN (i.listing_url, i.listing_url || '/')
    JOIN public.external_identities x ON x.platform = 'bat' AND x.handle = e.metadata ->> 'seller_username'
   WHERE i.id = (v_items->0->>'inbox_id')::uuid AND coalesce(x.claimed_by_user_id, x.user_id) IS NOT NULL
   LIMIT 1;
  IF v_user IS NULL THEN
    SELECT pr.user_id INTO v_user FROM public.lot_inbox i JOIN public.vehicle_user_permissions pr ON pr.vehicle_id = i.vehicle_id
     WHERE i.id = (v_items->0->>'inbox_id')::uuid AND pr.is_active AND pr.revoked_at IS NULL
       AND pr.role IN ('owner','consigned') ORDER BY pr.role LIMIT 1;
  END IF;
  RETURN jsonb_build_object('send', v_user IS NOT NULL, 'reason', CASE WHEN v_user IS NULL THEN 'no_recipient' ELSE 'due' END,
                            'recipient_user_id', v_user, 'channel', p.channel, 'items', v_items);
END $f$;

CREATE OR REPLACE FUNCTION public.lot_inbox_alert_record_v1(p_item_ids uuid[], p_reasons jsonb, p_channel text, p_status text,
                                                            p_outbox_id uuid DEFAULT NULL, p_error text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
DECLARE v_id uuid;
BEGIN
  INSERT INTO public.lot_inbox_alerts (item_ids, reasons, channel, status, outbox_id, error)
  VALUES (coalesce(p_item_ids, '{}'), coalesce(p_reasons, '[]'), p_channel, p_status, p_outbox_id, left(p_error, 500))
  RETURNING id INTO v_id;
  -- only a delivered digest stamps the items: a held or failed one is retried after min_gap_minutes
  IF p_status = 'sent' THEN
    UPDATE public.lot_inbox SET alerted_at = now() WHERE id = ANY (p_item_ids);
  END IF;
  RETURN v_id;
END $f$;

-- Drafter gauge: the Mac drafter reports each run here (v_job_health reads job_assay_readings).
CREATE OR REPLACE FUNCTION public.lot_inbox_drafter_gauge_v1(p_reading jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'public','pg_temp' AS $f$
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('lot-inbox-drafter', p_reading, now(), nullif(p_reading->>'elapsed_ms','')::integer, now(), p_reading->>'error',
          interval '10 minutes', interval '40 minutes')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = EXCLUDED.attempt_error,
        refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for
$f$;
REVOKE ALL ON FUNCTION public.lot_inbox_drafter_gauge_v1(jsonb) FROM PUBLIC, anon, authenticated;

-- 14. Grants: service role only ---------------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.classify_lot_comment_v1(text, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_sync_v1() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_evidence_v1(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_drafts_due_v1(int) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_draft_record_v1(uuid, text, text, text[], jsonb, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.owner_question_answer_v1(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.owner_questions_redraft_trg() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_alert_due_v1() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lot_inbox_alert_record_v1(uuid[], jsonb, text, text, uuid, text) FROM PUBLIC, anon, authenticated;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT EXECUTE ON FUNCTION public.lot_inbox_drafts_due_v1(int), public.lot_inbox_evidence_v1(uuid),
      public.lot_inbox_draft_record_v1(uuid, text, text, text[], jsonb, text, text),
      public.lot_inbox_alert_due_v1(), public.lot_inbox_alert_record_v1(uuid[], jsonb, text, text, uuid, text),
      public.lot_inbox_drafter_gauge_v1(jsonb),
      public.owner_question_answer_v1(uuid, text, text) TO service_role;
    GRANT SELECT ON public.lot_inbox, public.lot_inbox_draft, public.owner_questions, public.owner_question_items,
      public.v_owner_questions_open, public.lot_inbox_alerts TO service_role;
  END IF;
END $$;
-- The owner answers from his own session; record_owner_testimony_v1 checks he is the vehicle's owner.
GRANT EXECUTE ON FUNCTION public.owner_question_answer_v1(uuid, text, text) TO authenticated;

-- 15. Jobs ------------------------------------------------------------------------------------------------------------
DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lot-inbox-sync') THEN
      -- one minute after each bat-rep-lot-watch slot (2-59/5), so a read's comments are in
      PERFORM cron.schedule('lot-inbox-sync', '4-59/5 * * * *', $c$SET client_min_messages = error; SET statement_timeout = '30s'; SELECT public.lot_inbox_sync_v1();$c$);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lot-inbox-alert') THEN
      PERFORM cron.schedule('lot-inbox-alert', '6-59/10 * * * *', $c$SELECT net.http_post(
        url := public.get_service_url() || '/functions/v1/lot-inbox-alert',
        headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || public.get_service_role_key_for_cron()),
        body := '{}'::jsonb, timeout_milliseconds := 60000);$c$);
    END IF;
  END IF;
END $$;

COMMIT;
