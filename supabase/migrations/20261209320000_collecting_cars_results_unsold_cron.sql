-- Collecting Cars not-sold results: every 30 min, closed lots Nuke followed that the house index no longer lists.
-- The index lists sold, live and coming-soon lots only, so a closed lot absent from it for 12 h is recorded as an unsold
-- event (high bid = the last bid Nuke read). Idempotent: a recorded lot leaves the active/ended set. Revert: SELECT cron.unschedule('collecting-cars-results-unsold');
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'collecting-cars-results-unsold';
SELECT cron.schedule(
  'collecting-cars-results-unsold',
  '17,47 * * * *',
  $job$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/collecting-cars-results',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"mode": "unsold", "settle_hours": 12, "limit": 100}'::jsonb,
    timeout_milliseconds := 120000
  );
  $job$
);
COMMIT;
