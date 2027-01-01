-- The governor tries a job again that it paused for being slow.
--
-- A pause never ended by itself. Ten healthy jobs were switched off in the slow hours of 2026-12-24, 12-25 and 12-31 and stayed off until
-- someone looked, the one that reports failing jobs among them (20270101134917).
--
--   job_governor_retry()   resumes a job the governor paused when slowness is all its last pause names: runtime, db_share, or a failure
--                          rate made up of timeouts and other resource failures only. First after 1 day, then after 3; then it stays
--                          paused until a person sets its budget or resumes it, and the count starts again. At most two jobs a call.
--                          Not retried: a job without a registry row, one over its runs an hour, one whose runs raise an error, one
--                          re-enabled outside the governor, and whatever a person paused.
--   job job-governor-tick  calls it after the tick.
--
-- The budget stays as it is and the tick judges the new runs by it (evaluate_from, as job_governor_resume sets it), so a job that is
-- still too heavy is paused again after three runs. Nothing is paused by the governor when this lands. In observe mode it does nothing.
-- Undo: supabase/rollbacks/20270101145323_job_governor_tries_a_paused_job_again_down.sql. Contract: supabase/sql/test_job_governor_retry.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.job_governor_retry(p_limit integer DEFAULT 2)
RETURNS text[]
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE r record; v_out text[] := '{}'; v_reason text;
BEGIN
  IF NOT coalesce((SELECT s.enforce FROM public.job_governor_settings s WHERE s.id), false) THEN RETURN v_out; END IF;
  FOR r IN
    SELECT g.jobname, j.jobid, p.reason, t.tries
      FROM public.job_registry g
      JOIN cron.job j ON j.jobname = g.jobname AND NOT j.active
      CROSS JOIN LATERAL (SELECT l.* FROM public.job_governor_ledger l
                           WHERE l.jobname = g.jobname AND l.action = 'paused' ORDER BY l.id DESC LIMIT 1) p
      -- Tries since a person or a migration last set its budget or resumed it.
      CROSS JOIN LATERAL (SELECT count(*) AS tries FROM public.job_governor_ledger l
                           WHERE l.jobname = g.jobname AND l.action = 'resumed' AND l.actor = 'job_governor'
                             AND l.id > coalesce((SELECT max(b.id) FROM public.job_governor_ledger b
                                                   WHERE b.jobname = g.jobname
                                                     AND (b.action = 'budget_set' OR (b.action = 'resumed' AND b.actor <> 'job_governor'))), 0)) t
     WHERE g.status = 'paused_by_governor'
       AND p.breaches <@ ARRAY['runtime', 'db_share', 'failure_rate']
       AND (NOT 'failure_rate' = ANY (p.breaches) OR (p.evidence ->> 'failed_counted')::bigint = (p.evidence ->> 'failed_resource')::bigint)
       AND g.paused_at <= now() - CASE t.tries WHEN 0 THEN interval '1 day' WHEN 1 THEN interval '3 days' END
     ORDER BY g.paused_at, g.jobname
     LIMIT greatest(p_limit, 0)
       FOR UPDATE OF g SKIP LOCKED
  LOOP
    v_reason := format('try %s of 2 after %s', r.tries + 1, r.reason);
    PERFORM set_config('job_governor.actor', 'job_governor', true);
    PERFORM set_config('job_governor.via', 'resume', true);
    UPDATE public.job_registry
       SET status = 'active', paused_reason = NULL, paused_at = NULL, paused_by = NULL, evaluate_from = now()
     WHERE jobname = r.jobname;
    PERFORM set_config('job_governor.via', '', true);
    PERFORM cron.alter_job(job_id := r.jobid, active := true);
    INSERT INTO public.job_governor_ledger (jobname, jobid, action, actor, reason)
    VALUES (r.jobname, r.jobid, 'resumed', 'job_governor', v_reason);
    INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
    VALUES (r.jobid, r.jobname, 'active=true (job_governor_retry)', v_reason,
            format('SELECT public.job_governor_pause(%L, <actor>, <reason>);', r.jobname));
    v_out := v_out || r.jobname;
  END LOOP;
  RETURN v_out;
END
$fn$;
COMMENT ON FUNCTION public.job_governor_retry(integer) IS
  'Resumes jobs the governor paused for slowness only (runtime, db_share, or a failure rate of resource failures): after 1 day, then after 3, then not again until a person sets the budget or resumes the job. At most p_limit a call. Returns the names. Called by job-governor-tick.';
REVOKE ALL ON FUNCTION public.job_governor_retry(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.job_governor_retry(integer) TO service_role;

DO $job$
DECLARE j record; c_add CONSTANT text := ' COMMIT; SELECT public.job_governor_retry();';
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'job-governor-tick';
  IF NOT FOUND THEN RAISE EXCEPTION 'job-governor-tick is not scheduled'; END IF;
  IF position('job_governor_retry' IN j.command) > 0 THEN RETURN; END IF;
  IF j.command !~ 'SELECT public\.job_governor_tick\(\);$' THEN
    RAISE EXCEPTION 'job-governor-tick does not end as read on 2027-01-01; read it again before changing it' USING ERRCODE = '55000';
  END IF;
  PERFORM cron.alter_job(job_id := j.jobid, command := j.command || c_add);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (j.jobid, j.jobname, 'after the tick, job_governor_retry()', 'a job paused in a slow hour stayed off until someone looked',
          format('SELECT cron.alter_job(job_id := %s, command := %L);', j.jobid, j.command));
  UPDATE public.job_registry SET purpose = purpose || ' Then tries jobs again that it paused for slowness, after 1 day and after 3.'
   WHERE jobname = j.jobname AND purpose NOT LIKE '%tries jobs again%';
END $job$;
