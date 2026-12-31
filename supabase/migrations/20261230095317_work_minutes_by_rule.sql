-- A work day's minutes follow his rule, and the row says which rule made them.
--
-- Defect: work_sessions.duration_minutes means labor minutes credited to the day, "not the span between start_time and end_time" (its
-- own comment, 2026-10-07). derive_work_sessions writes exactly that span. Its row is one car and one UTC day, which in Las Vegas runs
-- from about 4 pm to 4 pm: an evening, a night and the next morning, with the night counted as work. Read live 2026-12-30: its 732 rows
-- say 1,710 of the 1,907 hours on record, 75 of them average 15.6 hours, and profile_labor_read_v1 gives the total to anyone who asks.
-- About 25 functions and 5 views add this column up, so the repair is in the writer and not in its readers.
--
-- The rule is his (Worth Engine calibration, 2026-05-23), already used by recompute_worth_minutes and scripts/daily-receipt/build-day.mjs:
-- photos no more than 45 minutes apart are one stretch of work; a stretch counts as the longer of its length and 5 minutes a photo,
-- plus 10; a day stops at 480. On the writer's own photos that is 582 hours on 569 days, where the span said 1,394.
--
-- Fix:
--   1. photo_burst_minutes() holds the rule once, for any set of photo times. Until now it existed only inside functions that choose
--      their own photos, so a writer with other photos could not use it.
--   2. work_sessions.minutes_by names the rule. A row of this writer cannot hold minutes without it (CHECK).
--   3. derive_work_sessions uses the rule. It reads the photographer from either account column, and a photo that came in a message
--      thread with no account no longer makes a work day for the car's owner: somebody else took it (5 days; they keep their rows).
--   4. derive_work_sessions_due calls a car due while a row of this writer does not name its rule and the car still has that day's photos:
--      574 days on 87 cars, 40 cars every half hour.
--
-- What happens to the 330 rows that hold a span: they go to 0, which 1,579 other rows already hold for "nobody worked it out", and the
-- job fills them. Nothing is lost: the span is still start_time to end_time. 158 rows have no photo left on that car and day and stay 0.
-- None of the 732 carries a dollar. A day its person confirms meanwhile keeps everything but the span. Every other row keeps its minutes.
-- Contract: supabase/sql/test_work_minutes_rule.sql. Rollback: supabase/rollbacks/20261230095317_work_minutes_by_rule_down.sql.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

-- Each body below starts from the one read live on 2026-12-30. If one has moved on, stop instead of undoing somebody's change.
DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.derive_work_sessions(uuid)', '8f741198d3dd09948caea2cd8091e354'),
    ('public.derive_work_sessions_due(integer)', '3155909be280c28703cb7b3291cefe92'),
    ('public.recompute_worth_minutes(uuid)', 'e6f1005eec1c48501fc3ff1c69ad1a10'),
    ('public.record_work_session_testimony(uuid,date,timestamptz,timestamptz,text,numeric)', 'fa16ed2ea4ad449cc5dfb11ed1d28578')) AS x (fn, was)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(r.fn) AND (md5(p.prosrc) = r.was OR p.prosrc ~ 'minutes_by')) THEN
      RAISE EXCEPTION '% changed since this was written. Read it again before replacing it.', r.fn;
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.photo_burst_minutes(p_times timestamptz[], p_gap_minutes integer DEFAULT 45)
RETURNS integer
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path = pg_catalog, pg_temp
AS $function$
  WITH shots AS (
    SELECT t.shot, lag(t.shot) OVER (ORDER BY t.shot) AS prev FROM unnest(p_times) AS t (shot) WHERE t.shot IS NOT NULL
  ), stretches AS (
    SELECT shot, count(*) FILTER (WHERE prev IS NULL OR shot - prev > make_interval(mins => p_gap_minutes)) OVER (ORDER BY shot) AS stretch
    FROM shots
  ), credit AS (
    SELECT greatest(extract(epoch FROM max(shot) - min(shot)) / 60, count(*) * 5) + 10 AS minutes FROM stretches GROUP BY stretch
  )
  SELECT least(480, coalesce(sum(minutes), 0))::integer FROM credit
