-- Undo of 20261231164500_profile_labor_for_whom.sql: the reader as 20261231153700 left it. The page then shows no row for whom.
BEGIN;
CREATE OR REPLACE FUNCTION public.profile_labor_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  ws AS (
    -- One row per visit. Its status and confidence are those of the session that states its minutes.
    SELECT v.session_ids, v.vehicle_id, v.days[1] AS first_day, v.days[cardinality(v.days)] AS last_day, w.status, w.confidence_score, w.created_at, v.minutes,
           CASE WHEN v.confirmed THEN 'owner_confirmed' ELSE 'inferred' END AS basis
    FROM public.work_visits(p_user_id) v JOIN public.work_sessions w ON w.id = v.told_by),
  by_status AS (
    SELECT basis, jsonb_object_agg(coalesce(status, 'unrecorded'), jsonb_build_object('sessions', n, 'minutes', mins) ORDER BY coalesce(status, 'unrecorded')) AS j
    FROM (SELECT basis, status, count(*) AS n, sum(minutes) AS mins FROM ws GROUP BY basis, status) s GROUP BY basis),
  by_year AS (
    -- the year a visit ended in, where the car was
    SELECT basis, jsonb_agg(jsonb_build_object('year', y, 'sessions', n, 'minutes', mins, 'vehicles', cars) ORDER BY y) AS j
    FROM (SELECT basis, extract(year FROM last_day)::integer AS y, count(*) AS n, sum(minutes) AS mins, count(DISTINCT vehicle_id) AS cars FROM ws GROUP BY basis, 2) s GROUP BY basis),
  b AS (
    SELECT ws.basis,
           jsonb_build_object(
             'sessions', count(*),
             'minutes', sum(ws.minutes),
             'hours', round(sum(ws.minutes) / 60.0, 1),
             'sessions_without_duration', count(*) FILTER (WHERE ws.minutes IS NULL),
             'vehicles', count(DISTINCT ws.vehicle_id),
             'first_day', min(ws.first_day),
             'last_day', max(ws.last_day),
             'by_status', (SELECT j FROM by_status WHERE by_status.basis = ws.basis),
             'by_year', (SELECT j FROM by_year WHERE by_year.basis = ws.basis),
             -- inferred sessions carry their producers' own confidence; owner-confirmed ones are testimony of the vehicle's owner
             'confidence', CASE WHEN ws.basis = 'inferred' THEN round(avg(ws.confidence_score), 3) END,
             'evidence_table', 'work_sessions',
             'evidence_ids', CASE WHEN (SELECT own FROM viewer) THEN (SELECT to_jsonb(array_agg(s.id ORDER BY o.first_day, s.id))
                                                                              FROM ws o CROSS JOIN LATERAL unnest(o.session_ids) AS s (id) WHERE o.basis = ws.basis) END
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
    'rule', 'owner_confirmed = work_sessions.owner_confirmed_at is set; everything else (completed, derived, auto_inferred, ...) is inferred. The two are never added together. A session is one visit to one car (work_visits): sessions that overlap, or repeat on a car merged into another, count once. Days are local days.');
$function$;

COMMENT ON FUNCTION public.profile_labor_read_v1(uuid) IS
  'v1. A user''s work sessions as two separate buckets, owner_confirmed and inferred (sessions, minutes, hours, vehicles, by_status, by_year, dates, evidence ids). by_year: a row for every year with a session, by the day it ended where the car was; minutes is null in a year none of whose sessions has a length. Null bucket = no such session. Session ids only for the account itself or the service role; totals for anyone (same exposure as get_user_producer_signals).';
COMMIT;
