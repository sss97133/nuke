-- Revert the descriptions still ours. Restore the earlier function only
-- where this migration rebuilt it. Production already ran the recorded body.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '10s';

DO $record$
DECLARE
  fn constant regprocedure := 'public.job_governor_tick()'::regprocedure;
  before_hash constant text := '201ccbd3c95ecfa3c326b3ffb790a36a'; -- gitleaks:allow
  after_hash constant text := 'c3e54a7290d8a9f33855115559fdb7e4'; -- gitleaks:allow
  provenance constant text := ' Rebuilt by 20261230121536 with the deployed 86,400,000 ms minimum denominator for the 24-hour share.';
  prior text := obj_description(fn, 'pg_proc');
  def text := pg_get_functiondef(fn);
BEGIN
  IF md5(def) = after_hash THEN RETURN; END IF;
  IF md5(def) IS DISTINCT FROM before_hash THEN
    RAISE EXCEPTION 'Review changed job_governor_tick() before applying';
  END IF;
  -- The live definition predated this migration. Reverse only a recorded
  -- rebuild, and leave an independently edited comment alone.
  IF right(prior, length(provenance)) IS DISTINCT FROM provenance THEN RETURN; END IF;
  def := replace(def, $was$  v_total24 numeric; v_share_denom numeric;
$was$, $restore$  v_total24 numeric;
$restore$);
  def := replace(def, $was$    -- Floor the db_share denominator at 1 core-day (86,400,000 ms = 24 DB-hours/day) so optimizing or pausing
    -- heavy jobs cannot shrink the denominator and trigger a cascading shutdown of healthy jobs.
    v_share_denom := greatest(v_total24, 86400000::numeric);
$was$, $restore$$restore$);
  def := replace(def, $was$        IF v_total24 > 0 AND r.ms24 >= s.share_floor_ms AND r.ms24 > r.max_daily_db_share * v_share_denom THEN
$was$, $restore$        IF v_total24 > 0 AND r.ms24 >= s.share_floor_ms AND r.ms24 > r.max_daily_db_share * v_total24 THEN
$restore$);
  def := replace(def, $was$        'share_24h', CASE WHEN v_share_denom > 0 THEN round(r.ms24 / v_share_denom, 4) END,
        'raw_share_24h', CASE WHEN v_total24 > 0 THEN round(r.ms24 / v_total24, 4) END,
        'total_ms_24h', v_total24,
        'share_denom_ms', v_share_denom,
$was$, $restore$        'share_24h', CASE WHEN v_total24 > 0 THEN round(r.ms24 / v_total24, 4) END,
$restore$);
  IF md5(def) IS DISTINCT FROM after_hash THEN RAISE EXCEPTION 'Unexpected rollback definition'; END IF;
  EXECUTE def;
  EXECUTE format('COMMENT ON FUNCTION public.job_governor_tick() IS %L', nullif(left(prior, -length(provenance)), ''));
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
    ('job_cost_daily', 'day', 'UTC date on which the runs started. job_cost_rollup reads that date from cron.job_run_details, using the previous UTC day by default.', NULL::text),
    ('job_cost_daily', 'db_share', 'Fraction of recorded run milliseconds on this UTC start day attributable to the job, rounded to five decimals. Null when the summed duration is zero. The rolling pause rule uses a different window and a minimum denominator.', NULL::text),
    ('job_cost_daily', 'failures', 'Failed runs classified as raised or resource failures. Includes intentional alarms even when the governor treats them as signals.', NULL::text),
    ('job_cost_daily', 'infra_failures', 'Failed runs attributed to infrastructure by job_governor_failure_kind. They contribute to runs and elapsed time but are excluded from failures.', NULL::text),
    ('job_cost_daily', 'jobid', 'Cron job ID on the original run details. Paired with day to identify the row replaced when the daily calculation runs again.', NULL::text),
    ('job_cost_daily', 'jobname', 'Schedule name found by job ID when the day was calculated. It can be null after removal. A new calculation looks up the name again.', NULL::text),
    ('job_cost_daily', 'max_ms', 'Longest elapsed time in milliseconds among the runs included for this job and UTC start date.', NULL::text),
    ('job_cost_daily', 'p95_ms', 'Discrete 95th percentile of elapsed milliseconds for the included runs. This is an observed duration, including failures, and can differ from the runtime threshold.', NULL::text),
    ('job_cost_daily', 'resource_failures', 'Subset of failures classified from the run message as resource problems, such as a statement timeout or an out-of-memory error.', NULL::text),
    ('job_cost_daily', 'rolled_at', 'Server time job_cost_rollup last wrote this row. Recalculating the same day replaces this timestamp along with the counts.', NULL::text),
    ('job_cost_daily', 'runs', 'Runs found in the bounded scan that started on this UTC day, had an end time and finished as succeeded or failed. Includes infrastructure failures.', NULL::text),
    ('job_cost_daily', 'total_ms', 'Sum of elapsed milliseconds for the included runs, including failures. Durations are rounded individually and bounded below by zero. Overlapping runs each contribute.', NULL::text),
    ('job_governor_settings', 'enforce', 'When true, a detected breach makes the governor disable the schedule. When false, it can record would_pause instead. The governor can reconcile externally disabled jobs in either mode.', NULL::text),
    ('job_governor_settings', 'id', 'Only true is allowed. The tick reads this one settings row for all jobs. The settings trigger refuses deletion.', NULL::text),
    ('job_governor_settings', 'max_ingest_runs', 'Maximum advance in the run ID range per tick. Gaps can reduce the number of new runs. The tick also revisits previously open runs outside this limit.', NULL::text),
    ('job_governor_settings', 'observe_repeat_after', 'In observe mode, a recent would_pause for the same job name and matching breaches array suppresses another entry for this interval.', NULL::text),
    ('job_governor_settings', 'reason', 'Explanation supplied with the settings. The trigger records it with mode_changed on insertion or a change to enforce. Other edits alone produce no mode entry.', NULL::text),
    ('job_governor_settings', 'share_floor_ms', 'Minimum eligible job milliseconds over the last 24 hours for the database share rule to apply. Equality qualifies. The separate 86,400,000 ms minimum applies to the denominator.', NULL::text),
    ('job_governor_settings', 'updated_at', 'Timestamp supplied with the settings. It defaults to the insertion transaction time. An editor must set it explicitly to record an edit.', NULL::text),
    ('job_governor_settings', 'updated_by', 'Actor label supplied with the settings. The trigger copies it to the ledger on insertion and whenever enforce changes.', NULL::text),
    ('job_governor_state', 'id', 'Only true is allowed. The tick locks this single row before processing runs and skips its turn if another tick holds the lock.', NULL::text),
    ('job_governor_state', 'last_result', 'Latest recorded tick summary, including the run ID range and counts of runs and decisions. If lagging is true, the tick skipped budget evaluation even when flagged is zero.', NULL::text),
    ('job_governor_state', 'last_runid', 'Upper run ID scanned so far. The next batch starts above it and revisits open_runids separately. Earlier runs can still be open.', NULL::text),
    ('job_governor_state', 'last_tick_at', 'Transaction time recorded by the last tick that updated this row. A tick skipped because the row was locked leaves this timestamp unchanged.', NULL::text),
    ('job_governor_state', 'last_tick_ms', 'Elapsed milliseconds measured inside the last recorded tick, up to preparation of its result. Individual job durations are recorded separately.', NULL::text),
    ('job_governor_state', 'open_runids', 'Run IDs the tick will look up again because their status was neither succeeded nor failed. It retains runs started in the past day and those with no start time.', NULL::text),
    ('job_registry', 'budget_basis', 'Explanation for the registered limits, which may cite measured runs or a default. The registry guard records it as the reason for registration and budget entries.', NULL::text),
    ('job_registry', 'budget_set_at', 'Server clock time stamped at registration and each budget change or restatement. After a governor pause, resume requires a stamp later than paused_at.', NULL::text),
    ('job_registry', 'budget_set_by', 'Actor label recorded at registration or the latest budget change or restatement. The registry guard can fall back to the database session user.', NULL::text),
    ('job_registry', 'edge_function', 'Function name extracted from a /functions/v1/ path when the job was registered. Present for edge_http. This name alone cannot establish deployment or successful delivery.', NULL::text),
    ('job_registry', 'failure_window', 'Lookback interval for failure and runtime checks. Only hourly groups starting within the window and eligible after a resume contribute.', NULL::text),
    ('job_registry', 'invokes', 'Registration classifies a command containing a matching function URL as edge_http and otherwise uses sql. Check the current command for later changes or indirect calls.', NULL::text),
    ('job_registry', 'jobname', 'Stable registry key used to match cron.job by name. The guard refuses renaming or deletion. A registry row can outlive its schedule.', NULL::text),
    ('job_registry', 'max_daily_db_share', 'Maximum fraction of database time for this job. Once share_floor_ms is reached, job_governor_tick flags a strictly greater share. Divide eligible job milliseconds by the greater of 86,400,000 and all recorded cron milliseconds in hourly buckets starting within the last 24 hours. Check evaluate_from and the ledger inputs before resuming a job.', 'db_share breach: the job''s run time in the last 24 h is above this share of all cron run time and above job_governor_settings.share_floor_ms.'),
    ('job_registry', 'min_runs_for_rate', 'Minimum number of finished runs in the window before the governor evaluates failure rate and runtime. Frequency and daily share checks operate separately.', NULL::text),
    ('job_registry', 'owner', 'Recorded responsibility for the job. The account running a cron command and the actor who set a budget can differ from this label.', NULL::text),
    ('job_registry', 'paused_at', 'Time the registry recorded the current pause. If a schedule was already disabled, the actual stop may have been earlier. Resume clears this field.', NULL::text),
    ('job_registry', 'paused_by', 'Actor label or origin recorded for the current pause. For an external stop it can identify the detection path without identifying who disabled the schedule. Resume clears it.', NULL::text),
    ('job_registry', 'paused_reason', 'Explanation of the current pause, including any breach or observation that the schedule was already disabled. Resume clears this field.', NULL::text),
    ('job_registry', 'purpose', 'Intended work of the job. See purpose_source for how this description was obtained and check the actual output before relying on it.', NULL::text),
    ('job_registry', 'purpose_source', 'How the description was obtained. stated means supplied at registration, function_comment uses a database function comment, and derived_from_command uses the scheduled command.', NULL::text),
    ('job_registry', 'registered_at', 'Server clock time the registry guard recorded this job name. The schedule can predate registration or be created later.', NULL::text),
    ('job_registry', 'status', 'Registry state. paused_by_human also covers a schedule already off at registration or found disabled externally. Read cron.job.active and the latest result separately before relying on output.', NULL::text),
    ('job_run_hourly', 'failed', 'Finished runs classified as raised or resource failures. For a job with failure_is_signal, the governor uses only failed_resource for its failure rate.', NULL::text),
    ('job_run_hourly', 'failed_infra', 'Failures classified as infrastructure problems such as a server restart. They count toward finished but are excluded from failed.', NULL::text),
    ('job_run_hourly', 'failed_resource', 'Subset of failed runs whose messages job_governor_failure_kind classified as resource failures, including statement and lock timeouts.', NULL::text),
    ('job_run_hourly', 'finished', 'Runs marked succeeded or failed with both start and end times. This count includes infrastructure failures. A successful run alone cannot verify its output.', NULL::text),
    ('job_run_hourly', 'hour', 'Run start time rounded down to the hour in the session time zone. A run that finishes later still counts in its start hour. The governor trims hours older than eight days.', NULL::text),
    ('job_run_hourly', 'jobid', 'Cron job ID from job_run_details. Together with hour it identifies one group of finished runs, even if the schedule has since disappeared.', NULL::text),
    ('job_run_hourly', 'jobname', 'Name found in cron.job when the tick processed the runs. A later batch preserves the existing name if the schedule can no longer be found.', NULL::text),
    ('job_run_hourly', 'max_ms', 'Longest elapsed time in milliseconds among the finished runs assigned to this start hour, including failed runs.', NULL::text),
    ('job_run_hourly', 'min_runid', 'Smallest cron run ID in this job and start hour. job_cost_rollup uses these IDs to bound its search for daily run details.', NULL::text),
    ('job_run_hourly', 'over_runtime', 'Finished runs exceeding the registered runtime limit when each batch was processed. A later budget edit leaves earlier counts intact.', NULL::text),
    ('job_run_hourly', 'total_ms', 'Sum of elapsed run times in milliseconds, including failed runs. Each duration is rounded and bounded below by zero. Concurrent runs contribute separately.', NULL::text)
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
