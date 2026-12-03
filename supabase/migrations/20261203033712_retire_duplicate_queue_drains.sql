-- Retire the last two per-minute duplicate drains of the metric and completion queues (20261203033712).
-- drain-vehicle-derived-queues is the survivor. Two cron.job rows paused; no function changes; nothing dropped.
--
-- WHY. Each queue has two drainers. drain-vehicle-derived-queues (*/2, 30 s budget) drains metric, stats and completion
-- in one run (drain_vehicle_derived_queues: metric slice 500 rows, completion 1000 rows a run). drain-metric-a and
-- drain-completion-a (every minute) drain the same two queues through the *_chunked procedures. They were added
-- 2026-10-15 (20261015180000) with -b and -c siblings to empty a 20,049-row completion backlog and a 5,968-row metric
-- backlog; -b and -c are already inactive.
--
-- MEASURED 2026-12-03 02:30Z. vehicle_metric_recompute_queue 5-39 rows, vehicle_completion_recompute_queue 0,
-- vehicle_stats_recompute_queue 0. In 24 h: drain-metric-a failed 111 of 1,423 runs, drain-completion-a 61 of 1,423
-- (statement timeouts on vehicle_live_metrics / vehicles writes and lock timeouts "while locking tuple in relation
-- vehicles": the per-minute drains and the other vehicles writers queue on the same rows); drain-vehicle-derived-queues
-- failed 7 of 712.
--
-- WATCH. v_job_health reads assay_vehicle_metric_fold for drain-vehicle-derived-queues: queued rows past the 900 s grace
-- (overdue_queue_sampled) or vehicles whose fold mismatches their observations turn it failed, and job_health_failures
-- opens an episode. If a backlog returns, re-activate the -a jobs (REVERT) rather than raising budgets.
-- REVERT: select cron.alter_job(jobid, active := true) from cron.job where jobname in ('drain-metric-a','drain-completion-a');
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $$
DECLARE j record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'drain-vehicle-derived-queues' AND active
                   AND command LIKE '%drain_vehicle_derived_queues(%') THEN
    RAISE EXCEPTION 'survivor drain-vehicle-derived-queues is not active; keep the per-minute drains';
  END IF;
  FOR j IN SELECT jobid, jobname, command FROM cron.job WHERE jobname IN ('drain-metric-a', 'drain-completion-a') LOOP
    IF j.command NOT IN ('CALL public.drain_vehicle_metric_queue_chunked(8, 5);',
                         'CALL public.drain_vehicle_completion_queue_chunked(6, 10);') THEN
      RAISE EXCEPTION 'job % command drifted from the inspected one: %', j.jobname, j.command;
    END IF;
    PERFORM cron.alter_job(job_id := j.jobid, active := false);
  END LOOP;
END $$;
COMMIT;
