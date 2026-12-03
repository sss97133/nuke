-- ebay-motors-sweep reads up to 40 eBay listings in full a run (was 20), newest live asks first (browseSweep.ts, same PR).
--
-- Why: 82% of the 33,827 live eBay asks (classified_asks_live, 2026-12-03) held only a search summary, so their cards had no
-- specs. A getItem read is a first capture of data Nuke does not hold, inside the free Browse quota.
-- Call-rate math, from the sweep's own quota readings (remaining_before / remaining_after in net._http_response):
--   daily limit 5,000 (reset at midnight Pacific, 08:00Z); 3,140 left at 07:04Z, so about 1,860 used in the day before;
--   109 calls an hour from 08:09Z to 09:53Z (4,999 -> 4,810), about 2,600 a day. Headroom 2,400-3,100 a day; 80% of the
--   lower is about 1,900. +20 reads a run x 96 runs a day = 1,920 at most, fewer when the IO gate skips a run. The sweep
--   still stops at remaining - 400 (reserve for revisits), so it cannot exceed the quota.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $j$
DECLARE jid bigint;
BEGIN
  SELECT jobid INTO jid FROM cron.job WHERE jobname = 'ebay-motors-sweep';
  IF jid IS NOT NULL THEN
    PERFORM cron.alter_job(jid, command := $c$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/extract-ebay-motors',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "sweep", "max_items": 40, "max_search_pages": 1, "from_held": 200}'::jsonb,
    timeout_milliseconds := 150000
  );
$c$);
  END IF;
END $j$;
