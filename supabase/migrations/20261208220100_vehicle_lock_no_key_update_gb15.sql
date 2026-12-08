-- GB-15 round 3 (2026-12-08). Vehicle drains lock with FOR NO KEY UPDATE: FOR UPDATE blocked every FK KEY SHARE check from inserts (all 7-day vehicles lock failures).
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- r3_lock_completion_drain forward patch of public.drain_vehicle_completion_queue(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_completion_queue(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_completion_queue(integer)'::regprocedure;
  IF md5(src) = '7a1a1dd2ff882b79b2c3af070e62b223' THEN RAISE NOTICE 'r3_lock_completion_drain: already applied'; RETURN; END IF;
  IF md5(src) <> '667550068e95efbf5e92e25e55c8f686' THEN RAISE EXCEPTION 'r3_lock_completion_drain: live body md5 % is not the expected 667550068e95efbf5e92e25e55c8f686', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_completion_drain: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  EXECUTE d;
END $gb15$;
-- r3_lock_detect_conflicts forward patch of public.detect_field_conflicts(uuid) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.detect_field_conflicts(uuid)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.detect_field_conflicts(uuid)'::regprocedure;
  IF md5(src) = '324d8117510ee04d9b1c21a89d7781bc' THEN RAISE NOTICE 'r3_lock_detect_conflicts: already applied'; RETURN; END IF;
  IF md5(src) <> 'd0f7732316e460191c462658562b318b' THEN RAISE EXCEPTION 'r3_lock_detect_conflicts: live body md5 % is not the expected d0f7732316e460191c462658562b318b', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR UPDATE;$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR UPDATE;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_detect_conflicts: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR UPDATE;$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = p_vehicle_id FOR NO KEY UPDATE;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  EXECUTE d;
END $gb15$;
-- r3_lock_metric_drain forward patch of public.drain_vehicle_metric_queue(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_metric_queue(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue(integer)'::regprocedure;
  IF md5(src) = 'ec1a872d3324f17c84f510b39c432d10' THEN RAISE NOTICE 'r3_lock_metric_drain: already applied'; RETURN; END IF;
  IF md5(src) <> 'ce5ff62dc2ca3811963196d957935c4d' THEN RAISE EXCEPTION 'r3_lock_metric_drain: live body md5 % is not the expected ce5ff62dc2ca3811963196d957935c4d', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_metric_drain: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  EXECUTE d;
END $gb15$;
-- r3_lock_metric_drain_ids forward patch of public.drain_vehicle_metric_queue_ids(uuid[]) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.drain_vehicle_metric_queue_ids(uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.drain_vehicle_metric_queue_ids(uuid[])'::regprocedure;
  IF md5(src) = '8bc9271f17965c893b30b22e2dcacab7' THEN RAISE NOTICE 'r3_lock_metric_drain_ids: already applied'; RETURN; END IF;
  IF md5(src) <> '1adebb499c213782ea61f8696ad21347' THEN RAISE EXCEPTION 'r3_lock_metric_drain_ids: live body md5 % is not the expected 1adebb499c213782ea61f8696ad21347', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, ''))) / length($gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_lock_metric_drain_ids: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR UPDATE SKIP LOCKED;$gbq$, $gbq$PERFORM 1 FROM public.vehicles WHERE id = r.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;  -- GB-15 r3: NO KEY UPDATE still serializes writers but no longer blocks FK KEY SHARE checks$gbq$);
  EXECUTE d;
END $gb15$;
