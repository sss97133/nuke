-- job_run_alarm_default_v1: a scheduled job that keeps failing, or that the governor stopped, raises an alarm without anyone
-- registering it first.
--
-- WHY. job_run_streak_rules (20261125090700) names the jobs whose failed runs become an alarm. On 2026-12-30 00:28Z it named
-- 2 of the 261 active jobs. Four others had failed every recent run and nothing reported them: watch-vehicle-evidence (191 runs
-- in a row, every run the digest still held), library-intake-watch (8 daily runs), field-evidence-source-type-assay (86 hourly
-- runs, since the day a new source landed without its map row) and cron-notice-risk-watch (12 hourly runs). Five more had been
-- paused by job_governor on 12-24 and 12-25, two of them watchers, and nothing reported that either.
--
-- WHAT.
--   job_run_streak_rules   the row '*' is the rule for every active job without a row of its own: 2 failed runs in a row, or one
--                          when no success is on record, reported once the job has been failing for 2 hours. A job's own row still
--                          wins. refresh-job-health, which every check here reads, gets its own.
--   job_health_runs_fold   reads runs as v_job_health does: cron_run_digest below job_health_live_from(), the run log from there,
--                          and the run log again for runs the digest still has as open. A named rule closes only on a success too.
--                          After the named rules, every 29 minutes or more (job_health_fold_clock 'runs'), in a block of its own so
--                          that an error or a timeout there does not undo the named rules:
--                          * every other job: opens, extends or closes its 'runs' episode. It starts at the first failed run of the
--                            streak and closes on a run that succeeded. No finished run on record leaves it open.
--                          * a job the governor paused is failing (reason 'paused_by_governor') until it is resumed. The governor's
--                            ledger decides: the registry has no row for some of them and says paused_by_human for others. One that a
--                            person or a migration paused or removed closes with reason 'job_inactive' or 'job_missing', so a job
--                            that was switched off never reads as repaired. The same closes its output-check episodes, not a flow's.
--                          * an output check that raises an error is a failed check (reason 'check_error').
--   job_health_alarms_due  a 'runs' episode uses its job's rule, else '*'; any other episode its row in job_health_alarm_rules, else
--                          '*' there (no such row yet, so nothing changes until one is added). Under '*' a check is also due when
--                          it failed for alarm_after within twice that time, however often it passed in between (reason
--                          'on_and_off'): qualify-retained-vin-references failed 335 of the 665 hours to 2026-12-30, never 24 in a
--                          row. It also reports the sweep itself when it has been silent for 2 hours: this reader runs from outside
--                          the database's scheduler.
--
-- COST. Read-only on production, 2026-12-30: a named rule 1 to 34 ms every 5 minutes, the sweep's query 1.2 s every 30 (394,000
-- digest rows). The job it replaces averaged 1.2 s every 5 minutes, walking the run log for an hourly job.
--
-- REVERT. DELETE FROM public.job_run_streak_rules WHERE jobname = '*'. Without that row nothing is swept and nothing new is due.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis) VALUES
  ('*', 2, interval '2 hours',
   'Every active job without a rule of its own. On 2026-12-30 four jobs outside the two named rules had failed 191, 8, 86 and 12 runs in a row with no alarm.'),
  ('refresh-job-health', 2, interval '1 hour',
   'Fills cron_run_digest and the output checks that every other alarm reads. A rule of its own also reports it when it is paused or gone.')
ON CONFLICT (jobname) DO NOTHING;

-- So that a sweep that never once succeeds is reported too.
INSERT INTO public.job_health_fold_clock (fold, checked_at) VALUES ('runs', now() - interval '29 minutes') ON CONFLICT (fold) DO NOTHING;

COMMENT ON TABLE public.job_run_streak_rules IS
  'When failed runs of a pg_cron job become an alarm (grain: jobname): failed_in_row finished runs in a row, reported after alarm_after. The row ''*'' covers every active job without a row of its own. Read by job_health_runs_fold() and job_health_alarms_due(). Writers: migrations only.';

CREATE OR REPLACE FUNCTION public.job_health_runs_fold()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  r record; v_jobid bigint; v_active boolean; v_last text[]; v_in_row int; v_reading jsonb; v_out jsonb := '[]'::jsonb;
  v_at timestamptz := clock_timestamp(); v_any public.job_run_streak_rules; v_swept jsonb := '[]'::jsonb;
  -- Finished runs come from the digest below this run and from the run log from it on, so a digest that stopped hides nothing.
  v_mark bigint := public.job_health_live_from();
