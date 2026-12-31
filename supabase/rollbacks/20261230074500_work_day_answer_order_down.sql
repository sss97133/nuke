-- Restore the exact previous function and keep all user statements. Pause replay before
-- rolling back. The previous writer ignores unmatched undos and has a one minute replay window.
-- A subsequent forward apply will recognize all retained unmatched receipts.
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

DO $keep$
BEGIN
  IF to_regclass('public.work_day_unpaired_undos') IS NOT NULL THEN
    -- No receipt can arrive between checking for evidence and removing an empty table.
    LOCK TABLE public.work_day_unpaired_undos IN ACCESS EXCLUSIVE MODE;
    IF EXISTS (SELECT 1 FROM public.work_day_unpaired_undos) THEN
      RAISE NOTICE 'Retaining private work_day_unpaired_undos receipts. The prior writer cannot honor them.';
    ELSE
      DROP TABLE public.work_day_unpaired_undos;
      DELETE FROM public.pipeline_registry
       WHERE table_name = 'work_day_unpaired_undos' AND column_name = 'said_at' AND owned_by = 'refuse_work_sessions';
    END IF;
  END IF;
END $keep$;
COMMIT;
