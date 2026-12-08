-- Rollback for 20261208220600_retained_projection_fp_version_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
-- r3_773_tick UNDO: inverse replace restores the exact previous body (md5 0aa4e1204f0c03d279c6da08e91c5cf5)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_grade_tick()'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_grade_tick()'::regprocedure;
  IF md5(src) = '0aa4e1204f0c03d279c6da08e91c5cf5' THEN RAISE NOTICE 'r3_773_tick_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '1b5b6b66f55025e904c774fe08055695' THEN RAISE EXCEPTION 'r3_773_tick_undo: live body md5 % is not the expected 1b5b6b66f55025e904c774fe08055695', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$ORDER BY d.projection_id LIMIT chunk * 4) x;   -- GB-15 r3: 200-row sweep batches (a cold 500-row fingerprint batch ran 1.2 s+ and hit the 10 s limit under IO stalls)$gbq$, ''))) / length($gbq$ORDER BY d.projection_id LIMIT chunk * 4) x;   -- GB-15 r3: 200-row sweep batches (a cold 500-row fingerprint batch ran 1.2 s+ and hit the 10 s limit under IO stalls)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$ORDER BY d.projection_id LIMIT chunk * 4) x;   -- GB-15 r3: 200-row sweep batches (a cold 500-row fingerprint batch ran 1.2 s+ and hit the 10 s limit under IO stalls)$gbq$, $gbq$ORDER BY d.projection_id LIMIT chunk * 10) x;$gbq$);
  n := (length(d) - length(replace(d, $gbq$LEFT JOIN public.retained_projection_input_fps_v(batch) f ON f.projection_id = d.projection_id   -- GB-15 r3: v1 verdicts compare as v1 (no mass regrade)$gbq$, ''))) / length($gbq$LEFT JOIN public.retained_projection_input_fps_v(batch) f ON f.projection_id = d.projection_id   -- GB-15 r3: v1 verdicts compare as v1 (no mass regrade)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_tick_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$LEFT JOIN public.retained_projection_input_fps_v(batch) f ON f.projection_id = d.projection_id   -- GB-15 r3: v1 verdicts compare as v1 (no mass regrade)$gbq$, $gbq$LEFT JOIN public.retained_projection_input_fps(batch) f ON f.projection_id = d.projection_id$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '0aa4e1204f0c03d279c6da08e91c5cf5' FROM pg_proc WHERE oid = 'public.retained_projection_grade_tick()'::regprocedure;
-- r3_773_verdicts_for UNDO: inverse replace restores the exact previous body (md5 e0022621625f69cc8c00a5fbe39d5491)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_verdicts_for(uuid[])'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_verdicts_for(uuid[])'::regprocedure;
  IF md5(src) = 'e0022621625f69cc8c00a5fbe39d5491' THEN RAISE NOTICE 'r3_773_verdicts_for_undo: already applied'; RETURN; END IF;
  IF md5(src) <> 'a26104c4d0aba0bc6da792dab10bec38' THEN RAISE EXCEPTION 'r3_773_verdicts_for_undo: live body md5 % is not the expected a26104c4d0aba0bc6da792dab10bec38', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$FROM public.retained_projection_input_fps_v(ARRAY(   -- GB-15 r3: like-for-like fingerprint version$gbq$, ''))) / length($gbq$FROM public.retained_projection_input_fps_v(ARRAY(   -- GB-15 r3: like-for-like fingerprint version$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_verdicts_for_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$FROM public.retained_projection_input_fps_v(ARRAY(   -- GB-15 r3: like-for-like fingerprint version$gbq$, $gbq$FROM public.retained_projection_input_fps(ARRAY($gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = 'e0022621625f69cc8c00a5fbe39d5491' FROM pg_proc WHERE oid = 'public.retained_projection_verdicts_for(uuid[])'::regprocedure;
-- r3_773_grade_ids UNDO: inverse replace restores the exact previous body (md5 4909eff97dffd7b569d94330e3d79115)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.retained_projection_grade_ids(uuid[],text)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.retained_projection_grade_ids(uuid[],text)'::regprocedure;
  IF md5(src) = '4909eff97dffd7b569d94330e3d79115' THEN RAISE NOTICE 'r3_773_grade_ids_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '5d1a958552e8f1d8282a93b756b242e2' THEN RAISE EXCEPTION 'r3_773_grade_ids_undo: live body md5 % is not the expected 5d1a958552e8f1d8282a93b756b242e2', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$graded_at = EXCLUDED.graded_at, fp_version = EXCLUDED.fp_version;$gbq$, ''))) / length($gbq$graded_at = EXCLUDED.graded_at, fp_version = EXCLUDED.fp_version;$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$graded_at = EXCLUDED.graded_at, fp_version = EXCLUDED.fp_version;$gbq$, $gbq$graded_at = EXCLUDED.graded_at;$gbq$);
  n := (length(d) - length(replace(d, $gbq$FROM public.retained_projection_input_fps_v(p_ids, true) f   -- GB-15 r3: grading writes the v2 fingerprint$gbq$, ''))) / length($gbq$FROM public.retained_projection_input_fps_v(p_ids, true) f   -- GB-15 r3: grading writes the v2 fingerprint$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$FROM public.retained_projection_input_fps_v(p_ids, true) f   -- GB-15 r3: grading writes the v2 fingerprint$gbq$, $gbq$FROM public.retained_projection_input_fps(p_ids) f$gbq$);
  n := (length(d) - length(replace(d, $gbq$p_key, f.input_fp, statement_timestamp(), f.fp_version$gbq$, ''))) / length($gbq$p_key, f.input_fp, statement_timestamp(), f.fp_version$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$p_key, f.input_fp, statement_timestamp(), f.fp_version$gbq$, $gbq$p_key, f.input_fp, statement_timestamp()$gbq$);
  n := (length(d) - length(replace(d, $gbq$(projection_id, admitted, body_key, input_fp, graded_at, fp_version)$gbq$, ''))) / length($gbq$(projection_id, admitted, body_key, input_fp, graded_at, fp_version)$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_773_grade_ids_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$(projection_id, admitted, body_key, input_fp, graded_at, fp_version)$gbq$, $gbq$(projection_id, admitted, body_key, input_fp, graded_at)$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '4909eff97dffd7b569d94330e3d79115' FROM pg_proc WHERE oid = 'public.retained_projection_grade_ids(uuid[],text)'::regprocedure;
-- (schema undo: DROP FUNCTION public.retained_projection_input_fps_v(uuid[], boolean); the fp_version column is left — v2 rows then compare against v1 and are regraded by the sweep naturally)