BEGIN
  FOR r IN SELECT * FROM public.job_run_streak_rules WHERE jobname <> '*' ORDER BY jobname LOOP
    v_jobid := NULL; v_active := NULL;
    SELECT jobid, active INTO v_jobid, v_active FROM cron.job WHERE jobname = r.jobname;
    -- A ruled job that is gone or paused runs nothing, which a run streak would never see.
    IF v_jobid IS NULL OR v_active IS NOT TRUE THEN
      v_reading := jsonb_build_object('status', 'failed', 'reason', CASE WHEN v_jobid IS NULL THEN 'job_missing' ELSE 'job_inactive' END,
                                      'threshold', r.failed_in_row, 'checked_at', v_at);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
      v_out := v_out || (v_reading || jsonb_build_object('jobname', r.jobname));
      CONTINUE;
    END IF;
    -- A limit in each half lets both walk their runid index from the newest end.
    SELECT array_agg(status ORDER BY runid DESC) INTO v_last
      FROM (SELECT u.runid, u.status
              FROM ((SELECT g.runid, g.status FROM public.cron_run_digest g
                      WHERE g.runid < v_mark AND g.jobid = v_jobid AND g.status IN ('succeeded', 'failed')
                      ORDER BY g.runid DESC LIMIT r.failed_in_row)
                    UNION ALL
                    (SELECT d.runid, d.status FROM cron.job_run_details d
                      WHERE d.runid >= v_mark AND d.jobid = v_jobid AND d.status IN ('succeeded', 'failed')
                      ORDER BY d.runid DESC LIMIT r.failed_in_row)
                    UNION ALL
                    SELECT d.runid, d.status FROM public.cron_run_digest g JOIN cron.job_run_details d ON d.runid = g.runid
                     WHERE g.runid < v_mark AND g.status IS DISTINCT FROM 'succeeded' AND g.status IS DISTINCT FROM 'failed'
                       AND d.jobid = v_jobid AND d.status IN ('succeeded', 'failed')) u
             ORDER BY u.runid DESC LIMIT r.failed_in_row) x;
    v_in_row := coalesce((SELECT min(i) - 1 FROM unnest(v_last) WITH ORDINALITY u(st, i) WHERE st <> 'failed'),
                         cardinality(coalesce(v_last, '{}')));
    v_reading := jsonb_build_object('status', CASE WHEN v_in_row >= r.failed_in_row THEN 'failed'
                                                   WHEN 'succeeded' = ANY (v_last) THEN 'passed' ELSE 'unknown' END,
                                    'failed_in_row', v_in_row, 'threshold', r.failed_in_row, 'checked_at', v_at);
    -- Only a success closes: a job that was scheduled again has a new jobid and no runs yet.
    IF v_in_row >= r.failed_in_row OR 'succeeded' = ANY (v_last) THEN
      PERFORM public.job_health_failure_step(r.jobname, 'runs', v_in_row >= r.failed_in_row, v_at, v_reading);
    END IF;
    v_out := v_out || (v_reading || jsonb_build_object('jobname', r.jobname));
  END LOOP;

  -- Every other job, by the '*' rule. If this block fails or runs out of time, what the named rules found stays, and the clock is not
  -- set, so the sweep is reported as silent after 2 hours.
  BEGIN
  SELECT * INTO v_any FROM public.job_run_streak_rules WHERE jobname = '*';
  IF NOT FOUND OR EXISTS (SELECT 1 FROM public.job_health_fold_clock
                           WHERE fold = 'runs' AND checked_at > v_at - interval '29 minutes') THEN
    RETURN jsonb_build_object('checked_at', v_at, 'rules', v_out);
  END IF;
  FOR r IN
    WITH runs AS NOT MATERIALIZED (
      SELECT g.jobid, g.runid, g.status, coalesce(g.start_time, g.first_seen_at) AS began
        FROM public.cron_run_digest g WHERE g.runid < v_mark AND g.status IN ('succeeded', 'failed')
      UNION ALL
      SELECT d.jobid, d.runid, d.status, coalesce(d.start_time, d.end_time, v_at)
        FROM cron.job_run_details d WHERE d.runid >= v_mark AND d.status IN ('succeeded', 'failed')
      UNION ALL
      -- Still open in the digest, finished since: a digest that stopped does not hide how they ended.
      SELECT d.jobid, d.runid, d.status, coalesce(d.start_time, g.first_seen_at)
        FROM public.cron_run_digest g JOIN cron.job_run_details d ON d.runid = g.runid
       WHERE g.runid < v_mark AND g.status IS DISTINCT FROM 'succeeded' AND g.status IS DISTINCT FROM 'failed'
         AND d.status IN ('succeeded', 'failed')
    ), ends AS (
      SELECT u.jobid, max(u.runid) FILTER (WHERE u.status = 'succeeded') AS ok,
             max(u.runid) FILTER (WHERE u.status = 'failed') AS bad
        FROM runs u
       GROUP BY u.jobid
    ), streak AS (
      SELECT u.jobid, count(*)::integer AS n, min(u.began) AS since
        FROM runs u
        JOIN ends e ON e.jobid = u.jobid
       WHERE u.status = 'failed' AND e.bad > coalesce(e.ok, 0) AND u.runid > coalesce(e.ok, 0)
       GROUP BY u.jobid
    ), job AS (
      SELECT j.jobname, j.active, q.at AS stopped_at, coalesce(s.n, 0) AS n, s.since, e.ok
        FROM cron.job j
        LEFT JOIN LATERAL (SELECT l.action, l.at FROM public.job_governor_ledger l
                            WHERE NOT j.active AND l.jobname = j.jobname
                              AND l.action IN ('paused', 'resumed', 'paused_by_human', 'synced_external_pause')
                            ORDER BY l.id DESC LIMIT 1) q ON q.action = 'paused'
        LEFT JOIN ends e ON e.jobid = j.jobid
        LEFT JOIN streak s ON s.jobid = j.jobid
       WHERE j.jobname IS NOT NULL
    ), open_run AS (
      SELECT f.jobname, f.last_reading FROM public.job_health_failures f WHERE f.check_key = 'runs' AND f.cleared_at IS NULL
    ), seen AS (
      SELECT coalesce(o.jobname, j.jobname) AS jobname, j.active, j.stopped_at, coalesce(j.n, 0) AS n, j.since, j.ok, o.last_reading,
             o.jobname IS NOT NULL AS is_open,
             coalesce(j.n >= v_any.failed_in_row OR (j.n >= 1 AND j.ok IS NULL), false) AS failing
        FROM job j
        FULL JOIN open_run o ON o.jobname = j.jobname
    )
    SELECT * FROM seen s
     WHERE (s.is_open OR s.stopped_at IS NOT NULL OR (s.active AND s.failing))
       AND NOT EXISTS (SELECT 1 FROM public.job_run_streak_rules x WHERE x.jobname = s.jobname)
     ORDER BY 1
  LOOP
    v_reading := jsonb_build_object('status', 'failed', 'failed_in_row', r.n, 'threshold', v_any.failed_in_row,
                                    'window_from', r.since, 'after_run', r.ok, 'checked_at', v_at);
    IF r.stopped_at IS NOT NULL THEN
      -- Wanted work that is not being done, whether or not its runs failed first.
      v_reading := v_reading || jsonb_build_object('reason', 'paused_by_governor');
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, least(r.since, r.stopped_at), v_reading);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
    ELSIF r.active IS NOT TRUE THEN
      v_reading := v_reading || jsonb_build_object('reason', CASE WHEN r.active IS NULL THEN 'job_missing' ELSE 'job_inactive' END);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', false, v_at, v_reading);
    ELSIF r.failing THEN
      -- A success since the last sweep ended the open episode; this is another streak.
      IF r.ok IS NOT NULL AND r.last_reading ? 'after_run' AND r.last_reading ->> 'after_run' IS DISTINCT FROM r.ok::text THEN
        PERFORM public.job_health_failure_step(r.jobname, 'runs', false, r.since, r.last_reading);
      END IF;
      -- Opened at the first failed run of the streak, then extended to now.
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, r.since, v_reading);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
    ELSIF r.ok IS NOT NULL THEN
      v_reading := v_reading || jsonb_build_object('status', 'passed');
      PERFORM public.job_health_failure_step(r.jobname, 'runs', false, v_at, v_reading);
    ELSE
      CONTINUE;
    END IF;
    v_swept := v_swept || (v_reading || jsonb_build_object('jobname', r.jobname));
  END LOOP;

  -- An output check that raises keeps its last good reading, so the trigger on job_assay_readings never sees it fail. One that
  -- stored a reading at that attempt has said why itself.
  FOR r IN SELECT a.jobname, a.attempt_error, a.attempted_at, a.assayed_at FROM public.job_assay_readings a
            WHERE a.attempt_error IS NOT NULL AND a.attempted_at > v_at - interval '2 days'
              AND a.attempted_at > coalesce(a.assayed_at, '-infinity') ORDER BY a.jobname
  LOOP
    v_reading := jsonb_build_object('status', 'failed', 'reason', 'check_error', 'sqlstate', r.attempt_error, 'checked_at', r.attempted_at);
    PERFORM public.job_health_failure_step(r.jobname, 'assay', true, coalesce(r.assayed_at, r.attempted_at), v_reading);
    PERFORM public.job_health_failure_step(r.jobname, 'assay', true, r.attempted_at, v_reading);
  END LOOP;

  -- Nothing measures the output of a job that was switched off or removed, so nothing else would close these. A flow is measured
  -- without its job. A name the governor never had is not a pg_cron job (the readers on a Mac): its checks stay as they are.
  FOR r IN SELECT f.jobname, f.check_key, f.last_reading, j.jobid
             FROM public.job_health_failures f
             LEFT JOIN cron.job j ON j.jobname = f.jobname
             LEFT JOIN LATERAL (SELECT l.action FROM public.job_governor_ledger l WHERE l.jobname = f.jobname
                                   AND l.action IN ('paused', 'resumed', 'paused_by_human', 'synced_external_pause')
                                 ORDER BY l.id DESC LIMIT 1) q ON true
            WHERE f.cleared_at IS NULL AND f.check_key <> 'runs' AND f.check_key NOT LIKE 'flow:%'
              AND CASE WHEN j.jobid IS NULL THEN EXISTS (SELECT 1 FROM public.job_governor_ledger l WHERE l.jobname = f.jobname)
                       ELSE NOT j.active AND q.action IS DISTINCT FROM 'paused' END
            ORDER BY f.jobname, f.check_key
  LOOP
    v_reading := coalesce(r.last_reading, '{}'::jsonb)
                 || jsonb_build_object('reason', CASE WHEN r.jobid IS NULL THEN 'job_missing' ELSE 'job_inactive' END);
    PERFORM public.job_health_failure_step(r.jobname, r.check_key, true, v_at, v_reading);
    PERFORM public.job_health_failure_step(r.jobname, r.check_key, false, v_at, v_reading);
  END LOOP;

  INSERT INTO public.job_health_fold_clock (fold, checked_at) VALUES ('runs', v_at)
  ON CONFLICT (fold) DO UPDATE SET checked_at = EXCLUDED.checked_at;
  EXCEPTION WHEN query_canceled OR OTHERS THEN
    RETURN jsonb_build_object('checked_at', v_at, 'rules', v_out, 'sweep_error', SQLSTATE);
  END;
  RETURN jsonb_build_object('checked_at', v_at, 'rules', v_out, 'default', v_swept);
