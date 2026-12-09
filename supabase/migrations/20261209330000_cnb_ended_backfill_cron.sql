-- Cars & Bids: re-enable the targets lane (job 571) for lots that closed on or after 2026-10-19, and discover new lots daily.
-- Previous state of job 571 (2026-12-09): schedule */5 * * * *, active = false, body
--   {"action":"batch_from_targets","limit":7,"delay_ms":2000,"max_total":1500,"min_balance":3000,"year_min":1964,"year_max":1991}
-- Revert: SELECT cron.alter_job(571, active := false); SELECT cron.unschedule('cars-and-bids-discover-daily');
-- Widen to all model years later by dropping year_min / year_max from the body.
SELECT cron.alter_job(571, command := $cmd$
  SELECT net.http_post(
    url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/extract-cars-and-bids-core',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "batch_from_targets", "limit": 7, "delay_ms": 2000, "max_total": 20000, "min_balance": 100, "ended_only": true, "sale_since": "2026-10-19T00:00:00Z", "after_id": 1, "year_min": 1964, "year_max": 1991}'::jsonb,
    timeout_milliseconds := 120000
  );
  $cmd$, active := true);
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'cars-and-bids-discover-daily';
SELECT cron.schedule('cars-and-bids-discover-daily', '10 4 * * *', $d$
  SELECT net.http_post(url := get_service_url() || '/functions/v1/extract-cars-and-bids-core',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action":"discover_targets"}'::jsonb, timeout_milliseconds := 120000);
  $d$);
