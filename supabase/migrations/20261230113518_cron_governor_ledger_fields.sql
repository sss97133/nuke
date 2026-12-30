-- Fill missing descriptions only. See 20261216203000_cron_governor_observe.sql,
-- 20261230005300_job_run_alarm_default.sql and scripts/discovery/purpose-review.sql.
-- The live tick on 2026-12-30 also records the denominator used for db_share.
-- Serialize the check and COMMENT against concurrent comments while allowing ordinary writes.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
LOCK TABLE public.job_governor_ledger IN SHARE UPDATE EXCLUSIVE MODE;

DO $docs$
DECLARE r record; prior text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('id', 'Identity of one ledger entry. job_health_runs_fold reads the highest id among pause and resume actions for a job name. This is separate from the cron job ID and run ID.'),
    ('at', 'Server time the ledger entry was recorded. For the same job ID and name, purpose-review.sql reads the latest at, breaking ties by id. Check v_job_health for the run time.'),
    ('jobname', 'Name used by job_registry. An asterisk (*) marks a governor mode change. Check the current job ID and command before attributing a measurement to this name.'),
    ('jobid', 'cron.job.jobid when the writer identified a schedule. Registration, budget and mode entries omit it. A manual pause can also lack a matching schedule.'),
    ('action', 'would_pause records a warning. paused disables the schedule. paused_by_human records a pause request applied to the registry. synced_external_pause records a schedule already off. resumed enables scheduling. Check the next run and its output separately.'),
    ('mode', 'observe or enforce at the governor tick, or the new setting for mode_changed. Registry changes and explicit pause and resume calls leave this null.'),
    ('breaches', 'All rules that triggered would_pause or paused, including missing registration and resumption outside the governor. Empty for other actions. Use this array to identify multiple causes.'),
    ('evidence', 'Details depend on the action. Registration records limits, budget_set records old and new limits, and a breach records the inputs used. For db_share, share_24h uses share_denom_ms when recorded. raw_share_24h uses total_ms_24h. Older entries can lack these details.'),
    ('actor', 'Attribution supplied by the writer. A governor tick records job_governor. Other paths accept an actor label or use a session default. The label alone cannot verify a person''s identity.'),
    ('reason', 'Optional explanation, such as a budget basis or a reason for pausing. purpose-review.sql extracts a budget limit only from a single matching breach label. Read breaches for the full list.')
  ) AS fields(col, meaning)
  LOOP
    SELECT col_description(a.attrelid, a.attnum) INTO STRICT prior
      FROM pg_attribute a
     WHERE a.attrelid = 'public.job_governor_ledger'::regclass
       AND a.attname = r.col AND NOT a.attisdropped;
    IF prior IS NULL THEN
      EXECUTE format('COMMENT ON COLUMN public.job_governor_ledger.%I IS %L', r.col, r.meaning);
    END IF;
  END LOOP;
END $docs$;
COMMIT;