END
$function$;
COMMENT ON FUNCTION public.job_health_runs_fold() IS
  'Opens, extends and closes the ''runs'' episodes in job_health_failures: the jobs named in job_run_streak_rules on every call, every other job by the ''*'' rule at most every 29 minutes, jobs the governor paused included. Run by cron job-health-runs-fold every 5 minutes. Only a run that succeeded closes an episode as passed. Migration 20261230005300.';
REVOKE ALL ON FUNCTION public.job_health_runs_fold() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.job_health_alarms_due()
RETURNS TABLE(jobname text, check_key text, first_failed_at timestamptz, last_seen_at timestamptz, failing_for interval,
              alarm_after interval, numbers jsonb)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
  SELECT f.jobname, f.check_key, f.first_failed_at, f.last_seen_at, now() - f.first_failed_at, w.alarm_after,
         (SELECT coalesce(jsonb_object_agg(k.key, k.value), '{}'::jsonb)
            FROM jsonb_each(coalesce(f.last_reading, '{}'::jsonb)) k
           WHERE (k.key = ANY (w.report_keys) AND jsonb_typeof(k.value) IN ('number', 'boolean'))
              OR k.key IN ('status', 'reason', 'source', 'outcome', 'checked_at', 'as_of_at', 'window_from', 'window_to'))
    FROM public.job_health_failures f
    LEFT JOIN public.job_health_alarm_rules a ON a.jobname = f.jobname
    LEFT JOIN public.job_health_alarm_rules b ON b.jobname = '*'
    LEFT JOIN public.job_run_streak_rules s ON s.jobname = f.jobname
    LEFT JOIN public.job_run_streak_rules d ON d.jobname = '*'
   CROSS JOIN LATERAL (
     SELECT CASE WHEN f.check_key = 'runs' THEN coalesce(s.alarm_after, d.alarm_after)
                 ELSE coalesce(a.alarm_after, b.alarm_after) END AS alarm_after,
            CASE WHEN f.check_key = 'runs' THEN ARRAY['failed_in_row', 'threshold']
                 ELSE coalesce(a.report_keys, b.report_keys, '{}') END AS report_keys) w
   WHERE f.cleared_at IS NULL
     AND w.alarm_after IS NOT NULL
     AND f.first_failed_at <= now() - w.alarm_after
  UNION ALL
  -- A check under the '*' rule that fails on and off: alarm_after of failing within twice that time, in more than one episode, the last
  -- of them ended less than half of alarm_after ago. Dated from the last time it went alarm_after without failing.
  SELECT o.jobname, 'assay', o.since, o.seen, now() - o.since, b.alarm_after,
         jsonb_build_object('status', 'failed', 'reason', 'on_and_off', 'times', o.times, 'checked_at', o.seen,
                            'failed_hours', round(extract(epoch FROM o.failed) / 3600, 1))
    FROM public.job_health_alarm_rules b
   CROSS JOIN LATERAL (
     SELECT e.jobname, max(e.last_seen_at) AS seen, max(e.ended) AS ended, count(*) FILTER (WHERE e.ended > now() - 2 * b.alarm_after) AS times,
            max(e.first_failed_at) FILTER (WHERE e.quiet IS NULL OR e.quiet >= b.alarm_after) AS since,
            sum(greatest(e.ended - greatest(e.first_failed_at, now() - 2 * b.alarm_after), interval '0')) AS failed,
            bool_or(e.cleared_at IS NULL AND e.first_failed_at <= now() - b.alarm_after) AS due_above
       FROM (SELECT f.*, coalesce(f.cleared_at, now()) AS ended,
                    f.first_failed_at - lag(f.cleared_at) OVER (PARTITION BY f.jobname ORDER BY f.first_failed_at) AS quiet
               FROM public.job_health_failures f WHERE f.check_key = 'assay') e
      GROUP BY e.jobname) o
   WHERE b.jobname = '*' AND o.times > 1 AND o.failed >= b.alarm_after AND o.ended > now() - b.alarm_after / 2 AND NOT o.due_above
     AND NOT EXISTS (SELECT 1 FROM public.job_health_alarm_rules a WHERE a.jobname = o.jobname)
     AND NOT EXISTS (SELECT 1 FROM cron.job j WHERE j.jobname = o.jobname AND NOT j.active)
  UNION ALL
  -- Nobody inside reports a sweep that has stopped: not the sweep, and not a scheduler that is down.
  SELECT 'job-health-runs-fold', 'runs', c.checked_at, c.checked_at, now() - c.checked_at, d.alarm_after,
         jsonb_build_object('status', 'failed', 'reason', 'sweep_silent', 'checked_at', c.checked_at)
    FROM public.job_health_fold_clock c
    JOIN public.job_run_streak_rules d ON d.jobname = '*'
   WHERE c.fold = 'runs' AND c.checked_at <= now() - d.alarm_after
     AND NOT EXISTS (SELECT 1 FROM public.job_health_failures f
                      WHERE f.jobname = 'job-health-runs-fold' AND f.check_key = 'runs' AND f.cleared_at IS NULL)
   ORDER BY 3
$function$;
REVOKE ALL ON FUNCTION public.job_health_alarms_due() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.job_health_alarms_due() TO service_role;
