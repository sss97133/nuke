-- Work, as the car's state now: the work_sessions fold gets a scheduled writer again, and one reader returns what the
-- vehicle's Work card shows.
--
-- Defect (read 2026-12-04 ~20:00 UTC):
--   work_sessions: 1,925 rows, newest session_date 2026-06-20, newest created_at 2026-07-20: 0 rows per 24 h. On the
--   owner's account alone, 102 vehicles carry 1,242 capture days (frames from his own camera with EXIF time); 136 of
--   those days have no session. The hourly job resolve-work-sessions-from-evidence reports "passed" but only stamps
--   metadata on rows that already exist; nothing schedules derive_work_sessions (the in-database writer,
--   20260622090000). That writer also (a) returned early when vehicles.owner_id is null, as on a car he works on and
--   sells for its owner, and (b) grouped every frame by coalesce(taken_at, created_at) with no source filter, so a day
--   of auction-gallery imports became a "work day".
--   The vehicle Work card read only work_orders (vehicle_work_orders_read), so a car with a live auction and buyer
--   questions waiting showed a completed exhaust job from April.
--
-- Fix:
--   1. work_session_capture_sources: rule rows naming the image sources that are a person's own capture with camera
--      time. Only these frames make work days.
--   2. derive_work_sessions(vehicle): taken_at only, capture-class sources only, the day's uploader as the user
--      (falling back to owner_id, user_id, uploaded_by); refreshes count and clock on its own rows (capture_derived,
--      status 'derived', unconfirmed) when a day grows; never writes vehicle_images (testimony; the old version stamped
--      work_session_id in place). Same signature, grain (vehicle x UTC day) and insert columns; the triggers on
--      work_sessions fire as before.
--   3. derive_work_sessions_due(max): for every account, compares its capture days per vehicle with work_sessions
--      (index-backed scan of the account's own frames; ~5.6 s for the largest account, measured 2026-12-04) and runs the
--      writer on the vehicles with a missing or grown day, newest day first. Filing assigns vehicle_id after upload, so
--      an upload-time window would miss frames; the compare does not. Cron derive-work-sessions-due every 30 minutes;
--      its first runs are the backfill.
--   4. vehicle_work_now_read(vehicle): live listings from vehicle_events (one per platform, active before upcoming; a
--      URL-less upcoming row older than two days dropped); the rep's questions on a live lot (owner only, from
--      lot_comment_answer_drafts_v1: a question that opens by @-addressing another commenter is not asked of the
--      seller; replies pair one-to-one: an asker's question counts as answered when at least as many later seller
--      comments @-mention the asker as that asker has questions from it on); work days from work_sessions (owner and
--      access holders only; a capture_derived day shows only while capture frames remain in its window) with cover
--      frames; the newest capture frame's camera time; work-order counts; a state word.
SET statement_timeout = '120s';
SET lock_timeout = '5s';

