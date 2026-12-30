-- Rollback for 20261230073500_work_day_refusals.sql. Every refused session gets its car and its person back first, so nothing is
-- lost but the refusals themselves; the S62 block goes back to undeclared. The driver returns to its live body of 2026-12-30.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

UPDATE public.work_sessions w
   SET refusal_id = NULL, user_id = r.user_id, vehicle_id = coalesce(public.vehicle_merge_terminal(r.vehicle_id), r.vehicle_id)
  FROM public.work_day_refusals r WHERE r.id = w.refusal_id;

DROP TRIGGER IF EXISTS skip_refused_day ON public.work_sessions;
DROP FUNCTION IF EXISTS public.work_sessions_skip_refused_day();
DROP FUNCTION IF EXISTS public.refuse_work_sessions(uuid[], text, timestamptz, uuid);

CREATE OR REPLACE VIEW public.v_library_career_work WITH (security_invoker = true) AS
SELECT w.user_id,
       extract(year FROM w.session_date)::integer AS year,
       w.place_id,
       p.name AS place,
       p.area,
       count(*)::integer AS sessions,
       count(DISTINCT w.vehicle_id)::integer AS vehicles,
       array_agg(DISTINCT w.vehicle_id) AS vehicle_ids,
       min(w.session_date) AS first_day,
       max(w.session_date) AS last_day,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'own_photos'))::integer AS placed_by_own_photos,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'library_window'))::integer AS placed_by_library
  FROM public.work_sessions w
  LEFT JOIN public.v_library_places_named p ON p.place_id = w.place_id
 WHERE (SELECT auth.uid()) IS NULL OR w.user_id = (SELECT auth.uid())
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;

ALTER TABLE public.work_sessions
  DROP CONSTRAINT IF EXISTS work_sessions_whole_or_refused,
  DROP COLUMN IF EXISTS refusal_id,
  ALTER COLUMN vehicle_id SET NOT NULL,
  ALTER COLUMN user_id SET NOT NULL;
DROP TABLE IF EXISTS public.work_day_refusals;
DO $comments$
DECLARE c text; d text;
BEGIN
  FOREACH c IN ARRAY ARRAY['vehicle_id', 'user_id'] LOOP
    SELECT col_description('public.work_sessions'::regclass, a.attnum) INTO d
      FROM pg_attribute a WHERE a.attrelid = 'public.work_sessions'::regclass AND a.attname = c;
    EXECUTE format('COMMENT ON COLUMN public.work_sessions.%I IS %L', c, nullif(btrim(split_part(d, 'Since 20261230073500', 1)), ''));
  END LOOP;
END $comments$;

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
    ), cand_days AS MATERIALIZED (
      SELECT dy.vehicle_id, dy.d
      FROM days_upper dy
      LEFT JOIN ws ON ws.vehicle_id = dy.vehicle_id AND ws.session_date = dy.d
      WHERE ws.id IS NULL
         OR (ws.session_type = 'capture_derived' AND ws.status = 'derived' AND ws.owner_confirmed_at IS NULL
             AND (ws.image_count < dy.n OR ws.end_time < dy.mx OR ws.start_time > dy.mn))
    ), days AS (
      SELECT x.vehicle_id, x.taken_at::date AS d, max(x.taken_at) AS mx, min(x.taken_at) AS mn, count(*)::int AS n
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
END $function$;

DELETE FROM public.pipeline_registry
 WHERE (table_name, column_name) IN (('work_day_refusals', 'reason'), ('work_sessions', 'refusal_id'));
DO $declare$
BEGIN
  IF to_regclass('public.stack_substrates') IS NOT NULL THEN
    UPDATE public.stack_substrates SET declared_table = NULL, declared_at = NULL, declared_by = NULL
     WHERE substrate = 'work day refused by the person' AND declared_table = 'work_day_refusals';
  END IF;
END $declare$;
COMMIT;
