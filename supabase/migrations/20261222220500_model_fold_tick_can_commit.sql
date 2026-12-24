-- model_fold_tick() commits between stages. PostgreSQL refuses COMMIT inside a procedure that carries a SET clause
-- ("invalid transaction termination"), so a plan_cache_mode setting put on it at 2026-12-22 19:33:36Z
-- (optimize_hot_cron_drains_plan_cache_w11, applied outside this repository) stopped every tick from 19:34Z.
-- Drop the clause, then refuse to finish while any procedure that a cron job calls both commits and carries one.
SET lock_timeout = '3s';
SET statement_timeout = '15s';

ALTER PROCEDURE public.model_fold_tick() RESET ALL;

DO $check$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_bad
    FROM pg_proc p
   WHERE p.prokind = 'p' AND p.proconfig IS NOT NULL AND p.prosrc ~* '\mcommit\M'
     AND EXISTS (SELECT 1 FROM cron.job j WHERE j.active AND j.command ILIKE '%' || p.proname || '%');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'procedures that commit cannot carry a SET clause: %', v_bad;
  END IF;
END
$check$;

COMMENT ON PROCEDURE public.model_fold_tick() IS
  'Folds queued vehicles into the model, one committed stage at a time. Never add a SET clause (ALTER PROCEDURE ... SET): PostgreSQL then refuses its COMMITs. Set session values inside the body with set_config.';
