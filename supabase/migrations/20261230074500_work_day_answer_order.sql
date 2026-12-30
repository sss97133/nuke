-- Requires 20261230073500. Delayed packets must not silently restore or remove work.
-- Reproduction and contract in supabase/sql/test_work_day_refusals.sql. Reversal in
-- supabase/rollbacks/20261230074500_work_day_answer_order_down.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '5s';

-- Refuse to replace another writer, including a later correction to this function.
DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.refuse_work_sessions(uuid[],text,timestamptz,uuid)'::regprocedure)
      NOT IN ('2d4456b423e14f8447f8c9e7eabb0577', '2f1374b81c498209ac89381596084a89') THEN
    RAISE EXCEPTION 'Unexpected refuse_work_sessions body. Reconcile with migration 20261230073500 before proceeding.';
  END IF;
END $guard$;

-- Ordinary undos already have a receipt on the refusal they retired. An undo can also
-- arrive *before* that refusal. Keep just these unmatched statements separately, since
-- a synthetic refusal would claim a reason the person never gave and count toward S62.
CREATE TABLE IF NOT EXISTS public.work_day_unpaired_undos (
  session_id uuid NOT NULL REFERENCES public.work_sessions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  said_at timestamptz NOT NULL,
  said_via text NOT NULL CHECK (said_via IN ('person','service')),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (session_id, user_id, said_at),
  CHECK (said_at <= recorded_at)
);
COMMENT ON TABLE public.work_day_unpaired_undos IS
  'An undo received with no standing refusal. Only refuse_work_sessions writes and checks these times to reject delayed packets for that same person and session. A linked undo stays on work_day_refusals.taken_back_at.';
COMMENT ON COLUMN public.work_day_unpaired_undos.session_id IS 'Session that the person wants to keep. Its car, date and job values are unchanged.';
COMMENT ON COLUMN public.work_day_unpaired_undos.user_id IS 'Person whose own delayed refusals this undo can block.';
COMMENT ON COLUMN public.work_day_unpaired_undos.said_at IS 'When the person took the refusal back, limited to server arrival time.';
COMMENT ON COLUMN public.work_day_unpaired_undos.said_via IS 'Whether the speaker was signed in directly or named by the service.';
COMMENT ON COLUMN public.work_day_unpaired_undos.recorded_at IS 'When the database received this undo.';
ALTER TABLE public.work_day_unpaired_undos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.work_day_unpaired_undos FROM PUBLIC, anon, authenticated, service_role;
DROP POLICY IF EXISTS work_day_unpaired_undos_own ON public.work_day_unpaired_undos;
CREATE POLICY work_day_unpaired_undos_own ON public.work_day_unpaired_undos
  FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
GRANT SELECT ON public.work_day_unpaired_undos TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.refuse_work_sessions(
  p_session_ids uuid[], p_reason text, p_said_at timestamptz DEFAULT NULL, p_person uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
SET lock_timeout = '3s'
AS $$
DECLARE
  v_latest timestamptz;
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
           (SELECT max(o.taken_back_at) FROM public.work_day_refusals o
             WHERE o.session_id = i.id AND o.user_id = v_uid) AS taken_back_at,
           (SELECT max(u.said_at) FROM public.work_day_unpaired_undos u
             WHERE u.session_id = i.id AND u.user_id = v_uid) AS unpaired_at
      FROM unnest(v_ids) AS i (id)
      LEFT JOIN public.work_sessions w ON w.id = i.id
      LEFT JOIN public.work_day_refusals s ON s.id = w.refusal_id
     ORDER BY i.id
  LOOP
    v_car := coalesce(public.vehicle_merge_terminal(r.refused_car), r.refused_car);
    v_latest := greatest(r.said_at, r.taken_back_at, r.unpaired_at);
    v_status := CASE
      WHEN r.person IS DISTINCT FROM v_uid THEN 'not_yours'
      WHEN r.refusal IS NULL AND r.status = 'finalized' THEN CASE WHEN p_reason IS NULL THEN 'not_refused' ELSE 'finalized' END
      WHEN v_said < v_latest THEN 'older'
      WHEN r.refusal IS NULL AND v_said <= r.owner_confirmed_at THEN 'older'
      -- An exact retry or a repeated undated refusal is a no-op. A NEW dated answer with
      -- the same reason must advance the clock or a delayed intervening undo could erase it.
      WHEN p_reason = r.reason AND (p_said_at IS NULL OR v_said = r.said_at) THEN 'already_refused'
      WHEN p_reason IS NULL AND r.refusal IS NULL THEN 'not_refused'
      -- With no sequence number we cannot order conflicting words at the exact same instant.
      -- Keep the first accepted answer, so retrying the other packet cannot flip the day.
      WHEN v_said = v_latest THEN 'older'
      WHEN p_reason IS NULL AND EXISTS (SELECT 1 FROM public.work_sessions o WHERE o.vehicle_id = v_car AND o.start_time = r.start_time) THEN 'replaced'
      WHEN p_reason IS NULL THEN 'taken_back'
      WHEN r.refusal IS NOT NULL THEN 'changed'
      ELSE 'refused' END;

    IF v_status = 'not_refused' AND r.status IS DISTINCT FROM 'finalized' AND (v_latest IS NULL OR v_said > v_latest) THEN
      -- The undo may be the first packet to arrive. It does not assert that work was
      -- ever refused, so leave both the session and the refusal count untouched.
      INSERT INTO public.work_day_unpaired_undos (session_id, user_id, said_at, said_via)
      VALUES (r.id, v_uid, v_said, v_via);
    ELSIF v_status IN ('changed', 'taken_back') THEN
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
  'Refuse one or more of your own days (car, work or date), or undo (null). Send the original p_said_at on every retry. The newest answer for this person and session stands. A conflicting tie preserves the first answer. A null clock means arrival time. A server-stamped confirmation also wins against an earlier or tied refusal. A newer dated repeat may supersede the same reason (changed). An undo without a standing refusal still records its time (not_refused). Service calls must name the person. Up to 1000 distinct sessions. Returns sessions with session_id and status.';

INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
VALUES ('work_day_unpaired_undos', 'said_at', 'refuse_work_sessions',
        'Time of an undo delivered without a standing refusal. An older refusal cannot take it back.',
        true, 'refuse_work_sessions(session_ids, null, said_at), as the person whose sessions they are.')
ON CONFLICT (table_name, column_name) DO NOTHING;
COMMIT;
