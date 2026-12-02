-- lot_inbox_sync_v1: a seller reply that carries media answers the media-request topics (20261202204000).
--
-- WHY. Close rule (b) matches a seller reply to the author's items by topic overlap. A reply that is only "@handle"
-- plus a video (BaT comment 23467246, 2026-12-02 18:48Z: a YouTube embed, has_media true, text "@joseyfnwales") has
-- no topics, the author had 4 open items, all with topics, so rule (c) closed nothing and the video request stayed
-- open (lot-inbox-sync 19:29Z: closed_items 0).
-- WHAT. In the seller-reply CTE, a reply with media also carries every topic listed in
-- lot_inbox_kind_policy.close_needs_media_on (today {video_photos}: the rule row, not a literal). The media reply then
-- scores against the author's media requests and closes them by rule (b); items on other topics stay open.
-- Second change in the same CTE: the media requirement moves from the candidate filter to the close filter, so a
-- media request still counts toward the author's open items. Before, a no-media "@handle will post tonight" left one
-- other item as the author's "only" open item and closed it as seller_reply_sole_item.
-- Third: every run ranks a reply against the author's items open when the reply was posted (open now, or answered
-- after it), and a reply that already answered one of her items is spent for her. Before, a later run re-ranked an old
-- reply against what was left and closed her last item as seller_reply_sole_item on a reply that never addressed it
-- (found by the contract test's repeated syncs; no live row affected: 0 closes on prod before this file).
-- Nothing else in the function changes. Tables: none altered; lot_inbox rows are closed by the next sync run.
-- REVERT: re-run the function from 20261202201500_lot_inbox.sql.

BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '60s';

DO $guard$
DECLARE v text := (SELECT prosrc FROM pg_proc WHERE oid = 'public.lot_inbox_sync_v1()'::regprocedure);
BEGIN
  -- the 20261202201500 body (live md5 75ed10d8... at 2026-12-02 19:45Z) or this file's own body on a re-apply
  IF position('AS has_media,' IN v) = 0 THEN
    RAISE EXCEPTION 'lot_inbox_sync_v1() drifted from the 20261202201500 body; rebuild on the live body';
  END IF;
END
$guard$;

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
           -- a reply carrying media also answers the media-request topics (lot_inbox_kind_policy.close_needs_media_on)
           ARRAY(SELECT jsonb_array_elements_text(public.classify_comment_question_v1(ac.comment_text)->'topics')
                 UNION
                 SELECT unnest(p.close_needs_media_on) FROM public.lot_inbox_kind_policy p
                  WHERE coalesce(ac.has_media, false) OR cardinality(coalesce(ac.media_urls, ARRAY[]::text[])) > 0) AS topics,
           (coalesce(ac.has_media, false) OR cardinality(coalesce(ac.media_urls, ARRAY[]::text[])) > 0) AS has_media,
           l.listing_url
      FROM pg_temp.lot_inbox_lots l
      JOIN public.auction_comments ac ON ac.vehicle_id = l.vehicle_id AND ac.source_url IN (l.listing_url, l.listing_url || '/')
     WHERE ac.is_seller IS TRUE OR (l.seller_handle IS NOT NULL AND lower(coalesce(ac.author_username,'')) = lower(l.seller_handle))
  ), cand AS (
    SELECT i.id, i.status, i.opened_at, i.topics, s.id AS reply_id, s.posted_at, lower(i.author_username) AS who,
           cardinality(ARRAY(SELECT unnest(i.topics) INTERSECT SELECT unnest(s.topics))) AS score,
           -- a request for media on a listed topic stays open until the seller's reply carries media; a promise is not
           -- delivery. Checked at close (m), so the item still counts toward the author's open items (n_open).
           (s.has_media OR NOT EXISTS (
             SELECT 1 FROM public.lot_inbox_kind_policy p
              WHERE p.kind = ANY (i.kinds) AND i.topics && p.close_needs_media_on)) AS media_ok
      FROM public.lot_inbox i
      JOIN s ON s.vehicle_id = i.vehicle_id AND s.listing_url = i.listing_url AND s.posted_at > i.opened_at
     -- rank a reply against the author's items open when it was posted (open now, or answered after it), so a run
     -- after a later close sees the same set the first run saw; only items still open are closed (m)
     WHERE (i.status = 'open' OR (i.status = 'answered' AND i.closed_at > s.posted_at)) AND i.author_username IS NOT NULL
       AND (position('@' || lower(i.author_username) IN s.txt) > 0
            OR lower(i.author_username) IN (SELECT lower(x) FROM unnest(coalesce(s.mentions, ARRAY[]::text[])) x))
       -- a reply is spent for an author once it answered one of her items: a later run must not re-rank it against
       -- what is left (that made her remaining item "the only one" and closed it on the same reply)
       AND NOT EXISTS (SELECT 1 FROM public.lot_inbox j
                        WHERE j.answered_by_comment_id = s.id AND lower(j.author_username) = lower(i.author_username))
  ), ranked AS (
    SELECT cand.*, count(*) OVER w AS n_open,
           max(score) OVER w AS best,
           row_number() OVER (PARTITION BY reply_id, who ORDER BY opened_at DESC) AS newest_rank
      FROM cand WINDOW w AS (PARTITION BY reply_id, who)
  ), m AS (
    SELECT DISTINCT ON (id) id, reply_id, posted_at,
           CASE WHEN n_open = 1 THEN 'seller_reply_sole_item' WHEN score > 0 THEN 'seller_reply_topic' ELSE 'seller_reply_latest' END AS reason
      FROM ranked
     WHERE media_ok AND status = 'open'
       AND (n_open = 1
        OR (score > 0 AND score = best)
        OR (best = 0 AND newest_rank = 1 AND cardinality(topics) = 0))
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

REVOKE ALL ON FUNCTION public.lot_inbox_sync_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lot_inbox_sync_v1() TO service_role;

COMMIT;
