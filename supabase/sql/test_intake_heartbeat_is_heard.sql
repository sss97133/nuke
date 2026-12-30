-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_heartbeat -f this-file.sql
-- Proves 20261230020500: the intake watcher finishes when intake stops, and each finding opens and closes its own episode.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, active boolean);
CREATE TABLE cron.job_run_details (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source text, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.listing_feeds (id uuid PRIMARY KEY, last_error text);
CREATE TABLE public.admin_notifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), notification_type text, title text, message text,
  action_required text, priority integer, metadata jsonb, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.job_health_alarm_rules (jobname text PRIMARY KEY, alarm_after interval NOT NULL, report_keys text[] NOT NULL DEFAULT '{}', basis text NOT NULL);
CREATE TABLE public.job_health_failures (jobname text, check_key text CHECK (check_key ~ '^item:[a-z0-9_-]+$'), first_failed_at timestamptz,
  last_seen_at timestamptz, last_reading jsonb, cleared_at timestamptz);
CREATE FUNCTION public.assay_vehicle_metric_fold() RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"status": "passed"}'::jsonb $$;
CREATE FUNCTION public.get_pipeline_pulse_24h() RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
-- The episode writer, as 20261125090700 defines it.
CREATE FUNCTION public.job_health_failure_step(p_jobname text, p_check text, p_failed boolean, p_at timestamptz, p_reading jsonb) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  IF p_failed THEN
    UPDATE public.job_health_failures SET last_seen_at = greatest(last_seen_at, p_at), last_reading = p_reading WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL;
    IF NOT FOUND THEN INSERT INTO public.job_health_failures VALUES (p_jobname, p_check, p_at, p_at, p_reading); END IF;
  ELSE
    UPDATE public.job_health_failures SET cleared_at = greatest(p_at, last_seen_at) WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL;
  END IF;
END $f$;

-- The watcher as it stood live on 2026-12-29 (20261004040221).
CREATE OR REPLACE FUNCTION public.pipeline_heartbeat()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  p jsonb;
  new_non_unknown bigint;
  unknown_new bigint;
  vegas_err text;
  reasons text[] := '{}';
  cron_reasons text[] := '{}';
BEGIN
  -- ── Cron alarm (2026-09-27) ──────────────────────────────────────────────────
  BEGIN
    WITH metric_assay AS MATERIALIZED (
      SELECT public.assay_vehicle_metric_fold() AS reading
      WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'drain-vehicle-derived-queues' AND active)
    ), m AS (SELECT max(runid) AS r FROM cron.job_run_details),
    runs AS (
      SELECT d.jobid, d.status, d.start_time,
             row_number() OVER (PARTITION BY d.jobid ORDER BY d.runid DESC) AS rn
      FROM cron.job_run_details d, m
      WHERE d.runid > m.r - 12000
    ),
    first_ok AS (
      SELECT jobid, min(rn) AS rn FROM runs WHERE status <> 'failed' GROUP BY jobid
    ),
    streak AS (
      SELECT r.jobid, count(*) AS n
      FROM runs r LEFT JOIN first_ok f USING (jobid)
      WHERE r.status = 'failed' AND r.rn < coalesce(f.rn, 2147483647)
      GROUP BY r.jobid
    ),
    day AS (
      SELECT jobid,
             count(*) AS runs_24h,
             count(*) FILTER (WHERE status = 'failed') AS failed_24h
      FROM runs
      WHERE start_time > now() - interval '24 hours'
      GROUP BY jobid
    )
    SELECT coalesce(array_agg(f.reason ORDER BY f.jobid, f.reason), '{}')
    INTO cron_reasons
    FROM (
      SELECT j.jobid, format('cron_failing:%s %s/%s in 24h (streak %s)',
        j.jobname, day.failed_24h, day.runs_24h, coalesce(s.n, 0)) AS reason
      FROM cron.job j
      JOIN day ON day.jobid = j.jobid
      LEFT JOIN streak s ON s.jobid = j.jobid
      WHERE j.active AND day.runs_24h >= 4
        AND (day.failed_24h * 2 > day.runs_24h OR coalesce(s.n, 0) >= 20)
      UNION ALL
      SELECT j.jobid, format('fold_assay:%s %s (%s)', j.jobname,
        a.reading->>'status', a.reading->'reasons')
      FROM cron.job j CROSS JOIN metric_assay a
      WHERE j.jobname = 'drain-vehicle-derived-queues' AND j.active
        AND a.reading->>'status' IN ('failed','partial','unavailable')
      UNION ALL
      SELECT j.jobid, 'fold_worker_no_run_15m:drain-vehicle-derived-queues'
      FROM cron.job j
      WHERE j.jobname = 'drain-vehicle-derived-queues' AND j.active
        AND NOT EXISTS (SELECT 1 FROM runs r WHERE r.jobid = j.jobid
          AND r.start_time > statement_timestamp() - interval '15 minutes')
    ) f;
  EXCEPTION WHEN others THEN
    -- The reading failing is itself a finding, never a silent pass.
    cron_reasons := ARRAY['cron_health_reading_failed: ' || SQLERRM];
  END;

  IF array_length(cron_reasons, 1) IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM admin_notifications
    WHERE notification_type = 'system_alert'
      AND metadata->>'kind' = 'cron_health'
      AND created_at > now() - interval '24 hours'
  ) THEN
    INSERT INTO admin_notifications (notification_type, title, message, action_required, priority, metadata)
    VALUES (
      'system_alert',
      'Cron health: ' || array_length(cron_reasons, 1) || ' finding(s)',
      array_to_string(cron_reasons, '; ')
        || '. Ledger: docs/ledger/CRON_LEDGER.md (npm run ledger:facts). Pause: select cron.alter_job(job_id := <id>, active := false).',
      'system_action', 2,
      jsonb_build_object('kind', 'cron_health', 'reasons', to_jsonb(cron_reasons)));
  END IF;

  -- ── Intake heartbeat (unchanged from 20260702003000) ─────────────────────────
  -- Alarm signals computed DIRECTLY (cheap: vehicles-24h brin, listing_feeds tiny).
  -- The alarm must never depend on the full reading surviving.
  SELECT count(*) INTO new_non_unknown
  FROM vehicles
  WHERE created_at > now() - interval '24 hours'
    AND COALESCE(source, 'unknown') <> 'unknown';

  SELECT count(*) INTO unknown_new
  FROM vehicles
  WHERE source = 'unknown' AND created_at > now() - interval '24 hours';

  SELECT last_error INTO vegas_err
  FROM listing_feeds WHERE id = '46b8373b-2454-4cbb-926c-7646c90e560d';

  IF new_non_unknown = 0 THEN
    reasons := reasons || 'no_new_non_unknown_vehicles_24h';
  END IF;
  IF unknown_new > 0 THEN
    reasons := reasons || format('unknown_source_new_24h=%s', unknown_new);
  END IF;
  IF vegas_err IS NOT NULL THEN
    reasons := reasons || 'vegas_feed_last_error_present';
  END IF;

  -- Pulse snapshot is opportunistic context, never a dependency.
  BEGIN
    p := public.get_pipeline_pulse_24h();
  EXCEPTION WHEN others THEN
    p := jsonb_build_object('pulse_error', SQLERRM);
    reasons := reasons || 'pulse_reading_failed';
  END;

  IF array_length(reasons, 1) IS NULL THEN
    RETURN;  -- healthy, stay silent
  END IF;

  IF EXISTS (
    SELECT 1 FROM admin_notifications
    WHERE notification_type = 'system_alert'
      AND metadata->>'kind' = 'pipeline_heartbeat'
      AND created_at > now() - interval '24 hours'
  ) THEN
    RETURN;
  END IF;

  INSERT INTO admin_notifications (notification_type, title, message, action_required, priority, metadata)
  VALUES (
    'system_alert',
    'Pipeline heartbeat: ' || array_to_string(reasons, ', '),
    'Dead-man heartbeat tripped. Reasons: ' || array_to_string(reasons, '; ')
      || '. Pulse snapshot (or its error) in metadata.pulse.',
    'system_action', 2,
    jsonb_build_object('kind', 'pipeline_heartbeat', 'reasons', to_jsonb(reasons), 'pulse', p));
