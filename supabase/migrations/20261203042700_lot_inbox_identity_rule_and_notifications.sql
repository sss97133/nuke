-- lot_inbox: identity-tag objections reach the inbox, and every open inbox item shows in the rep's app.
--
-- 1. Rule rows (comment_question_rules, read by classify_comment_question_v1 / classify_lot_comment_v1; no function change):
--    o_identity_altered  objection  an identity part (trim/cowl/body/data/VIN tag or plate, build sheet, PHS, Protect-O-Plate,
--                                   date codes, stamping) next to an alteration, fastener or doubt word (rivets, screws, swapped,
--                                   replaced, wrong, weird, suspicious, doesn't match ...), either order.
--    t_identity          topic      provenance, for the identity parts alone, so the draft's evidence bundle carries the body tag
--                                   and VIN readings (lot_inbox_topic_evidence provenance/code_reading ^(rpo_code|cowl_|vin)).
--    Missed case: BaT comment 23473691 ("Just weird to see a trim tag held in with rivets when screws were being used at that
--    point in time.") classified kind null / topics [] on 2026-12-03, so it never opened an item, alert or draft.
--    Measured before shipping on auction_comments by created_at, non-seller rows, 2026-11-26..12-02: the objection pattern
--    matched 2-12 comments a day of 2,596-14,685 (about 0.1%), the topic pattern 12-61 a day; only rep'd lots open items.
-- 2. Evidence row: provenance also lists sheetmetal bought (receipt_line_system 'body'); a replaced cowl panel is why a
--    body tag gets moved and refastened.
-- 3. In-app notification (user_notifications, read by the web NotificationCenter and the iOS Work tab under their own-row
--    policy): one row per open lot_inbox item for the rep, resolved as lot_inbox_alert_due_v1 does (claimed seller identity,
--    else the owner/consigned permission holder). action_url opens the vehicle (both apps route /vehicle/<id>; neither opens
--    an off-site link); metadata.bat_comment_url is the comment on BaT. A current draft rewrites the row's message and marks it
--    unread; the item closing marks it read. In-app only: the iOS app registers no APNs token, so nothing reaches the lock screen.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

INSERT INTO public.comment_question_rules (rule_key, kind, topic, pattern, note) VALUES
 ('o_identity_altered', 'objection', NULL,
  $p$\m((trim|cowl|body|data|vin|fisher(\s+body)?)\s+(tag|plate)s?|build\s+sheet|phs|protect[\s-]?o[\s-]?plate|date\s+codes?|re-?stamp\w*|stamp(ed|ing))\M.{0,100}\m(rivets?|riveted|screws?|screwed|swapped|replaced|re-?attached|re-?installed|wrong|incorrect|weird|odd|strange|suspicious|fishy|not\s+right|doesn['’]?t\s+(look|seem)\s+right|(doesn|don)['’]?t\s+match|mismatch\w*|tamper\w*|altered|missing|questionable)\M|\m(rivets?|riveted|screws?|screwed|swapped|replaced|re-?attached|re-?installed|wrong|incorrect|weird|odd|strange|suspicious|fishy|tamper\w*|altered|missing|questionable)\M.{0,60}\m((trim|cowl|body|data|vin|fisher(\s+body)?)\s+(tag|plate)s?|build\s+sheet|phs|protect[\s-]?o[\s-]?plate|date\s+codes?)\M$p$,
  'doubts an identity tag, its fasteners or its paperwork'),
 ('t_identity', 'topic', 'provenance',
  $p$\m((trim|cowl|body|data|vin|fisher(\s+body)?)\s+(tag|plate)s?|build\s+sheet|phs|protect[\s-]?o[\s-]?plate|date\s+codes?)\M$p$,
  'identity tags and factory paperwork')
ON CONFLICT (rule_key, version) DO NOTHING;

INSERT INTO public.lot_inbox_topic_evidence (topic, evidence_source, selector, max_rows, basis) VALUES
 ('provenance', 'receipt_line_system', 'body', 8, 'sheetmetal bought: a replaced cowl panel is why a body tag gets moved and refastened')
ON CONFLICT (topic, evidence_source, selector) DO NOTHING;

CREATE OR REPLACE FUNCTION public.lot_inbox_rep_user_v1(p_inbox_id uuid)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE v_user uuid;
BEGIN
  -- The rep: the claimed user behind the seller identity, else the owner/consigned permission holder
  -- (the same two rules as lot_inbox_alert_due_v1 and bat_rep_live_lots).
  SELECT coalesce(x.claimed_by_user_id, x.user_id) INTO v_user
    FROM public.lot_inbox i
    JOIN public.vehicle_events e ON e.vehicle_id = i.vehicle_id AND e.source_platform = 'bat' AND e.source_url IN (i.listing_url, i.listing_url || '/')
    JOIN public.external_identities x ON x.platform = 'bat' AND x.handle = e.metadata ->> 'seller_username'
   WHERE i.id = p_inbox_id AND coalesce(x.claimed_by_user_id, x.user_id) IS NOT NULL
   LIMIT 1;
  IF v_user IS NULL THEN
    SELECT pr.user_id INTO v_user FROM public.lot_inbox i JOIN public.vehicle_user_permissions pr ON pr.vehicle_id = i.vehicle_id
     WHERE i.id = p_inbox_id AND pr.is_active AND pr.revoked_at IS NULL AND pr.role IN ('owner','consigned')
     ORDER BY pr.role LIMIT 1;
  END IF;
  RETURN v_user;
END $f$;
REVOKE ALL ON FUNCTION public.lot_inbox_rep_user_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lot_inbox_rep_user_v1(uuid) TO service_role;

CREATE INDEX IF NOT EXISTS user_notifications_lot_inbox_idx
  ON public.user_notifications ((metadata ->> 'lot_inbox_id')) WHERE type = 'lot_inbox';

-- Create or refresh the rep's notification for one inbox item from its current state (comment + current draft).
-- Creates only for an open item; refreshes whatever exists. Returns the notification id, or NULL when there is no rep.
CREATE OR REPLACE FUNCTION public.lot_inbox_notify_v1(p_inbox_id uuid, p_mark_unread boolean DEFAULT false)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE i public.lot_inbox; v_user uuid; v_text text; d public.lot_inbox_draft; v_msg text; v_meta jsonb; v_id uuid;
BEGIN
  SELECT * INTO i FROM public.lot_inbox WHERE id = p_inbox_id;
  IF i.id IS NULL THEN RETURN NULL; END IF;
  v_user := public.lot_inbox_rep_user_v1(i.id);
  IF v_user IS NULL THEN RETURN NULL; END IF;
  SELECT regexp_replace(btrim(coalesce(comment_text, '')), '\s+', ' ', 'g') INTO v_text FROM public.auction_comments WHERE id = i.comment_id;
  SELECT * INTO d FROM public.lot_inbox_draft WHERE inbox_id = i.id AND status = 'current' ORDER BY created_at DESC LIMIT 1;
  v_msg := '"' || left(v_text, 600) || '"' || E'\n\n'
        || CASE WHEN d.id IS NOT NULL THEN 'Draft: ' || d.draft_text ELSE 'Draft: being written from the car''s records.' END;
  v_meta := jsonb_build_object(
    'lot_inbox_id', i.id, 'bat_comment_id', i.bat_comment_id, 'author', i.author_username, 'kind', i.kind,
    'topics', to_jsonb(i.topics), 'status', i.status, 'opened_at', i.opened_at, 'sla_due_at', i.sla_due_at,
    'listing_url', i.listing_url,
    'bat_comment_url', CASE WHEN i.bat_comment_id IS NOT NULL THEN rtrim(i.listing_url, '/') || '/#comment-' || i.bat_comment_id END,
    'draft_id', d.id, 'draft_text', d.draft_text, 'draft_cited_refs', to_jsonb(d.cited_refs), 'draft_unknowns', d.unknowns);

  UPDATE public.user_notifications n
     SET message = v_msg, metadata = coalesce(n.metadata, '{}'::jsonb) || v_meta,
         is_read = CASE WHEN p_mark_unread AND i.status = 'open' THEN false ELSE n.is_read END,
         read_at = CASE WHEN p_mark_unread AND i.status = 'open' THEN NULL ELSE n.read_at END
   WHERE n.type = 'lot_inbox' AND n.metadata ->> 'lot_inbox_id' = i.id::text AND n.user_id = v_user
  RETURNING n.id INTO v_id;
  IF v_id IS NOT NULL OR i.status <> 'open' THEN RETURN v_id; END IF;

  INSERT INTO public.user_notifications (user_id, type, notification_type, title, message, metadata, vehicle_id, action_url)
  VALUES (v_user, 'lot_inbox', 'lot_inbox',
          'BaT ' || replace(i.kind, '_', ' ') || ' from @' || coalesce(i.author_username, '?'),
          v_msg, v_meta, i.vehicle_id, '/vehicle/' || i.vehicle_id)
  RETURNING id INTO v_id;
  RETURN v_id;
END $f$;
REVOKE ALL ON FUNCTION public.lot_inbox_notify_v1(uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lot_inbox_notify_v1(uuid, boolean) TO service_role;

-- Triggers never block the sync or the drafter: a notification failure is a warning, not a lost inbox row.
CREATE OR REPLACE FUNCTION public.lot_inbox_notify_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
BEGIN
  BEGIN
    IF TG_TABLE_NAME = 'lot_inbox_draft' THEN
      PERFORM public.lot_inbox_notify_v1(NEW.inbox_id, true);
    ELSIF TG_OP = 'INSERT' THEN
      PERFORM public.lot_inbox_notify_v1(NEW.id, false);
    ELSE
      UPDATE public.user_notifications n
         SET is_read = true, read_at = coalesce(n.read_at, now()),
             metadata = coalesce(n.metadata, '{}'::jsonb) || jsonb_build_object('status', NEW.status, 'close_reason', NEW.close_reason,
                                                                               'closed_at', NEW.closed_at)
       WHERE n.type = 'lot_inbox' AND n.metadata ->> 'lot_inbox_id' = NEW.id::text;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'lot_inbox_notify_trg (%): %', TG_TABLE_NAME, SQLERRM;
  END;
  RETURN NULL;
END $f$;
REVOKE ALL ON FUNCTION public.lot_inbox_notify_trg() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS lot_inbox_notify_open ON public.lot_inbox;
CREATE TRIGGER lot_inbox_notify_open AFTER INSERT ON public.lot_inbox
  FOR EACH ROW WHEN (NEW.status = 'open') EXECUTE FUNCTION public.lot_inbox_notify_trg();
DROP TRIGGER IF EXISTS lot_inbox_notify_close ON public.lot_inbox;
CREATE TRIGGER lot_inbox_notify_close AFTER UPDATE OF status ON public.lot_inbox
  FOR EACH ROW WHEN (OLD.status = 'open' AND NEW.status <> 'open') EXECUTE FUNCTION public.lot_inbox_notify_trg();
DROP TRIGGER IF EXISTS lot_inbox_draft_notify ON public.lot_inbox_draft;
CREATE TRIGGER lot_inbox_draft_notify AFTER INSERT ON public.lot_inbox_draft
  FOR EACH ROW WHEN (NEW.status = 'current') EXECUTE FUNCTION public.lot_inbox_notify_trg();

-- Items already open on live rep'd lots get their notification now.
DO $backfill$ BEGIN
  PERFORM public.lot_inbox_notify_v1(i.id, false)
     FROM public.lot_inbox i JOIN public.bat_rep_live_lots() l ON l.vehicle_id = i.vehicle_id AND l.listing_url = i.listing_url
    WHERE i.status = 'open';
END $backfill$;

COMMIT;
