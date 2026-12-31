-- Undo of 20261230095317. The four writers go back to the bodies read live on 2026-12-30, the deriver's rows hold the time from first
-- photo to last again (what its old body would write), and the rule and its column go.
-- Safe to run where the migration never ran: the contract builds its starting state with it.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';
ALTER TABLE public.work_sessions
  DROP CONSTRAINT IF EXISTS work_sessions_derived_minutes_name_their_rule,
  DROP CONSTRAINT IF EXISTS work_sessions_minutes_by,
  DROP COLUMN IF EXISTS minutes_by;
UPDATE public.work_sessions SET duration_minutes = GREATEST(0, floor(extract(epoch FROM (end_time - start_time)) / 60)::int)
 WHERE session_type = 'capture_derived' AND status = 'derived' AND owner_confirmed_at IS NULL
   AND duration_minutes IS DISTINCT FROM GREATEST(0, floor(extract(epoch FROM (end_time - start_time)) / 60)::int);
COMMENT ON COLUMN public.work_sessions.duration_minutes IS 'Labor minutes credited to the day, integer NOT NULL; not the span between start_time and end_time. Unit: minutes.';

CREATE OR REPLACE FUNCTION public.derive_work_sessions(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
END $function$;

CREATE OR REPLACE FUNCTION public.derive_work_sessions_due(p_max_vehicles integer DEFAULT 40)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  r record;
  v_users uuid[] := ARRAY(SELECT id FROM auth.users);
  v_sources text[] := ARRAY(SELECT source FROM public.work_session_capture_sources);
  v_out jsonb := '[]'::jsonb;
  v_n int := 0;
  v_due int := 0;
BEGIN
  FOR r IN
    -- Index-only upper-bound prefilter on idx_vehicle_images_user_sync eliminates ~36k random heap fetches
    -- for already-current days; only candidate (vehicle_id, date) pairs touch the heap via vehicle_images_taken_date.
    WITH days_upper AS MATERIALIZED (
      SELECT x.vehicle_id, x.taken_at::date AS d, max(x.taken_at) AS mx, min(x.taken_at) AS mn, count(*)::int AS n
      FROM public.vehicle_images x
      WHERE x.user_id = ANY (v_users)
        AND coalesce(x.source, '') = ANY (v_sources)
        AND x.vehicle_id IS NOT NULL
        AND x.taken_at IS NOT NULL
        AND (x.taken_at + interval '0 seconds') <= now() + interval '1 day'
      GROUP BY 1, 2
    ), ws AS MATERIALIZED (
      SELECT DISTINCT ON (w.vehicle_id, w.session_date)
             w.id, w.vehicle_id, w.session_date, w.session_type, w.status,
             w.owner_confirmed_at, w.image_count, w.start_time, w.end_time
      FROM public.work_sessions w
      ORDER BY w.vehicle_id, w.session_date, w.created_at
    ), refused AS MATERIALIZED (
      SELECT o.user_id, o.session_date, coalesce(public.vehicle_merge_terminal(o.vehicle_id), o.vehicle_id) AS vehicle_id
      FROM public.work_day_refusals o WHERE o.superseded_at IS NULL
    ), cand_days AS MATERIALIZED (
      SELECT dy.vehicle_id, dy.d
      FROM days_upper dy
      LEFT JOIN ws ON ws.vehicle_id = dy.vehicle_id AND ws.session_date = dy.d
      WHERE ws.id IS NULL
         OR (ws.session_type = 'capture_derived' AND ws.status = 'derived' AND ws.owner_confirmed_at IS NULL
             AND (ws.image_count < dy.n OR ws.end_time < dy.mx OR ws.start_time > dy.mn))
    ), days AS (
      SELECT x.vehicle_id, x.taken_at::date AS d, max(x.taken_at) AS mx, min(x.taken_at) AS mn, count(*)::int AS n,
             mode() WITHIN GROUP (ORDER BY x.user_id) AS uid  -- whose day derive_work_sessions would make it
      FROM cand_days c
      JOIN public.vehicle_images x
        ON x.vehicle_id = c.vehicle_id
       AND x.taken_at >= c.d::timestamptz
       AND x.taken_at < (c.d + 1)::timestamptz
      WHERE x.taken_at::date = c.d
        AND x.user_id = ANY (v_users)
        AND x.source = ANY (v_sources)
        AND x.taken_at <= now() + interval '1 day'
        AND coalesce(x.is_superseded, false) = false
        AND coalesce(x.image_vehicle_match_status, 'pending') NOT IN ('unrelated', 'mismatch')
      GROUP BY 1, 2
    ), due AS (
      SELECT dy.vehicle_id, max(dy.d) AS newest_due
      FROM days dy
      LEFT JOIN ws ON ws.vehicle_id = dy.vehicle_id AND ws.session_date = dy.d
      WHERE (ws.id IS NULL AND NOT EXISTS (SELECT 1 FROM refused f
                                            WHERE f.vehicle_id = dy.vehicle_id AND f.session_date = dy.d AND f.user_id = dy.uid))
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
END $function$;

CREATE OR REPLACE FUNCTION public.recompute_worth_minutes(p_vehicle_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  with lf as (
    select vi.taken_at::date d, vi.taken_at ts,
      extract(epoch from (vi.taken_at - lag(vi.taken_at) over (partition by vi.taken_at::date order by vi.taken_at)))/60 gap
    from vehicle_images vi
    where vi.vehicle_id = p_vehicle_id and vi.is_external = false and vi.vision_gate_status = 'approved'
      and coalesce(vi.is_duplicate,false) = false and coalesce(vi.is_superseded,false) = false
      and vi.source is distinct from 'imessage' and vi.taken_at is not null
      and vi.ai_scan_metadata->'byok_deep_analysis'->>'intent' = 'labor'
      and (vi.ai_scan_metadata->'byok_deep_analysis'->>'intent_confidence')::numeric >= 0.6 ),
  b as (select d, ts, sum((gap is null or gap > 45)::int) over (partition by d order by ts) burst from lf),
  -- v3 per Worth Engine calibration spec (2026-05-23): GREATEST(span, n_photos × 5min) + 10min trailing
  bd as (select d, burst,
           greatest(round(extract(epoch from (max(ts) - min(ts)))/60), count(*) * 5) + 10 mins
         from b group by d, burst),
  dm as (select d, least(480, sum(mins))::int labor_minutes from bd group by d),
  ad as (select distinct taken_at::date d from vehicle_images
         where vehicle_id = p_vehicle_id and is_external = false and vision_gate_status = 'approved'
           and coalesce(is_duplicate,false) = false and coalesce(is_superseded,false) = false
           and ai_scan_metadata ? 'byok_deep_analysis' and taken_at is not null),
  upd as (
    update work_sessions ws set
      duration_minutes = coalesce(dm.labor_minutes, 0),
      total_labor_cost = round(coalesce(dm.labor_minutes, 0)/60.0 * 85, 2),
      total_job_cost   = round(coalesce(dm.labor_minutes, 0)/60.0 * 85 + coalesce(ws.total_parts_cost, 0), 2),
      metadata = jsonb_set(coalesce(ws.metadata, '{}'::jsonb), '{labor_minutes_recomputed_at}', to_jsonb(now()::text))
    from ad left join dm on dm.d = ad.d
    where ws.vehicle_id = p_vehicle_id and ws.session_date = ad.d
      and ws.owner_confirmed_at is null and ws.owner_confirmed_by is null
    returning 1)
  select count(*) into n from upd; return n;
end $function$;

CREATE OR REPLACE FUNCTION public.record_work_session_testimony(p_vehicle_id uuid, p_session_date date, p_start timestamp with time zone, p_end timestamp with time zone, p_description text, p_hours numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET lock_timeout TO '2s'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_desc text := nullif(btrim(p_description), '');
  v_vehicle uuid;
  v_minutes integer;
  v_span integer;
  v_frames integer;
  v_inside integer;
  v_overlap uuid;
  v_id uuid;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'record_work_session_testimony: authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_vehicle_id IS NULL OR p_session_date IS NULL OR p_start IS NULL OR p_end IS NULL OR v_desc IS NULL OR p_hours IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input', 'detail', 'vehicle, date, start, end, description and hours are required');
  END IF;
  IF p_end <= p_start OR p_start < p_session_date::timestamptz OR p_end > (p_session_date + 1)::timestamptz THEN
    RETURN jsonb_build_object('status', 'invalid_input', 'detail', 'start and end fall on the session date, end after start');
  END IF;
  v_span := ceil(extract(epoch FROM p_end - p_start) / 60)::integer;
  v_minutes := round(p_hours * 60)::integer;
  IF p_hours <= 0 OR v_minutes < 1 OR v_minutes > v_span THEN
    RETURN jsonb_build_object('status', 'invalid_input', 'detail', 'hours must be above 0 and no longer than the interval',
      'interval_minutes', v_span);
  END IF;
  IF length(v_desc) > 2000 THEN
    RETURN jsonb_build_object('status', 'invalid_input', 'detail', 'description is over 2,000 characters');
  END IF;
  v_vehicle := public.vehicle_merge_terminal(p_vehicle_id);
  IF v_vehicle IS NULL THEN
    RETURN jsonb_build_object('status', 'not_found', 'detail', 'the vehicle is missing, deleted, or merged under a hold');
  END IF;

  -- Who may state it: the caller photographed this vehicle that day and holds it as owner or uploader, or as an
  -- active owner/photographer contributor.
  SELECT count(*) INTO v_frames FROM vehicle_images vi
   WHERE vi.vehicle_id = v_vehicle AND vi.user_id = v_caller
     AND vi.taken_at >= p_session_date::timestamptz AND vi.taken_at < (p_session_date + 1)::timestamptz
     AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE;
  IF v_frames = 0 OR NOT (
       EXISTS (SELECT 1 FROM vehicles x WHERE x.id = v_vehicle AND v_caller IN (x.owner_id, x.uploaded_by))
       OR EXISTS (SELECT 1 FROM vehicle_contributors vc WHERE vc.vehicle_id = v_vehicle AND vc.user_id = v_caller
                    AND vc.role IN ('owner', 'photographer') AND coalesce(vc.status, 'active') = 'active')) THEN
    RETURN jsonb_build_object('status', 'not_authorized',
      'detail', 'only the owner or photographer of this vehicle''s frames that day can state its work');
  END IF;

  BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('record_work_session_testimony:' || v_vehicle::text || ':' || p_session_date::text, 0));
  EXCEPTION WHEN lock_not_available THEN
    RETURN jsonb_build_object('status', 'busy', 'detail', 'another statement for this vehicle and day is being recorded; send it again');
  END;

  -- Photo-derived sessions are day envelopes (first to last frame), so they do not block a gap; another statement does.
  SELECT ws.id INTO v_overlap FROM work_sessions ws
   WHERE ws.vehicle_id = v_vehicle AND ws.session_date = p_session_date AND ws.session_type = 'owner_testimony'
     AND tstzrange(ws.start_time, ws.end_time) && tstzrange(p_start, p_end)
   ORDER BY ws.start_time, ws.id LIMIT 1;
  IF v_overlap IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'overlap', 'existing_session_id', v_overlap,
      'detail', 'a stated session already covers part of this interval');
  END IF;
  SELECT count(*) INTO v_inside FROM vehicle_images vi
   WHERE vi.vehicle_id = v_vehicle AND vi.user_id = v_caller AND vi.taken_at > p_start AND vi.taken_at < p_end
     AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE;
  IF v_inside > 0 THEN
    RETURN jsonb_build_object('status', 'not_a_gap', 'photos_inside', v_inside,
      'detail', 'photos of this vehicle fall inside the interval; state the time between bursts');
  END IF;

  INSERT INTO work_sessions (user_id, vehicle_id, session_date, start_time, end_time, duration_minutes,
    confidence_score, image_count, work_description, title, status, session_type, intent, intent_source,
    owner_confirmed_at, owner_confirmed_by, evidence, metadata)
  VALUES (v_caller, v_vehicle, p_session_date, p_start, p_end, v_minutes,
    1.0, 0, v_desc, left(v_desc, 120), 'confirmed', 'owner_testimony', 'labor', 'owner',
    now(), v_caller,
    jsonb_build_object('basis', 'owner_testimony', 'rung', 'proven', 'stated_hours', p_hours,
      'interval_minutes', v_span, 'frames_that_day', v_frames),
    jsonb_build_object('writer', 'record_work_session_testimony (20261029090000)', 'stated_at', now(),
      'stated_by', v_caller))
  RETURNING id INTO v_id;

  RETURN jsonb_build_object('status', 'recorded', 'session_id', v_id, 'vehicle_id', v_vehicle,
    'duration_minutes', v_minutes, 'interval_minutes', v_span);
END
$function$;

DROP FUNCTION IF EXISTS public.photo_burst_minutes(timestamptz[], integer);
ALTER TABLE public.work_session_capture_sources DROP COLUMN IF EXISTS taken_by_others;
COMMIT;
ANALYZE public.work_sessions;