$function$;
COMMENT ON FUNCTION public.photo_burst_minutes(timestamptz[], integer) IS
  'Minutes of work a day''s photo times stand for (Worth Engine calibration, 2026-05-23). Photos no more than p_gap_minutes apart are one stretch; a stretch counts as the longer of its length and 5 minutes a photo, plus 10; a day stops at 480. The caller chooses the photos. compute_active_minutes_burst is the same rule over every photo of a car and day.';
REVOKE ALL ON FUNCTION public.photo_burst_minutes(timestamptz[], integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.photo_burst_minutes(timestamptz[], integer) TO service_role;

ALTER TABLE public.work_session_capture_sources ADD COLUMN IF NOT EXISTS taken_by_others boolean NOT NULL DEFAULT false;
UPDATE public.work_session_capture_sources SET taken_by_others = true WHERE source = 'imessage_thread' AND NOT taken_by_others;
COMMENT ON COLUMN public.work_session_capture_sources.taken_by_others IS
  'A photo of this source with no account on it was taken by somebody else, so it says nothing about the car owner''s day. False: such a photo is from the owner''s own drive, library or upload.';

ALTER TABLE public.work_sessions ADD COLUMN IF NOT EXISTS minutes_by text;
-- What the rows already say about themselves. The writer's own rows are left without a rule: that is what makes them due.
UPDATE public.work_sessions SET minutes_by = CASE WHEN metadata ? 'labor_minutes_recomputed_at' THEN 'labor_photo_bursts' ELSE 'photo_bursts' END
 WHERE minutes_by IS NULL AND NOT (session_type = 'capture_derived' AND status = 'derived')
   AND (metadata ? 'labor_minutes_recomputed_at' OR metadata ->> 'derived_from' = 'compute_active_minutes_burst');
UPDATE public.work_sessions SET duration_minutes = 0
 WHERE minutes_by IS NULL AND session_type = 'capture_derived' AND status = 'derived' AND duration_minutes > 0;
ALTER TABLE public.work_sessions
  DROP CONSTRAINT IF EXISTS work_sessions_minutes_by,
  DROP CONSTRAINT IF EXISTS work_sessions_derived_minutes_name_their_rule,
  ADD CONSTRAINT work_sessions_minutes_by CHECK (minutes_by IN ('photo_bursts', 'labor_photo_bursts', 'said')),
  ADD CONSTRAINT work_sessions_derived_minutes_name_their_rule
    CHECK (NOT (session_type = 'capture_derived' AND status = 'derived' AND duration_minutes > 0 AND minutes_by IS NULL));
COMMENT ON COLUMN public.work_sessions.minutes_by IS
  'The rule that made duration_minutes. photo_bursts: photo_burst_minutes() over the car''s own photos that day (derive_work_sessions). labor_photo_bursts: the same rule over the photos read as labor only (recompute_worth_minutes, build-day.mjs). said: the person stated it (record_work_session_testimony). Null: nobody recorded how, or nobody worked it out yet (duration_minutes 0).';
COMMENT ON COLUMN public.work_sessions.duration_minutes IS
  'Labor minutes credited to the day, by the rule named in minutes_by. Never the time from start_time to end_time: a session is one UTC day, which can hold an evening and the next morning. 0: nobody worked it out, or no photo that day shows labor. Not null, at most 480 by either photo rule. Unit: minutes.';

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
  v_others  text[] := ARRAY(SELECT source FROM public.work_session_capture_sources WHERE taken_by_others);
BEGIN
  SELECT coalesce(owner_id, user_id, uploaded_by) INTO v_fallback FROM public.vehicles WHERE id = p_vehicle_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'error', 'vehicle not found');
  END IF;

  -- One session per vehicle and UTC capture day, from capture-class frames with camera time only.
  WITH frames AS (
    SELECT coalesce(vi.user_id, vi.documented_by_user_id) AS person, vi.taken_at
    FROM public.vehicle_images vi
    WHERE vi.vehicle_id = p_vehicle_id
      AND vi.source = ANY (v_sources)
      AND vi.taken_at IS NOT NULL
      AND vi.taken_at <= now() + interval '1 day'
      AND coalesce(vi.is_superseded, false) = false
      AND coalesce(vi.image_vehicle_match_status, 'pending') NOT IN ('unrelated', 'mismatch')
      -- Somebody else's photo does not say what the car's owner did that day.
      AND NOT (vi.source = ANY (v_others) AND coalesce(vi.user_id, vi.documented_by_user_id) IS NULL)
  ), days AS (
    SELECT f.taken_at::date AS d, min(f.taken_at) AS start_ts, max(f.taken_at) AS end_ts, count(*)::int AS n,
           public.photo_burst_minutes(array_agg(f.taken_at)) AS minutes,
           coalesce(mode() WITHIN GROUP (ORDER BY f.person), v_fallback) AS uid
    FROM frames f GROUP BY 1
  ), ins AS (
    INSERT INTO public.work_sessions
      (id, user_id, vehicle_id, session_date, start_time, end_time,
       duration_minutes, minutes_by, image_count, status, session_type, created_at, updated_at)
    SELECT gen_random_uuid(), x.uid, p_vehicle_id, x.d, x.start_ts, x.end_ts,
           x.minutes, 'photo_bursts', x.n, 'derived', 'capture_derived', now(), now()
    FROM days x
    WHERE x.uid IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.work_sessions ws
                      WHERE ws.vehicle_id = p_vehicle_id AND ws.session_date = x.d)
    ON CONFLICT (vehicle_id, start_time) DO NOTHING
    RETURNING 1
  ), mine AS (
    -- This writer's row for the day, never a completed or hand-made one. A merge can leave two on one day: the first holds it.
    SELECT DISTINCT ON (ws.session_date) ws.id, ws.owner_confirmed_at IS NOT NULL AS confirmed, ws.minutes_by, x.n, x.minutes, x.start_ts, x.end_ts
    FROM public.work_sessions ws JOIN days x ON x.d = ws.session_date
    WHERE ws.vehicle_id = p_vehicle_id AND ws.session_type = 'capture_derived' AND ws.status = 'derived'
    ORDER BY ws.session_date, ws.created_at, ws.id
  ), named AS (
    -- Minutes that do not name their rule get this one. A yes from the person is about the day, so it does not keep them out.
    -- Minutes made by another rule stay as they are.
    UPDATE public.work_sessions ws
    SET duration_minutes = m.minutes, minutes_by = 'photo_bursts'
    FROM mine m
    WHERE ws.id = m.id AND m.confirmed AND m.minutes_by IS NULL
    RETURNING 1
  ), upd AS (
    -- A day still being shot grows, until its person confirms it.
    UPDATE public.work_sessions ws
    SET image_count = v.n, start_time = v.start_ts, end_time = v.end_ts, duration_minutes = v.minutes, minutes_by = v.minutes_by
    FROM (
      SELECT m.id, m.n, GREATEST(w.end_time, m.end_ts) AS end_ts,
             CASE WHEN coalesce(m.minutes_by, 'photo_bursts') = 'photo_bursts' THEN m.minutes ELSE w.duration_minutes END AS minutes,
             coalesce(m.minutes_by, 'photo_bursts') AS minutes_by,
             -- No two sessions of a car start together. When another holds the earlier start, this one keeps its own.
             CASE WHEN EXISTS (SELECT 1 FROM public.work_sessions o
                               WHERE o.vehicle_id = p_vehicle_id AND o.id <> m.id AND o.start_time = m.start_ts)
                  THEN w.start_time ELSE LEAST(w.start_time, m.start_ts) END AS start_ts
      FROM mine m JOIN public.work_sessions w ON w.id = m.id
      WHERE NOT m.confirmed) v
    WHERE ws.id = v.id
      AND (ws.image_count, ws.start_time, ws.end_time, ws.duration_minutes, ws.minutes_by)
          IS DISTINCT FROM (v.n, v.start_ts, v.end_ts, v.minutes, v.minutes_by)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM ins), (SELECT count(*) FROM upd) + (SELECT count(*) FROM named) INTO v_created, v_refreshed;

  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'sessions_created', v_created, 'sessions_refreshed', v_refreshed);
