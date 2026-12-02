-- The vehicle-only reader cannot establish the current auction episode for a
-- model-33 row. Temporarily withhold model 33 and use its existing model-32
-- fallback until an episode-aware model-33 reader is reviewed and deployed.
-- A fresh global heartbeat must not revive an old or future fallback row.
-- Prediction rows, schedules, the exact-episode reader and privileges stay put.
BEGIN;
SET LOCAL lock_timeout='2s';
SELECT set_config('statement_timeout', CASE WHEN current_setting('statement_timeout')::interval=interval '0'
  OR current_setting('statement_timeout')::interval>interval '10 seconds' THEN '10s'
  ELSE current_setting('statement_timeout') END, true);

DO $repair$
DECLARE
  reader oid := 'public.live_finish_estimates(uuid[])'::regprocedure;
  body text := pg_get_functiondef(reader);
  body_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=reader);
  old_check text := 'b.at33 IS NOT NULL AS ok33';
  new_check text := 'false AS ok33';
  old_fresh text := $old$coalesce(b.at32 > now() - interval '2 hours', false) AS ok32$old$;
  new_fresh text := $new$coalesce(b.at32 > now() - interval '2 hours' AND b.at32 <= now() + interval '1 minute', false) AS ok32$new$;
  old_rows text := $old$AND ((h.model_version = 33 AND f.ok33) OR (h.model_version = 32 AND f.ok32))$old$;
  new_rows text := $new$AND ((h.model_version = 33 AND f.ok33) OR (h.model_version = 32 AND f.ok32))
            AND h.predicted_at > now() - interval '2 hours' AND h.predicted_at <= now() + interval '1 minute'$new$;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=reader AND prosecdef AND provolatile='s'
       AND proconfig @> ARRAY['search_path=public, pg_temp']::text[])
     OR NOT has_function_privilege('anon',reader,'EXECUTE')
     OR NOT has_function_privilege('authenticated',reader,'EXECUTE')
     OR NOT has_function_privilege('service_role',reader,'EXECUTE') THEN
    RAISE EXCEPTION 'Legacy finish reader security or grants changed; review before containment';
  END IF;
  IF body_hash='a093aacb4fe6babdd5c8a8420816db71' THEN RETURN; END IF;
  IF body_hash IS DISTINCT FROM '1fa446ad00cff8e0c5e9d19b82c7f0f6'
     OR (length(body)-length(replace(body,old_check,'')))/length(old_check)<>1
     OR (length(body)-length(replace(body,old_fresh,'')))/length(old_fresh)<>1
     OR (length(body)-length(replace(body,old_rows,'')))/length(old_rows)<>1 THEN
    RAISE EXCEPTION 'Legacy finish reader changed; review before containment';
  END IF;
  EXECUTE replace(replace(replace(body,old_check,new_check),old_fresh,new_fresh),old_rows,new_rows);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=reader) IS DISTINCT FROM 'a093aacb4fe6babdd5c8a8420816db71' THEN
    RAISE EXCEPTION 'Unexpected legacy finish reader after containment';
  END IF;
END
$repair$;

COMMENT ON FUNCTION public.live_finish_estimates(uuid[]) IS
  'Vehicle-keyed live model-32 estimates for supported public auction lots when both the model-32 writer and the row are fresh. Model 33 is temporarily withheld because this vehicle-only interface cannot prove a current auction episode. Model-32 results here are vehicle-scoped; use the separate episode reader for exact-source estimates. Source predictions and writer metadata are not rewritten.';
COMMIT;
