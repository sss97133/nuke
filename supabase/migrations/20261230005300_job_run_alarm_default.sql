-- job_run_alarm_default_v1: a scheduled job that keeps failing raises an alarm without anyone registering it first.
--
-- WHY. job_run_streak_rules (20261125090700) names the jobs whose failed runs become an alarm. On 2026-12-30 00:28Z it named
-- 2 of the 261 active jobs. Four others had failed every recent run and nothing reported them: watch-vehicle-evidence (191 runs
-- in a row, every run the digest still held), library-intake-watch (8 daily runs), field-evidence-source-type-assay (86 hourly
-- runs, since the day a new source landed without its map row) and cron-notice-risk-watch (12 hourly runs).
--
-- WHAT.
--   job_run_streak_rules   the row '*' is the rule for every active job without a row of its own: 2 failed runs in a row,
--                          reported once the job has been failing for 2 hours. A job's own row still wins.
--   job_health_runs_fold   after the named rules, every 29 minutes or more (job_health_fold_clock 'runs'), reads
--                          cron_run_digest, which refresh-job-health fills at :28 and :58, and opens, extends or closes the
--                          'runs' episode of every other job. An episode starts at the first failed run of the streak, not at
--                          the moment this fold noticed. It closes on a run that succeeded. If the job was paused or removed
--                          instead, it closes with last_reading.reason 'job_inactive' or 'job_missing', so a job that was
--                          switched off never reads as repaired. No finished run left in the digest leaves it open.
--   job_health_alarms_due  a 'runs' episode uses its job's rule, else '*'.
--
-- COST. Two scans of cron_run_digest (3,771 pages, 394,000 rows on 2026-12-30), about 0.3 s, 48 times a day.
--
-- REVERT. DELETE FROM public.job_run_streak_rules WHERE jobname = '*'. Without that row both functions behave as before.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis)
VALUES ('*', 2, interval '2 hours',
  'Every active job without a rule of its own. On 2026-12-30 four jobs outside the two named rules had failed 191, 8, 86 and 12 runs in a row with no alarm.')
