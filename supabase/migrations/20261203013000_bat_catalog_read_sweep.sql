-- bat_catalog_read_sweep: every closed lot in BaT's catalog (bat_listings) gets one page read, at a fixed rate.
--
-- WHY. Measured 2026-12-02 (read-only, lot slugs of the local listings-filter catalog + saved lot pages, 274,675
-- lots, matched to auction_events by idx_auction_events_bat_lot_slug): 263,368 lots have an auction_events row,
-- 11,307 have none. Of the 4,802 catalog vehicle lots among them, 1,012 sit in bat_listings with no import_queue
-- row at all and 3,734 never reached bat_listings. Months: 2026-05 476, 2026-06 409, 2026-08 1,357, 2026-09 384,
-- none after the daily bat-closed-lots-sync began (2026-09-26). The sync queues only lots on the feed pages it
-- walks (newest ~10,000), and scripts/bat-keep-fresh.mjs --by-year/--by-category writes bat_listings without
-- queueing, so a catalog row that arrives any other way is never read.
--
-- WHAT.
--   1. Rule row: live_auction_sources(bat).scraping_config.catalog_read_sweep =
--      {slice_rows 1000, enqueue_per_run 25, priority 5}. Priority 5 sits under the sync's 10, so fresh closes
--      are claimed first.
--   2. bat_catalog_read_sweep(): per call, reads the next slice_rows bat_listings rows after its cursor (keyset on
--      bat_listings_bat_listing_url_key), and queues at most enqueue_per_run closed lots (sold / ended / no_sale)
--      that have no import_queue row and no auction_events row for their slug into the BaT settlement queue
--      (source 4d3f0c9e..., the one bat-settlement-drain claims), the same row shape bat-closed-lots-sync writes,
--      raw_data.queued_reason = 'catalog_unread'. ON CONFLICT (listing_url) DO NOTHING. When the cap stops a
--      slice early the cursor stays on the last queued lot, so nothing is skipped. At the end of the catalog the
--      cursor wraps and the pass's totals are kept. Each call writes its gauge to job_assay_readings (cursor,
--      scanned, queued this run, this pass and in total, pass count, last pass's unread count).
--   3. Cron bat-catalog-read-sweep, every 10 minutes, its own 30 s statement_timeout.
-- No insert trigger on bat_listings: every pending import_queue insert fires trigger_process_import_queue_url
-- (one continuous-queue-processor call), so a bulk catalog load (bat-keep-fresh) would start thousands of reads at
-- once. The sweep's cap is the rate: 25 per 10 minutes, 3,600 a day at most, beside the drain's 10 per 5 minutes.
-- Cost measured read-only on prod 2026-12-03: a 5,000-row slice took 9.1 s (one auction_events heap probe per
-- closed, unqueued row), so a slice is 1,000 rows (2.2-3.1 s measured at three cursors); 144,000 rows a day, a full pass of the ~185k
-- catalog about every 31 hours. No index is built.
-- Rows changed by this migration: the one rule row. No queue rows are written until the job runs.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

UPDATE public.live_auction_sources
SET scraping_config = jsonb_set(coalesce(scraping_config, '{}'::jsonb), '{catalog_read_sweep}',
      jsonb_build_object(
        'slice_rows', 1000,
        'enqueue_per_run', 25,
        'priority', 5,
        'basis', 'catalog lots with no queue row and no auction_events row (1,012 in bat_listings, 2026-12-02); '
                 || '25 per 10 minutes so each insert''s continuous-queue-processor call stays a trickle'))
WHERE slug = 'bat'
  AND scraping_config -> 'catalog_read_sweep' IS NULL;

CREATE OR REPLACE FUNCTION public.bat_catalog_read_sweep()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_queue    constant uuid := '4d3f0c9e-7a6b-5b21-9c0d-2f5e8a1b6c37';   -- bat settlement scrape_sources row
  v_job      constant text := 'bat-catalog-read-sweep';
  v_started  timestamptz := clock_timestamp();
  v_rule     jsonb;
  v_slice    integer;
  v_cap      integer;
  v_prio     integer;
  v_prev     jsonb;
  v_cursor   text;
  v_last     text;
  v_scanned  integer := 0;
  v_queued   integer := 0;
  v_pass_q   bigint;
  v_total_q  bigint;
  v_passes   integer;
  v_last_pass_unread bigint;
  v_wrapped  boolean := false;
  v_reading  jsonb;
  v_inserted integer;
  r          record;
