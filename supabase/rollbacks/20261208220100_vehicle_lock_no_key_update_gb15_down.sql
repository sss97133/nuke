-- Rollback for 20261208220100_vehicle_lock_no_key_update_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
-- r3_lock_completion_drain UNDO: inverse replace restores the exact previous body (md5 667550068e95efbf5e92e25e55c8f686)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_completion_queue(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_completion_queue(integer)'::regprocedure;
  IF md5(src) = '667550068e95efbf5e92e25e55c8f686' THEN RAISE NOTICE 'r3_lock_completion_drain_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '7a1a1dd2ff882b79b2c3af070e62b223' THEN RAISE EXCEPTION 'r3_lock_completion_drain_undo: live body md5 % is not the expected 7a1a1dd2ff882b79b2c3af070e62b223', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_completion_drain_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '667550068e95efbf5e92e25e55c8f686' FROM pg_proc WHERE oid = 'public.drain_vehicle_completion_queue(integer)'::regprocedure;
-- r3_lock_detect_conflicts UNDO: inverse replace restores the exact previous body (md5 d0f7732316e460191c462658562b318b)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.detect_field_conflicts(uuid)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.detect_field_conflicts(uuid)'::regprocedure;
  IF md5(src) = 'd0f7732316e460191c462658562b318b' THEN RAISE NOTICE 'r3_lock_detect_conflicts_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '324d8117510ee04d9b1c21a89d7781bc' THEN RAISE EXCEPTION 'r3_lock_detect_conflicts_undo: live body md5 % is not the expected 324d8117510ee04d9b1c21a89d7781bc', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_detect_conflicts_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR UPDATE;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'd0f7732316e460191c462658562b318b' FROM pg_proc WHERE oid = 'public.detect_field_conflicts(uuid)'::regprocedure;
-- r3_lock_metric_drain UNDO: inverse replace restores the exact previous body (md5 ce5ff62dc2ca3811963196d957935c4d)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_metric_queue(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue(integer)'::regprocedure;
  IF md5(src) = 'ce5ff62dc2ca3811963196d957935c4d' THEN RAISE NOTICE 'r3_lock_metric_drain_undo: already applied'; RETURN; END IF;
  IF md5(src) <> 'ec1a872d3324f17c84f510b39c432d10' THEN RAISE EXCEPTION 'r3_lock_metric_drain_undo: live body md5 % is not the expected ec1a872d3324f17c84f510b39c432d10', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_metric_drain_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'ce5ff62dc2ca3811963196d957935c4d' FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue(integer)'::regprocedure;
-- r3_lock_metric_drain_ids UNDO: inverse replace restores the exact previous body (md5 1adebb499c213782ea61f8696ad21347)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_metric_queue_ids(uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue_ids(uuid[])'::regprocedure;
  IF md5(src) = '1adebb499c213782ea61f8696ad21347' THEN RAISE NOTICE 'r3_lock_metric_drain_ids_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '8bc9271f17965c893b30b22e2dcacab7' THEN RAISE EXCEPTION 'r3_lock_metric_drain_ids_undo: live body md5 % is not the expected 8bc9271f17965c893b30b22e2dcacab7', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_metric_drain_ids_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '1adebb499c213782ea61f8696ad21347' FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue_ids(uuid[])'::regprocedure;
