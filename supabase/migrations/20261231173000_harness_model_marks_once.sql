-- One mark per step for the harness evaluator (20261231173000).
--
-- WHY   Every changed harness row calls harness_model_signal, and that writes the one state row of the car (harness_model_state) again, each time past all the versions the
--       same transaction left before. Entering a chat's 4,673 changes calls it some 9,700 times (counted on a copy): the first rehearsal on the live database
--       (2026-12-31 09:24Z) took 38.7 s of the 60 s one call has. On the copy, at the same load, the step takes about 16 s as it was and 10 s with one mark, and taking
--       it back about 20 s and 7 s.
-- SHAPE harness_model_signal marks a car once in a transaction. The transaction keeps the epoch of its mark in the setting nuke.harness_marked, which ends with it. The mark
--       stands while that epoch is the newest one and nothing was folded, has failed or was put off since; after that, or when the part that made it is rolled back, the next
--       change marks again. Readers outside see the change at commit, as before: one epoch later, in place of thousands.
-- RULES No row changes, the grants stay (same signature). A caller that asks for it at once (p_immediate) is served as before.
-- Contract: supabase/sql/test_harness_model_evaluation.sql. Undo: supabase/rollbacks/20261231173000_harness_model_marks_once_down.sql.

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'harness_model_signal' AND md5(p.prosrc) = '4868741fd43fa16034837d76a2f65bdc') THEN
    RAISE EXCEPTION 'harness_model_signal is not what this was written on: read it again first';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.harness_model_signal(p_vehicle_ids uuid[], p_reason text, p_immediate boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE cfg jsonb; ids uuid[]; at_ timestamptz; one_ uuid:=coalesce(p_vehicle_ids[1],p_vehicle_ids[2]);
BEGIN
 -- One mark is enough for one transaction. The mark this transaction has made stands while its epoch is the newest and nothing was folded, failed or put off since.
 IF NOT p_immediate AND one_=ALL(array_remove(p_vehicle_ids,NULL)) AND EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=one_
   AND current_setting('nuke.harness_marked',true)=st.vehicle_id||':'||st.source_epoch AND st.source_epoch IS DISTINCT FROM st.folded_epoch
   AND st.last_error_code IS NULL AND st.failure_count=0 AND st.retry_after IS NULL) THEN RETURN; END IF;
 cfg:=public.model_fold_config();
 SELECT array_agg(x ORDER BY x) INTO ids FROM (SELECT DISTINCT unnest(p_vehicle_ids) AS x) u
  WHERE x::text NOT LIKE '9cf5b7a4%' AND (public.harness_model_in_scope(x)
    OR EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=x));
 IF ids IS NULL THEN RETURN; END IF;
 INSERT INTO public.harness_model_state AS s(vehicle_id,source_epoch,source_changed_at)
  SELECT x,1,clock_timestamp() FROM unnest(ids) x
 ON CONFLICT(vehicle_id) DO UPDATE SET source_epoch=s.source_epoch+1,source_changed_at=clock_timestamp(),
  last_error_code=NULL,failure_count=0,retry_after=NULL;
 IF cardinality(ids)=1 THEN
  PERFORM set_config('nuke.harness_marked',(SELECT st.vehicle_id||':'||st.source_epoch FROM public.harness_model_state st WHERE st.vehicle_id=ids[1]),true);
 END IF;
 IF NOT coalesce((cfg->>'enabled')::boolean,false) OR NOT coalesce((cfg->>'signals_enabled')::boolean,false) THEN RETURN; END IF;
 at_:=clock_timestamp()-CASE WHEN p_immediate THEN make_interval(secs=>greatest(0,coalesce((cfg->>'settle_seconds')::int,0))) ELSE interval '0' END;
 -- Use the existing signal/work/tick machinery. No facet rows are locked by a harness source write.
 INSERT INTO public.model_fold_signal(vehicle_id,reason,priority,at)
 SELECT x,'harness:'||p_reason,2,at_ FROM unnest(ids) x
 WHERE public.harness_model_in_scope(x)
  AND NOT EXISTS (SELECT FROM public.model_fold_signal s WHERE s.vehicle_id=x);
END $function$;

COMMIT;