-- 1. Rule rows -----------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.work_session_capture_sources (
  source text PRIMARY KEY,
  note text NOT NULL,
  added_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.work_session_capture_sources IS
  'Rule rows: vehicle_images.source values that are a person''s own capture with camera time (EXIF taken_at). Only these '
  'frames make work days in derive_work_sessions; listing galleries and scrapes never do. Grain: one source label.';
ALTER TABLE public.work_session_capture_sources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.work_session_capture_sources FROM anon, authenticated;
GRANT SELECT ON public.work_session_capture_sources TO service_role;

INSERT INTO public.work_session_capture_sources(source, note) VALUES
  ('capture_relay_ios',   'iOS app capture relay: phone photos with EXIF time'),
  ('iphoto',              'Apple Photos library sync'),
  ('user_upload',         'photos a signed-in account uploaded from its own device'),
  ('imessage_thread',     'photos received in a message thread from the person doing or inspecting the work'),
  ('ssd_heic',            'owner archive drive import, HEIC originals with EXIF time'),
  ('ssd_export',          'owner archive drive import, exported originals with EXIF time'),
  ('ssd_blast',           'owner archive drive import, bulk originals with EXIF time'),
  ('hd_archive',          'owner hard-drive archive import with EXIF time'),
  ('hd_archive_unsorted', 'owner hard-drive archive import, unsorted, with EXIF time')
ON CONFLICT (source) DO NOTHING;

-- 2. The writer ----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.derive_work_sessions(p_vehicle_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
  v_fallback uuid;
  v_created int := 0;
  v_refreshed int := 0;
  v_sources text[] := ARRAY(SELECT source FROM public.work_session_capture_sources);
BEGIN
  SELECT coalesce(owner_id, user_id, uploaded_by) INTO v_fallback FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'error', 'vehicle not found');
  END IF;

  -- One session per vehicle and UTC capture day, from capture-class frames with camera time only.
  WITH frames AS (
    SELECT vi.user_id, vi.taken_at
    FROM public.vehicle_images vi
    WHERE vi.vehicle_id = p_vehicle_id
      AND vi.source = ANY (v_sources)
      AND vi.taken_at IS NOT NULL
      AND vi.taken_at <= now() + interval '1 day'
      AND coalesce(vi.is_superseded, false) = false
      AND coalesce(vi.image_vehicle_match_status, 'pending') NOT IN ('unrelated', 'mismatch')
  ), days AS (
    SELECT f.taken_at::date AS d, min(f.taken_at) AS start_ts, max(f.taken_at) AS end_ts, count(*)::int AS n,
           coalesce(mode() WITHIN GROUP (ORDER BY f.user_id), v_fallback) AS uid
    FROM frames f GROUP BY 1
  ), ins AS (
    INSERT INTO public.work_sessions
      (id, user_id, vehicle_id, session_date, start_time, end_time,
       duration_minutes, image_count, status, session_type, created_at, updated_at)
    SELECT gen_random_uuid(), x.uid, p_vehicle_id, x.d, x.start_ts, x.end_ts,
           GREATEST(0, floor(extract(epoch FROM (x.end_ts - x.start_ts)) / 60)::int),
           x.n, 'derived', 'capture_derived', now(), now()
    FROM days x
    WHERE x.uid IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.work_sessions ws
                      WHERE ws.vehicle_id = p_vehicle_id AND ws.session_date = x.d)
    ON CONFLICT (vehicle_id, start_time) DO NOTHING
    RETURNING 1
  ), upd AS (
    -- A day still being shot grows: refresh this writer's own row, never a confirmed, completed or hand-made one.
    UPDATE public.work_sessions ws
    SET image_count = x.n,
        start_time = LEAST(ws.start_time, x.start_ts),
        end_time = GREATEST(ws.end_time, x.end_ts),
        duration_minutes = GREATEST(0, floor(extract(epoch FROM
          (GREATEST(ws.end_time, x.end_ts) - LEAST(ws.start_time, x.start_ts))) / 60)::int)
    FROM days x
    WHERE ws.vehicle_id = p_vehicle_id AND ws.session_date = x.d
      AND ws.session_type = 'capture_derived' AND ws.status = 'derived' AND ws.owner_confirmed_at IS NULL
      AND (ws.image_count IS DISTINCT FROM x.n OR ws.end_time < x.end_ts OR ws.start_time > x.start_ts)
      AND NOT EXISTS (SELECT 1 FROM public.work_sessions o
                      WHERE o.vehicle_id = p_vehicle_id AND o.id <> ws.id
                        AND o.start_time = LEAST(ws.start_time, x.start_ts))
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM ins), (SELECT count(*) FROM upd) INTO v_created, v_refreshed;

  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'sessions_created', v_created, 'sessions_refreshed', v_refreshed);
END $$;

COMMENT ON FUNCTION public.derive_work_sessions(uuid) IS
  'Writer of capture-derived work_sessions: one per vehicle and UTC capture day from frames whose source is a '
  'work_session_capture_sources row and that carry camera time (taken_at). Refreshes only its own rows (capture_derived, '
  'status derived, unconfirmed). Never writes vehicle_images. Run by derive_work_sessions_due. 20261204201500.';
