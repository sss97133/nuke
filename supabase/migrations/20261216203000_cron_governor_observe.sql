-- gb32 job_governor_v1 (observe mode): every pg_cron job is registered with an owner, a purpose and a budget, and one
-- cron (job-governor-tick, every 5 min) reads new cron runs, folds them into an hourly rollup, and writes "would_pause"
-- ledger rows for jobs that break their budget or are not registered. Enforcement (cron.alter_job active=false) sits
-- behind job_governor_settings.enforce, which this migration leaves false; turning it on is a separate one-row change.
-- Why: Skylar 2026-12-16: features were switched off because nothing stopped broken jobs firing excessively and burning
-- the fixed Supabase compute. Measured 2026-12-09..16: cron spent 336 DB-hours in 7 days; refresh-feed-mv timed out
-- 11 of 11 runs in 48 h at a 600 s statement timeout; grade-closed-hammer-predictions 4 of 7.
-- Extends, does not replace: job_health (alarms, run streaks, cron_run_digest) reports; the governor acts. Pauses and
-- resumes also go to ops_cron_change_log with revert SQL; the seed snapshots cron.job into ops_cron_job_snapshot.
-- Cheap by construction: cron.job_run_details has only its runid key, so the tick reads runid > its watermark (about
-- 170 rows per tick) plus runs it saw open last time, never a time-window scan. Evaluation reads job_run_hourly.
-- Never deletes a cron job. Registry rows are never deleted. The ledger is append-only.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '50s';

-- 1. Settings: one row. enforce = false is observe mode.
CREATE TABLE public.job_governor_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  enforce boolean NOT NULL DEFAULT false,
  share_floor_ms bigint NOT NULL DEFAULT 600000 CHECK (share_floor_ms > 0),
  max_ingest_runs integer NOT NULL DEFAULT 20000 CHECK (max_ingest_runs BETWEEN 1000 AND 100000),
  observe_repeat_after interval NOT NULL DEFAULT '1 hour' CHECK (observe_repeat_after >= interval '5 minutes'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by text NOT NULL CHECK (length(btrim(updated_by)) > 0),
  reason text NOT NULL CHECK (length(btrim(reason)) > 0)
);
COMMENT ON TABLE public.job_governor_settings IS
  'job_governor_v1: one row. enforce=false: the governor only writes would_pause ledger rows; enforce=true: it pauses (cron.alter_job active=false). share_floor_ms: a job under this many DB-ms in 24 h never breaches db_share. Changes are written to job_governor_ledger (action mode_changed).';

-- 2. Machine state: one row, the run-id watermark and the runs seen open at the last tick.
CREATE TABLE public.job_governor_state (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  last_runid bigint NOT NULL,
  open_runids bigint[] NOT NULL DEFAULT '{}',
  last_tick_at timestamptz,
  last_tick_ms integer,
  last_result jsonb
);
COMMENT ON TABLE public.job_governor_state IS
  'job_governor_v1: one row. last_runid = highest cron.job_run_details.runid folded into job_run_hourly; open_runids = runs that were not finished at the last tick and are re-read by runid until they finish (dropped after 1 day).';

-- 3. Registry: every cron job, its purpose and budget.
CREATE TABLE public.job_registry (
  jobname text PRIMARY KEY,
  invokes text NOT NULL CHECK (invokes IN ('sql', 'edge_http')),
  edge_function text,
  owner text NOT NULL CHECK (length(btrim(owner)) > 0),
  purpose text NOT NULL CHECK (length(btrim(purpose)) >= 10),
  purpose_source text NOT NULL CHECK (purpose_source IN ('stated', 'function_comment', 'derived_from_command')),
  defined_in text,
  failure_is_signal boolean NOT NULL DEFAULT false,
  max_runtime_ms integer NOT NULL CHECK (max_runtime_ms BETWEEN 100 AND 3600000),
  max_runs_per_hour integer NOT NULL CHECK (max_runs_per_hour BETWEEN 1 AND 3600),
  max_failure_rate numeric(4,3) NOT NULL CHECK (max_failure_rate > 0 AND max_failure_rate <= 1),
  failure_window interval NOT NULL CHECK (failure_window BETWEEN interval '1 hour' AND interval '7 days'),
  min_runs_for_rate integer NOT NULL DEFAULT 3 CHECK (min_runs_for_rate BETWEEN 1 AND 1000),
  max_daily_db_share numeric(4,3) NOT NULL CHECK (max_daily_db_share > 0 AND max_daily_db_share <= 1),
  budget_basis text NOT NULL,
  budget_set_by text NOT NULL,
  budget_set_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused_by_governor', 'paused_by_human')),
  paused_reason text,
  paused_at timestamptz,
  paused_by text,
  evaluate_from timestamptz,
  registered_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT job_registry_budget_basis_cited_chk CHECK (length(btrim(budget_basis)) > 0),
  CONSTRAINT job_registry_edge_function_chk CHECK ((invokes = 'edge_http') = (edge_function IS NOT NULL)),
  CONSTRAINT job_registry_pause_fields_chk CHECK (
    CASE WHEN status = 'active' THEN paused_reason IS NULL AND paused_at IS NULL AND paused_by IS NULL
         ELSE length(btrim(paused_reason)) > 0 AND paused_at IS NOT NULL AND length(btrim(paused_by)) > 0 END)
);
COMMENT ON TABLE public.job_registry IS
  'job_governor_v1: one row per pg_cron job (by jobname): owner, purpose, budget and governor status. An active cron job without a row is a breach (unregistered). Register with job_registry_register(), change budgets with job_registry_set_budget(), pause with job_governor_pause(), resume only with job_governor_resume(). Rows are never deleted.';
COMMENT ON COLUMN public.job_registry.failure_is_signal IS
  'true for watch/assay jobs that RAISE on purpose to alarm: only resource failures (statement/lock timeout, out of memory, deadlock) count against max_failure_rate.';
COMMENT ON COLUMN public.job_registry.max_runtime_ms IS 'runtime breach: more than half of the finished runs in failure_window took longer than this.';
COMMENT ON COLUMN public.job_registry.max_runs_per_hour IS 'runs_per_hour breach: finished runs that started in the current or previous clock hour exceed this.';
COMMENT ON COLUMN public.job_registry.max_failure_rate IS 'failure_rate breach: at least min_runs_for_rate finished runs in failure_window and failed/finished above this. Infra failures (server restart, lost connection) never count.';
COMMENT ON COLUMN public.job_registry.max_daily_db_share IS 'db_share breach: the job''s run time in the last 24 h is above this share of all cron run time and above job_governor_settings.share_floor_ms.';
COMMENT ON COLUMN public.job_registry.evaluate_from IS 'set on resume: runs in clock hours before the hour after this are not held against the job.';
COMMENT ON COLUMN public.job_registry.defined_in IS 'repo migration that last cron.schedule()d this jobname, when one exists.';
CREATE INDEX job_registry_status_idx ON public.job_registry (status) WHERE status <> 'active';

-- 4. Ledger: append-only, every governor observation and action with its evidence.
CREATE TABLE public.job_governor_ledger (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT clock_timestamp(),
  jobname text NOT NULL,
  jobid bigint,
  action text NOT NULL CHECK (action IN ('registered', 'budget_set', 'would_pause', 'paused', 'resumed',
                                          'paused_by_human', 'synced_external_pause', 'mode_changed')),
  mode text CHECK (mode IN ('observe', 'enforce')),
  breaches text[] NOT NULL DEFAULT '{}',
  evidence jsonb NOT NULL DEFAULT '{}',
  actor text NOT NULL CHECK (length(btrim(actor)) > 0),
  reason text,
  CONSTRAINT job_governor_ledger_breach_chk CHECK ((action IN ('would_pause', 'paused')) = (cardinality(breaches) > 0)),
  CONSTRAINT job_governor_ledger_breach_vocab_chk CHECK (breaches <@ ARRAY['unregistered', 'resumed_outside_governor',
    'runs_per_hour', 'failure_rate', 'runtime', 'db_share']::text[])
);
COMMENT ON TABLE public.job_governor_ledger IS
  'job_governor_v1: append-only. would_pause (observe mode, repeated at most once per observe_repeat_after per job and breach set), paused (enforce mode), resumed, budget_set, registered, paused_by_human, synced_external_pause (cron.job.active set false outside the governor), mode_changed. evidence holds the counts, durations and budget the decision used.';
CREATE INDEX job_governor_ledger_job_at_idx ON public.job_governor_ledger (jobname, at DESC);

CREATE FUNCTION public.job_governor_ledger_append_only() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $fn$
BEGIN
  RAISE EXCEPTION 'job_governor_ledger is append-only (% refused)', TG_OP USING ERRCODE = '42501';
END
$fn$;
CREATE TRIGGER trg_job_governor_ledger_append_only BEFORE UPDATE OR DELETE ON public.job_governor_ledger
  FOR EACH ROW EXECUTE FUNCTION public.job_governor_ledger_append_only();
CREATE TRIGGER trg_job_governor_ledger_no_truncate BEFORE TRUNCATE ON public.job_governor_ledger
  FOR EACH STATEMENT EXECUTE FUNCTION public.job_governor_ledger_append_only();

-- 5. Hourly rollup the tick folds runs into (by start hour). Kept 8 days, like cron_run_digest.
CREATE TABLE public.job_run_hourly (
  jobid bigint NOT NULL,
  hour timestamptz NOT NULL,
  jobname text,
  finished integer NOT NULL DEFAULT 0,
  failed integer NOT NULL DEFAULT 0,
  failed_resource integer NOT NULL DEFAULT 0,
  failed_infra integer NOT NULL DEFAULT 0,
  over_runtime integer NOT NULL DEFAULT 0,
  total_ms bigint NOT NULL DEFAULT 0,
  max_ms bigint NOT NULL DEFAULT 0,
  min_runid bigint NOT NULL,
  PRIMARY KEY (jobid, hour),
  CHECK (failed_resource <= failed AND failed + failed_infra <= finished AND over_runtime <= finished)
);
CREATE INDEX job_run_hourly_hour_idx ON public.job_run_hourly (hour);
COMMENT ON TABLE public.job_run_hourly IS
  'job_governor_v1: finished cron runs per job and start hour, folded in by job_governor_tick(). failed = raised + resource failures (not infra); over_runtime counted against the job''s max_runtime_ms at fold time. Trimmed after 8 days; job_cost_daily keeps the history.';

