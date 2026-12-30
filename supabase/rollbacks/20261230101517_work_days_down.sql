-- Undo of 20261230101517. The three readers go back to counting sessions, as read live on 2026-12-30, and the fold goes.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DROP VIEW IF EXISTS public.v_library_career_work;
CREATE VIEW public.v_library_career_work WITH (security_invoker = true) AS
 SELECT w.user_id,
    EXTRACT(year FROM w.session_date)::integer AS year,
    w.place_id,
    p.name AS place,
    p.area,
    count(*)::integer AS sessions,
    count(DISTINCT w.vehicle_id)::integer AS vehicles,
    array_agg(DISTINCT w.vehicle_id) AS vehicle_ids,
    min(w.session_date) AS first_day,
    max(w.session_date) AS last_day,
    count(*) FILTER (WHERE (w.evidence #>> '{place,by}'::text[]) = 'own_photos'::text)::integer AS placed_by_own_photos,
    count(*) FILTER (WHERE (w.evidence #>> '{place,by}'::text[]) = 'library_window'::text)::integer AS placed_by_library
   FROM work_sessions w
     LEFT JOIN v_library_places_named p ON p.place_id = w.place_id
  WHERE w.refusal_id IS NULL AND ((( SELECT auth.uid() AS uid)) IS NULL OR w.user_id = (( SELECT auth.uid() AS uid)))
  GROUP BY w.user_id, (EXTRACT(year FROM w.session_date)), w.place_id, p.name, p.area;
COMMENT ON VIEW public.v_library_career_work IS 'A person''s work by year and place: sessions and cars (work_sessions x library_places). place_id NULL is the work no photo could place. security_invoker: work_sessions and library_places row level security decide who sees what. Session days are UTC days.';
COMMENT ON COLUMN public.v_library_career_work.user_id IS 'The person whose work it is: the caller, for a signed-in reader.';
REVOKE ALL ON public.v_library_career_work FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_library_career_work TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.profile_labor_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  ws AS (
    SELECT w.id, w.vehicle_id, w.session_date, w.status, w.session_type, w.intent_source, w.confidence_score, w.created_at,
           CASE WHEN w.duration_minutes > 0 THEN w.duration_minutes END AS minutes,
           CASE WHEN w.owner_confirmed_at IS NOT NULL THEN 'owner_confirmed' ELSE 'inferred' END AS basis
    FROM public.work_sessions w
    WHERE p_user_id IS NOT NULL AND w.user_id = p_user_id),
  by_status AS (
    SELECT basis, jsonb_object_agg(coalesce(status, 'unrecorded'), jsonb_build_object('sessions', n, 'minutes', mins) ORDER BY coalesce(status, 'unrecorded')) AS j
    FROM (SELECT basis, status, count(*) AS n, sum(minutes) AS mins FROM ws GROUP BY basis, status) s GROUP BY basis),
  b AS (
    SELECT ws.basis,
           jsonb_build_object(
             'sessions', count(*),
             'minutes', sum(ws.minutes),
             'hours', round(sum(ws.minutes) / 60.0, 1),
             'sessions_without_duration', count(*) FILTER (WHERE ws.minutes IS NULL),
             'vehicles', count(DISTINCT ws.vehicle_id),
             'first_day', min(ws.session_date),
             'last_day', max(ws.session_date),
             'by_status', (SELECT j FROM by_status WHERE by_status.basis = ws.basis),
             -- inferred sessions carry their producers' own confidence; owner-confirmed ones are testimony of the vehicle's owner
             'confidence', CASE WHEN ws.basis = 'inferred' THEN round(avg(ws.confidence_score), 3) END,
             'evidence_table', 'work_sessions',
             'evidence_ids', CASE WHEN (SELECT own FROM viewer) THEN to_jsonb(array_agg(ws.id ORDER BY ws.session_date, ws.id)) END
           ) AS j,
           max(ws.created_at) AS as_of
    FROM ws GROUP BY ws.basis)
  SELECT jsonb_build_object(
    'function', 'profile_labor_read', 'version', 1, 'user_id', p_user_id,
    'unit', 'minutes',
    'evidence_visible', (SELECT own FROM viewer),
    'owner_confirmed', (SELECT j FROM b WHERE basis = 'owner_confirmed'),
    'inferred', (SELECT j FROM b WHERE basis = 'inferred'),
    'as_of', (SELECT max(as_of) FROM b),
    'rule', 'owner_confirmed = work_sessions.owner_confirmed_at is set; everything else (completed, derived, auto_inferred, ...) is inferred. The two are never added together.');
$function$;

CREATE OR REPLACE FUNCTION public.get_user_producer_signals(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH ws AS (
    SELECT session_date, duration_minutes
    FROM work_sessions WHERE user_id = p_user_id AND session_date IS NOT NULL
  ),
  days AS (SELECT DISTINCT session_date d FROM ws),
  islands AS (SELECT d, (d - (row_number() OVER (ORDER BY d))::int) grp FROM days),
  runs AS (SELECT grp, count(*) len, max(d) last_d FROM islands GROUP BY grp),
  cap AS (SELECT total_images, uploaded_today FROM get_user_capture_stats(p_user_id) LIMIT 1)
  SELECT jsonb_build_object(
    'last_worked',     (SELECT max(d) FROM days),
    'worked_today',    EXISTS(SELECT 1 FROM days WHERE d = current_date),
    'work_days_total', (SELECT count(*) FROM days),
    'work_days_year',  (SELECT count(*) FROM days WHERE d >= date_trunc('year', now())::date),
    'hours_total',     round((SELECT coalesce(sum(duration_minutes),0) FROM ws) / 60.0),
    'hours_year',      round((SELECT coalesce(sum(duration_minutes),0) FROM ws WHERE session_date >= date_trunc('year', now())::date) / 60.0),
    'current_streak',  coalesce((SELECT len FROM runs WHERE last_d >= current_date - 1 ORDER BY last_d DESC LIMIT 1), 0),
    'longest_streak',  coalesce((SELECT max(len) FROM runs), 0),
    'images_total',    (SELECT total_images FROM cap),
    'images_analyzed', get_user_analyzed_count(p_user_id),
    'images_today',    (SELECT uploaded_today FROM cap),
    'active_today',    (EXISTS(SELECT 1 FROM days WHERE d = current_date)
                        OR coalesce((SELECT uploaded_today FROM cap), 0) > 0)
  )
$function$;

DROP FUNCTION IF EXISTS public.work_days(uuid);
DROP FUNCTION IF EXISTS public.work_visits(uuid);
DROP FUNCTION IF EXISTS public.day_at_longitude(timestamptz, numeric);
COMMIT;