END $function$;
COMMENT ON FUNCTION public.derive_work_sessions(uuid) IS
  'Writer of capture-derived work_sessions: one per vehicle and UTC capture day, from frames whose source is a work_session_capture_sources row and that carry camera time (taken_at). Minutes by photo_burst_minutes() over those frames. The person is the account on the photos; without one, the car''s owner, unless the source is taken_by_others. Refreshes only its own rows (capture_derived, status derived) until they are confirmed; a confirmed one only gets minutes if it has none that name their rule. Never writes vehicle_images. Run by derive_work_sessions_due. 20261230095317.';

-- The driver. Live body, plus: a row of the deriver that does not name its rule is due.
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
  v_others  text[] := ARRAY(SELECT source FROM public.work_session_capture_sources WHERE taken_by_others);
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
    ), own AS (
      SELECT DISTINCT ON (w.vehicle_id, w.session_date) w.vehicle_id, w.session_date, w.minutes_by
      FROM public.work_sessions w
      WHERE w.session_type = 'capture_derived' AND w.status = 'derived' AND w.vehicle_id IS NOT NULL
      ORDER BY w.vehicle_id, w.session_date, w.created_at, w.id
    ), changed AS (
      SELECT dy.vehicle_id, max(dy.d) AS newest_due
      FROM days dy
      LEFT JOIN ws ON ws.vehicle_id = dy.vehicle_id AND ws.session_date = dy.d
      WHERE (ws.id IS NULL AND NOT EXISTS (SELECT 1 FROM refused f
                                            WHERE f.vehicle_id = dy.vehicle_id AND f.session_date = dy.d AND f.user_id = dy.uid))
         OR (ws.session_type = 'capture_derived' AND ws.status = 'derived' AND ws.owner_confirmed_at IS NULL
             AND (ws.image_count < dy.n OR ws.end_time < dy.mx OR ws.start_time > dy.mn))
      GROUP BY dy.vehicle_id
    ), unnamed AS (
      -- The deriver's own row does not name the rule its minutes follow, and the car still has photos the deriver would read that day.
      SELECT o.vehicle_id, max(o.session_date) AS newest_due
      FROM own o
      WHERE o.minutes_by IS NULL
        AND EXISTS (SELECT 1 FROM public.vehicle_images x
                    WHERE x.vehicle_id = o.vehicle_id
                      AND x.taken_at >= o.session_date::timestamptz
                      AND x.taken_at < (o.session_date + 1)::timestamptz
                      AND x.source = ANY (v_sources)
                      AND x.taken_at <= now() + interval '1 day'
                      AND coalesce(x.is_superseded, false) = false
                      AND coalesce(x.image_vehicle_match_status, 'pending') NOT IN ('unrelated', 'mismatch')
                      AND NOT (x.source = ANY (v_others) AND coalesce(x.user_id, x.documented_by_user_id) IS NULL))
      GROUP BY o.vehicle_id
    ), due AS (
      SELECT u.vehicle_id, max(u.newest_due) AS newest_due
      FROM (SELECT vehicle_id, newest_due FROM changed UNION ALL SELECT vehicle_id, newest_due FROM unnamed) u
      GROUP BY u.vehicle_id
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

-- The other two writers of the number name their rule as well. Live bodies, one line each.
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
      minutes_by       = 'labor_photo_bursts',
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

  INSERT INTO work_sessions (user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, minutes_by,
    confidence_score, image_count, work_description, title, status, session_type, intent, intent_source,
    owner_confirmed_at, owner_confirmed_by, evidence, metadata)
  VALUES (v_caller, v_vehicle, p_session_date, p_start, p_end, v_minutes, 'said',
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
COMMIT;
ANALYZE public.work_sessions;
