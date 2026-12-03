-- Craigslist asks from the stored search cards (poll-listing-feeds/cards.ts, ingest/craigslistCard.ts).
--
-- Measured 2026-12-03 (71 retained poll runs): a Craigslist poll run spends its ~50 requests (one per 2 s) on 17.8 search
-- pages, 11.1 removal checks and 6 post pages, so the detail ingest lands about 1,050 posts a day. 40 stored tier-5
-- search pages held 4,143 cards (4,134 priced, 3,885 with a photo and a map point, 3,450 with year, make and model in the
-- title), 774 of them already held. The search pages are already stored (listing_page_snapshots, about 4,700 a day), so a
-- card lands with no Craigslist request.
--
-- Tables touched:
--   platform_config: one row, 'craigslist_cards' (the run's budget: pages, landings, stamps, the sighting clock, the IO
--     wait ceiling).
--   cron.job: one job, 'craigslist-search-cards', every 5 minutes (offset 1), calling poll-listing-feeds {"action":"cards"}.
--   classified_ask_live_until: a listing row that states metadata.sighting_live_hours (a card episode) is live only that
--     long after its newest witness (the last page that showed the card). Rows without the key are unchanged.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.classified_ask_live_until(p_seen_at timestamp with time zone, p_metadata jsonb, p_live_hours integer)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, MDY'
AS $function$
  SELECT CASE WHEN w.at IS NULL OR p_live_hours IS NULL THEN NULL
              WHEN w.ends IS NULL OR w.at > w.ends THEN w.at + make_interval(hours => least(p_live_hours, coalesce(w.sighting, p_live_hours)))
              ELSE least(w.ends, w.at + make_interval(hours => least(p_live_hours, coalesce(w.sighting, p_live_hours)))) END
  FROM (SELECT least(greatest(p_seen_at, t.checked, t.observed), now()) AS at, t.ends, t.sighting
        FROM (SELECT
          CASE WHEN p_metadata->>'last_checked_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'last_checked_at', 'timestamptz')
               THEN (p_metadata->>'last_checked_at')::timestamptz END AS checked,
          CASE WHEN p_metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'source_observed_at', 'timestamptz')
               THEN (p_metadata->>'source_observed_at')::timestamptz END AS observed,
          CASE WHEN p_metadata->>'listing_ends_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                AND pg_input_is_valid(p_metadata->>'listing_ends_at', 'timestamptz')
               THEN (p_metadata->>'listing_ends_at')::timestamptz END AS ends,
          -- A sighting (a search card) holds for the hours its writer states, 1..745; anything else is ignored.
          CASE WHEN p_metadata->>'sighting_live_hours' ~ '^[0-9]{1,3}$'
                AND (p_metadata->>'sighting_live_hours')::int BETWEEN 1 AND 745
               THEN (p_metadata->>'sighting_live_hours')::int END AS sighting) t) w
$function$;

COMMENT ON FUNCTION public.classified_ask_live_until(timestamptz, jsonb, integer) IS
  'Live clock of a listing row: newest witness (seen, last_checked_at, source_observed_at) plus the source rule''s live '
  'hours, cut at listing_ends_at unless read after it, and at metadata.sighting_live_hours when a writer states one '
  '(Craigslist search cards, 20261203194100).';

INSERT INTO public.platform_config (config_key, config_value, description)
VALUES ('craigslist_cards',
  -- A canary: one page and three landings a run, under the same IO ceiling as firecrawl_io_gate. Raised by a config-only
  -- migration once the first landings are read against their cards (rows, ms and IO waits per run).
  '{"enabled": true, "max_pages": 1, "max_land": 3, "max_stamps": 50, "live_hours": 72, "restamp_hours": 12,
    "lookback_hours": 6, "max_io_waiters": 3, "budget_ms": 90000, "concurrency": 2}'::jsonb,
  'poll-listing-feeds action "cards" (20261203194100): per run, stored Craigslist search pages walked, cards landed '
  'through ingest, held card episodes re-stamped; live_hours is the sighting clock; the run starts only at or under '
  'max_io_waiters IO waiters with no lock waiters. enabled false or max_pages 0 stops it.')
ON CONFLICT (config_key) DO NOTHING;

DO $sched$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'craigslist-search-cards') THEN
      PERFORM cron.schedule('craigslist-search-cards', '1-59/5 * * * *', $job$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/poll-listing-feeds',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "cards"}'::jsonb,
    timeout_milliseconds := 120000
  );$job$);
    END IF;
  END IF;
END
$sched$;
