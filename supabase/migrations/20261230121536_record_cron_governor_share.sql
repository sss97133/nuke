-- Record the governor observed live on 2026-12-30. Its body matches the previously
-- accepted live digest in scripts/ci/function-drift-accepted.tsv. The earlier
-- migration can pause a healthy job just because other work got cheaper.
-- Existing live definition: no function change. No tick, budget or scheduling call.
-- Rebuild and rollback exercised by supabase/sql/test_need_count_job.sql.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

DO $record$
DECLARE
  fn constant regprocedure := 'public.job_governor_tick()'::regprocedure;
  before_hash constant text := 'c3e54a7290d8a9f33855115559fdb7e4'; -- gitleaks:allow
  after_hash constant text := '201ccbd3c95ecfa3c326b3ffb790a36a'; -- gitleaks:allow
  provenance constant text := ' Rebuilt by 20261230121536 with the deployed 86,400,000 ms minimum denominator for the 24-hour share.';
  prior text := obj_description(fn, 'pg_proc');
  def text := pg_get_functiondef(fn);
BEGIN
  IF md5(def) = after_hash THEN RETURN; END IF;
  IF md5(def) IS DISTINCT FROM before_hash THEN
    RAISE EXCEPTION 'Review changed job_governor_tick() before applying';
  END IF;
  -- A fresh replay of the December 16 definition only. CREATE OR REPLACE
  -- retains the existing owner and grants. Do not run the function here.
  EXECUTE $deployed$
CREATE OR REPLACE FUNCTION public.job_governor_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  s public.job_governor_settings;
  st public.job_governor_state;
  v_t0 constant timestamptz := clock_timestamp();
  v_now constant timestamptz := now();
  v_mode text;
  v_max bigint; v_hi bigint; v_lagging boolean;
  v_open bigint[]; v_folded bigint := 0; v_trimmed bigint := 0;
  v_total24 numeric; v_share_denom numeric;
  r record;
  v_breach text[]; v_failed bigint; v_ev jsonb; v_reason text;
  v_flagged int := 0; v_paused int := 0; v_logged int := 0; v_synced int := 0;
  v_out jsonb;
