-- vehicle_day_readers (20261230163512): everything a car's page opens by day reads the day where the car was.
--
-- WHY. 20261230133412 put every photo and work session of a car on its local day and gave the page get_vehicle_days() to draw them. What a day opens still
-- cut at midnight UTC, 4 pm in Las Vegas: the day page listed the photos of another day than the calendar counted, and a receipt line named the day after
-- the one its photo was taken on.
--
-- WHAT. The web moves in the same pull request. Each function below keeps its result and its rights; only what decides the day changes, in place, so a
-- change somebody else made since is kept, and a line that is no longer there stops this file.
--   vehicle_day_span(car, day)       new: when a day began and ended where the car was.
--   get_daily_work_receipt()         photos of the local day, each with the address it came from (the calendar's drawer reads its photos here from now on);
--                                    the sessions that ended on it, their minutes, costs and words together; day_start and day_end.
--   get_day_card_context()           counts the sessions up to the local day.
--   get_vehicle_day_depth()          photos and confirmed days by local day.
--   get_vehicle_day_documents()      "first photo after the receipt" by local day, among the photos that day lists for the same caller: the line links there.
--   get_vehicle_profile_data(), intake_live_state()   each session also carries its local days.
--   get_vehicle_days()               its photo rows count what the day lists for the same caller. They also counted photos that had moved to another car, turned
--                                    out to be of something else or still wait for a check: on the 91 public cars somebody worked on, a visitor was shown
--                                    1,299 days with photos and could open 1,118 (2026-12-30).
--                                    Its event rows are what was done to the car. It counted what imports and photo jobs wrote about the record too: on the
--                                    cars somebody worked on, 2,040 days with an event, 412 with something done (2026-12-30).
--
-- NOT CHANGED: work_sessions.session_date, the key the deriver matches by; get_vehicle_contribution_days(), which phone builds up to 2026-12 open; the
-- garage strip (vehicle_photo_activity_days), which draws UTC days until its own change.
--
-- Undo: supabase/rollbacks/20261230163512_vehicle_day_readers_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.vehicle_day_span(p_vehicle uuid, p_day date)
RETURNS TABLE (starts_at timestamptz, ends_at timestamptz)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- Midnight to midnight at the car's last place up to that day; older than any place, at its first one; with no place at all, UTC.
  SELECT m.at, m.at + interval '1 day'
    FROM (SELECT (p_day::timestamp - make_interval(secs => coalesce((
                   SELECT t.longitude
                     FROM vehicle_track(ARRAY[p_vehicle]) t CROSS JOIN LATERAL (SELECT day_at_longitude(t.at, t.longitude) <= p_day AS up_to) d
                    ORDER BY d.up_to DESC, CASE WHEN d.up_to THEN t.at END DESC, t.at, t.longitude
                    LIMIT 1), 0)::double precision * 240)) AT TIME ZONE 'UTC' AS at) m
$function$;
COMMENT ON FUNCTION public.vehicle_day_span(uuid, date) IS
  'When a day began and ended where the car was, for readings that carry a time and no place. A photo''s day comes from vehicle_photo_days(), a session''s from work_sessions.days.';
REVOKE ALL ON FUNCTION public.vehicle_day_span(uuid, date) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_day_span(uuid, date) TO service_role;

DO $patch$
DECLARE
  p     record;
  v_def text;
  v_n   integer;
BEGIN
  FOR p IN SELECT * FROM (VALUES
      (1, 'public.get_vehicle_days(uuid)',
$was$    FROM car JOIN vehicle_timeline_events e ON e.vehicle_id = car.id
   WHERE e.event_date >= '2000-01-01'
$was$,
$now$    FROM car JOIN timeline_events e ON e.vehicle_id = car.id
   WHERE e.event_date >= '2000-01-01'
     -- What was done to the car, not what a job or an import wrote about its record: the rule the garage and the activity clock follow. A private source
     -- (calls, messages, health) is for its author alone, as timeline_events_private_source_read has it.
     AND timeline_event_is_genuine_activity(e.event_type, e.source, e.data_source, e.metadata, e.merged_from_vehicle_id, e.event_date, e.created_at)
     AND (e.source IS NULL OR e.source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export'])
          OR e.user_id = (SELECT auth.uid()))
$now$),
      (2, 'public.get_vehicle_days(uuid)',
$was$   WHERE d.at >= '2000-01-01' AND vi.is_duplicate IS NOT TRUE AND (vi.is_sensitive IS NOT TRUE OR car.tied)
$was$,
$now$   -- The photos the day lists for this caller when it is opened (get_daily_work_receipt): no copy, none without a picture, none that moved to another car
   -- or turned out to be of something else, and for whoever is not tied to the car what the policy on vehicle_images gives them.
   WHERE d.at >= '2000-01-01' AND nullif(btrim(vi.image_url), '') IS NOT NULL AND vi.is_duplicate IS NOT TRUE AND vi.is_superseded IS NOT TRUE
     AND (vi.vision_gate_status IS NULL OR vi.vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
     AND (car.tied OR (vi.is_sensitive IS NOT TRUE AND vi.vision_gate_status::text IS DISTINCT FROM 'review_needed'))
$now$),
      (3, 'public.get_daily_work_receipt(uuid,date)',
$was$  -- Get work session for this date (if exists)
  SELECT id INTO v_session_id
  FROM work_sessions
  WHERE vehicle_id = p_vehicle_id
  AND session_date = p_date
  LIMIT 1;
$was$,
$now$  -- The day's session: the longest that ended on it, else one that runs on past its midnight.
  SELECT id INTO v_session_id
  FROM work_sessions
  WHERE vehicle_id = p_vehicle_id
  AND p_date = ANY (days)
  ORDER BY (days[cardinality(days)] = p_date) DESC, duration_minutes DESC NULLS LAST, start_time, id
  LIMIT 1;
$now$),
      (4, 'public.get_daily_work_receipt(uuid,date)',
$was$    'duration_minutes', ws.duration_minutes,
$was$,
$now$    'duration_minutes', t.minutes,
$now$),
      (5, 'public.get_daily_work_receipt(uuid,date)',
$was$    'work_description', ws.work_description,
$was$,
$now$    'work_description', CASE WHEN t.n > 1 THEN t.described ELSE ws.work_description END,
$now$),
      (6, 'public.get_daily_work_receipt(uuid,date)',
$was$    'total_parts_cost', ws.total_parts_cost,
    'total_labor_cost', ws.total_labor_cost,
    'total_job_cost', ws.total_job_cost,
    'image_count', ws.image_count
  ) INTO v_session_info
  FROM work_sessions ws
  WHERE ws.id = v_session_id;
$was$,
$now$    'total_parts_cost', t.parts,
    'total_labor_cost', t.labor,
    'total_job_cost', t.job,
    'image_count', ws.image_count
  ) INTO v_session_info
  FROM work_sessions ws
  -- every session that ended on the day, its minutes, costs and words together: one that runs past midnight counts on its last day only
  CROSS JOIN (SELECT count(*) AS n, string_agg(concat_ws(': ', nullif(btrim(e.title), ''), btrim(e.work_description)), E'\n' ORDER BY e.start_time, e.id)
                       FILTER (WHERE nullif(btrim(e.work_description), '') IS NOT NULL) AS described,
                     sum(e.duration_minutes) AS minutes, sum(e.total_parts_cost) AS parts, sum(e.total_labor_cost) AS labor, sum(e.total_job_cost) AS job
                FROM work_sessions e WHERE e.vehicle_id = p_vehicle_id AND e.days[cardinality(e.days)] = p_date) t
  WHERE ws.id = v_session_id;
$now$),
      (7, 'public.get_daily_work_receipt(uuid,date)',
$was$  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
  AND vi.taken_at::date = p_date
  AND (vi.vision_gate_status$was$,
$now$  FROM vehicle_photo_days(ARRAY[p_vehicle_id], p_date) d
  JOIN vehicle_images vi ON vi.id = d.image_id
  WHERE nullif(btrim(vi.image_url), '') IS NOT NULL
  AND (vi.vision_gate_status$now$),
      (8, 'public.get_daily_work_receipt(uuid,date)',
$was$      'source', vi.source,
      'file_name', vi.file_name,
$was$,
$now$      'source', vi.source,
      'source_url', vi.source_url,
      'file_name', vi.file_name,
$now$),
      (9, 'public.get_daily_work_receipt(uuid,date)',
$was$  RETURN result || jsonb_build_object('money_masked', NOT coalesce(v_money, false));
$was$,
$now$  RETURN result || jsonb_build_object('money_masked', NOT coalesce(v_money, false))
    || (SELECT jsonb_build_object('day_start', s.starts_at, 'day_end', s.ends_at) FROM vehicle_day_span(p_vehicle_id, p_date) s);
$now$),
      (10, 'public.get_day_card_context(uuid,date)',
$was$     AND session_date <= p_date
$was$,
$now$     AND days[1] <= p_date
$now$),
      (11, 'public.get_vehicle_day_depth(uuid)',
$was$  imgs as materialized (
    -- one pass$was$,
$now$  shot as materialized (
    -- each photo that has a time, on the day where the car was
    select s.image_id, s.day from vehicle_photo_days(array[p_vehicle_id]) s where exists (select 1 from gate)
  ),
  imgs as materialized (
    -- one pass$now$),
      (12, 'public.get_vehicle_day_depth(uuid)',
$was$           coalesce(i.taken_at::date, i.created_at::date) as d
      from vehicle_images i
$was$,
$now$           coalesce(s.day, i.created_at::date) as d
      from vehicle_images i
      left join shot s on s.image_id = i.id
$now$),
      (13, 'public.get_vehicle_day_depth(uuid)',
$was$       and coalesce(i.taken_at::date, i.created_at::date) is not null
$was$,
$now$       and coalesce(s.day, i.created_at::date) is not null
$now$),
      (14, 'public.get_vehicle_day_depth(uuid)',
$was$    select distinct session_date from work_sessions
     where vehicle_id = p_vehicle_id and owner_confirmed_at is not null
$was$,
$now$    select distinct g.day as session_date from work_sessions w cross join lateral unnest(w.days) as g (day)
     where w.vehicle_id = p_vehicle_id and w.owner_confirmed_at is not null
$now$),
      (15, 'public.get_vehicle_day_documents(uuid,date)',
$was$  items AS (
    SELECT i.receipt_id,$was$,
$now$  shot AS MATERIALIZED (
    -- the car's photos that show something by name and that the day lists for this caller, on the day where the car was
    SELECT v.id, v.taken_at, v.apple_ml_labels, s.day
      FROM vehicle_photo_days(ARRAY[p_vehicle_id]) s
      JOIN vehicle_images v ON v.id = s.image_id
     WHERE EXISTS (SELECT 1 FROM docs)
       AND v.is_duplicate IS NOT TRUE AND v.is_superseded IS NOT TRUE AND v.apple_ml_labels IS NOT NULL AND nullif(btrim(v.image_url), '') IS NOT NULL
       AND (v.vision_gate_status IS NULL OR v.vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
       AND ((SELECT tied FROM gate) OR (v.is_sensitive IS NOT TRUE AND v.vision_gate_status::text IS DISTINCT FROM 'review_needed'))
  ),
  items AS (
    SELECT i.receipt_id,$now$),
      (16, 'public.get_vehicle_day_documents(uuid,date)',
$was$        SELECT min(v.taken_at AT TIME ZONE 'UTC')::date AS first_day, count(*)::int AS n,
               (array_agg(v.id ORDER BY v.taken_at))[1] AS first_image
          FROM vehicle_images v
         WHERE z.zone IS NOT NULL
           AND v.vehicle_id = p_vehicle_id
           AND v.taken_at >= ((d.page_date + 1)::timestamp AT TIME ZONE 'UTC')
           AND v.is_duplicate IS NOT TRUE AND v.is_superseded IS NOT TRUE
           AND v.apple_ml_labels$was$,
$now$        SELECT min(v.day) AS first_day, count(*)::int AS n,
               (array_agg(v.id ORDER BY v.day, v.taken_at))[1] AS first_image
          FROM shot v
         WHERE z.zone IS NOT NULL
           AND v.day > d.page_date
           AND v.apple_ml_labels$now$),
      (17, 'public.get_vehicle_profile_data(uuid)',
$was$          'session_date', ws.session_date,
$was$,
$now$          'session_date', ws.session_date,
          'days', ws.days,
$now$),
      (18, 'public.intake_live_state(integer,integer)',
$was$        'session_date', s.session_date,
$was$,
$now$        'session_date', s.session_date,
        'day', s.days[cardinality(s.days)],
$now$),
      (19, 'public.intake_live_state(integer,integer)',
$was$      select ws.id, ws.vehicle_id, ws.session_date, ws.title, ws.image_count,
$was$,
$now$      select ws.id, ws.vehicle_id, ws.session_date, ws.days, ws.title, ws.image_count,
$now$)
    ) AS t (n, fn, was, now) ORDER BY n ASC
  LOOP
    v_def := pg_get_functiondef(p.fn::regprocedure);
    v_n := (length(v_def) - length(replace(v_def, p.was, ''))) / length(p.was);
    CONTINUE WHEN position(p.now IN v_def) > 0;
    IF v_n <> 1 THEN
      RAISE EXCEPTION 'vehicle_day_readers: % has the lines of change % in % places, not one. It moved on: read it again before changing it.', p.fn, p.n, v_n;
    END IF;
    EXECUTE replace(v_def, p.was, p.now);
  END LOOP;
END $patch$;

COMMENT ON FUNCTION public.get_vehicle_days(uuid) IS
  'What happened on a car, day by day, on the day where the car was: one row per day and kind (photo, work, event, document) with how many. On photo rows first_at and last_at are the first and last photo of that day: to open the day, ask for the car''s photos from first_at to last_at, both included, without the copies (is_duplicate), the ones that moved to another car (is_superseded) and the ones that turned out to be of something else (vision_gate_status rejected_*): n counts none of them. Never cut a photo''s day from its UTC time. A private car answers only the people tied to it. Replaces get_vehicle_contribution_days(), which cuts days at midnight UTC and stays for phone builds up to 2026-12.';
COMMENT ON FUNCTION public.get_daily_work_receipt(uuid, date) IS
  'One day of one car, on the day where the car was: its photos, receipts, component events and work. work_session is the longest session that ended that day, with the minutes, costs and descriptions of all that did. day_start and day_end say when the day began and ended there. Money only for the people tied to the car.';
COMMENT ON FUNCTION public.get_vehicle_day_depth(uuid) IS
  'How well each day of a car''s photos has been read: photos, how many were analysed and placed, and the mean depth, on the day where the car was. A photo without a time is on the day it was added.';

COMMIT;
