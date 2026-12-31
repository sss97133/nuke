-- cab-alert-drain: work the Cars & Bids email-alert queue every 10 minutes instead of once a day.
--
-- Rows: import_queue where source_id = 3422b660-3233-47a4-b44e-97e23bf9e9cb (scrape_sources "Cars & Bids").
--   Writer: process-alert-email queues each listing from the daily cab@carsandbids.com alert as status 'pending'
--   and drains only the ids of that one email, in the minutes after it arrives (about 11:00Z).
--   Reader: process-import-queue {source_id} -> extract-cars-and-bids-core -> vehicle_events / auction_events.
--   No scheduled job claimed this source_id (bat-settlement-drain and process-import-queue-batch-2 name others).
-- Measured 2026-12-23:
--   141 rows pending under this source (oldest 2026-11-09; 137 queued since 2026-12-16).
--   Cars & Bids' own closed list, last 600 lots (2026-11-30..12-22), against auction_events: 388 match, 145 have
--   no row, 67 hold another outcome. Of the 145, 84 are these pending rows. A queued lot is also skipped for good
--   by cars_bids_unqueued_targets() (any import_queue row for the lot counts as held), so the targets lane never
--   reads it either.
--   One hand run of the same call, batch_size 5: HTTP 200 in 23.4 s, 1 complete, 3 refused by the VIN-only guard
--   (a held car relisted and still live), 1 extraction failure.
-- Cost: one Firecrawl scrape per row tried, the same spend the email drain already makes; inflow is about 35
--   listings a day, and a row stops after max_attempts (3).

SET statement_timeout = '30s';
SET lock_timeout = '5s';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('cab-alert-drain', '4-59/10 * * * *',
      $cmd$SELECT net.http_post(url := get_service_url() || '/functions/v1/process-import-queue', headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()), body := '{"batch_size": 5, "source_id": "3422b660-3233-47a4-b44e-97e23bf9e9cb"}'::jsonb, timeout_milliseconds := 150000);$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('cab-alert-drain', 'skylar',
  'Drains the Cars & Bids email-alert listings queued in import_queue (source_id 3422b660) through process-import-queue, so a new listing lands the day it is announced with its end time, and no lot waits pending where the targets lane also skips it.',
  5000, 6, 0.34, interval '6 hours', 0.01,
  'cab-alert-drain: the cron statement is one net.http_post (bat-settlement-drain, the same shape, averaged 0.09 s over 72 runs on 2026-12-23); the edge call it starts ran 23.4 s for 5 rows by hand the same day and is not cron DB time.',
  'migration 20261224001500_cab_alert_drain', false, 3,
  'supabase/migrations/20261224001500_cab_alert_drain.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cab-alert-drain');