ON CONFLICT (jobname) DO NOTHING;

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
    SELECT array_agg(status ORDER BY runid DESC) INTO v_last
      FROM (SELECT d.runid, d.status FROM cron.job_run_details d
             WHERE d.jobid = v_jobid AND d.status IN ('succeeded', 'failed')
             ORDER BY d.runid DESC LIMIT r.failed_in_row) x;
    v_in_row := coalesce((SELECT min(i) - 1 FROM unnest(v_last) WITH ORDINALITY u(st, i) WHERE st <> 'failed'),
                         cardinality(coalesce(v_last, '{}')));
    v_reading := jsonb_build_object('status', CASE WHEN v_in_row >= r.failed_in_row THEN 'failed' ELSE 'passed' END,
                                    'failed_in_row', v_in_row, 'threshold', r.failed_in_row, 'checked_at', v_at);
    PERFORM public.job_health_failure_step(r.jobname, 'runs', v_in_row >= r.failed_in_row, v_at, v_reading);
    v_out := v_out || (v_reading || jsonb_build_object('jobname', r.jobname));
  END LOOP;

  -- Every other job, by the '*' rule, from the digest.
  SELECT * INTO v_any FROM public.job_run_streak_rules WHERE jobname = '*';
  IF NOT FOUND OR EXISTS (SELECT 1 FROM public.job_health_fold_clock
                           WHERE fold = 'runs' AND checked_at > v_at - interval '29 minutes') THEN
    RETURN jsonb_build_object('checked_at', v_at, 'rules', v_out);
  END IF;
  FOR r IN
    WITH ends AS (
      SELECT g.jobid, max(g.runid) FILTER (WHERE g.status = 'succeeded') AS ok,
             max(g.runid) FILTER (WHERE g.status = 'failed') AS bad
        FROM public.cron_run_digest g
       GROUP BY g.jobid
    ), streak AS (
      SELECT g.jobid, count(*)::integer AS n, min(g.start_time) AS since
        FROM public.cron_run_digest g
        JOIN ends e ON e.jobid = g.jobid
       WHERE g.status = 'failed' AND e.bad > coalesce(e.ok, 0) AND g.runid > coalesce(e.ok, 0)
       GROUP BY g.jobid
    ), job AS (
      SELECT j.jobname, j.active, coalesce(s.n, 0) AS n, s.since, e.ok IS NOT NULL AS has_ok
        FROM cron.job j
        LEFT JOIN ends e ON e.jobid = j.jobid
        LEFT JOIN streak s ON s.jobid = j.jobid
       WHERE j.jobname IS NOT NULL
    ), open_run AS (
      SELECT f.jobname FROM public.job_health_failures f WHERE f.check_key = 'runs' AND f.cleared_at IS NULL
    )
    SELECT coalesce(o.jobname, j.jobname) AS jobname, j.active, coalesce(j.n, 0) AS n, j.since, coalesce(j.has_ok, false) AS has_ok
      FROM job j
      FULL JOIN open_run o ON o.jobname = j.jobname
     WHERE (o.jobname IS NOT NULL OR (j.active AND j.n >= v_any.failed_in_row))
       AND NOT EXISTS (SELECT 1 FROM public.job_run_streak_rules x WHERE x.jobname = coalesce(o.jobname, j.jobname))
     ORDER BY 1
  LOOP
    v_reading := jsonb_build_object('status', 'failed', 'failed_in_row', r.n, 'threshold', v_any.failed_in_row,
                                    'window_from', r.since, 'checked_at', v_at);
    IF r.active IS NOT TRUE THEN
      v_reading := v_reading || jsonb_build_object('reason', CASE WHEN r.active IS NULL THEN 'job_missing' ELSE 'job_inactive' END);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', false, v_at, v_reading);
    ELSIF r.n >= v_any.failed_in_row THEN
      -- Opened at the first failed run of the streak, then extended to now.
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, r.since, v_reading);
      PERFORM public.job_health_failure_step(r.jobname, 'runs', true, v_at, v_reading);
    ELSIF r.has_ok THEN
      v_reading := v_reading || jsonb_build_object('status', 'passed');
      PERFORM public.job_health_failure_step(r.jobname, 'runs', false, v_at, v_reading);
    ELSE
      CONTINUE;
    END IF;
    v_swept := v_swept || (v_reading || jsonb_build_object('jobname', r.jobname));
  END LOOP;
  INSERT INTO public.job_health_fold_clock (fold, checked_at) VALUES ('runs', v_at)
  ON CONFLICT (fold) DO UPDATE SET checked_at = EXCLUDED.checked_at;
  RETURN jsonb_build_object('checked_at', v_at, 'rules', v_out, 'default', v_swept);
END
$function$;
COMMENT ON FUNCTION public.job_health_runs_fold() IS
  'Opens, extends and closes the ''runs'' episodes in job_health_failures: the jobs named in job_run_streak_rules on every call, every other job by the ''*'' rule from cron_run_digest at most every 29 minutes. Run by cron job-health-runs-fold every 5 minutes. Only a run that succeeded closes an episode as passed. Migration 20261230005300.';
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
    LEFT JOIN public.job_run_streak_rules s ON s.jobname = f.jobname
    LEFT JOIN public.job_run_streak_rules d ON d.jobname = '*'
   CROSS JOIN LATERAL (
     SELECT CASE WHEN f.check_key = 'runs' THEN coalesce(s.alarm_after, d.alarm_after) ELSE a.alarm_after END AS alarm_after,
            CASE WHEN f.check_key = 'runs' THEN ARRAY['failed_in_row', 'threshold']
                 ELSE coalesce(a.report_keys, '{}') END AS report_keys) w
   WHERE f.cleared_at IS NULL
     AND w.alarm_after IS NOT NULL
     AND f.first_failed_at <= now() - w.alarm_after
   ORDER BY f.first_failed_at
$function$;
REVOKE ALL ON FUNCTION public.job_health_alarms_due() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.job_health_alarms_due() TO service_role;