END;
$function$;

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION public.t_open() RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(check_key, ' ' ORDER BY check_key), '') FROM public.job_health_failures WHERE cleared_at IS NULL $$;

INSERT INTO public.listing_feeds VALUES ('46b8373b-2454-4cbb-926c-7646c90e560d', NULL);
SELECT public.t_assert(public.t_error('SELECT public.pipeline_heartbeat()') LIKE 'malformed array literal%', 'as it stood, it crashed when no vehicle had arrived');

\ir ../migrations/20261230020500_intake_heartbeat_is_heard.sql
\ir ../migrations/20261230020500_intake_heartbeat_is_heard.sql

SELECT public.pipeline_heartbeat();
SELECT public.t_assert(public.t_open() = 'item:no_new_vehicles', 'no vehicle in 24 hours is an episode: ' || public.t_open());
SELECT public.t_assert((SELECT count(*) = 1 AND max(title) = 'Pipeline heartbeat: no_new_non_unknown_vehicles_24h' FROM public.admin_notifications), 'and still a notice');
SELECT public.t_assert((SELECT last_reading ->> 'status' = 'failed' AND (last_reading ->> 'new_24h')::int = 0 FROM public.job_health_failures), 'with its number');

INSERT INTO public.vehicles (source) VALUES ('craigslist'), ('unknown');
UPDATE public.listing_feeds SET last_error = 'feed answered 403';
CREATE OR REPLACE FUNCTION public.get_pipeline_pulse_24h() RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'pulse timed out'; END $$;
SELECT public.pipeline_heartbeat();
SELECT public.t_assert(public.t_open() = 'item:pulse_unreadable item:unknown_source item:vegas_feed_error', 'vehicles arrived, three other findings opened: ' || public.t_open());
-- Fractional seconds can contain 403. Verify every public field against the expected reading.
SELECT public.t_assert((SELECT last_seen_at IS NOT NULL AND last_reading = jsonb_build_object(
    'status', 'failed', 'reason', 'vegas_feed_error', 'new_24h', 1, 'unknown_24h', 1, 'checked_at', last_seen_at)
  FROM public.job_health_failures WHERE check_key = 'item:vegas_feed_error'),
  'the public ticket contains only the approved feed status, counts and check time');
SELECT public.t_assert((SELECT count(*) FROM public.admin_notifications) = 1, 'one notice a day, as before');

DELETE FROM public.vehicles WHERE source = 'unknown';
UPDATE public.listing_feeds SET last_error = NULL;
CREATE OR REPLACE FUNCTION public.get_pipeline_pulse_24h() RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
SELECT public.pipeline_heartbeat();
SELECT public.t_assert(public.t_open() = '', 'all well closes them all: ' || public.t_open());
SELECT public.t_assert((SELECT alarm_after = interval '6 hours' FROM public.job_health_alarm_rules WHERE jobname = 'pipeline-heartbeat'), 'the rule row is there');