BEGIN
  SELECT scraping_config -> 'catalog_read_sweep' INTO v_rule FROM live_auction_sources WHERE slug = 'bat';
  v_slice := CASE WHEN v_rule ->> 'slice_rows' ~ '^\d{1,4}$' THEN least((v_rule ->> 'slice_rows')::integer, 2000) END;
  v_cap   := CASE WHEN v_rule ->> 'enqueue_per_run' ~ '^\d{1,3}$' THEN least((v_rule ->> 'enqueue_per_run')::integer, 100) END;
  v_prio  := CASE WHEN v_rule ->> 'priority' ~ '^\d{1,2}$' THEN (v_rule ->> 'priority')::integer END;
  IF v_slice IS NULL OR v_cap IS NULL OR v_prio IS NULL THEN
    RAISE EXCEPTION 'bat_catalog_read_sweep: rule row live_auction_sources(bat).scraping_config.catalog_read_sweep missing or malformed';
  END IF;

  SELECT reading INTO v_prev FROM job_assay_readings WHERE jobname = v_job;
  v_cursor  := coalesce(v_prev ->> 'cursor', '');
  v_pass_q  := coalesce((v_prev ->> 'queued_this_pass')::bigint, 0);
  v_total_q := coalesce((v_prev ->> 'queued_total')::bigint, 0);
  v_passes  := coalesce((v_prev ->> 'passes_completed')::integer, 0);
  v_last_pass_unread := (v_prev ->> 'last_pass_unread')::bigint;
  v_last    := v_cursor;

  FOR r IN
    SELECT b.bat_listing_url AS u, b.bat_listing_title AS title, coalesce(b.sale_price, b.final_bid) AS price,
           b.listing_status, b.auction_end_date,
           (b.listing_status IN ('sold', 'ended', 'no_sale')
            AND b.bat_listing_url ~ '^https://bringatrailer\.com/listing/[^/?#]+/$'
            AND NOT EXISTS (SELECT 1 FROM import_queue q
                            WHERE q.listing_url IN (b.bat_listing_url, rtrim(b.bat_listing_url, '/')))
            AND NOT EXISTS (SELECT 1 FROM auction_events a
                            WHERE lower(substring(a.source_url, 'bringatrailer\.com/listing/([^/?#]+)'))
                                = lower(substring(b.bat_listing_url, 'bringatrailer\.com/listing/([^/?#]+)')))) AS unread
    FROM bat_listings b
    WHERE b.bat_listing_url > v_cursor
    ORDER BY b.bat_listing_url
    LIMIT v_slice
  LOOP
    IF r.unread THEN
      EXIT WHEN v_queued >= v_cap;   -- the cursor stays before this lot; the next run starts with it
      INSERT INTO import_queue (listing_url, source_id, listing_title, listing_price, status, priority, raw_data)
      VALUES (r.u, v_queue, r.title, r.price, 'pending', v_prio,
              jsonb_build_object('source', 'bat_catalog_read_sweep:1', 'queued_reason', 'catalog_unread',
                                 'listing_status', r.listing_status, 'auction_end_date', r.auction_end_date))
      ON CONFLICT (listing_url) DO NOTHING;
      GET DIAGNOSTICS v_inserted = ROW_COUNT;
      v_queued := v_queued + v_inserted;
    END IF;
    v_scanned := v_scanned + 1;
    v_last := r.u;
  END LOOP;

  v_pass_q  := v_pass_q + v_queued;
  v_total_q := v_total_q + v_queued;
  -- A short slice that the cap did not stop is the end of the catalog: wrap, keep the pass's count.
  IF v_scanned < v_slice AND v_queued < v_cap THEN
    v_wrapped := true;
    v_passes := v_passes + 1;
    v_last_pass_unread := v_pass_q;
    v_pass_q := 0;
    v_last := '';
  END IF;

  v_reading := jsonb_build_object(
    'status', CASE WHEN v_queued >= v_cap THEN 'catching_up' ELSE 'passed' END,
    'at', now(), 'cursor', v_last, 'scanned', v_scanned, 'queued_this_run', v_queued,
    'queued_this_pass', v_pass_q, 'queued_total', v_total_q, 'passes_completed', v_passes,
    'last_pass_unread', v_last_pass_unread, 'wrapped', v_wrapped,
    'slice_rows', v_slice, 'enqueue_per_run', v_cap);
  INSERT INTO job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES (v_job, v_reading, now(),
          greatest(0, round(extract(epoch FROM clock_timestamp() - v_started) * 1000))::integer, now(), NULL,
          interval '10 minutes', interval '30 minutes')
  ON CONFLICT (jobname) DO UPDATE
    SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
        attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every,
        fresh_for = EXCLUDED.fresh_for;

  RETURN v_reading;
END;
$function$;

REVOKE ALL ON FUNCTION public.bat_catalog_read_sweep() FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    REVOKE ALL ON FUNCTION public.bat_catalog_read_sweep() FROM anon;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    REVOKE ALL ON FUNCTION public.bat_catalog_read_sweep() FROM authenticated;
  END IF;
END $$;

COMMENT ON FUNCTION public.bat_catalog_read_sweep() IS
  'Queues closed bat_listings lots with no import_queue row and no auction_events row into the BaT settlement queue '
  '(4d3f0c9e...), at most catalog_read_sweep.enqueue_per_run per call, keyset-walking the catalog; gauge in '
  'job_assay_readings (bat-catalog-read-sweep). Migration 20261203013000.';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'bat-catalog-read-sweep') THEN
    PERFORM cron.schedule('bat-catalog-read-sweep', '3-59/10 * * * *',
      $cmd$SET statement_timeout = '30s'; SELECT public.bat_catalog_read_sweep();$cmd$);
  END IF;
END $$;
