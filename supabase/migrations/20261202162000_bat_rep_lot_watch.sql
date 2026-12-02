-- bat_rep_lot_watch_v1: a live BaT lot we rep is read every 10 minutes, so agents and the profile can answer bidder
-- questions mid-auction from fresh rows.
--
-- WHY. bat-live-pull (job 510) reads a lot on a cadence keyed to its time to close: cadence_minutes.over_48h 1440,
-- h12_to_48 360, under_12h 60, and every minute in the last 10 minutes (plus the native stream). A lot more than 48 h
-- from its close is read once a day. Measured 2026-12-02 14:15Z on the one live lot we rep: monitored_auctions
-- poll_interval_ms 86,400,000, last read 2026-12-01 20:00Z, next 2026-12-02 20:00Z; its vehicle_events row held
-- 3,419 views / 19 comments while the page showed 4,156 / 27. Pulling next_poll_at forward does not help: the
-- puller's rest queue orders lots inside its 48 h window first, and 109 of them were due (oldest 07:28Z) at 8 slots
-- a minute.
--
-- WHAT.
--   1. Rule row: live_auction_sources (bat) scraping_config.live_pull.rep_watch = {cadence_minutes 10,
--      closing_handoff_minutes 10, stale_after_minutes 25, max_fetches_per_hour 7, permission_roles [owner,
--      consigned], since, basis}.
--   2. bat_rep_live_lots(): the live BaT monitors we rep. A lot is ours when (a) its seller handle, as the reader
--      recorded it on the lot's vehicle_events row (metadata.seller_username), is a BaT external_identities row
--      claimed by a Nuke user, or (b) its vehicle has an active, unexpired, unrevoked vehicle_user_permissions row
--      whose role is in permission_roles. Measured 2026-12-02: each of (a) and (b) selects 1 of 767 live lots.
--   3. bat_rep_lot_watch_run() (cron bat-rep-lot-watch, every 5 min): for each rep'd lot more than
--      closing_handoff_minutes from its close and last dispatched cadence_minutes ago (30 s slack for cron jitter),
--      posts the puller's own read ({url, prefer_snapshot false}) to extract-bat-core and stamps the monitor
--      (last_synced_at now, next_poll_at now + cadence + 5 min, poll_interval_ms = cadence) so the puller accounts the
--      read (its step 1) and does not dispatch the lot again before this job does. One page fetch per lot per
--      cadence: extract-bat-core makes one direct request per call and saves it as a listing_page_snapshots row. The
--      reader already writes what a bidder question needs: vehicle_events (views, watchers, high bid, bid count,
--      comment count), auction_events, and auction_comments (every comment and bid, a BaT comment id never written
--      twice for the vehicle). Inside the closing window the puller's closing slot and the stream own the lot.
--      Each run writes its gauge to job_assay_readings (shown in v_job_health.assay).
--   4. bat_rep_lot_watch_reading() / bat_rep_lot_watch_check() (cron bat-rep-lot-watch-check, every 15 min): fails
--      when a rep'd lot outside the closing window has no read for stale_after_minutes (after a grace period from
--      since), or its listing URL took more than max_fetches_per_hour snapshots in the last hour (a second fetcher).
--   5. v_bat_rep_lot_questions: every comment on a rep'd live lot with has_question, by someone other than the
--      seller, with unanswered = true until a later seller comment (is_seller, or authored by the seller handle)
--      replies to it (BaT's replyTo or an @mention, both kept in mentions, or @handle in the text).
-- Revert: cron.unschedule both jobs; drop the view and the four functions; remove live_pull.rep_watch.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

UPDATE public.live_auction_sources
SET scraping_config = jsonb_set(coalesce(scraping_config, '{}'::jsonb), '{live_pull}',
      coalesce(scraping_config -> 'live_pull', '{}'::jsonb) || jsonb_build_object('rep_watch', jsonb_build_object(
        'cadence_minutes', 10,
        'closing_handoff_minutes', 10,
        'stale_after_minutes', 25,
        'max_fetches_per_hour', 7,
        'permission_roles', jsonb_build_array('owner', 'consigned'),
        'since', now(),
        'basis', 'Lots we rep are read every 10 min while live so bidder questions are answered from fresh rows; '
                 || 'over_48h cadence was 1440 min (2026-12-02: rep''d lot 3,419 views stored vs 4,156 on the page). '
                 || 'One extract-bat-core page fetch per lot per cadence; closing window stays with the puller and stream.')))
WHERE slug = 'bat'
  AND scraping_config #> '{live_pull,rep_watch}' IS NULL;

CREATE OR REPLACE FUNCTION public.bat_rep_live_lots()
RETURNS TABLE(monitor_id uuid, vehicle_id uuid, listing_url text, auction_end_time timestamptz,
              last_synced_at timestamptz, seller_handle text, rep_basis text[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH rule AS (
    SELECT s.id AS source_id,
           coalesce(ARRAY(SELECT jsonb_array_elements_text(
             CASE WHEN jsonb_typeof(s.scraping_config #> '{live_pull,rep_watch,permission_roles}') = 'array'
                  THEN s.scraping_config #> '{live_pull,rep_watch,permission_roles}' ELSE '[]'::jsonb END)), ARRAY[]::text[]) AS roles
    FROM public.live_auction_sources s
    WHERE s.slug = 'bat'
  ), lots AS (
    SELECT m.id, m.vehicle_id, rtrim(m.external_auction_url, '/') AS url, m.auction_end_time, m.last_synced_at, rule.roles
    FROM rule
    JOIN public.monitored_auctions m ON m.source_id = rule.source_id
    WHERE m.is_live AND m.vehicle_id IS NOT NULL AND m.auction_end_time > now()
      AND m.external_auction_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
  )
  SELECT l.id, l.vehicle_id, l.url, l.auction_end_time, l.last_synced_at, seller.handle,
         array_remove(ARRAY[CASE WHEN seller.claimed THEN 'seller_identity_claimed' END, perm.basis], NULL)
  FROM lots l
  LEFT JOIN LATERAL (
    SELECT e.metadata ->> 'seller_username' AS handle,
           EXISTS (SELECT 1 FROM public.external_identities x
                   WHERE x.platform = 'bat' AND x.handle = e.metadata ->> 'seller_username'
                     AND coalesce(x.claimed_by_user_id, x.user_id) IS NOT NULL) AS claimed
    FROM public.vehicle_events e
    WHERE e.vehicle_id = l.vehicle_id AND e.source_platform = 'bat'
      AND e.source_url IN (l.url, l.url || '/')
      AND nullif(e.metadata ->> 'seller_username', '') IS NOT NULL
    ORDER BY e.updated_at DESC NULLS LAST
    LIMIT 1
  ) seller ON true
  LEFT JOIN LATERAL (
    SELECT 'vehicle_permission:' || p.role AS basis
    FROM public.vehicle_user_permissions p
    WHERE p.vehicle_id = l.vehicle_id AND p.is_active AND p.revoked_at IS NULL
      AND (p.expires_at IS NULL OR p.expires_at > now())
      AND p.role = ANY (l.roles)
    ORDER BY p.role
    LIMIT 1
  ) perm ON true
  WHERE seller.claimed IS TRUE OR perm.basis IS NOT NULL
$function$;

CREATE OR REPLACE FUNCTION public.bat_rep_lot_watch_reading()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH rule AS (
    SELECT s.scraping_config #> '{live_pull,rep_watch}' AS r FROM public.live_auction_sources s WHERE s.slug = 'bat'
  ), p AS (
    SELECT make_interval(mins => CASE WHEN r ->> 'closing_handoff_minutes' ~ '^\d{1,4}$' THEN (r ->> 'closing_handoff_minutes')::int END) AS handoff,
           make_interval(mins => CASE WHEN r ->> 'stale_after_minutes' ~ '^\d{1,4}$' THEN (r ->> 'stale_after_minutes')::int END) AS stale_after,
           CASE WHEN r ->> 'max_fetches_per_hour' ~ '^\d{1,4}$' THEN (r ->> 'max_fetches_per_hour')::int END AS max_fetches,
           CASE WHEN pg_input_is_valid(r ->> 'since', 'timestamp with time zone') THEN (r ->> 'since')::timestamptz END AS since
    FROM rule
  ), lots AS (
    SELECT l.monitor_id, l.listing_url, l.rep_basis, l.last_synced_at,
           (SELECT max(CASE WHEN pg_input_is_valid(e.metadata #>> '{source_read,at}', 'timestamp with time zone')
                            THEN (e.metadata #>> '{source_read,at}')::timestamptz END)
              FROM public.vehicle_events e
             WHERE e.vehicle_id = l.vehicle_id AND e.source_platform = 'bat'
               AND e.source_url IN (l.listing_url, l.listing_url || '/')) AS last_read_at,
           (SELECT count(*) FROM public.listing_page_snapshots s
             WHERE s.platform = 'bat' AND s.listing_url IN (l.listing_url, l.listing_url || '/')
               AND s.fetched_at > now() - interval '1 hour')::int AS fetches_1h
    FROM public.bat_rep_live_lots() l, p
    WHERE l.auction_end_time > now() + p.handoff
  ), judged AS (
    SELECT lots.*,
           (p.since IS NOT NULL AND p.since < now() - p.stale_after
            AND coalesce(lots.last_read_at, '-infinity'::timestamptz) < now() - p.stale_after) AS stale,
           (lots.fetches_1h > p.max_fetches) AS over_budget
    FROM lots, p
  )
  SELECT jsonb_build_object(
    'status', CASE WHEN (SELECT r FROM rule) IS NULL OR (SELECT handoff IS NULL OR stale_after IS NULL OR max_fetches IS NULL FROM p)
                     THEN 'failed'
                   WHEN EXISTS (SELECT 1 FROM judged WHERE stale OR over_budget) THEN 'failed'
                   ELSE 'passed' END,
    'rep_lots', (SELECT count(*) FROM judged),
    'stale', (SELECT count(*) FROM judged WHERE stale),
    'over_budget', (SELECT count(*) FROM judged WHERE over_budget),
    'lots', coalesce((SELECT jsonb_agg(jsonb_build_object('monitor_id', monitor_id, 'listing_url', listing_url,
                        'rep_basis', rep_basis, 'last_dispatched_at', last_synced_at, 'last_read_at', last_read_at,
                        'fetches_1h', fetches_1h, 'stale', stale, 'over_budget', over_budget) ORDER BY listing_url)
                      FROM judged), '[]'::jsonb))
$function$;

CREATE OR REPLACE FUNCTION public.bat_rep_lot_watch_run()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_rule    jsonb;
  v_cad     interval;
  v_handoff interval;
  v_now     timestamptz := now();
  v_started timestamptz := clock_timestamp();
  v_key     text;
  v_base    text;
  v_sent    integer := 0;
  v_urls    jsonb := '[]'::jsonb;
  v_reading jsonb;
  r         record;
BEGIN
  SELECT s.scraping_config #> '{live_pull,rep_watch}' INTO v_rule FROM public.live_auction_sources s WHERE s.slug = 'bat';
  v_cad := make_interval(mins => CASE WHEN v_rule ->> 'cadence_minutes' ~ '^\d{1,4}$' THEN (v_rule ->> 'cadence_minutes')::int END);
  v_handoff := make_interval(mins => CASE WHEN v_rule ->> 'closing_handoff_minutes' ~ '^\d{1,4}$' THEN (v_rule ->> 'closing_handoff_minutes')::int END);
  IF v_cad IS NULL OR v_handoff IS NULL THEN
    RAISE EXCEPTION 'bat_rep_lot_watch_run: live_pull.rep_watch needs cadence_minutes and closing_handoff_minutes';
  END IF;
  -- one page fetch per lot per cadence: never tighter than 5 minutes, whatever the rule row says
  IF v_cad < interval '5 minutes' THEN
    RAISE EXCEPTION 'bat_rep_lot_watch_run: cadence_minutes % is under the 5 minute floor', v_rule ->> 'cadence_minutes';
  END IF;

  FOR r IN
    SELECT m.id, rtrim(m.external_auction_url, '/') AS url
    FROM public.monitored_auctions m
    WHERE m.id IN (SELECT l.monitor_id FROM public.bat_rep_live_lots() l WHERE l.auction_end_time > v_now + v_handoff)
      AND m.is_live
      AND (m.last_synced_at IS NULL OR m.last_synced_at <= v_now - v_cad + interval '30 seconds')
    ORDER BY m.id
    FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_key  := coalesce(v_key, public.get_service_role_key_for_cron());
    v_base := coalesce(v_base, public.get_service_url());
    PERFORM net.http_post(
      url := v_base || '/functions/v1/extract-bat-core',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key),
      body := jsonb_build_object('url', r.url, 'prefer_snapshot', false),
      timeout_milliseconds := 150000);
    UPDATE public.monitored_auctions
    SET last_synced_at   = v_now,
        next_poll_at     = v_now + v_cad + interval '5 minutes',
        poll_interval_ms = (extract(epoch FROM v_cad) * 1000)::integer
    WHERE id = r.id;
    v_sent := v_sent + 1;
    v_urls := v_urls || to_jsonb(r.url);
  END LOOP;

  v_reading := public.bat_rep_lot_watch_reading() || jsonb_build_object('dispatched', v_sent, 'dispatched_urls', v_urls,
    'cadence_minutes', (extract(epoch FROM v_cad) / 60)::integer, 'run_at', v_now);
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('bat-rep-lot-watch', v_reading, now(),
          greatest(0, round(extract(epoch FROM clock_timestamp() - v_started) * 1000))::integer, now(), NULL,
          interval '5 minutes', interval '20 minutes')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every,
        fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END;
$function$;

CREATE OR REPLACE FUNCTION public.bat_rep_lot_watch_check()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v jsonb := public.bat_rep_lot_watch_reading();
BEGIN
  IF v ->> 'status' IS DISTINCT FROM 'passed' THEN
    RAISE EXCEPTION 'bat-rep-lot-watch: % stale, % over the fetch budget of % rep''d lots: %',
      v ->> 'stale', v ->> 'over_budget', v ->> 'rep_lots', (v -> 'lots')::text;
  END IF;
  RETURN v;
END;
$function$;

CREATE OR REPLACE VIEW public.v_bat_rep_lot_questions WITH (security_invoker = true) AS
SELECT l.monitor_id, l.vehicle_id, l.listing_url, l.auction_end_time, l.seller_handle,
       q.id AS comment_id, q.bat_comment_id, q.posted_at, q.author_username, q.comment_text,
       a.id IS NULL AS unanswered,
       a.id AS answer_comment_id, a.bat_comment_id AS answer_bat_comment_id, a.posted_at AS answered_at
FROM public.bat_rep_live_lots() l
JOIN public.auction_comments q
  ON q.vehicle_id = l.vehicle_id AND q.source_url IN (l.listing_url, l.listing_url || '/')
 AND q.has_question IS TRUE AND q.is_seller IS NOT TRUE
 AND (l.seller_handle IS NULL OR lower(coalesce(q.author_username, '')) <> lower(l.seller_handle))
LEFT JOIN LATERAL (
  SELECT s.id, s.bat_comment_id, s.posted_at
  FROM public.auction_comments s
  WHERE s.vehicle_id = q.vehicle_id AND s.source_url IN (l.listing_url, l.listing_url || '/')
    AND (s.is_seller IS TRUE OR lower(s.author_username) = lower(l.seller_handle))
    AND s.posted_at > q.posted_at
    AND q.author_username IS NOT NULL
    AND (lower(q.author_username) IN (SELECT lower(x) FROM unnest(s.mentions) x)
         OR position(lower('@' || q.author_username) IN lower(coalesce(s.comment_text, ''))) > 0)
  ORDER BY s.posted_at
  LIMIT 1
) a ON true;

REVOKE ALL ON FUNCTION public.bat_rep_live_lots() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.bat_rep_lot_watch_reading() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.bat_rep_lot_watch_run() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.bat_rep_lot_watch_check() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.v_bat_rep_lot_questions FROM PUBLIC, anon, authenticated;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT EXECUTE ON FUNCTION public.bat_rep_live_lots(), public.bat_rep_lot_watch_reading() TO service_role;
    GRANT SELECT ON public.v_bat_rep_lot_questions TO service_role;
  END IF;
END $$;

COMMENT ON FUNCTION public.bat_rep_live_lots() IS
  'Live BaT monitors we rep: seller handle claimed by a Nuke user, or an active vehicle_user_permissions role in live_pull.rep_watch.permission_roles. Read by bat_rep_lot_watch_run and v_bat_rep_lot_questions.';
COMMENT ON VIEW public.v_bat_rep_lot_questions IS
  'Questions (has_question) on live BaT lots we rep; unanswered until a later seller comment replies (mentions / @handle).';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'bat-rep-lot-watch') THEN
    PERFORM cron.schedule('bat-rep-lot-watch', '2-59/5 * * * *',
      $cmd$SET statement_timeout = '30s'; SELECT public.bat_rep_lot_watch_run();$cmd$);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'bat-rep-lot-watch-check') THEN
    PERFORM cron.schedule('bat-rep-lot-watch-check', '9-59/15 * * * *',
      $cmd$SET statement_timeout = '20s'; SELECT public.bat_rep_lot_watch_check();$cmd$);
  END IF;
END $$;
