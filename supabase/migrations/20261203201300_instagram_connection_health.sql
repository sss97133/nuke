-- instagram-connection-health: a job that FAILS while any Instagram connection is not syncing.
--
-- Measured 2026-12-03: instagram-feed-sync (job 494) ran 47 times in 24 h, 0 failed, health "passed",
-- while its only connection (s137799) had been status='expired' since the token died on 2026-09-16.
-- Its pg_cron run only queues an HTTP call, so the run succeeds whatever /sync does ({"synced":0}).
-- concierge_partner_sync_runs: last row 2026-08-07; org_instagram_media newest synced_at 2026-07-28.
--
-- This job raises, so v_job_health shows failed / consecutive_failures / last_error naming the
-- connection, until it syncs again. Unhealthy = not revoked and any of:
--   status expired or error; last_sync_at older than 3 sync intervals; token older than 50 days
--   (instagram-connect refreshes at 30, tokens die at 60).
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.instagram_connection_health()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  bad text;
  healthy integer;
BEGIN
  SELECT string_agg(
           format('%s/%s %s, last sync %s%s',
                  c.org_id, coalesce(c.consent->>'username', c.id::text), c.status,
                  coalesce(to_char(c.last_sync_at, 'YYYY-MM-DD HH24:MI"Z"'), 'never'),
                  CASE WHEN c.last_error IS NOT NULL THEN ': ' || left(c.last_error, 120) ELSE '' END),
           '; ')
    INTO bad
  FROM concierge_partner_connections c
  WHERE c.channel = 'instagram'
    AND c.status <> 'revoked'
    AND (c.status IN ('expired', 'error')
         OR c.last_sync_at IS NULL
         OR c.last_sync_at < now() - make_interval(mins => 3 * coalesce(c.sync_interval_minutes, 360))
         OR (c.consent->>'token_created_at')::timestamptz < now() - interval '50 days');

  IF bad IS NOT NULL THEN
    RAISE EXCEPTION 'instagram connection not syncing: %', bad;
  END IF;

  SELECT count(*) INTO healthy
  FROM concierge_partner_connections
  WHERE channel = 'instagram' AND status = 'connected';
  RETURN healthy;
END
$fn$;

REVOKE ALL ON FUNCTION public.instagram_connection_health() FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public.instagram_connection_health() IS
  'Raises while any non-revoked Instagram connection is expired, errored, overdue (3 intervals) or holds a token older than 50 days; returns the count of connected ones. Run hourly by cron job instagram-connection-health.';

DO $sched$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'instagram-connection-health') THEN
    PERFORM cron.schedule('instagram-connection-health', '17 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '20s'; SELECT public.instagram_connection_health()$c$);
  END IF;
END $sched$;
