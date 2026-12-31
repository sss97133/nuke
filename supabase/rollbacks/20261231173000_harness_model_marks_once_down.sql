-- Undo of 20261231173000_harness_model_marks_once.sql: harness_model_signal as it was before it.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.harness_model_signal(p_vehicle_ids uuid[], p_reason text, p_immediate boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE cfg jsonb:=public.model_fold_config(); ids uuid[]; at_ timestamptz;
BEGIN
 SELECT array_agg(x ORDER BY x) INTO ids FROM (SELECT DISTINCT unnest(p_vehicle_ids) AS x) u
  WHERE x::text NOT LIKE '9cf5b7a4%' AND (public.harness_model_in_scope(x)
    OR EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=x));
 IF ids IS NULL THEN RETURN; END IF;
 INSERT INTO public.harness_model_state AS s(vehicle_id,source_epoch,source_changed_at)
  SELECT x,1,clock_timestamp() FROM unnest(ids) x
 ON CONFLICT(vehicle_id) DO UPDATE SET source_epoch=s.source_epoch+1,source_changed_at=clock_timestamp(),
  last_error_code=NULL,failure_count=0,retry_after=NULL;
 IF NOT coalesce((cfg->>'enabled')::boolean,false) OR NOT coalesce((cfg->>'signals_enabled')::boolean,false) THEN RETURN; END IF;
 at_:=clock_timestamp()-CASE WHEN p_immediate THEN make_interval(secs=>greatest(0,coalesce((cfg->>'settle_seconds')::int,0))) ELSE interval '0' END;
 -- Use the existing signal/work/tick machinery. No facet rows are locked by a harness source write.
 INSERT INTO public.model_fold_signal(vehicle_id,reason,priority,at)
 SELECT x,'harness:'||p_reason,2,at_ FROM unnest(ids) x
 WHERE public.harness_model_in_scope(x)
  AND NOT EXISTS (SELECT FROM public.model_fold_signal s WHERE s.vehicle_id=x);
END $function$;

COMMIT;