REVOKE ALL ON FUNCTION public.derive_work_sessions(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.derive_work_sessions(uuid) TO service_role;

-- 3. The driver and its job ----------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.derive_work_sessions_due(p_max_vehicles integer DEFAULT 40)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
  r record;
  v_sources text[] := ARRAY(SELECT source FROM public.work_session_capture_sources);
  v_out jsonb := '[]'::jsonb;
  v_n int := 0;
  v_due int := 0;
BEGIN
  FOR r IN
    -- Measured on production 2026-12-04 as a plain SELECT: 1.5 s, 1,263 capture days, 41 vehicles due.
    WITH days AS (
      SELECT x.vehicle_id, x.taken_at::date AS d, max(x.taken_at) AS mx, min(x.taken_at) AS mn, count(*)::int AS n
      FROM auth.users u
      JOIN public.vehicle_images x ON x.user_id = u.id
      WHERE x.source = ANY (v_sources)
        AND x.vehicle_id IS NOT NULL AND x.taken_at IS NOT NULL AND x.taken_at <= now() + interval '1 day'
        AND coalesce(x.is_superseded, false) = false
        AND coalesce(x.image_vehicle_match_status, 'pending') NOT IN ('unrelated', 'mismatch')
      GROUP BY 1, 2
    ), ws AS (
      SELECT DISTINCT ON (w.vehicle_id, w.session_date) w.*
      FROM public.work_sessions w ORDER BY w.vehicle_id, w.session_date, w.created_at
    ), due AS (
      SELECT dy.vehicle_id, max(dy.d) AS newest_due
      FROM days dy
      LEFT JOIN ws ON ws.vehicle_id = dy.vehicle_id AND ws.session_date = dy.d
      WHERE ws.id IS NULL
         OR (ws.session_type = 'capture_derived' AND ws.status = 'derived' AND ws.owner_confirmed_at IS NULL
             AND (ws.image_count < dy.n OR ws.end_time < dy.mx OR ws.start_time > dy.mn))
      GROUP BY dy.vehicle_id
    )
    SELECT due.vehicle_id, due.newest_due, count(*) OVER () AS total_due
    FROM due ORDER BY due.newest_due DESC, due.vehicle_id
    LIMIT GREATEST(1, LEAST(coalesce(p_max_vehicles, 40), 500))
  LOOP
    v_out := v_out || jsonb_build_array(public.derive_work_sessions(r.vehicle_id));
    v_n := v_n + 1;
    v_due := r.total_due;
  END LOOP;
  RETURN jsonb_build_object('vehicles_due', v_due, 'vehicles_run', v_n, 'results', v_out);
END $$;

COMMENT ON FUNCTION public.derive_work_sessions_due(integer) IS
  'Driver: compares every account''s capture days (work_session_capture_sources frames with taken_at, per vehicle) with '
  'work_sessions and runs derive_work_sessions on vehicles with a missing day or a grown derived day, newest first, at '
  'most p_max_vehicles. Cron derive-work-sessions-due. 20261204201500.';
REVOKE ALL ON FUNCTION public.derive_work_sessions_due(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.derive_work_sessions_due(integer) TO service_role;

DO $sched$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'derive-work-sessions-due';
    PERFORM cron.schedule('derive-work-sessions-due', '11,41 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '110s'; SET lock_timeout = '5s'; SELECT public.derive_work_sessions_due(40);$job$);
  END IF;
END $sched$;

-- 4. The reader ----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vehicle_work_now_read(p_vehicle_id uuid, p_days integer DEFAULT 8)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
SET "TimeZone" TO 'UTC'
AS $$
DECLARE
  uid uuid := auth.uid();
  v record;
  v_sources text[] := ARRAY(SELECT source FROM public.work_session_capture_sources);
  v_insider boolean;
  v_listings jsonb;
  v_questions jsonb := NULL;
  v_days jsonb := NULL;
  v_day_total int := NULL;
  v_newest_capture timestamptz := NULL;
  v_newest_derived timestamptz := NULL;
  v_orders jsonb;
  v_live_event uuid;
  v_drafts jsonb;
  v_state text;
BEGIN
  SELECT id, user_id, owner_id, uploaded_by, is_public, deleted_at INTO v FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND OR v.deleted_at IS NOT NULL THEN RAISE EXCEPTION 'Vehicle unavailable' USING ERRCODE = 'P0002'; END IF;
  -- coalesce: a null owner_id or uploaded_by must read as "not this viewer", never as null.
  v_insider := coalesce(uid IS NOT NULL AND (v.user_id = uid OR v.owner_id = uid OR v.uploaded_by = uid
    OR public.vehicle_user_has_access(v.id, uid)
    OR EXISTS (SELECT 1 FROM public.admin_users au WHERE au.user_id = uid AND au.is_active IS TRUE)), false);
  IF NOT (v.is_public IS TRUE OR v_insider) THEN
    RAISE EXCEPTION 'Vehicle unavailable' USING ERRCODE = '42501';
  END IF;

  -- Listings (vehicle_events is readable by anon row for row): one per platform, active before upcoming; a listing
  -- ended over a day ago and a URL-less upcoming row that started over two days ago are dropped.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'event_id', e.id, 'platform', e.source_platform, 'url', e.source_url, 'status', e.event_status,
      'high_bid', coalesce(e.high_bid, e.current_price), 'bid_count', e.bid_count,
      'comment_count', e.comment_count, 'watcher_count', e.watcher_count, 'view_count', e.view_count,
      'starts_at', e.started_at, 'ends_at', e.ended_at, 'as_of', e.updated_at)
      ORDER BY (e.event_status = 'active') DESC, e.ended_at NULLS LAST), '[]'::jsonb)
  INTO v_listings
  FROM (
    SELECT DISTINCT ON (x.source_platform) x.*
    FROM public.vehicle_events x
    WHERE x.vehicle_id = v.id AND x.event_status IN ('active', 'upcoming')
      AND x.duplicate_of_event_id IS NULL
      AND (x.ended_at IS NULL OR x.ended_at > now() - interval '1 day')
      AND NOT (x.event_status = 'upcoming' AND x.source_url IS NULL
               AND coalesce(x.started_at, x.updated_at) < now() - interval '2 days')
    ORDER BY x.source_platform, (x.event_status = 'active') DESC, (x.source_url IS NOT NULL) DESC, x.updated_at DESC
  ) e;

  -- The rep's questions on the live lot (owner only: the drafts reader refuses anyone else).
  SELECT a.id INTO v_live_event FROM public.auction_events a
  WHERE a.vehicle_id = v.id AND a.outcome = 'live' ORDER BY a.auction_end_date DESC NULLS LAST LIMIT 1;
  IF v_live_event IS NOT NULL AND v_insider THEN
    BEGIN
      v_drafts := public.lot_comment_answer_drafts_v1(v_live_event, 50);
    EXCEPTION WHEN others THEN
      v_drafts := NULL;
    END;
    IF v_drafts IS NOT NULL THEN
      WITH sellers AS (
        SELECT DISTINCT lower(c.author_username) AS u FROM public.auction_comments c
        WHERE c.auction_event_id = v_live_event AND c.is_seller IS TRUE AND c.author_username IS NOT NULL
      ), items AS (
        SELECT e AS item, (e->>'posted_at')::timestamptz AS posted_at, e->>'author' AS author,
               lower(ltrim(coalesce(e->>'question', ''))) AS q
        FROM jsonb_array_elements(coalesce(v_drafts->'items', '[]'::jsonb)) e
      ), asked AS (
        -- A question that opens by @-addressing another commenter is not asked of the seller.
        SELECT i.* FROM items i
        WHERE NOT starts_with(i.q, '@')
           OR EXISTS (SELECT 1 FROM sellers s WHERE starts_with(i.q, '@' || s.u))
      ), ranked AS (
        SELECT a.*,
          count(*) OVER (PARTITION BY a.author ORDER BY a.posted_at DESC
                         ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS from_here,
          (SELECT count(*) FROM public.auction_comments s
           WHERE s.auction_event_id = v_live_event AND s.is_seller IS TRUE AND s.posted_at > a.posted_at
             AND a.author IS NOT NULL AND strpos(lower(s.comment_text), '@' || lower(a.author)) > 0) AS replies_after
        FROM asked a
      ), judged AS (
        SELECT r.*, (r.author IS NOT NULL AND r.replies_after >= r.from_here) AS answered FROM ranked r
      )
      SELECT jsonb_build_object(
        'auction_event_id', v_live_event,
        'total', count(*), 'answered', count(*) FILTER (WHERE answered),
        'open', coalesce(jsonb_agg(item ORDER BY posted_at DESC) FILTER (WHERE NOT answered), '[]'::jsonb),
        'last_seller_reply_at', (SELECT max(s.posted_at) FROM public.auction_comments s
                                 WHERE s.auction_event_id = v_live_event AND s.is_seller IS TRUE),
        'newest_comment_at', (SELECT max(c.posted_at) FROM public.auction_comments c
                              WHERE c.auction_event_id = v_live_event),
        'basis', 'questions from lot_comment_answer_drafts_v1, less those @-addressed to another commenter; answered = '
                 'at least as many later seller comments @-mentioning the asker as the asker has questions from it on')
      INTO v_questions FROM judged;
    END IF;
  END IF;

  -- Work days (owner and access holders only). A capture_derived day shows while capture frames remain in its window.
  IF v_insider THEN
    SELECT max(vi.taken_at) INTO v_newest_capture FROM public.vehicle_images vi
    WHERE vi.vehicle_id = v.id AND vi.source = ANY (v_sources) AND vi.taken_at <= now() + interval '1 day'
      AND coalesce(vi.is_superseded, false) = false;
    WITH shown AS (
      SELECT ws.* FROM public.work_sessions ws
      WHERE ws.vehicle_id = v.id
        AND (ws.session_type IS DISTINCT FROM 'capture_derived' OR EXISTS (
          SELECT 1 FROM public.vehicle_images vi
          WHERE vi.vehicle_id = v.id AND vi.taken_at BETWEEN ws.start_time AND ws.end_time
            AND vi.source = ANY (v_sources) AND coalesce(vi.is_superseded, false) = false))
    )
    SELECT (SELECT count(*) FROM shown), (SELECT max(created_at) FROM shown),
      (SELECT coalesce(jsonb_agg(d.j ORDER BY d.session_date DESC), '[]'::jsonb) FROM (
        SELECT s.session_date, jsonb_build_object(
          'session_id', s.id, 'date', s.session_date, 'start_time', s.start_time, 'end_time', s.end_time,
          'duration_minutes', s.duration_minutes, 'image_count', s.image_count,
          'title', nullif(s.title, ''), 'description', nullif(s.work_description, ''),
          'session_type', s.session_type, 'confirmed_at', s.owner_confirmed_at,
          'covers', coalesce((
            SELECT jsonb_agg(c.url) FROM (
              SELECT coalesce(vi.thumbnail_url, vi.medium_url, vi.image_url) AS url
              FROM public.vehicle_images vi
              WHERE vi.vehicle_id = v.id AND vi.taken_at BETWEEN s.start_time AND s.end_time
                AND vi.source = ANY (v_sources)
                AND coalesce(vi.is_superseded, false) = false AND coalesce(vi.is_sensitive, false) = false
                AND coalesce(vi.thumbnail_url, vi.medium_url, vi.image_url) IS NOT NULL
              ORDER BY vi.taken_at DESC LIMIT 4) c), '[]'::jsonb)) AS j
        FROM shown s ORDER BY s.session_date DESC
        LIMIT LEAST(GREATEST(coalesce(p_days, 8), 1), 30)) d)
    INTO v_day_total, v_newest_derived, v_days;
  END IF;

  SELECT jsonb_build_object(
    'open', count(*) FILTER (WHERE coalesce(wo.status, '') NOT IN ('completed', 'cancelled', 'canceled', 'closed', 'paid')),
    'total', count(*), 'newest_update_at', max(wo.updated_at))
  INTO v_orders FROM public.work_orders wo WHERE wo.vehicle_id = v.id;

  v_state := CASE
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_listings) l WHERE l->>'status' = 'active') THEN 'live_listing'
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_listings) l WHERE l->>'status' = 'upcoming') THEN 'listing_upcoming'
    WHEN v_newest_capture > now() - interval '3 days' THEN 'in_work'
    WHEN (v_orders->>'open')::int > 0 THEN 'work_ordered'
    ELSE 'quiet' END;

  RETURN jsonb_build_object(
    'vehicle_id', v.id, 'as_of', statement_timestamp(), 'viewer_is_insider', v_insider,
    'state', v_state,
    'listings', v_listings,
    'questions', v_questions,
    'work_days', v_days,
    'work_day_total', v_day_total,
    'work_orders', v_orders,
    'clocks', jsonb_build_object('newest_capture_at', v_newest_capture, 'newest_work_day_derived_at', v_newest_derived),
    'basis', jsonb_build_object(
      'state', 'live_listing > listing_upcoming > in_work (a capture frame within 3 days) > work_ordered > quiet',
      'work_days', 'work_sessions rows; capture-derived ones come from derive_work_sessions over work_session_capture_sources',
      'listings', 'vehicle_events, one per platform, active before upcoming'));
END $$;

COMMENT ON FUNCTION public.vehicle_work_now_read(uuid, integer) IS
  'The vehicle Work card''s read: live listings (vehicle_events), the rep''s open buyer questions on a live lot (owner '
  'only), work days from work_sessions with cover frames and the newest capture frame time (owner and access holders '
  'only), work-order counts and a state word. A stranger on a public car gets listings and counts only. 20261204201500.';
REVOKE ALL ON FUNCTION public.vehicle_work_now_read(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_work_now_read(uuid, integer) TO anon, authenticated, service_role;