-- 6. Daily cost ledger.
CREATE TABLE public.job_cost_daily (
  day date NOT NULL,
  jobid bigint NOT NULL,
  jobname text,
  runs integer NOT NULL,
  failures integer NOT NULL,
  resource_failures integer NOT NULL,
  infra_failures integer NOT NULL,
  total_ms bigint NOT NULL,
  p95_ms bigint,
  max_ms bigint,
  db_share numeric(6,5),
  rolled_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (day, jobid)
);
COMMENT ON TABLE public.job_cost_daily IS
  'job_governor_v1: per UTC day and cron job: finished runs, failures (raised+resource), resource and infra failures, total/p95/max run ms and the job''s share of all cron run time that day. Written by job_cost_rollup() (cron job-cost-daily-rollup).';

CREATE FUNCTION public.job_governor_failure_kind(p_status text, p_message text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog AS $fn$
  SELECT CASE
    WHEN p_status IS DISTINCT FROM 'failed' THEN NULL
    WHEN p_message ~* '(server restarted|terminating connection|connection to server|could not connect|job startup timeout|database system is (shutting down|starting up|in recovery))' THEN 'infra'
    WHEN p_message ~* '(canceling statement due to (statement|lock) timeout|out of memory|could not resize shared memory|deadlock detected|no space left|temporary file size exceeds|too many connections|could not extend file)' THEN 'resource'
    ELSE 'raised' END
$fn$;
COMMENT ON FUNCTION public.job_governor_failure_kind(text, text) IS
  'job_governor_v1: failed cron run -> infra (not the job''s fault, never counted), resource (it ran out of time, memory or locks), raised (it raised on purpose or hit a bug).';

-- 7. Registry guard: no deletes, no resume outside job_governor_resume(), every budget change stamped and ledgered.
CREATE FUNCTION public.job_registry_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE
  v_actor text := coalesce(nullif(btrim(current_setting('job_governor.actor', true)), ''), session_user::text);
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'job_registry rows are never deleted; pause the job with job_governor_pause()' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.budget_set_at := clock_timestamp();
    NEW.budget_set_by := coalesce(nullif(btrim(NEW.budget_set_by), ''), v_actor);
    NEW.registered_at := clock_timestamp();
    INSERT INTO public.job_governor_ledger (jobname, action, actor, reason, evidence)
    VALUES (NEW.jobname, 'registered', NEW.budget_set_by, NEW.budget_basis,
            jsonb_build_object('status', NEW.status, 'max_runtime_ms', NEW.max_runtime_ms, 'max_runs_per_hour', NEW.max_runs_per_hour,
              'max_failure_rate', NEW.max_failure_rate, 'failure_window', NEW.failure_window, 'max_daily_db_share', NEW.max_daily_db_share,
              'failure_is_signal', NEW.failure_is_signal));
    RETURN NEW;
  END IF;
  IF NEW.jobname IS DISTINCT FROM OLD.jobname THEN
    RAISE EXCEPTION 'job_registry.jobname is the key; register the new name instead' USING ERRCODE = '42501';
  END IF;
  IF NEW.status = 'active' AND OLD.status <> 'active'
     AND current_setting('job_governor.via', true) IS DISTINCT FROM 'resume' THEN
    RAISE EXCEPTION 'job % is %; it resumes only through job_governor_resume()', OLD.jobname, OLD.status USING ERRCODE = '42501';
  END IF;
  -- A budget change, or a budget restated through job_registry_set_budget() (reviewed even if unchanged), is stamped
  -- and ledgered; any other update keeps the previous stamp.
  IF (NEW.max_runtime_ms, NEW.max_runs_per_hour, NEW.max_failure_rate, NEW.failure_window, NEW.min_runs_for_rate,
      NEW.max_daily_db_share, NEW.failure_is_signal, NEW.budget_basis)
     IS DISTINCT FROM
     (OLD.max_runtime_ms, OLD.max_runs_per_hour, OLD.max_failure_rate, OLD.failure_window, OLD.min_runs_for_rate,
      OLD.max_daily_db_share, OLD.failure_is_signal, OLD.budget_basis)
     OR current_setting('job_governor.via', true) = 'set_budget' THEN
    NEW.budget_set_at := clock_timestamp();
    NEW.budget_set_by := v_actor;
    INSERT INTO public.job_governor_ledger (jobname, action, actor, reason, evidence)
    VALUES (NEW.jobname, 'budget_set', v_actor, NEW.budget_basis, jsonb_build_object(
      'old', jsonb_build_object('max_runtime_ms', OLD.max_runtime_ms, 'max_runs_per_hour', OLD.max_runs_per_hour,
        'max_failure_rate', OLD.max_failure_rate, 'failure_window', OLD.failure_window, 'min_runs_for_rate', OLD.min_runs_for_rate,
        'max_daily_db_share', OLD.max_daily_db_share, 'failure_is_signal', OLD.failure_is_signal),
      'new', jsonb_build_object('max_runtime_ms', NEW.max_runtime_ms, 'max_runs_per_hour', NEW.max_runs_per_hour,
        'max_failure_rate', NEW.max_failure_rate, 'failure_window', NEW.failure_window, 'min_runs_for_rate', NEW.min_runs_for_rate,
        'max_daily_db_share', NEW.max_daily_db_share, 'failure_is_signal', NEW.failure_is_signal)));
  ELSE
    NEW.budget_set_at := OLD.budget_set_at;
    NEW.budget_set_by := OLD.budget_set_by;
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER trg_job_registry_guard BEFORE INSERT OR UPDATE OR DELETE ON public.job_registry
  FOR EACH ROW EXECUTE FUNCTION public.job_registry_guard();

CREATE FUNCTION public.job_governor_settings_ledger() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'job_governor_settings keeps its one row' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'INSERT' OR NEW.enforce IS DISTINCT FROM OLD.enforce THEN
    INSERT INTO public.job_governor_ledger (jobname, action, mode, actor, reason)
    VALUES ('*', 'mode_changed', CASE WHEN NEW.enforce THEN 'enforce' ELSE 'observe' END, NEW.updated_by, NEW.reason);
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER trg_job_governor_settings_ledger BEFORE INSERT OR UPDATE OR DELETE ON public.job_governor_settings
  FOR EACH ROW EXECUTE FUNCTION public.job_governor_settings_ledger();

-- 8. The tick.
CREATE FUNCTION public.job_governor_tick() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE
  s public.job_governor_settings;
  st public.job_governor_state;
  v_t0 constant timestamptz := clock_timestamp();
  v_now constant timestamptz := now();
  v_mode text;
  v_max bigint; v_hi bigint; v_lagging boolean;
  v_open bigint[]; v_folded bigint := 0; v_trimmed bigint := 0;
  v_total24 numeric;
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
        IF v_total24 > 0 AND r.ms24 >= s.share_floor_ms AND r.ms24 > r.max_daily_db_share * v_total24 THEN
          v_breach := array_append(v_breach, 'db_share');
        END IF;
      END IF;
      CONTINUE WHEN cardinality(v_breach) = 0;

      v_flagged := v_flagged + 1;
      v_ev := jsonb_build_object('window', coalesce(r.failure_window, interval '6 hours'), 'finished', r.finished,
        'failed_counted', CASE WHEN r.failure_is_signal THEN r.failed_resource ELSE r.failed END,
        'failed', r.failed, 'failed_resource', r.failed_resource, 'over_runtime', r.over_runtime,
        'peak_hour_runs', r.peak_hour_runs, 'ms_24h', r.ms24,
        'share_24h', CASE WHEN v_total24 > 0 THEN round(r.ms24 / v_total24, 4) END,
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
$fn$;
COMMENT ON FUNCTION public.job_governor_tick() IS
  'job_governor_v1 (cron job-governor-tick, every 5 min): folds new cron runs into job_run_hourly by runid, then for every cron job: unregistered and active, or active while the registry says paused, or registered with a breached budget (runs_per_hour, failure_rate, runtime, db_share) -> would_pause ledger row (observe) or cron.alter_job active=false + paused ledger row + ops_cron_change_log row (enforce). Never deletes a job. Never pauses itself.';

-- 9. Daily cost rollup.
CREATE FUNCTION public.job_cost_rollup(p_day date DEFAULT ((now() AT TIME ZONE 'UTC')::date - 1)) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE
  v_from constant timestamptz := p_day::timestamp AT TIME ZONE 'UTC';
  v_to constant timestamptz := (p_day + 1)::timestamp AT TIME ZONE 'UTC';
  v_lo bigint; v_hi bigint; v_rows bigint;
BEGIN
  SELECT min(h.min_runid) INTO v_lo FROM public.job_run_hourly h WHERE h.hour >= v_from AND h.hour < v_to;
  IF v_lo IS NULL AND to_regclass('public.cron_run_digest') IS NOT NULL THEN
    EXECUTE 'SELECT min(g.runid) FROM public.cron_run_digest g WHERE g.start_time >= $1 AND g.start_time < $2' INTO v_lo USING v_from, v_to;
  END IF;
  IF v_lo IS NULL THEN
    RETURN jsonb_build_object('day', p_day, 'skipped', 'no run-id bound for the day');
  END IF;
  SELECT min(h.min_runid) INTO v_hi FROM public.job_run_hourly h WHERE h.hour >= v_to;
  IF v_hi IS NULL AND to_regclass('public.cron_run_digest') IS NOT NULL THEN
    EXECUTE 'SELECT min(g.runid) FROM public.cron_run_digest g WHERE g.start_time >= $1' INTO v_hi USING v_to;
  END IF;
  IF v_hi IS NULL THEN SELECT max(d.runid) INTO v_hi FROM cron.job_run_details d; END IF;

  INSERT INTO public.job_cost_daily AS c
    (day, jobid, jobname, runs, failures, resource_failures, infra_failures, total_ms, p95_ms, max_ms, db_share, rolled_at)
  SELECT p_day, x.jobid, j.jobname, count(*),
         count(*) FILTER (WHERE x.fail_kind IN ('raised', 'resource')),
         count(*) FILTER (WHERE x.fail_kind = 'resource'),
         count(*) FILTER (WHERE x.fail_kind = 'infra'),
         sum(x.ms), percentile_disc(0.95) WITHIN GROUP (ORDER BY x.ms), max(x.ms),
         round(sum(x.ms)::numeric / nullif(sum(sum(x.ms)) OVER (), 0), 5), clock_timestamp()
    FROM (SELECT d.jobid,
                 greatest(0, round(1000 * extract(epoch FROM d.end_time - d.start_time)))::bigint AS ms,
                 public.job_governor_failure_kind(d.status, d.return_message) AS fail_kind
            FROM cron.job_run_details d
           WHERE d.runid BETWEEN v_lo - 2000 AND v_hi + 2000
             AND d.start_time >= v_from AND d.start_time < v_to
             AND d.status IN ('succeeded', 'failed') AND d.end_time IS NOT NULL AND d.jobid IS NOT NULL) x
    LEFT JOIN cron.job j ON j.jobid = x.jobid
   GROUP BY x.jobid, j.jobname
  ON CONFLICT (day, jobid) DO UPDATE SET
    jobname = EXCLUDED.jobname, runs = EXCLUDED.runs, failures = EXCLUDED.failures,
    resource_failures = EXCLUDED.resource_failures, infra_failures = EXCLUDED.infra_failures,
    total_ms = EXCLUDED.total_ms, p95_ms = EXCLUDED.p95_ms, max_ms = EXCLUDED.max_ms,
    db_share = EXCLUDED.db_share, rolled_at = EXCLUDED.rolled_at;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN jsonb_build_object('day', p_day, 'runid_from', v_lo, 'runid_to', v_hi, 'jobs', v_rows);
END
$fn$;
COMMENT ON FUNCTION public.job_cost_rollup(date) IS
  'job_governor_v1: writes job_cost_daily for one UTC day (default yesterday) from cron.job_run_details, bounded by run ids from job_run_hourly (or cron_run_digest). Idempotent.';

CREATE VIEW public.v_job_cost_daily WITH (security_invoker = true) AS
SELECT c.day, c.jobid, coalesce(g.jobname, c.jobname) AS jobname, g.owner, g.status, c.runs, c.failures,
       c.resource_failures, c.infra_failures, c.total_ms, c.p95_ms, c.max_ms, c.db_share,
       g.max_daily_db_share, (c.db_share > g.max_daily_db_share) AS over_share_budget,
       g.max_runtime_ms, (c.p95_ms > g.max_runtime_ms) AS p95_over_runtime_budget
  FROM public.job_cost_daily c
  LEFT JOIN public.job_registry g ON g.jobname = c.jobname;
COMMENT ON VIEW public.v_job_cost_daily IS 'job_governor_v1: the daily cost ledger beside each job''s registry budget.';

-- 10. Register, set budget, pause, resume: the only sanctioned writers.
CREATE FUNCTION public.job_registry_register(
  p_jobname text, p_owner text, p_purpose text,
  p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL)
RETURNS public.job_registry
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE v_cmd text; v_active boolean; v_edge text; v_row public.job_registry;
BEGIN
  IF length(btrim(coalesce(p_actor, ''))) = 0 THEN RAISE EXCEPTION 'p_actor is required' USING ERRCODE = '22023'; END IF;
  PERFORM set_config('job_governor.actor', p_actor, true);
  SELECT j.command, j.active INTO v_cmd, v_active FROM cron.job j WHERE j.jobname = p_jobname;
  v_edge := (regexp_match(coalesce(v_cmd, ''), '/functions/v1/([A-Za-z0-9_-]+)'))[1];
  INSERT INTO public.job_registry (jobname, invokes, edge_function, owner, purpose, purpose_source, defined_in, failure_is_signal,
    max_runtime_ms, max_runs_per_hour, max_failure_rate, failure_window, min_runs_for_rate, max_daily_db_share,
    budget_basis, budget_set_by, status, paused_reason, paused_at, paused_by)
  VALUES (p_jobname, CASE WHEN v_edge IS NULL THEN 'sql' ELSE 'edge_http' END, v_edge, p_owner, p_purpose, 'stated', p_defined_in,
    p_failure_is_signal, p_max_runtime_ms, p_max_runs_per_hour, p_max_failure_rate, p_failure_window, p_min_runs_for_rate,
    p_max_daily_db_share, p_budget_basis, p_actor,
    CASE WHEN v_active IS FALSE THEN 'paused_by_human' ELSE 'active' END,
    CASE WHEN v_active IS FALSE THEN 'cron.job.active was false when registered' END,
    CASE WHEN v_active IS FALSE THEN now() END,
    CASE WHEN v_active IS FALSE THEN p_actor END)
  RETURNING * INTO v_row;
  RETURN v_row;
END
$fn$;
COMMENT ON FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text) IS
  'job_governor_v1: register a cron job (call it in the same migration that cron.schedule()s the job, before or after). A job inactive in cron registers as paused_by_human.';

CREATE FUNCTION public.job_registry_set_budget(
  p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric,
  p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL)
RETURNS public.job_registry
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE v_row public.job_registry;
BEGIN
  IF length(btrim(coalesce(p_actor, ''))) = 0 THEN RAISE EXCEPTION 'p_actor is required' USING ERRCODE = '22023'; END IF;
  PERFORM set_config('job_governor.actor', p_actor, true);
  PERFORM set_config('job_governor.via', 'set_budget', true);
  UPDATE public.job_registry g
     SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour, max_failure_rate = p_max_failure_rate,
         failure_window = p_failure_window, max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis,
         failure_is_signal = coalesce(p_failure_is_signal, g.failure_is_signal),
         min_runs_for_rate = coalesce(p_min_runs_for_rate, g.min_runs_for_rate)
   WHERE g.jobname = p_jobname
  RETURNING * INTO v_row;
  PERFORM set_config('job_governor.via', '', true);
  IF v_row.jobname IS NULL THEN RAISE EXCEPTION 'job % is not registered', p_jobname USING ERRCODE = 'P0002'; END IF;
  RETURN v_row;
END
$fn$;

CREATE FUNCTION public.job_governor_pause(p_jobname text, p_actor text, p_reason text) RETURNS public.job_registry
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE v_jobid bigint; v_row public.job_registry;
BEGIN
  IF length(btrim(coalesce(p_actor, ''))) = 0 OR length(btrim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'p_actor and a p_reason of 10+ characters are required' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('job_governor.actor', p_actor, true);
  SELECT j.jobid INTO v_jobid FROM cron.job j WHERE j.jobname = p_jobname;
  IF v_jobid IS NOT NULL THEN PERFORM cron.alter_job(job_id := v_jobid, active := false); END IF;
  UPDATE public.job_registry
     SET status = 'paused_by_human', paused_reason = p_reason, paused_at = now(), paused_by = p_actor
   WHERE jobname = p_jobname
  RETURNING * INTO v_row;
  IF NOT FOUND THEN RAISE EXCEPTION 'job % is not registered', p_jobname USING ERRCODE = 'P0002'; END IF;
  INSERT INTO public.job_governor_ledger (jobname, jobid, action, actor, reason)
  VALUES (p_jobname, v_jobid, 'paused_by_human', p_actor, p_reason);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (v_jobid, p_jobname, 'active=false (job_governor_pause)', p_reason,
          format('SELECT public.job_governor_resume(%L, <actor>, <reason>);', p_jobname));
  RETURN v_row;
END
$fn$;

CREATE FUNCTION public.job_governor_resume(p_jobname text, p_actor text, p_reason text) RETURNS public.job_registry
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $fn$
DECLARE g public.job_registry; v_jobid bigint;
BEGIN
  IF length(btrim(coalesce(p_actor, ''))) = 0 OR length(btrim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'p_actor and a p_reason of 10+ characters are required' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO g FROM public.job_registry WHERE jobname = p_jobname FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'job % is not registered; register it with a budget first', p_jobname USING ERRCODE = 'P0002'; END IF;
  IF g.status = 'active' THEN RAISE EXCEPTION 'job % is already active', p_jobname USING ERRCODE = '55000'; END IF;
  IF g.status = 'paused_by_governor' AND g.budget_set_at <= g.paused_at THEN
    RAISE EXCEPTION 'job % was paused by the governor at % (%); set its budget with job_registry_set_budget() before resuming',
      p_jobname, g.paused_at, g.paused_reason USING ERRCODE = '55000';
  END IF;
  SELECT j.jobid INTO v_jobid FROM cron.job j WHERE j.jobname = p_jobname;
  IF v_jobid IS NULL THEN RAISE EXCEPTION 'cron job % does not exist', p_jobname USING ERRCODE = 'P0002'; END IF;
  PERFORM set_config('job_governor.actor', p_actor, true);
  PERFORM set_config('job_governor.via', 'resume', true);
  UPDATE public.job_registry
     SET status = 'active', paused_reason = NULL, paused_at = NULL, paused_by = NULL, evaluate_from = now()
   WHERE jobname = p_jobname
  RETURNING * INTO g;
  PERFORM set_config('job_governor.via', '', true);
  PERFORM cron.alter_job(job_id := v_jobid, active := true);
  INSERT INTO public.job_governor_ledger (jobname, jobid, action, actor, reason)
  VALUES (p_jobname, v_jobid, 'resumed', p_actor, p_reason);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (v_jobid, p_jobname, 'active=true (job_governor_resume)', p_reason,
          format('SELECT public.job_governor_pause(%L, <actor>, <reason>);', p_jobname));
  RETURN g;
END
$fn$;
COMMENT ON FUNCTION public.job_governor_resume(text, text, text) IS
  'job_governor_v1: the only way a paused job becomes active again. Records who and why; a governor-paused job needs a budget set after its pause (job_registry_set_budget). Runs before the next clock hour are not held against it.';

-- 11. Privileges: nothing for anon/authenticated; RLS on, no policies (service_role and postgres bypass).
ALTER TABLE public.job_governor_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_governor_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_registry ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_governor_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_run_hourly ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_cost_daily ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.job_governor_settings, public.job_governor_state, public.job_registry, public.job_governor_ledger,
  public.job_run_hourly, public.job_cost_daily, public.v_job_cost_daily FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.job_governor_tick(), public.job_cost_rollup(date),
  public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text),
  public.job_registry_set_budget(text, integer, integer, numeric, interval, numeric, text, text, boolean, integer),
  public.job_governor_pause(text, text, text), public.job_governor_resume(text, text, text),
  public.job_registry_guard(), public.job_governor_settings_ledger(), public.job_governor_ledger_append_only()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION
  public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text),
  public.job_registry_set_budget(text, integer, integer, numeric, interval, numeric, text, text, boolean, integer),
  public.job_governor_pause(text, text, text), public.job_governor_resume(text, text, text)
  TO service_role;

-- 12. Seed: settings (observe), state (watermark 24 h back so the first ticks fold a day), snapshot, registry.
INSERT INTO public.job_governor_settings (enforce, updated_by, reason)
VALUES (false, 'gb32 migration 20261216203000_cron_governor_observe', 'observe mode: would_pause only, until Skylar turns enforcement on');

INSERT INTO public.job_governor_state (last_runid)
SELECT coalesce(
  (SELECT min(g.runid) - 1 FROM public.cron_run_digest g WHERE g.start_time >= now() - interval '24 hours'),
  (SELECT max(d.runid) FROM cron.job_run_details d), 0);

INSERT INTO public.ops_cron_job_snapshot (label, jobid, jobname, schedule, active, command, note)
SELECT 'gb32_job_governor_seed', j.jobid, j.jobname, j.schedule, j.active, j.command,
       'cron.job before the job governor registry was seeded (20261216203000_cron_governor_observe)'
  FROM cron.job j;

-- Measured 2026-12-09 18:17Z .. 2026-12-16 19:30Z from cron.job_run_details, per job:
-- runs, failed, worst daily p95 ms, peak runs in one clock hour, peak daily share of cron run time;
-- then the budget derived from them: runtime 1.5x p95 rounded up to the second (5 s .. 15 min, 60 s with no runs),
-- runs/hour 1.5x the peak (min 2), failure window 6 scheduled periods (6 h .. 48 h), DB share 2x the peak day (1% .. 50%).
CREATE TEMP TABLE gb32_seed (jobname text PRIMARY KEY, runs_7d int, failed_7d int, p95_ms bigint, peak_hour_runs int,
  peak_day_share numeric, max_runtime_ms int, max_runs_per_hour int, window_hours int, max_db_share numeric, defined_in text)
  ON COMMIT DROP;
INSERT INTO gb32_seed VALUES
('daily-production-run', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('auto-duplicate-cleanup', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('cars-and-bids-15m', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('mecum-15m', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('mecum-http-extraction', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('observation-backfill', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('observation-discovery', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh_stats_every_5min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('extraction-watchdog', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('analytics-quality-scores', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-vehicles', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-vehicle-images', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-auction-comments', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-vehicle-observations', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-bat-listings', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('weekly-analyze-import-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('daily-import-queue-cleanup', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-clean-vehicle-prices', 28, 0, 159942, 1, 0.0024, 240000, 2, 36, 0.01, NULL),
('deal-jacket-pipeline-scan', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('daily-nuke-report', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('treemap-refresh', 7, 1, 1200056, 1, 0.0054, 900000, 2, 48, 0.011, NULL),
('hammer-score-predictions', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('reconcile-listing-status', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('release-stale-locks', 2021, 4, 906, 12, 0.0014, 5000, 18, 6, 0.01, NULL),
('transfer-staleness-sweep', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('daily-source-quality-snapshot', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('exchange-segment-stats-refresh', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('seller-intel-rollup', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('document-ocr-worker-batch', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('check-vendor-balances', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('dedup-vehicles-batch', 794, 28, 300345, 6, 0.0989, 451000, 9, 6, 0.198, NULL),
('compute-org-seller-stats-daily', 1010, 2, 250, 6, 0.0118, 5000, 9, 6, 0.024, NULL),
('classic-seller-queue-worker', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('gmail-alert-poller', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('compute-data-quality-snapshot', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('batch-vin-decode-backfill', 672, 1, 563, 4, 0.0021, 5000, 6, 6, 0.01, NULL),
('batch-ymm-propagate-hourly', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('cleanup-cron-log', 28, 1, 9871, 1, 0.0002, 15000, 2, 36, 0.01, NULL),
('quality-score-maintenance', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('classify-auction-source', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('fb-marketplace-monitor', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('geocode-from-cache', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('fb-marketplace-import', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('geocode-org-locations', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('geocode-mecum-snapshots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('apply-description-discoveries', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('analysis-engine-sweep', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-gooding-sitemap', 41, 0, 555, 1, 0.0000, 5000, 2, 25, 0.01, NULL),
('enrich-rmsothebys-lots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('mecum-snapshot-parser', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('bonhams-snapshot-parser', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('cab-snapshot-parser', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('jamesedition-discover', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('jamesedition-process-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('source-monitor-poll', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('repopulate-snapshot-queues', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('run_valuation_batch_consolidated', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bonhams-10min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-mecum-10min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bulk-mine-bat-10min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bulk-mine-mecum-10min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bulk-vin-bat-15min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bulk-vin-mecum-15min', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('document_ocr_queue_lock_release', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-vehicle-census', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('review-agent-submissions', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('retention-system-logs', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('retention-scraping-health', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('retention-field-extraction-log', 7, 0, 7074, 1, 0.0000, 11000, 2, 48, 0.01, NULL),
('batch-extract-barrett-jackson', 1011, 1, 544, 6, 0.0002, 5000, 9, 6, 0.01, NULL),
('poll-listing-feeds', 672, 2, 294, 4, 0.0004, 5000, 6, 6, 0.01, NULL),
('process-import-queue-batch', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-fb-marketplace-derive', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-fb-marketplace-mine-desc', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('analysis-widget-backfill', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh_mv_source_quality', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-mv-vehicles-by-source', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-mv-snapshots-by-platform', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-mv-events-by-platform', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('discover-description-data', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('run_valuation_shard_1', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('run_valuation_shard_2', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('run_valuation_shard_3', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('run_valuation_shard_4', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bj-snapshots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('enrich-bonhams-snapshots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('fb-marketplace-refine', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-feed-mv', 64, 27, 601632, 1, 0.0333, 900000, 2, 16, 0.067, NULL),
('collecting-cars-discovery', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('bonhams-typesense-ingest', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('rmsothebys-discovery', 169, 1, 557, 1, 0.0001, 5000, 2, 6, 0.01, NULL),
('gooding-batch-from-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('broad-arrow-batch-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh_mv_finds', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('mecum-batch-from-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('bj-batch-from-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('process-import-queue-batch-2', 1009, 1, 249, 6, 0.0001, 5000, 9, 6, 0.01, NULL),
('batch-extract-gooding-snapshots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('batch-extract-craigslist-snapshots', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-geo-analysis', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('question-intelligence-refresh', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-ars-recompute-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-vehicle-value-queue', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('pipeline-heartbeat', 27, 0, 34987, 1, 0.0008, 53000, 2, 38, 0.01, 'supabase/migrations/20260701233000_pipeline_pulse_heartbeat.sql'),
('derivation-queue-drain', 1012, 0, 646, 6, 0.0001, 5000, 9, 6, 0.01, NULL),
('sync-live-auctions', 674, 0, 660, 4, 0.0001, 5000, 6, 6, 0.01, NULL),
('refresh-market-views', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('refresh-market-pulse', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('instagram-feed-sync', 336, 0, 330, 2, 0.0001, 5000, 3, 6, 0.01, NULL),
('concierge-partner-sync', 169, 0, 402, 1, 0.0000, 5000, 2, 6, 0.01, NULL),
('concierge-notify', 2019, 2, 291, 12, 0.0005, 5000, 18, 6, 0.01, NULL),
('mag-brand-facts-refresh', 7, 1, 20023, 1, 0.0001, 31000, 2, 48, 0.01, NULL),
('derive-vehicle-image-attribution', 2021, 5, 842, 12, 0.0008, 5000, 18, 6, 0.01, 'supabase/migrations/20260927010100_attribution_queue_driven.sql'),
('drain-vehicle-derived-queues', 1685, 45, 55010, 10, 0.0423, 83000, 15, 6, 0.085, 'supabase/migrations/20260927010000_drain_vehicle_derived_queues.sql'),
('derive-vehicle-image-attribution-sweep', 7, 0, 37227, 1, 0.0002, 56000, 2, 48, 0.01, 'supabase/migrations/20260927010100_attribution_queue_driven.sql'),
('refresh-market-views-nightly', 7, 2, 390444, 1, 0.0019, 586000, 2, 48, 0.01, 'supabase/migrations/20260927010300_market_views_nightly.sql'),
('bat-closed-lots-sync-daily', 7, 0, 406, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20260927060000_bat_settlement_daily.sql'),
('bat-settlement-drain', 2021, 3, 631, 12, 0.0012, 5000, 18, 6, 0.01, 'supabase/migrations/20260927070000_bat_settlement_drain_bat_only.sql'),
('bat-live-bids-snapshot', 167, 0, 13867, 1, 0.0009, 21000, 2, 7, 0.01, 'supabase/migrations/20260927210000_bat_live_bids_index.sql'),
('bat-live-pull', 10100, 26, 29253, 60, 0.0788, 44000, 90, 6, 0.158, 'supabase/migrations/20260930000000_bat_live_pull.sql'),
('bat-live-pull-check', 674, 4, 7357, 4, 0.0012, 12000, 6, 6, 0.01, 'supabase/migrations/20260930000000_bat_live_pull.sql'),
('vehicles-platform-source-backfill', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261001150000_backfill_vehicle_platform_source.sql'),
('drain-sale-residual-fold', 2019, 3, 22129, 12, 0.0148, 34000, 18, 6, 0.03, 'supabase/migrations/20261007192300_sale_residual_standing_fold.sql'),
('drain-vehicle-taxonomy', 5050, 12, 28285, 30, 0.1122, 43000, 45, 6, 0.225, 'supabase/migrations/20261215170200_taxonomy_replay_by_vehicle_id.sql'),
('qualify-bat-archived-sales', 3368, 4, 398, 20, 0.0122, 5000, 30, 6, 0.025, 'supabase/migrations/20261008001520_automate_bat_archived_sale_intake.sql'),
('qualify-retained-vin-references', 2019, 2, 313, 12, 0.0119, 5000, 18, 6, 0.024, 'supabase/migrations/20261008023725_retained_vin_reference_intake.sql'),
('project-retained-listing-properties', 2021, 4, 1043, 12, 0.0014, 5000, 18, 6, 0.01, 'supabase/migrations/20261008071324_retained_listing_property_intake.sql'),
('refresh-job-health', 335, 2, 55888, 2, 0.0106, 84000, 3, 6, 0.022, 'supabase/migrations/20261014090000_job_health_run_digest_and_assay_readings.sql'),
('map-public-cells-refresh', 28, 0, 210301, 1, 0.0022, 316000, 2, 36, 0.01, NULL),
('refresh-vehicle-name-dictionary', 7, 0, 57794, 1, 0.0003, 87000, 2, 48, 0.01, 'supabase/migrations/20261015010000_search_fuzzy_name_dictionary.sql'),
('refresh-source-target-landed', 7, 0, 160054, 1, 0.0011, 241000, 2, 48, 0.01, 'supabase/migrations/20261015020000_source_target_landed_fold.sql'),
('snapshot-stack-dominoes', 7, 1, 1150635, 1, 0.0053, 900000, 2, 48, 0.011, 'supabase/migrations/20261015063000_stack_dominoes_bands_retry_prices.sql'),
('bonhams-typesense-land', 674, 0, 209, 4, 0.0001, 5000, 6, 6, 0.01, 'supabase/migrations/20261015024500_schedule_bonhams_typesense_land.sql'),
('barnfinds-intake-batch', 1009, 1, 760, 6, 0.0018, 5000, 9, 6, 0.01, NULL),
('landing-depth-bat', 7, 0, 373, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-craigslist', 7, 0, 208, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-carsandbids', 7, 0, 274, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-mecum', 7, 0, 219, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-gooding', 7, 0, 706, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-barnfinds', 7, 0, 1519, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-classiccars', 7, 0, 220, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-hagerty', 7, 0, 92, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('landing-depth-bonhams', 7, 0, 173, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('mecum-upcoming-roster', 27, 0, 817, 1, 0.0000, 5000, 2, 38, 0.01, NULL),
('mecum-targets-landing', 2019, 2, 311, 12, 0.0005, 5000, 18, 6, 0.01, NULL),
('refresh-model-family-names', 7, 0, 17339, 1, 0.0001, 27000, 2, 48, 0.01, 'supabase/migrations/20261015090000_model_family_names.sql'),
('bonhams-lot-pages', 1012, 0, 542, 6, 0.0001, 5000, 9, 6, 0.01, 'supabase/migrations/20261015130000_schedule_bonhams_lot_pages.sql'),
('refresh-family-year-prices', 7, 0, 205191, 1, 0.0012, 308000, 2, 48, 0.01, 'supabase/migrations/20261015130000_family_year_prices.sql'),
('drain-completion-a', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-completion-b', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-completion-c', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('photo-pipeline-drain', 10100, 12, 529, 60, 0.0127, 5000, 90, 6, 0.026, NULL),
('photo-pipeline-reset-stuck', 167, 1, 40441, 1, 0.0011, 61000, 2, 7, 0.01, NULL),
('app-events-retention', 7, 0, 125, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('bat-import-queue-worker', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('account-deletion-worker', 674, 0, 759, 4, 0.0016, 5000, 6, 6, 0.01, 'supabase/migrations/20260611031500_account_deletion_cron.sql'),
('ebay-motors-sweep', 674, 0, 827, 4, 0.0002, 5000, 6, 6, 0.01, 'supabase/migrations/20261015200000_ebay_motors_browse_source_and_cron.sql'),
('ebay-motors-revisit', 7, 0, 2984, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261015200000_ebay_motors_browse_source_and_cron.sql'),
('drain-metric-a', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-metric-b', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-metric-c', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('poll-craigslist', 2020, 2, 582, 12, 0.0022, 5000, 18, 6, 0.01, 'supabase/migrations/20261015190000_craigslist_job_tier_feeds.sql'),
('pcarmarket-targets-landing', 1010, 0, 252, 6, 0.0002, 5000, 9, 6, 0.01, NULL),
('pcarmarket-targets-discover', 7, 0, 249, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('cars-and-bids-targets-landing', 2020, 2, 438, 12, 0.0022, 5000, 18, 6, 0.01, NULL),
('refresh-family-market', 7, 0, 175217, 1, 0.0015, 263000, 2, 48, 0.01, 'supabase/migrations/20261016003000_treemap_refresh_split.sql'),
('refresh-family-sales', 7, 0, 203499, 1, 0.0012, 306000, 2, 48, 0.01, 'supabase/migrations/20261016003000_treemap_refresh_split.sql'),
('drain-metric-slow', 2019, 2, 449, 12, 0.0005, 5000, 18, 6, 0.01, 'supabase/migrations/20261015220000_metric_drain_head_of_line.sql'),
('refresh-feed-rollups', 338, 1, 5440, 2, 0.0003, 9000, 3, 6, 0.01, 'supabase/migrations/20261016160000_feed_rollups.sql'),
('refresh-market-pulse-live', 2020, 2, 32192, 12, 0.0207, 49000, 18, 6, 0.042, 'supabase/migrations/20261016171000_market_pulse_live_snapshot.sql'),
('refresh-auction-calendar', 336, 0, 38678, 2, 0.0057, 59000, 3, 6, 0.012, 'supabase/migrations/20261016160000_auction_calendar_lots_read_model.sql'),
('compact-user-image-counts', 672, 0, 424, 4, 0.0001, 5000, 6, 6, 0.01, 'supabase/migrations/20261016202000_user_image_counts_triggers_retry.sql'),
('firecrawl-target-allocation-weekly', 445, 13, 60065, 12, 0.0032, 91000, 18, 6, 0.01, 'supabase/migrations/20261017010000_firecrawl_target_allocation.sql'),
('bonhams-upcoming-roster', 169, 0, 564, 1, 0.0000, 5000, 2, 6, 0.01, 'supabase/migrations/20261017010000_schedule_bonhams_upcoming_roster.sql'),
('broad-arrow-roster', 169, 0, 534, 1, 0.0000, 5000, 2, 6, 0.01, 'supabase/migrations/20261017020000_schedule_broad_arrow_roster.sql'),
('market-source-days', 7, 2, 120053, 1, 0.0008, 181000, 2, 48, 0.01, 'supabase/migrations/20261018030000_market_sources_board.sql'),
('market-source-hours', 169, 0, 12036, 1, 0.0005, 19000, 2, 6, 0.01, 'supabase/migrations/20261018032000_market_sources_rules_and_landing.sql'),
('broad-arrow-targets-landing', 1010, 2, 1449, 6, 0.0006, 5000, 9, 6, 0.01, NULL),
('firecrawl-balance-log', 167, 0, 501, 1, 0.0000, 5000, 2, 7, 0.01, 'supabase/migrations/20261018060000_firecrawl_balance_assay.sql'),
('refresh-family-share-movers', 27, 0, 97556, 1, 0.0012, 147000, 2, 38, 0.01, 'supabase/migrations/20261016211000_family_share_movers.sql'),
('sync-live-auctions-houses', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261019021000_live_auction_board_sync_health.sql'),
('job-market-health-snapshot', 7, 0, 22552, 1, 0.0001, 34000, 2, 48, 0.01, 'supabase/migrations/20261020160000_job_market_health.sql'),
('plan-b-listing-cache-refresh', 674, 0, 5694, 4, 0.0010, 9000, 6, 6, 0.01, 'supabase/migrations/20261020184000_requirement_plan_b_listing_cache.sql'),
('map-facts-recent', 168, 10, 300339, 1, 0.0173, 451000, 2, 6, 0.035, 'supabase/migrations/20261020220000_map_facts.sql'),
('map-facts-nightly', 7, 1, 1500033, 1, 0.0068, 900000, 2, 48, 0.014, 'supabase/migrations/20261020220000_map_facts.sql'),
('ebay-motors-census', 7, 0, 420, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261021090000_ebay_motors_census_cron.sql'),
('source-holdings-refresh', 7, 3, 1200111, 1, 0.0088, 900000, 2, 48, 0.018, 'supabase/migrations/20261021193000_source_holdings_fold.sql'),
('ebay-deletion-honour', 29, 0, 491, 1, 0.0000, 5000, 2, 35, 0.01, 'supabase/migrations/20261022030000_ebay_deletion_honour.sql'),
('ebay-motors-auctions', 673, 0, 234, 4, 0.0001, 5000, 6, 6, 0.01, 'supabase/migrations/20261022061500_ebay_motors_auctions_cron.sql'),
('ebay-motors-auctions-pass', 27, 0, 217, 1, 0.0000, 5000, 2, 38, 0.01, 'supabase/migrations/20261022061500_ebay_motors_auctions_cron.sql'),
('record-live-board-snapshot', 674, 0, 29361, 4, 0.0073, 45000, 6, 6, 0.015, 'supabase/migrations/20261022073000_live_board_snapshots.sql'),
('ebay-motors-bulk', 1010, 2, 274, 6, 0.0118, 5000, 9, 6, 0.024, 'supabase/migrations/20261022081500_ebay_motors_bulk_cron.sql'),
('cleanup-stale-listings', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('bat-seller-location', 3368, 5, 450, 20, 0.0122, 5000, 30, 6, 0.025, NULL),
('cited-evidence-accept', 166, 0, 393, 1, 0.0000, 5000, 2, 7, 0.01, 'supabase/migrations/20261023130000_cited_evidence_auto_accept.sql'),
('evidence-backfill-bf001', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('evidence-features-fe001', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('drain-listing-photo-summary-queue', 2019, 3, 21290, 13, 0.0133, 32000, 20, 6, 0.027, 'supabase/migrations/20261028080000_photo_summary_cron_timeout.sql'),
('link-books-to-vehicles', 169, 30, 55117, 1, 0.0045, 83000, 2, 6, 0.01, 'supabase/migrations/20261103140000_books_vehicle_provenance_linker.sql'),
('watch-vehicle-evidence', 168, 143, 1669, 1, 0.0001, 5000, 2, 6, 0.01, 'supabase/migrations/20261103170000_vehicle_evidence_watch_and_descriptions.sql'),
('refresh-template-descriptions', 336, 2, 1475, 2, 0.0017, 5000, 3, 6, 0.01, 'supabase/migrations/20261103170000_vehicle_evidence_watch_and_descriptions.sql'),
('analysis-retained-drain', 10100, 13, 459, 60, 0.0128, 5000, 90, 6, 0.026, 'supabase/migrations/20261030195337_drain_registered_retained_work.sql'),
('field-consensus-sweep', 3366, 38, 9131, 20, 0.0150, 14000, 30, 6, 0.03, NULL),
('sale-evidence-relationships', 672, 1, 1307, 4, 0.0020, 5000, 6, 6, 0.01, NULL),
('vin-ymm-evidence', 1009, 4, 8118, 6, 0.0033, 13000, 9, 6, 0.01, NULL),
('photo-pipeline-drain-b', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('profile-quality-scorecard-hourly', 27, 0, 90351, 1, 0.0010, 136000, 2, 38, 0.01, 'supabase/migrations/20261103210600_profile_quality_cron_v1.sql'),
('profile-fix-vpic-decode', 169, 0, 6627, 1, 0.0003, 10000, 2, 6, 0.01, 'supabase/migrations/20261103220100_profile_fix_vpic_cron_v1.sql'),
('auto_filing_audit_daily', 7, 0, 521, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261104001200_filing_audit.sql'),
('resolve-work-sessions-from-evidence', 167, 0, 1257, 1, 0.0001, 5000, 2, 7, 0.01, NULL),
('capture-sets-landing-tick', 1011, 0, 9405, 6, 0.0032, 15000, 9, 6, 0.01, 'supabase/migrations/20261109000300_capture_landing_pipeline.sql'),
('capture-sets-drain', 2021, 3, 31612, 12, 0.0140, 48000, 18, 6, 0.028, 'supabase/migrations/20261108140000_capture_sets_arrival_loop.sql'),
('clip-carrier-backfill', 1009, 0, 34795, 6, 0.0127, 53000, 9, 6, 0.026, 'supabase/migrations/20261111110000_vision_pool_library_sources.sql'),
('capture-review-sweep', 169, 28, 55071, 1, 0.0065, 83000, 2, 6, 0.014, 'supabase/migrations/20261111140000_capture_review_drain.sql'),
('fx_ecb_refresh_request', 5, 0, 393, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('fx_ecb_refresh_ingest', 5, 0, 3844, 1, 0.0000, 6000, 2, 48, 0.01, NULL),
('fx_fill_vehicle_events', 5, 0, 35734, 1, 0.0003, 54000, 2, 48, 0.01, NULL),
('fx_label_vehicle_sales', 5, 0, 68533, 1, 0.0005, 103000, 2, 48, 0.01, NULL),
('asset-lots-bonhams-walk', 1010, 3, 1362, 6, 0.0007, 5000, 9, 6, 0.01, 'supabase/migrations/20261108200000_asset_lot_walk.sql'),
('grade-closed-hammer-predictions', 27, 6, 55017, 1, 0.0018, 83000, 2, 38, 0.01, 'supabase/migrations/20261109012000_grade_closed_hammer_predictions_cadence.sql'),
('subscription-reader-watch', 168, 61, 654, 1, 0.0001, 5000, 2, 6, 0.01, 'supabase/migrations/20261112120000_subscription_reader_heartbeat.sql'),
('capture-documents-land-by-vin', 1011, 2, 50750, 6, 0.0173, 77000, 9, 6, 0.035, 'supabase/migrations/20261112130000_capture_documents_land_by_vin.sql'),
('photo-reading-flow-watch', 166, 56, 85758, 1, 0.0030, 129000, 2, 7, 0.01, 'supabase/migrations/20261113100000_photo_reading_flow_assay.sql'),
('photo-analysis-yield-hourly', 169, 6, 55012, 1, 0.0032, 83000, 2, 6, 0.01, 'supabase/migrations/20261113100000_photo_reading_flow_assay.sql'),
('image-stage-reconciler', 1009, 14, 30012, 6, 0.0103, 46000, 9, 6, 0.021, 'supabase/migrations/20261113110000_image_stage_receipts_reconciler.sql'),
('library-intake-watch', 7, 7, 476, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261114120000_library_intake_assay.sql'),
('fold-lot-order-books', 2021, 6, 17364, 12, 0.0086, 27000, 18, 6, 0.018, 'supabase/migrations/20261114130000_lot_order_book_fold.sql'),
('recycle-api-backends', 2019, 2, 178, 12, 0.0118, 5000, 18, 6, 0.024, 'supabase/migrations/20261116000000_recycle_api_backends.sql'),
('photo-gps-location', 169, 2, 52626, 1, 0.0050, 79000, 2, 6, 0.011, 'supabase/migrations/20261116001000_photo_gps_location_admission.sql'),
('visual-work-build-log-refresh', 673, 4, 24487, 4, 0.0055, 37000, 6, 6, 0.012, 'supabase/migrations/20261116030000_visual_work_refresh_15min.sql'),
('comment-summary-recent-closes', 1010, 2, 217, 6, 0.0118, 5000, 9, 6, 0.024, 'supabase/migrations/20261116053000_comment_summary_recent_closes_cron.sql'),
('photo-embedding-watch', 169, 23, 14682, 1, 0.0012, 23000, 2, 6, 0.01, 'supabase/migrations/20261120193000_photo_embedding_follows_landing.sql'),
('drain-class-price-queue', 5050, 9, 4729, 30, 0.0059, 8000, 45, 6, 0.012, 'supabase/migrations/20261121170000_class_price_queue_own_cron.sql'),
('coverage-miss-drain', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261114000000_coverage_miss_drain.sql'),
('bat-live-bid-catchup', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261114001000_bat_live_bid_freshness.sql'),
('spec-landing-drain-1', 10100, 13, 758, 60, 0.0134, 5000, 90, 6, 0.027, 'supabase/migrations/20261124021000_spec_landing_drain.sql'),
('spec-landing-drain-2', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261124021000_spec_landing_drain.sql'),
('spec-landing-drain-3', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261124021000_spec_landing_drain.sql'),
('data-set-public-counts', 169, 12, 120041, 1, 0.0132, 181000, 2, 6, 0.027, 'supabase/migrations/20261126033500_backfill_jobs_yield_to_auction_close.sql'),
('model-fold-tick', 5050, 177, 10005, 30, 0.0236, 16000, 45, 6, 0.048, 'supabase/migrations/20261124040000_model_fold_loop.sql'),
('model-fold-watch', 169, 88, 5063, 1, 0.0004, 8000, 2, 6, 0.01, 'supabase/migrations/20261124040000_model_fold_loop.sql'),
('spec-landing-autoqueue', 2020, 2, 794, 12, 0.0021, 5000, 18, 6, 0.01, 'supabase/migrations/20261124029000_spec_landing_autoqueue.sql'),
('receipt-itemise-retained', 169, 1, 9097, 1, 0.0006, 14000, 2, 6, 0.01, 'supabase/migrations/20261124203000_receipt_itemise_retained_lines.sql'),
('vehicle-spend-fold', 1010, 2, 1928, 6, 0.0122, 5000, 9, 6, 0.025, 'supabase/migrations/20261124224500_vehicle_spend_lines.sql'),
('field-evidence-settle-due', 1009, 58, 55197, 6, 0.0146, 83000, 9, 6, 0.03, 'supabase/migrations/20261124195400_settle_due_minute.sql'),
('receipt-line-edges-verify', 169, 0, 2927, 1, 0.0002, 5000, 2, 6, 0.01, 'supabase/migrations/20261124234000_receipt_line_edges.sql'),
('receipt-relations-fold', 169, 1, 11332, 1, 0.0009, 17000, 2, 6, 0.01, 'supabase/migrations/20261125013000_receipt_relations.sql'),
('vendor-organization-proposals', 7, 0, 8632, 1, 0.0000, 13000, 2, 48, 0.01, 'supabase/migrations/20261125021500_vendor_organization_proposals.sql'),
('private-row-exposure-watch', 169, 11, 22060, 1, 0.0019, 34000, 2, 6, 0.01, 'supabase/migrations/20261125235500_private_row_watch_budget.sql'),
('auction-comment-day-counts-reconcile', 7, 2, 10167, 1, 0.0001, 16000, 2, 48, 0.01, 'supabase/migrations/20261125144500_auction_comment_day_counts.sql'),
('auction-comment-day-counts-check', 7, 1, 312, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261125144500_auction_comment_day_counts.sql'),
('vehicle-labor-appraisal-seed', 337, 53, 55216, 2, 0.0113, 83000, 3, 6, 0.023, 'supabase/migrations/20261125153000_vehicle_labor_appraisal_fold.sql'),
('bat-settlement-rearm', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, 'supabase/migrations/20261125213500_bat_settlement_rearm.sql'),
('bat-live-stream-check', 2020, 6, 8484, 12, 0.0048, 13000, 18, 6, 0.01, 'supabase/migrations/20261125232500_bat_stream_probe.sql'),
('retained-projection-grade', 1685, 6, 7475, 10, 0.0150, 12000, 15, 6, 0.03, 'supabase/migrations/20261126063500_retained_projection_verdicts.sql'),
('asset-lot-coverage-cache-refresh', 85, 9, 55050, 1, 0.0033, 83000, 2, 12, 0.01, 'supabase/migrations/20261201045544_asset_lot_coverage_cache.sql'),
('resolve-marketplace-listing-vehicle', 2020, 322, 46383, 12, 0.0298, 70000, 18, 6, 0.06, NULL),
('price-basis-stamp', 7, 0, 2574, 1, 0.0000, 5000, 2, 48, 0.01, NULL),
('spec-project-drain', 1011, 23, 90016, 6, 0.0249, 136000, 9, 6, 0.05, NULL),
('pricing-v2-score', 337, 48, 55087, 2, 0.0107, 83000, 3, 6, 0.022, NULL),
('feedfix-idx-ae-srcurl', 0, 0, NULL, 0, 0.0000, 60000, 2, 48, 0.01, NULL),
('job-health-flow-fold', 1011, 20, 10001, 6, 0.0039, 16000, 9, 6, 0.01, 'supabase/migrations/20261125090700_job_health_alarms.sql'),
('job-health-runs-fold', 2020, 1, 801, 12, 0.0017, 5000, 18, 6, 0.01, 'supabase/migrations/20261125090700_job_health_alarms.sql'),
('hero-make-heat-refresh', 673, 2, 41408, 4, 0.0156, 63000, 6, 6, 0.032, 'supabase/migrations/20261126014500_hero_make_heat_fold.sql'),
('hero-make-heat-check', 674, 2, 654, 4, 0.0001, 5000, 6, 6, 0.01, 'supabase/migrations/20261126014500_hero_make_heat_fold.sql'),
('capture-set-members-agreement', 169, 14, 10094, 1, 0.0009, 16000, 2, 6, 0.01, 'supabase/migrations/20261126151500_capture_set_members.sql'),
('vic-sweep', 1011, 2, 6713, 6, 0.0027, 11000, 9, 6, 0.01, 'supabase/migrations/20261201213000_vehicle_identity_candidates_v1.sql'),
('bat-rep-lot-watch', 2021, 58, 30021, 12, 0.0196, 46000, 18, 6, 0.04, 'supabase/migrations/20261202162000_bat_rep_lot_watch.sql'),
('bat-rep-lot-watch-check', 673, 68, 20042, 4, 0.0140, 31000, 6, 6, 0.029, 'supabase/migrations/20261202162000_bat_rep_lot_watch.sql'),
('refresh-for-sale-count', 170, 0, 70984, 1, 0.0077, 107000, 2, 6, 0.016, 'supabase/migrations/20261202193500_feed_refresh_cadence_and_rollup_split.sql'),
('owned-lot-comment-capture', 2020, 28, 28953, 12, 0.0130, 44000, 18, 6, 0.027, 'supabase/migrations/20261202050000_lot_comment_answers.sql'),
('code-reading-retire-drain', 413, 1, 8929, 4, 0.0058, 14000, 6, 6, 0.012, NULL),
('popup-make-stats-refresh', 169, 10, 290029, 1, 0.0203, 436000, 2, 6, 0.041, NULL),
('lot-inbox-sync', 2019, 24, 28976, 12, 0.0196, 44000, 18, 6, 0.04, 'supabase/migrations/20261202201500_lot_inbox.sql'),
('lot-inbox-alert', 1009, 4, 939, 6, 0.0012, 5000, 9, 6, 0.01, 'supabase/migrations/20261202201500_lot_inbox.sql'),
('market-stats-cache-refresh', 7, 0, 138554, 1, 0.0010, 208000, 2, 48, 0.01, NULL),
('bat-catalog-read-sweep', 1010, 0, 8788, 6, 0.0027, 14000, 9, 6, 0.01, 'supabase/migrations/20261203013000_bat_catalog_read_sweep.sql'),
('image-near-duplicate-link', 338, 0, 906, 2, 0.0001, 5000, 3, 6, 0.01, 'supabase/migrations/20261203014500_near_duplicate_link_cron_batch_10.sql'),
('listing-place-facebook', 1010, 3, 32690, 6, 0.0125, 50000, 9, 6, 0.026, 'supabase/migrations/20261203033000_listing_place_writers.sql'),
('listing-place-classiccars', 1010, 3, 10969, 6, 0.0026, 17000, 9, 6, 0.01, 'supabase/migrations/20261203035500_listing_place_writers_batch_sizes.sql'),
('listing-place-dealers', 673, 2, 14902, 4, 0.0024, 23000, 6, 6, 0.01, 'supabase/migrations/20261203035500_listing_place_writers_batch_sizes.sql'),
('vehicle-place-search-walk', 674, 7, 55015, 4, 0.0109, 83000, 6, 6, 0.022, 'supabase/migrations/20261203041500_vehicle_place_search_walk_cadence.sql'),
('card-numbers', 2019, 3, 5720, 13, 0.0038, 9000, 20, 6, 0.01, 'supabase/migrations/20261202233000_card_frame_zones.sql'),
('classified-asks-live-fold', 1009, 165, 50072, 6, 0.0281, 76000, 9, 6, 0.057, 'supabase/migrations/20261215170400_live_only_objects.sql'),
('card-claims', 2525, 5, 6126, 15, 0.0044, 10000, 23, 6, 0.01, 'supabase/migrations/20261203045300_vehicle_card_claims.sql'),
('vehicle-sitemap-slices', 1011, 2, 39626, 6, 0.0152, 60000, 9, 6, 0.031, 'supabase/migrations/20261203081347_vehicle_sitemap_slices.sql'),
('card-face-fold', 1008, 131, 50162, 6, 0.0286, 76000, 9, 6, 0.058, 'supabase/migrations/20261203120500_card_face_fold.sql'),
('craigslist-search-cards', 2021, 3, 621, 12, 0.0012, 5000, 18, 6, 0.01, 'supabase/migrations/20261203194100_craigslist_search_card_asks.sql'),
('instagram-connection-health', 169, 2, 4081, 1, 0.0001, 7000, 2, 6, 0.01, 'supabase/migrations/20261203201300_instagram_connection_health.sql'),
('bonhams-car-census', 7, 0, 320, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261204010500_bonhams_car_census_cron.sql'),
('make-resolve-sweep', 672, 1, 4656, 4, 0.0015, 7000, 6, 6, 0.01, 'supabase/migrations/20261204020500_make_sweep_unresolved_index.sql'),
('card-cohort-fold', 336, 19, 50027, 2, 0.0089, 76000, 3, 6, 0.018, 'supabase/migrations/20261204143000_card_cohort_dress_cabinet_fold.sql'),
('cron-notice-risk-watch', 169, 169, 21112, 1, 0.0022, 32000, 2, 6, 0.01, 'supabase/migrations/20261204213100_cron_notice_risk_prefix_and_watch.sql'),
('map-listing-catalog', 60182, 346, 9185, 359, 0.0613, 14000, 539, 6, 0.123, 'supabase/migrations/20261205001000_map_listing_cohort.sql'),
('derive-work-sessions-due', 337, 1, 79773, 2, 0.0073, 120000, 3, 6, 0.015, 'supabase/migrations/20261204201500_vehicle_work_now.sql'),
('card-county-fold', 673, 99, 55131, 4, 0.0236, 83000, 6, 6, 0.048, 'supabase/migrations/20261204203500_card_cabinets_and_county.sql'),
('extract-joopiter-poll', 336, 0, 763, 2, 0.0000, 5000, 3, 6, 0.01, 'supabase/migrations/mig.sql'),
('model-fold-slow', 10100, 10, 11761, 60, 0.0212, 18000, 90, 6, 0.043, 'supabase/migrations/20261208220200_model_fold_slow_lane_gb15.sql'),
('mecum-reverify-corroborate', 168, 30, 55034, 1, 0.0096, 83000, 2, 6, 0.02, 'supabase/migrations/20261208231500_mecum_settle_and_reverify_trust.sql'),
('mecum-settle-requeue', 169, 0, 9074, 1, 0.0004, 14000, 2, 6, 0.01, 'supabase/migrations/20261208231500_mecum_settle_and_reverify_trust.sql'),
('mecum-reverify-enqueue', 337, 0, 353, 2, 0.0001, 5000, 3, 6, 0.01, 'supabase/migrations/20261208231500_mecum_settle_and_reverify_trust.sql'),
('field-evidence-source-type-assay', 169, 8, 20019, 1, 0.0007, 31000, 2, 6, 0.01, 'supabase/migrations/20261215170400_live_only_objects.sql'),
('mecum-settle-requeue-stuck', 7, 0, 298874, 1, 0.0013, 449000, 2, 48, 0.01, 'supabase/migrations/20261209235300_mecum_requeue_stuck_lots.sql'),
('gooding-settle-enqueue', 7, 0, 34291, 1, 0.0002, 52000, 2, 48, 0.01, 'supabase/migrations/20261209181100_gooding_rm_settle_backfill.sql'),
('gooding-settle-sold-lots', 2021, 3, 1162, 12, 0.0013, 5000, 18, 6, 0.01, 'supabase/migrations/20261209181100_gooding_rm_settle_backfill.sql'),
('rmsothebys-backfill-2026', 1010, 0, 365, 6, 0.0001, 5000, 9, 6, 0.01, 'supabase/migrations/20261209181100_gooding_rm_settle_backfill.sql'),
('post-auction-close-sweep', 2020, 3, 1544, 12, 0.0026, 5000, 18, 6, 0.01, 'supabase/migrations/20261209283000_post_auction_close_wiring.sql'),
('tmp-mecum-price-promote', 10100, 13, 6111, 60, 0.0235, 10000, 90, 6, 0.047, NULL),
('sync-live-cc', 1009, 2, 339, 6, 0.0004, 5000, 9, 6, 0.01, NULL),
('sync-live-pcarmarket', 2021, 4, 1004, 12, 0.0007, 5000, 18, 6, 0.01, NULL),
('sync-live-bonhams', 674, 1, 627, 4, 0.0008, 5000, 6, 6, 0.01, NULL),
('sync-live-broad-arrow', 673, 3, 899, 4, 0.0012, 5000, 6, 6, 0.01, NULL),
('sync-live-gooding', 672, 0, 290, 4, 0.0001, 5000, 6, 6, 0.01, NULL),
('mecum-reverify-drain-b', 1853, 2, 466, 11, 0.0021, 5000, 17, 6, 0.01, 'supabase/migrations/20261215170400_live_only_objects.sql'),
('pricing-v3-score', 2019, 159, 180545, 12, 0.1550, 271000, 18, 6, 0.311, 'supabase/migrations/20261209270000_pricing_v3_coverage_and_promote_gate.sql'),
('pricing-v3-promote', 168, 3, 118339, 2, 0.0102, 178000, 3, 6, 0.021, 'supabase/migrations/20261209270000_pricing_v3_coverage_and_promote_gate.sql'),
('dashboard-refresh-catchup', 169, 0, 321255, 1, 0.0130, 482000, 2, 6, 0.027, 'supabase/migrations/20261209161000_dashboard_refresh_catchup.sql'),
('house-sales-fx-usd', 673, 54, 45027, 4, 0.0171, 68000, 6, 6, 0.035, 'supabase/migrations/20261209310000_house_sales_fx_usd.sql'),
('listing-obs-backfill', 2019, 985, 31151, 12, 0.0331, 47000, 18, 6, 0.067, 'supabase/migrations/20261209280000_listing_observation_layer.sql'),
('listing-patterns', 29, 0, 24182, 1, 0.0006, 37000, 2, 35, 0.01, 'supabase/migrations/20261209280000_listing_observation_layer.sql'),
('bonhams-settle-ended', 673, 2, 483, 4, 0.0118, 5000, 6, 6, 0.024, 'supabase/migrations/20261210031700_settle_ended_house_lots.sql'),
('gooding-settle-ended', 169, 0, 664, 1, 0.0000, 5000, 2, 6, 0.01, 'supabase/migrations/20261210031700_settle_ended_house_lots.sql'),
('collecting-cars-results-recent', 336, 1, 318, 2, 0.0001, 5000, 3, 6, 0.01, NULL),
('collecting-cars-results-backfill', 1010, 0, 317, 6, 0.0001, 5000, 9, 6, 0.01, NULL),
('collecting-cars-results-unsold', 337, 2, 1460, 2, 0.0001, 5000, 3, 6, 0.01, NULL),
('cars-and-bids-discover-daily', 7, 0, 222, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261209330000_cnb_ended_backfill_cron.sql'),
('bj-docket-sync', 2021, 6, 1009, 12, 0.0009, 5000, 18, 6, 0.01, 'supabase/migrations/20261209312000_bj_docket_api_sync.sql'),
('bj-docket-events', 169, 0, 990, 1, 0.0000, 5000, 2, 6, 0.01, 'supabase/migrations/20261209312000_bj_docket_api_sync.sql'),
('fold-bat-witnessed-sales', 7, 1, 600829, 1, 0.0027, 900000, 2, 48, 0.01, 'supabase/migrations/20261210052100_fold_bat_witnessed_sales.sql'),
('record-market-day-snapshot', 7, 0, 2908, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261210043700_market_day_snapshots.sql'),
('refresh-sale-event-coverage', 6, 0, 431658, 1, 0.0018, 648000, 2, 48, 0.01, 'supabase/migrations/20261210071100_sale_event_coverage.sql'),
('mecum-sale-roster', 6, 0, 168, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261210071100_sale_event_coverage.sql'),
('model-name-decode', 2902, 7, 25084, 20, 0.0107, 38000, 30, 6, 0.022, 'supabase/migrations/20261213030300_model_text_vocab_batch1.sql'),
('refresh-market-settling-days', 145, 2, 121891, 1, 0.0188, 183000, 2, 7, 0.038, 'supabase/migrations/20261210113300_market_pace_series.sql'),
('vehicle-model-text-decode', 1586, 69, 50027, 30, 0.0423, 76000, 45, 6, 0.085, 'supabase/migrations/20261213131100_vehicle_model_text_decode_cadence.sql'),
('sbx-wayback-batch', 685, 1, 253, 6, 0.0118, 5000, 9, 6, 0.024, 'supabase/migrations/20261209313000_sbx_wayback_backfill.sql'),
('bonhams-sale-roster', 5, 0, 169, 1, 0.0000, 5000, 2, 48, 0.01, 'supabase/migrations/20261210203300_market_gate_bonhams_and_settling.sql'),
('island-fold-stays', 88, 1, 166336, 2, 0.0228, 250000, 3, 12, 0.046, 'supabase/migrations/20261210235000_island_fold_stays.sql'),
('vehicle-parse-defects', 4, 0, 84234, 1, 0.0005, 127000, 2, 48, 0.01, 'supabase/migrations/20261213031100_vehicle_parse_defect_gauge.sql'),
('marketplace-listing-dangling-enqueue', 330, 2, 70392, 4, 0.0280, 106000, 6, 6, 0.056, 'supabase/migrations/20261213055100_marketplace_listing_dangling_enqueue.sql'),
('vehicle-parse-repair-sweep', 571, 42, 45089, 116, 0.0268, 68000, 174, 6, 0.054, 'supabase/migrations/20261213061100_vehicle_parse_repair_identity_rules.sql'),
('vehicle-parse-repair', 1300, 89, 30149, 151, 0.0211, 46000, 227, 6, 0.043, 'supabase/migrations/20261213061100_vehicle_parse_repair_identity_rules.sql'),
('make-model-terminal-snapshot', 492, 1, 26623, 6, 0.0175, 40000, 9, 6, 0.036, 'supabase/migrations/20261213083100_make_model_terminal_snapshot.sql'),
('refresh-search-suggest', 3, 0, 27630, 1, 0.0002, 42000, 2, 48, 0.01, 'supabase/migrations/20261213120900_search_suggest_table.sql'),
('popup-source-intel-refresh', 76, 0, 93217, 2, 0.0056, 140000, 3, 14, 0.012, 'supabase/migrations/20261213171900_popup_source_refresh_hourly.sql'),
('vehicle-parse-repair-pages', 444, 1, 1687, 6, 0.0007, 5000, 9, 6, 0.01, 'supabase/migrations/20261213161700_parse_repair_bat_page_title_year.sql'),
('ops-session-guard', 13239, 3, 159, 180, 0.0126, 5000, 270, 6, 0.026, 'supabase/migrations/20261213162300_ops_session_guard.sql'),
('gm-truck-nomenclature-decode', 883, 20, 23053, 12, 0.0131, 35000, 18, 6, 0.027, 'supabase/migrations/20261213204100_gm_truck_tick_skip_record.sql'),
('model-group-resolve', 870, 1, 8496, 12, 0.0083, 13000, 18, 6, 0.017, 'supabase/migrations/20261213182300_model_group_resolve_every_5_min.sql'),
('gm-truck-cohort-refresh', 73, 2, 25004, 1, 0.0014, 38000, 2, 14, 0.01, 'supabase/migrations/20261213184700_gm_truck_cohort_reader.sql'),
('gm-truck-acceptance', 3, 0, 8262, 1, 0.0001, 13000, 2, 48, 0.01, 'supabase/migrations/20261213184700_gm_truck_cohort_reader.sql'),
('taxonomy-replay-by-vehicle-id', 199, 0, 221, 6, 0.0001, 5000, 9, 6, 0.01, 'supabase/migrations/20261215170200_taxonomy_replay_by_vehicle_id.sql'),
('agent-usage-tick', 168, 1, 13321, 6, 0.0034, 20000, 9, 6, 0.01, 'supabase/migrations/20261215131500_agent_usage.sql'),
('agent-usage-watch', 28, 0, 1924, 1, 0.0001, 5000, 2, 36, 0.01, 'supabase/migrations/20261215143000_api_usage_per_call.sql'),
('field-evidence-provenance-backfill', 2578, 65, 40016, 120, 0.0712, 61000, 180, 6, 0.143, 'supabase/migrations/20261215201500_claim_provenance.sql'),
('reference-table-registry-assay', 22, 0, 1844, 1, 0.0001, 5000, 2, 46, 0.01, 'supabase/migrations/20261215204500_reference_citations.sql');

WITH src AS (
  SELECT j.jobid, j.jobname, j.schedule, j.active, j.command, s.runs_7d, s.failed_7d, s.p95_ms, s.peak_hour_runs,
         s.peak_day_share, s.max_runtime_ms, s.max_runs_per_hour, s.window_hours, s.max_db_share, s.defined_in,
         (regexp_match(j.command, '/functions/v1/([A-Za-z0-9_-]+)'))[1] AS edge,
         (regexp_match(j.command, '(?:select|perform)\s+(?:public\.)?([a-z_][a-z0-9_]*)\s*\(', 'i'))[1] AS fn
    FROM cron.job j LEFT JOIN gb32_seed s ON s.jobname = j.jobname
), described AS (
  SELECT src.*,
         (SELECT left(obj_description(p.oid, 'pg_proc'), 600) FROM pg_proc p
           WHERE p.pronamespace = 'public'::regnamespace AND p.proname = src.fn
             AND obj_description(p.oid, 'pg_proc') IS NOT NULL ORDER BY p.oid LIMIT 1) AS fn_comment
    FROM src
)
INSERT INTO public.job_registry (jobname, invokes, edge_function, owner, purpose, purpose_source, defined_in, failure_is_signal,
  max_runtime_ms, max_runs_per_hour, max_failure_rate, failure_window, min_runs_for_rate, max_daily_db_share,
  budget_basis, budget_set_by, status, paused_reason, paused_at, paused_by)
SELECT d.jobname,
       CASE WHEN d.edge IS NULL THEN 'sql' ELSE 'edge_http' END, d.edge,
       'skylar',
       CASE WHEN d.edge IS NOT NULL THEN format('Calls the %s edge function over net.http_post on schedule %s.', d.edge, d.schedule)
            WHEN d.fn_comment IS NOT NULL THEN d.fn_comment
            ELSE format('Runs %s on schedule %s.', left(regexp_replace(d.command, '\s+', ' ', 'g'), 300), d.schedule) END,
       CASE WHEN d.edge IS NULL AND d.fn_comment IS NOT NULL THEN 'function_comment' ELSE 'derived_from_command' END,
       d.defined_in,
       (d.jobname ~* '(watch|assay|alarm|health|probe|sentinel|monitor|check)' OR coalesce(d.fn, '') ~* '^(assay_|check_)'),
       coalesce(d.max_runtime_ms, 60000), coalesce(d.max_runs_per_hour, 2), 0.34,
       make_interval(hours => coalesce(d.window_hours, 48)), 3, coalesce(d.max_db_share, 0.01),
       CASE WHEN d.runs_7d > 0 THEN format(
         'gb32 seed 2026-12-16 from cron.job_run_details 2026-12-09 18:17Z..2026-12-16 19:30Z: %s runs, %s failed, worst daily p95 %s ms, peak %s runs in one hour, peak daily DB-time share %s. Budget: runtime 1.5x p95, runs/hour 1.5x peak, window 6 scheduled periods (6-48 h), failure rate 0.34 (policy: more than one run in three), DB share 2x peak day.',
         d.runs_7d, d.failed_7d, coalesce(d.p95_ms::text, 'n/a'), d.peak_hour_runs, d.peak_day_share)
       ELSE 'gb32 seed 2026-12-16: no finished runs in cron.job_run_details 2026-12-09..16; default budget (60 s runtime, 2 runs/hour, 48 h window, 0.34 failure rate, 1% DB share) until its owner sets one with job_registry_set_budget().' END,
       'gb32 migration 20261216203000_cron_governor_observe',
       CASE WHEN d.active THEN 'active' ELSE 'paused_by_human' END,
       CASE WHEN NOT d.active THEN 'cron.job.active was false when the registry was seeded (2026-12-16)' END,
       CASE WHEN NOT d.active THEN now() END,
       CASE WHEN NOT d.active THEN 'pre-governor (cron.job.active=false)' END
  FROM described d
ON CONFLICT (jobname) DO NOTHING;

SELECT public.job_registry_register('job-governor-tick', 'skylar',
  'Folds new pg_cron runs into job_run_hourly and pauses (or, in observe mode, flags) jobs that break their registered budget or are not registered.',
  30000, 15, 0.34, interval '6 hours', 0.02,
  'gb32: 12 runs/hour by schedule; reads about 170 runs per tick by runid; 30 s cap is 10x the expected run.',
  'gb32 migration 20261216203000_cron_governor_observe', false, 3, 'supabase/migrations/20261216203000_cron_governor_observe.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'job-governor-tick');
SELECT public.job_registry_register('job-cost-daily-rollup', 'skylar',
  'Writes yesterday''s per-job cost ledger (runs, failures, total and p95 run time, share of cron run time) into job_cost_daily.',
  60000, 2, 0.34, interval '48 hours', 0.02,
  'gb32: once a day; a measured one-day aggregate of cron.job_run_details took 2-6 s (2026-12-16).',
  'gb32 migration 20261216203000_cron_governor_observe', false, 1, 'supabase/migrations/20261216203000_cron_governor_observe.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'job-cost-daily-rollup');

DO $reg$
BEGIN
  IF to_regproc('public.register_reference_table') IS NOT NULL THEN
    PERFORM public.register_reference_table('job_registry', 'enforced', 'policy', 'budget_basis', NULL, NULL);
  END IF;
END
$reg$;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('job-governor-tick', '*/5 * * * *',
      'SET client_min_messages = error; SET statement_timeout = ''45s''; SET lock_timeout = ''5s''; SELECT public.job_governor_tick();');
    PERFORM cron.schedule('job-cost-daily-rollup', '25 0 * * *',
      'SET client_min_messages = error; SET statement_timeout = ''55s''; SET lock_timeout = ''5s''; SELECT public.job_cost_rollup();');
  END IF;
END
$cron$;

COMMIT;