BEGIN
  SELECT * INTO s FROM public.job_governor_settings WHERE id;
  SELECT * INTO st FROM public.job_governor_state WHERE id FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('skipped', 'state row is held by another tick');
  END IF;
  v_mode := CASE WHEN s.enforce THEN 'enforce' ELSE 'observe' END;

  -- Fold: runs above the watermark (capped) plus the runs seen open last tick, by runid only.
  SELECT max(d.runid) INTO v_max FROM cron.job_run_details d;
  v_max := coalesce(v_max, st.last_runid);
  v_hi := greatest(st.last_runid, least(v_max, st.last_runid + s.max_ingest_runs));
  v_lagging := v_hi < v_max;

  WITH fresh AS MATERIALIZED (
    SELECT d.runid, d.jobid, d.status, d.start_time, d.end_time, d.return_message
      FROM cron.job_run_details d
     WHERE d.runid > st.last_runid AND d.runid <= v_hi AND d.jobid IS NOT NULL
    UNION ALL
    SELECT d.runid, d.jobid, d.status, d.start_time, d.end_time, d.return_message
      FROM cron.job_run_details d
     WHERE d.runid = ANY (st.open_runids) AND d.runid <= st.last_runid
  ), done AS MATERIALIZED (
    SELECT f.jobid, date_trunc('hour', f.start_time) AS hour, f.runid,
           greatest(0, round(1000 * extract(epoch FROM f.end_time - f.start_time)))::bigint AS ms,
           public.job_governor_failure_kind(f.status, f.return_message) AS fail_kind
      FROM fresh f
     WHERE f.status IN ('succeeded', 'failed') AND f.start_time IS NOT NULL AND f.end_time IS NOT NULL
  ), ins AS (
    INSERT INTO public.job_run_hourly AS h
      (jobid, hour, jobname, finished, failed, failed_resource, failed_infra, over_runtime, total_ms, max_ms, min_runid)
    SELECT d.jobid, d.hour, j.jobname, count(*),
           count(*) FILTER (WHERE d.fail_kind IN ('raised', 'resource')),
           count(*) FILTER (WHERE d.fail_kind = 'resource'),
           count(*) FILTER (WHERE d.fail_kind = 'infra'),
           count(*) FILTER (WHERE d.ms > g.max_runtime_ms),
           sum(d.ms), max(d.ms), min(d.runid)
      FROM done d
      LEFT JOIN cron.job j ON j.jobid = d.jobid
      LEFT JOIN public.job_registry g ON g.jobname = j.jobname
     GROUP BY d.jobid, d.hour, j.jobname
    ON CONFLICT (jobid, hour) DO UPDATE SET
      jobname = coalesce(EXCLUDED.jobname, h.jobname),
      finished = h.finished + EXCLUDED.finished,
      failed = h.failed + EXCLUDED.failed,
      failed_resource = h.failed_resource + EXCLUDED.failed_resource,
      failed_infra = h.failed_infra + EXCLUDED.failed_infra,
      over_runtime = h.over_runtime + EXCLUDED.over_runtime,
      total_ms = h.total_ms + EXCLUDED.total_ms,
      max_ms = greatest(h.max_ms, EXCLUDED.max_ms),
      min_runid = least(h.min_runid, EXCLUDED.min_runid)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM done),
         (SELECT coalesce(array_agg(f.runid ORDER BY f.runid), '{}') FROM fresh f
           WHERE f.status IS DISTINCT FROM 'succeeded' AND f.status IS DISTINCT FROM 'failed'
             AND (f.start_time IS NULL OR f.start_time > v_now - interval '1 day')),
         (SELECT count(*) FROM ins)
    INTO v_folded, v_open, v_trimmed;  -- v_trimmed reused below; ins is referenced so the fold is explicit

  DELETE FROM public.job_run_hourly h WHERE h.hour < v_now - interval '8 days';
  GET DIAGNOSTICS v_trimmed = ROW_COUNT;

  UPDATE public.job_governor_state
     SET last_runid = v_hi, open_runids = v_open
   WHERE id;

  -- Evaluate only on a complete fold: a lagging fold under-counts the recent hours.
  IF NOT v_lagging THEN
    SELECT coalesce(sum(h.total_ms), 0) INTO v_total24 FROM public.job_run_hourly h WHERE h.hour >= v_now - interval '24 hours';
    -- Floor the db_share denominator at 1 core-day (86,400,000 ms = 24 DB-hours/day) so optimizing or pausing
    -- heavy jobs cannot shrink the denominator and trigger a cascading shutdown of healthy jobs.
    v_share_denom := greatest(v_total24, 86400000::numeric);
    FOR r IN
      SELECT j.jobid, j.jobname, j.active AS cron_active, (g.jobname IS NOT NULL) AS registered, g.status,
             g.failure_is_signal, g.max_runtime_ms, g.max_runs_per_hour, g.max_failure_rate, g.failure_window,
             g.min_runs_for_rate, g.max_daily_db_share, w.*
        FROM cron.job j
        LEFT JOIN public.job_registry g ON g.jobname = j.jobname
        LEFT JOIN LATERAL (
          SELECT coalesce(sum(h.finished) FILTER (WHERE h.hour >= v_now - coalesce(g.failure_window, interval '6 hours')), 0) AS finished,
                 coalesce(sum(h.failed) FILTER (WHERE h.hour >= v_now - coalesce(g.failure_window, interval '6 hours')), 0) AS failed,
                 coalesce(sum(h.failed_resource) FILTER (WHERE h.hour >= v_now - coalesce(g.failure_window, interval '6 hours')), 0) AS failed_resource,
                 coalesce(sum(h.over_runtime) FILTER (WHERE h.hour >= v_now - coalesce(g.failure_window, interval '6 hours')), 0) AS over_runtime,
                 coalesce(max(h.finished) FILTER (WHERE h.hour >= date_trunc('hour', v_now) - interval '1 hour'), 0) AS peak_hour_runs,
                 coalesce(sum(h.total_ms) FILTER (WHERE h.hour >= v_now - interval '24 hours'), 0) AS ms24
            FROM public.job_run_hourly h
           WHERE h.jobid = j.jobid
             AND h.hour >= v_now - greatest(coalesce(g.failure_window, interval '6 hours'), interval '24 hours')
             AND h.hour >= coalesce(date_trunc('hour', g.evaluate_from) + interval '1 hour', '-infinity'::timestamptz)
        ) w ON true
       WHERE j.jobname IS DISTINCT FROM 'job-governor-tick'
       ORDER BY j.jobid
    LOOP
      v_breach := '{}';
      IF NOT r.registered THEN
        IF r.cron_active THEN v_breach := ARRAY['unregistered']; END IF;
      ELSIF NOT r.cron_active THEN
        IF r.status = 'active' THEN
          UPDATE public.job_registry
             SET status = 'paused_by_human', paused_reason = 'cron.job.active was set false outside the governor',
                 paused_at = v_now, paused_by = 'cron.job (external change)'
           WHERE jobname = r.jobname;
          INSERT INTO public.job_governor_ledger (jobname, jobid, action, mode, actor, reason)
          VALUES (r.jobname, r.jobid, 'synced_external_pause', v_mode, 'job_governor', 'cron.job.active = false, registry said active');
          v_synced := v_synced + 1;
        END IF;
      ELSIF r.status <> 'active' THEN
        v_breach := ARRAY['resumed_outside_governor'];
      ELSE
        v_failed := CASE WHEN r.failure_is_signal THEN r.failed_resource ELSE r.failed END;
        IF r.peak_hour_runs > r.max_runs_per_hour THEN v_breach := array_append(v_breach, 'runs_per_hour'); END IF;
        IF r.finished >= r.min_runs_for_rate AND v_failed > r.max_failure_rate * r.finished THEN v_breach := array_append(v_breach, 'failure_rate'); END IF;
        IF r.finished >= r.min_runs_for_rate AND 2 * r.over_runtime > r.finished THEN v_breach := array_append(v_breach, 'runtime'); END IF;
        IF v_total24 > 0 AND r.ms24 >= s.share_floor_ms AND r.ms24 > r.max_daily_db_share * v_share_denom THEN
          v_breach := array_append(v_breach, 'db_share');
        END IF;
      END IF;
      CONTINUE WHEN cardinality(v_breach) = 0;

      v_flagged := v_flagged + 1;
      v_ev := jsonb_build_object('window', coalesce(r.failure_window, interval '6 hours'), 'finished', r.finished,
        'failed_counted', CASE WHEN r.failure_is_signal THEN r.failed_resource ELSE r.failed END,
        'failed', r.failed, 'failed_resource', r.failed_resource, 'over_runtime', r.over_runtime,
        'peak_hour_runs', r.peak_hour_runs, 'ms_24h', r.ms24,
        'share_24h', CASE WHEN v_share_denom > 0 THEN round(r.ms24 / v_share_denom, 4) END,
        'raw_share_24h', CASE WHEN v_total24 > 0 THEN round(r.ms24 / v_total24, 4) END,
        'total_ms_24h', v_total24,
        'share_denom_ms', v_share_denom,
        'budget', CASE WHEN r.registered THEN jsonb_build_object('max_runtime_ms', r.max_runtime_ms,
          'max_runs_per_hour', r.max_runs_per_hour, 'max_failure_rate', r.max_failure_rate,
          'min_runs_for_rate', r.min_runs_for_rate, 'max_daily_db_share', r.max_daily_db_share,
          'failure_is_signal', r.failure_is_signal) END);
      v_reason := 'budget breach: ' || array_to_string(v_breach, ', ');

      IF s.enforce THEN
        PERFORM cron.alter_job(job_id := r.jobid, active := false);
        IF r.registered AND r.status = 'active' THEN
          UPDATE public.job_registry
             SET status = 'paused_by_governor', paused_reason = v_reason, paused_at = v_now, paused_by = 'job_governor'
           WHERE jobname = r.jobname;
        END IF;
        INSERT INTO public.job_governor_ledger (jobname, jobid, action, mode, breaches, evidence, actor, reason)
        VALUES (r.jobname, r.jobid, 'paused', v_mode, v_breach, v_ev, 'job_governor', v_reason);
        INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
        VALUES (r.jobid, r.jobname, 'active=false (job governor)', v_reason,
                format('SELECT public.job_registry_set_budget(%L, ...); SELECT public.job_governor_resume(%L, <actor>, <reason>);', r.jobname, r.jobname));
        v_paused := v_paused + 1;
      ELSIF NOT EXISTS (
        SELECT 1 FROM public.job_governor_ledger l
         WHERE l.jobname = r.jobname AND l.action = 'would_pause' AND l.breaches = v_breach
           AND l.at > v_now - s.observe_repeat_after) THEN
        INSERT INTO public.job_governor_ledger (jobname, jobid, action, mode, breaches, evidence, actor, reason)
        VALUES (r.jobname, r.jobid, 'would_pause', v_mode, v_breach, v_ev, 'job_governor', v_reason);
        v_logged := v_logged + 1;
      END IF;
    END LOOP;
  END IF;

  v_out := jsonb_build_object('mode', v_mode, 'from_runid', st.last_runid, 'to_runid', v_hi, 'lagging', v_lagging,
    'folded', v_folded, 'open', cardinality(v_open), 'trimmed', v_trimmed, 'flagged', v_flagged,
    'would_pause_logged', v_logged, 'paused', v_paused, 'synced', v_synced,
    'ms', round(1000 * extract(epoch FROM clock_timestamp() - v_t0)));
  UPDATE public.job_governor_state
     SET last_tick_at = v_now, last_tick_ms = (v_out->>'ms')::int, last_result = v_out
   WHERE id;
  RETURN v_out;
