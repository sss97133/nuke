-- A person says a work day is wrong, and it stops counting everywhere.
--
-- Defect: confirm_work_session records a yes. There is no working no. The connector tool can set status 'rejected', which no session
-- carries and no reader looks for, so a refused day would still be totalled, priced and offered for signing (read live 2026-12-30:
-- 0 of 2,087). The phone keeps a refusal to itself.
-- Fix: work_day_refusals keeps the person's word, and refuse_work_sessions() takes the car and the person off the session.
--
-- Why the session is emptied rather than deleted or flagged:
--   Deleted: vehicle_images.work_session_id points at work_sessions and has no index. Each delete reads the 63 GB photo table.
--   Flagged: 60 functions and 7 views read work_sessions, and the next one would have to know about the flag too.
--   Emptied: every one of them finds its rows by car, by person, by id or by status 'finalized'. A row with no car and no person,
--   never finalized, is in no total. Its id lives on, so photos, parts and tools that point at it keep their link and Undo puts it back whole.
-- The day stays gone: the deriver makes one session per car and photo day wherever none exists, so it would bring a refused one
-- straight back. A machine-made row for a day its person refused is now skipped, whoever writes it, and the driver no longer calls it due.
--
-- Not covered: 'car' does not move the photos. They stay filed to the car, and a reader that builds its days from photos
-- (get_vehicle_work_sessions, the photo calendars) still shows them.
-- Contract: supabase/sql/test_work_day_refusals.sql. Rollback: supabase/rollbacks/20261230073500_work_day_refusals_down.sql.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.work_day_refusals (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id    uuid NOT NULL REFERENCES public.work_sessions (id) ON DELETE CASCADE,
  user_id       uuid NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
  vehicle_id    uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  session_date  date NOT NULL,
  place_id      uuid REFERENCES public.library_places (place_id) ON DELETE SET NULL,
  reason        text NOT NULL,
  said_at       timestamptz NOT NULL,
  said_via      text NOT NULL,
  recorded_at   timestamptz NOT NULL DEFAULT clock_timestamp(),
  superseded_at timestamptz,
  taken_back_at timestamptz,
  CONSTRAINT work_day_refusals_reason CHECK (reason IN ('car', 'work', 'date')),
  CONSTRAINT work_day_refusals_said_via CHECK (said_via IN ('person', 'service')),
  CONSTRAINT work_day_refusals_said_before_recorded CHECK (said_at <= recorded_at),
  CONSTRAINT work_day_refusals_taken_back CHECK (taken_back_at IS NULL OR taken_back_at <= superseded_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS work_day_refusals_one_standing ON public.work_day_refusals (session_id) WHERE superseded_at IS NULL;
CREATE INDEX IF NOT EXISTS work_day_refusals_standing_day ON public.work_day_refusals (user_id, session_date) WHERE superseded_at IS NULL;
CREATE INDEX IF NOT EXISTS work_day_refusals_session ON public.work_day_refusals (session_id, taken_back_at);
COMMENT ON TABLE public.work_day_refusals IS
  'A person''s own word that a work session is wrong. Grain: one answer about one session. Kept and superseded, never deleted: superseded_at is null while it stands, and is when another answer reached us. While it stands the session holds no car and no person (work_sessions.refusal_id). Written only by refuse_work_sessions().';
COMMENT ON COLUMN public.work_day_refusals.reason IS 'car: the photos show another car. work: no work was done that day. date: it happened on another day.';
COMMENT ON COLUMN public.work_day_refusals.vehicle_id IS 'The car the session named when it was refused. A merged car is read through vehicle_merge_terminal().';
COMMENT ON COLUMN public.work_day_refusals.session_date IS 'The session''s day: the UTC date of its first photo, as in work_sessions.session_date.';
COMMENT ON COLUMN public.work_day_refusals.place_id IS 'Where the session was placed when it was refused, so a map can still show it as refused.';
COMMENT ON COLUMN public.work_day_refusals.said_at IS 'When the person said it. A phone that was offline sends its own time.';
COMMENT ON COLUMN public.work_day_refusals.taken_back_at IS 'When the person took it back, by the same clock as said_at. Null while it stands, and when another reason replaced it.';
COMMENT ON COLUMN public.work_day_refusals.said_via IS 'person: signed in and said it themselves. service: a tool recorded it for them.';
ALTER TABLE public.work_day_refusals ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS work_day_refusals_own ON public.work_day_refusals;
CREATE POLICY work_day_refusals_own ON public.work_day_refusals FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
REVOKE ALL ON public.work_day_refusals FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.work_day_refusals TO authenticated, service_role;

-- A session names a car and a person, or it names the refusal that emptied it. Nothing in between, and never a finalized one:
-- the technician views pick their rows by that status alone.
ALTER TABLE public.work_sessions
  ADD COLUMN IF NOT EXISTS refusal_id uuid REFERENCES public.work_day_refusals (id) ON DELETE CASCADE,
  ALTER COLUMN vehicle_id DROP NOT NULL,
  ALTER COLUMN user_id DROP NOT NULL,
  DROP CONSTRAINT IF EXISTS work_sessions_whole_or_refused,
  ADD CONSTRAINT work_sessions_whole_or_refused CHECK (
    CASE WHEN refusal_id IS NULL THEN vehicle_id IS NOT NULL AND user_id IS NOT NULL
         ELSE vehicle_id IS NULL AND user_id IS NULL AND status IS DISTINCT FROM 'finalized' END);
CREATE INDEX IF NOT EXISTS work_sessions_refusal ON public.work_sessions (refusal_id) WHERE refusal_id IS NOT NULL;
COMMENT ON COLUMN public.work_sessions.refusal_id IS
  'The standing refusal (work_day_refusals.id) that took the car and the person off this session. Null on every session that counts. Set and cleared only by refuse_work_sessions().';
DO $comments$
DECLARE c text; d text;
BEGIN
  FOREACH c IN ARRAY ARRAY['vehicle_id', 'user_id'] LOOP
    SELECT coalesce(col_description('public.work_sessions'::regclass, a.attnum), '') INTO d
      FROM pg_attribute a WHERE a.attrelid = 'public.work_sessions'::regclass AND a.attname = c;
    IF d NOT LIKE '%refusal_id%' THEN
      EXECUTE format('COMMENT ON COLUMN public.work_sessions.%I IS %L', c,
        btrim(d || ' Since 20261230073500 it is null while the person''s refusal of the day stands (refusal_id), and only then: CHECK work_sessions_whole_or_refused.'));
    END IF;
  END LOOP;
END $comments$;

CREATE OR REPLACE FUNCTION public.refuse_work_sessions(
  p_session_ids uuid[], p_reason text, p_said_at timestamptz DEFAULT NULL, p_person uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
SET lock_timeout = '3s'
AS $$
DECLARE
  c_clocks CONSTANT interval := interval '1 minute';  -- how far a phone's clock may run behind before its answer counts as an older one
  v_uid    uuid := auth.uid();
  v_ids    uuid[] := ARRAY(SELECT DISTINCT x FROM unnest(p_session_ids) x WHERE x IS NOT NULL);
  v_now    timestamptz := clock_timestamp();
  v_said   timestamptz := least(coalesce(p_said_at, v_now), v_now);
  v_via    text := 'person';
  v_out    jsonb := '[]'::jsonb;
  v_cars   uuid[] := '{}';
  v_car    uuid;
  v_new    uuid;
  v_status text;
  r        record;
BEGIN
  IF v_uid IS NULL AND coalesce(auth.role(), '') = 'service_role' THEN v_uid := p_person; v_via := 'service'; END IF;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'refuse_work_sessions: not authenticated' USING ERRCODE = '28000'; END IF;
  IF p_person <> v_uid THEN RAISE EXCEPTION 'refuse_work_sessions: a person answers only for themselves' USING ERRCODE = '42501'; END IF;
  IF cardinality(v_ids) > 1000 THEN RAISE EXCEPTION 'refuse_work_sessions: at most 1000 sessions in one call' USING ERRCODE = '22023'; END IF;

  -- One person's answers one call at a time, so a list sent twice is written once.
  PERFORM pg_advisory_xact_lock(hashtextextended('refuse_work_sessions:' || v_uid::text, 0));
  PERFORM 1 FROM public.work_sessions w
    WHERE w.id = ANY (v_ids) AND (w.user_id = v_uid OR w.refusal_id IN (SELECT o.id FROM public.work_day_refusals o WHERE o.user_id = v_uid))
    ORDER BY w.id FOR UPDATE;

  FOR r IN
    SELECT i.id, coalesce(w.user_id, s.user_id) AS person, w.vehicle_id, w.session_date, w.start_time, w.end_time, w.place_id, w.status,
           w.owner_confirmed_at, s.id AS refusal, s.vehicle_id AS refused_car, s.reason, s.said_at,
           (SELECT max(o.taken_back_at) FROM public.work_day_refusals o WHERE o.session_id = i.id) AS taken_back_at
      FROM unnest(v_ids) AS i (id)
      LEFT JOIN public.work_sessions w ON w.id = i.id
      LEFT JOIN public.work_day_refusals s ON s.id = w.refusal_id
     ORDER BY i.id
  LOOP
    v_car := coalesce(public.vehicle_merge_terminal(r.refused_car), r.refused_car);
    v_status := CASE
      WHEN r.person IS DISTINCT FROM v_uid THEN 'not_yours'
      WHEN p_reason IS NULL AND r.refusal IS NULL THEN 'not_refused'
      WHEN p_reason = r.reason THEN 'already_refused'
      WHEN r.refusal IS NULL AND r.status = 'finalized' THEN 'finalized'
      -- The later word stands, by when it was said: a list a phone kept for days does not undo what was said since. A yes has only
      -- the time it arrived.
      WHEN v_said + c_clocks < coalesce(r.said_at, greatest(r.owner_confirmed_at, r.taken_back_at)) THEN 'older'
      WHEN p_reason IS NULL AND EXISTS (SELECT 1 FROM public.work_sessions o WHERE o.vehicle_id = v_car AND o.start_time = r.start_time) THEN 'replaced'
      WHEN p_reason IS NULL THEN 'taken_back'
      WHEN r.refusal IS NOT NULL THEN 'changed'
      ELSE 'refused' END;

    IF v_status IN ('changed', 'taken_back') THEN
      UPDATE public.work_day_refusals o SET superseded_at = clock_timestamp(), taken_back_at = CASE WHEN v_status = 'taken_back' THEN v_said END
       WHERE o.id = r.refusal;
    END IF;
    IF v_status IN ('refused', 'changed') THEN
      INSERT INTO public.work_day_refusals (session_id, user_id, vehicle_id, session_date, place_id, reason, said_at, said_via)
      VALUES (r.id, v_uid, coalesce(r.vehicle_id, r.refused_car), r.session_date, r.place_id, p_reason, v_said, v_via)
      RETURNING id INTO v_new;
      UPDATE public.work_sessions w SET refusal_id = v_new, vehicle_id = NULL, user_id = NULL WHERE w.id = r.id;
      -- The car's last-work stamp only ever moves forward by itself. Work it out again when it may have come from this day.
      IF EXISTS (SELECT 1 FROM public.vehicle_activity a
                  WHERE a.vehicle_id = r.vehicle_id AND a.last_work_session_at <= coalesce(r.end_time, r.start_time)) THEN
        v_cars := v_cars || r.vehicle_id;
      END IF;
    ELSIF v_status = 'taken_back' THEN
      UPDATE public.work_sessions w SET refusal_id = NULL, vehicle_id = v_car, user_id = v_uid WHERE w.id = r.id;
    END IF;
    v_out := v_out || jsonb_build_object('session_id', r.id, 'status', v_status);
  END LOOP;

  FOR v_car IN SELECT DISTINCT x FROM unnest(v_cars) x LOOP
    PERFORM public.compute_vehicle_activity(v_car);
  END LOOP;
  RETURN jsonb_build_object('sessions', v_out);
END $$;
COMMENT ON FUNCTION public.refuse_work_sessions(uuid[], text, timestamptz, uuid) IS
  'A person says their own work sessions are wrong (p_reason car, work or date), or takes that back (p_reason null). Up to 1000 ids; safe to send again. p_said_at: when they said it, never later than now; null for now. A yes is stamped when it arrives, so a list kept offline holds the person''s latest word on each session, not every tap. The service role names the person in p_person. Returns {"sessions":[{session_id, status}]}. Written: refused, changed (a new reason), taken_back. Nothing written: already_refused, not_refused, older (something said later stands), replaced (another session holds that car and start time), finalized (a closed job), not_yours.';
REVOKE ALL ON FUNCTION public.refuse_work_sessions(uuid[], text, timestamptz, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.refuse_work_sessions(uuid[], text, timestamptz, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.work_sessions_skip_refused_day()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.work_day_refusals r
              WHERE r.user_id = NEW.user_id AND r.session_date = NEW.session_date AND r.superseded_at IS NULL
                AND NEW.vehicle_id IN (r.vehicle_id, public.vehicle_merge_terminal(r.vehicle_id))) THEN
    RETURN NULL;
  END IF;
  RETURN NEW;
END $$;
COMMENT ON FUNCTION public.work_sessions_skip_refused_day() IS
  'Trigger: a session no person confirmed is not written for a person, car and day that person refused (work_day_refusals). Another person''s session that day is.';
REVOKE ALL ON FUNCTION public.work_sessions_skip_refused_day() FROM PUBLIC, anon, authenticated, service_role;
DROP TRIGGER IF EXISTS skip_refused_day ON public.work_sessions;
CREATE TRIGGER skip_refused_day BEFORE INSERT ON public.work_sessions
  FOR EACH ROW WHEN (NEW.owner_confirmed_at IS NULL) EXECUTE FUNCTION public.work_sessions_skip_refused_day();

-- The driver. Live body (it had moved on from 20261204201500), plus: a day its person refused is settled, not missing.
CREATE OR REPLACE FUNCTION public.derive_work_sessions_due(p_max_vehicles integer DEFAULT 40)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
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
COMMENT ON FUNCTION public.derive_work_sessions_due(integer) IS
  'Driver: compares every account''s capture days (work_session_capture_sources frames with taken_at, per vehicle) with work_sessions and runs derive_work_sessions on vehicles with a missing day or a grown derived day, newest first, at most p_max_vehicles. A day its person refused (work_day_refusals) is not missing. Cron derive-work-sessions-due. 20261230073500.';

-- Read without a signed-in person, this view goes over every session; an emptied one would show as a group with no person.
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
 WHERE w.refusal_id IS NULL AND ((SELECT auth.uid()) IS NULL OR w.user_id = (SELECT auth.uid()))
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
VALUES
  ('work_day_refusals', 'reason', 'refuse_work_sessions', 'Why a person says a work session is wrong: another car, not a work day, another date. Their word, never a guess: no job or model writes it.', true,
   'refuse_work_sessions(session_ids, reason), signed in as the person whose sessions they are.'),
  ('work_sessions', 'refusal_id', 'refuse_work_sessions', 'The standing refusal that took the car and the person off a session. Null on every session that counts.', true,
   'refuse_work_sessions(session_ids, reason); a null reason takes it back.')
ON CONFLICT (table_name, column_name) DO UPDATE SET owned_by = EXCLUDED.owned_by, description = EXCLUDED.description,
  do_not_write_directly = EXCLUDED.do_not_write_directly, write_via = EXCLUDED.write_via, updated_at = now();

-- What S62 was waiting for. It reads as met once a person has refused a day, not before.
DO $declare$
BEGIN
  IF to_regclass('public.stack_substrates') IS NOT NULL THEN
    UPDATE public.stack_substrates SET declared_table = 'work_day_refusals', declared_at = now(),
           declared_by = 'migration 20261230073500 (Claude Opus 5.6), for the owner'
     WHERE substrate = 'work day refused by the person' AND declared_table IS NULL;
  END IF;
END $declare$;
COMMIT;
