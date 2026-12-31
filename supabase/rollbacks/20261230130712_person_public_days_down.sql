-- Undo 20261230130712_person_public_days.sql: the three readers of a person's days as they were live on 2026-12-30, the day reader's 60 photos, and the
-- stored days gone. Put the web back first (nuke_frontend/src/services/profileService.ts reads get_user_contribution_calendar): a visitor may not call it
-- after this.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'person-public-days';
-- Its row in job_registry stays: the guard there refuses every delete, which would undo this whole file.

CREATE OR REPLACE FUNCTION public.profile_day_counts(p_user uuid, p_whole boolean)
 RETURNS TABLE(day date, photos integer, events integer, work integer, work_minutes integer, work_cost integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- p_whole: the person's own view. Anyone else gets what the public may see: gallery photos, events and work of cars that are public.
  WITH photo AS (
    SELECT d.day, count(*)::int AS n
      FROM photo_days(p_user) d
     WHERE p_whole OR EXISTS (SELECT 1 FROM vehicles c JOIN vehicle_images vi ON vi.id = d.image_id
                               WHERE c.id = d.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL AND vi.vehicle_image_gallery_eligible IS TRUE
                                 AND vi.is_sensitive IS NOT TRUE AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE)
     GROUP BY d.day
  ), evt AS (
    SELECT e.event_date AS day, count(*)::int AS n
      FROM vehicle_timeline_events e
     WHERE e.user_id = p_user
       AND (p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = e.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL))
     GROUP BY e.event_date
  ), wk AS (
    SELECT g.day, count(*)::int AS n, sum(w.minutes) FILTER (WHERE g.day = w.last_day) AS minutes, sum(w.cost) FILTER (WHERE g.day = w.last_day) AS cost
      FROM work_visit_facts(p_user) w CROSS JOIN LATERAL unnest(w.days) AS g (day)
     WHERE p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = w.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL)
     GROUP BY g.day
  )
  SELECT x.day, coalesce(p.n, 0), coalesce(e.n, 0), coalesce(w.n, 0), coalesce(w.minutes, 0)::int, round(coalesce(w.cost, 0))::int
    FROM (SELECT photo.day FROM photo UNION SELECT evt.day FROM evt UNION SELECT wk.day FROM wk) x
    LEFT JOIN photo p ON p.day = x.day
    LEFT JOIN evt e ON e.day = x.day
    LEFT JOIN wk w ON w.day = x.day
   WHERE x.day >= DATE '2000-01-01'
$function$;

CREATE OR REPLACE FUNCTION public.get_user_contribution_calendar(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Money is the owner's: the day's work cost reaches the signed-in user whose sessions they are;
  -- every other caller gets the same calendar with work_cost null and money_masked true.
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'day',          to_char(c.day, 'YYYY-MM-DD'),
           'photos',       c.photos,
           'events',       c.events,
           'work',         c.work,
           'work_minutes', c.work_minutes,
           'work_cost',    CASE WHEN v.is_owner THEN c.work_cost ELSE NULL END,
           'money_masked', NOT v.is_owner
         ) ORDER BY c.day), '[]'::jsonb)
  FROM (SELECT coalesce(auth.uid() = p_user_id, false) AS is_owner) v
  CROSS JOIN LATERAL profile_day_counts(p_user_id, v.is_owner) c;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_contribution_days(p_user_id uuid)
 RETURNS TABLE(day date, kind text, n integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT c.day, k.kind, k.n
  FROM profile_day_counts(p_user_id, coalesce(auth.uid() = p_user_id, false)) c
  CROSS JOIN LATERAL (VALUES ('photo'::text, c.photos), ('event', c.events), ('work', c.work)) AS k (kind, n)
  WHERE k.n > 0
  -- DESC so the newest days survive PostgREST's 1000-row cap (was ORDER BY 1,2
  -- which kept the oldest 1000 and hid everything after 2020-03-20).
  ORDER BY c.day DESC, k.kind;
$function$;

REVOKE ALL ON FUNCTION public.get_user_contribution_calendar(uuid) FROM PUBLIC, anon;

DO $day$
DECLARE
  d text := pg_get_functiondef('public.get_user_day_receipt(uuid, date)'::regprocedure);
  x record;
BEGIN
  IF strpos(d, 'profile_days_open') = 0 THEN RETURN; END IF;
  FOR x IN SELECT * FROM (VALUES
      (E'  -- (20261230130712) A day is as open as the calendar it is on.\n  IF NOT profile_days_open(p_user_id) THEN\n'
       || E'    RETURN jsonb_build_object(''date'', p_date, ''is_owner_view'', false, ''photos'', ''[]''::jsonb, ''work_sessions'', ''[]''::jsonb, ''receipts'', ''[]''::jsonb,\n'
       || E'      ''gaps'', ''[]''::jsonb, ''facets'', jsonb_build_object(''photos'', 0, ''work'', 0, ''receipts'', 0, ''gaps'', 0));\n  END IF;\n', ''),
      (E'    ORDER BY vi.taken_at\n    LIMIT 1000\n  ) s;', E'    ORDER BY vi.taken_at\n    LIMIT 60\n  ) s;'),
      ('-- list reads)', '-- list reads, without its 60-row cap)')) AS w (is_now, was)
  LOOP
    IF (length(d) - length(replace(d, x.is_now, ''))) <> length(x.is_now) THEN
      RAISE EXCEPTION 'get_user_day_receipt has moved on: % is not in it once', quote_literal(x.is_now);
    END IF;
    d := replace(d, x.is_now, x.was);
  END LOOP;
  EXECUTE d;
END $day$;

DROP FUNCTION IF EXISTS public.person_public_days_refresh(integer), public.profile_days_seen(uuid), public.profile_days_open(uuid);
DROP TABLE IF EXISTS public.person_public_days, public.person_public_days_builds;
DELETE FROM public.pipeline_registry WHERE owned_by = 'person_public_days_refresh';
COMMIT;