END
$function$
$deployed$;
  EXECUTE format('COMMENT ON FUNCTION public.job_governor_tick() IS %L', coalesce(prior, '') || provenance);
  IF md5(pg_get_functiondef(fn)) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Unexpected job_governor_tick() definition';
  END IF;
END $record$;

-- Preserve independently written descriptions on apply and rollback.
DO $notes$
DECLARE
  r record;
  rel regclass;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('job_cost_daily', 'day', NULL::text, 'UTC date on which the runs started. job_cost_rollup reads that date from cron.job_run_details, using the previous UTC day by default.'),
    ('job_cost_daily', 'db_share', NULL::text, 'Fraction of recorded run milliseconds on this UTC start day attributable to the job, rounded to five decimals. Null when the summed duration is zero. The rolling pause rule uses a different window and a minimum denominator.'),
    ('job_cost_daily', 'failures', NULL::text, 'Failed runs classified as raised or resource failures. Includes intentional alarms even when the governor treats them as signals.'),
    ('job_cost_daily', 'infra_failures', NULL::text, 'Failed runs attributed to infrastructure by job_governor_failure_kind. They contribute to runs and elapsed time but are excluded from failures.'),
    ('job_cost_daily', 'jobid', NULL::text, 'Cron job ID on the original run details. Paired with day to identify the row replaced when the daily calculation runs again.'),
    ('job_cost_daily', 'jobname', NULL::text, 'Schedule name found by job ID when the day was calculated. It can be null after removal. A new calculation looks up the name again.'),
    ('job_cost_daily', 'max_ms', NULL::text, 'Longest elapsed time in milliseconds among the runs included for this job and UTC start date.'),
    ('job_cost_daily', 'p95_ms', NULL::text, 'Discrete 95th percentile of elapsed milliseconds for the included runs. This is an observed duration, including failures, and can differ from the runtime threshold.'),
    ('job_cost_daily', 'resource_failures', NULL::text, 'Subset of failures classified from the run message as resource problems, such as a statement timeout or an out-of-memory error.'),
    ('job_cost_daily', 'rolled_at', NULL::text, 'Server time job_cost_rollup last wrote this row. Recalculating the same day replaces this timestamp along with the counts.'),
    ('job_cost_daily', 'runs', NULL::text, 'Runs found in the bounded scan that started on this UTC day, had an end time and finished as succeeded or failed. Includes infrastructure failures.'),
    ('job_cost_daily', 'total_ms', NULL::text, 'Sum of elapsed milliseconds for the included runs, including failures. Durations are rounded individually and bounded below by zero. Overlapping runs each contribute.'),
    ('job_governor_settings', 'enforce', NULL::text, 'When true, a detected breach makes the governor disable the schedule. When false, it can record would_pause instead. The governor can reconcile externally disabled jobs in either mode.'),
    ('job_governor_settings', 'id', NULL::text, 'Only true is allowed. The tick reads this one settings row for all jobs. The settings trigger refuses deletion.'),
    ('job_governor_settings', 'max_ingest_runs', NULL::text, 'Maximum advance in the run ID range per tick. Gaps can reduce the number of new runs. The tick also revisits previously open runs outside this limit.'),
    ('job_governor_settings', 'observe_repeat_after', NULL::text, 'In observe mode, a recent would_pause for the same job name and matching breaches array suppresses another entry for this interval.'),
    ('job_governor_settings', 'reason', NULL::text, 'Explanation supplied with the settings. The trigger records it with mode_changed on insertion or a change to enforce. Other edits alone produce no mode entry.'),
    ('job_governor_settings', 'share_floor_ms', NULL::text, 'Minimum eligible job milliseconds over the last 24 hours for the database share rule to apply. Equality qualifies. The separate 86,400,000 ms minimum applies to the denominator.'),
    ('job_governor_settings', 'updated_at', NULL::text, 'Timestamp supplied with the settings. It defaults to the insertion transaction time. An editor must set it explicitly to record an edit.'),
    ('job_governor_settings', 'updated_by', NULL::text, 'Actor label supplied with the settings. The trigger copies it to the ledger on insertion and whenever enforce changes.'),
    ('job_governor_state', 'id', NULL::text, 'Only true is allowed. The tick locks this single row before processing runs and skips its turn if another tick holds the lock.'),
    ('job_governor_state', 'last_result', NULL::text, 'Latest recorded tick summary, including the run ID range and counts of runs and decisions. If lagging is true, the tick skipped budget evaluation even when flagged is zero.'),
    ('job_governor_state', 'last_runid', NULL::text, 'Upper run ID scanned so far. The next batch starts above it and revisits open_runids separately. Earlier runs can still be open.'),
    ('job_governor_state', 'last_tick_at', NULL::text, 'Transaction time recorded by the last tick that updated this row. A tick skipped because the row was locked leaves this timestamp unchanged.'),
    ('job_governor_state', 'last_tick_ms', NULL::text, 'Elapsed milliseconds measured inside the last recorded tick, up to preparation of its result. Individual job durations are recorded separately.'),
    ('job_governor_state', 'open_runids', NULL::text, 'Run IDs the tick will look up again because their status was neither succeeded nor failed. It retains runs started in the past day and those with no start time.'),
    ('job_registry', 'budget_basis', NULL::text, 'Explanation for the registered limits, which may cite measured runs or a default. The registry guard records it as the reason for registration and budget entries.'),
    ('job_registry', 'budget_set_at', NULL::text, 'Server clock time stamped at registration and each budget change or restatement. After a governor pause, resume requires a stamp later than paused_at.'),
    ('job_registry', 'budget_set_by', NULL::text, 'Actor label recorded at registration or the latest budget change or restatement. The registry guard can fall back to the database session user.'),
    ('job_registry', 'edge_function', NULL::text, 'Function name extracted from a /functions/v1/ path when the job was registered. Present for edge_http. This name alone cannot establish deployment or successful delivery.'),
    ('job_registry', 'failure_window', NULL::text, 'Lookback interval for failure and runtime checks. Only hourly groups starting within the window and eligible after a resume contribute.'),
    ('job_registry', 'invokes', NULL::text, 'Registration classifies a command containing a matching function URL as edge_http and otherwise uses sql. Check the current command for later changes or indirect calls.'),
    ('job_registry', 'jobname', NULL::text, 'Stable registry key used to match cron.job by name. The guard refuses renaming or deletion. A registry row can outlive its schedule.'),
    ('job_registry', 'max_daily_db_share', 'db_share breach: the job''s run time in the last 24 h is above this share of all cron run time and above job_governor_settings.share_floor_ms.', 'Maximum fraction of database time for this job. Once share_floor_ms is reached, job_governor_tick flags a strictly greater share. Divide eligible job milliseconds by the greater of 86,400,000 and all recorded cron milliseconds in hourly buckets starting within the last 24 hours. Check evaluate_from and the ledger inputs before resuming a job.'),
    ('job_registry', 'min_runs_for_rate', NULL::text, 'Minimum number of finished runs in the window before the governor evaluates failure rate and runtime. Frequency and daily share checks operate separately.'),
    ('job_registry', 'owner', NULL::text, 'Recorded responsibility for the job. The account running a cron command and the actor who set a budget can differ from this label.'),
    ('job_registry', 'paused_at', NULL::text, 'Time the registry recorded the current pause. If a schedule was already disabled, the actual stop may have been earlier. Resume clears this field.'),
    ('job_registry', 'paused_by', NULL::text, 'Actor label or origin recorded for the current pause. For an external stop it can identify the detection path without identifying who disabled the schedule. Resume clears it.'),
    ('job_registry', 'paused_reason', NULL::text, 'Explanation of the current pause, including any breach or observation that the schedule was already disabled. Resume clears this field.'),
    ('job_registry', 'purpose', NULL::text, 'Intended work of the job. See purpose_source for how this description was obtained and check the actual output before relying on it.'),
    ('job_registry', 'purpose_source', NULL::text, 'How the description was obtained. stated means supplied at registration, function_comment uses a database function comment, and derived_from_command uses the scheduled command.'),
    ('job_registry', 'registered_at', NULL::text, 'Server clock time the registry guard recorded this job name. The schedule can predate registration or be created later.'),
    ('job_registry', 'status', NULL::text, 'Registry state. paused_by_human also covers a schedule already off at registration or found disabled externally. Read cron.job.active and the latest result separately before relying on output.'),
    ('job_run_hourly', 'failed', NULL::text, 'Finished runs classified as raised or resource failures. For a job with failure_is_signal, the governor uses only failed_resource for its failure rate.'),
    ('job_run_hourly', 'failed_infra', NULL::text, 'Failures classified as infrastructure problems such as a server restart. They count toward finished but are excluded from failed.'),
    ('job_run_hourly', 'failed_resource', NULL::text, 'Subset of failed runs whose messages job_governor_failure_kind classified as resource failures, including statement and lock timeouts.'),
    ('job_run_hourly', 'finished', NULL::text, 'Runs marked succeeded or failed with both start and end times. This count includes infrastructure failures. A successful run alone cannot verify its output.'),
    ('job_run_hourly', 'hour', NULL::text, 'Run start time rounded down to the hour in the session time zone. A run that finishes later still counts in its start hour. The governor trims hours older than eight days.'),
    ('job_run_hourly', 'jobid', NULL::text, 'Cron job ID from job_run_details. Together with hour it identifies one group of finished runs, even if the schedule has since disappeared.'),
    ('job_run_hourly', 'jobname', NULL::text, 'Name found in cron.job when the tick processed the runs. A later batch preserves the existing name if the schedule can no longer be found.'),
    ('job_run_hourly', 'max_ms', NULL::text, 'Longest elapsed time in milliseconds among the finished runs assigned to this start hour, including failed runs.'),
    ('job_run_hourly', 'min_runid', NULL::text, 'Smallest cron run ID in this job and start hour. job_cost_rollup uses these IDs to bound its search for daily run details.'),
    ('job_run_hourly', 'over_runtime', NULL::text, 'Finished runs exceeding the registered runtime limit when each batch was processed. A later budget edit leaves earlier counts intact.'),
    ('job_run_hourly', 'total_ms', NULL::text, 'Sum of elapsed run times in milliseconds, including failed runs. Each duration is rounded and bounded below by zero. Concurrent runs contribute separately.')
  ) AS notes(relation, field, prior, replacement) ORDER BY relation, field LOOP
    rel := format('public.%I',r.relation)::regclass;
    IF EXISTS (SELECT FROM pg_attribute a WHERE a.attrelid = rel AND a.attname = r.field
               AND a.attnum > 0 AND NOT a.attisdropped
               AND col_description(a.attrelid,a.attnum) IS NOT DISTINCT FROM r.prior) THEN
      EXECUTE format('COMMENT ON COLUMN %s.%I IS %L', rel, r.field, r.replacement);
    END IF;
  END LOOP;
END $notes$;
COMMIT;
