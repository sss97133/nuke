-- Mecum sales: settle ended lots and let a house-page re-read supersede the orphan-backfill low trust.
--
-- Measured 2026-12-08 (auction_events, vehicle_event_trust, import_queue):
--   1. 3,931 Mecum lots whose sale ended are still outcome 'pending' in auction_events; 0 Mecum sold after 2026-09.
--      Nothing re-reads a lot after its sale (the roster read is before it), and extract-mecum only set outcome on
--      insert. The edge-function half of this change moves a pending row to the page's result; this half requeues
--      the lots so they are read again.
--   2. 61,540 Mecum vehicle_events carry live trust 'low' (writer orphan-backfill-v1, run 2026-10-25), 42,680 of them
--      sold, so vehicle_sale_price_untrusted_ids hides those sales from the map and comps. The page re-read of
--      2026-10-15 (import_queue mecum-reverify:1) confirmed 287 of 291 against Mecum's lot page (98.6%), yet 254 of
--      the confirmed stayed untrusted: nothing turned sale_reverified = 'confirmed' into trust. The index correction
--      that retired the re-read job (20261015041000) never ran: 0 sale_correction_context rows cite a Mecum lot.
--
-- Writers and jobs:
--   mecum_corroborate_reverified(limit)  supersedes a live low row with a 'normal' row (run mecum_reverify_page_v1,
--                                        corroborated_by page:mecum-reverify:1, the event price), then retires the low
--                                        row. Only when the re-read confirmed sold and the event price equals the
--                                        vehicle's sale price. Nothing is deleted.
--   mecum_requeue_ended_pending(limit)   puts the queue row of an ended pending lot (ended 1 to 120 days ago, last
--                                        read 3+ days ago) back to pending at priority 70, under the upcoming roster
--                                        (100) and above re-verify (50).
--   jobs mecum-reverify-corroborate (every 15 min), mecum-settle-requeue (hourly), mecum-reverify-enqueue (hourly,
--   extract-mecum enqueue_reverify, 300 a run: the landing job reads 25 lots every 5 minutes = 300 an hour).
-- Tables touched: vehicle_event_trust (insert + retired_at), import_queue (status, priority), cron.job.
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.mecum_corroborate_reverified(p_limit integer DEFAULT 2000)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE n integer;
BEGIN
  WITH c AS MATERIALIZED (
    SELECT t.event_id, t.run_id, t.writer, e.final_price
    FROM vehicle_event_trust t
    JOIN vehicle_events e ON e.id = t.event_id
    JOIN vehicles v ON v.id = e.vehicle_id
    WHERE t.retired_at IS NULL AND t.trust = 'low'
      AND e.source_platform = 'mecum'
      AND e.metadata ->> 'sale_reverified' = 'confirmed'
      AND e.final_price IS NOT NULL AND e.final_price = v.sale_price::numeric
    LIMIT greatest(least(p_limit, 10000), 1)
  ), ins AS (
    INSERT INTO vehicle_event_trust (event_id, run_id, writer, trust, corroborated_by, corroborated_price)
    SELECT event_id, 'mecum_reverify_page_v1', writer, 'normal', 'page:mecum-reverify:1', final_price FROM c
    ON CONFLICT DO NOTHING
    RETURNING event_id
  )
  UPDATE vehicle_event_trust t SET retired_at = now()
  FROM c
  WHERE t.event_id = c.event_id AND t.run_id = c.run_id AND t.retired_at IS NULL
    AND (EXISTS (SELECT 1 FROM ins WHERE ins.event_id = c.event_id)
         OR EXISTS (SELECT 1 FROM vehicle_event_trust s WHERE s.event_id = c.event_id
                      AND s.run_id = 'mecum_reverify_page_v1' AND s.retired_at IS NULL));
  GET DIAGNOSTICS n = row_count;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION public.mecum_requeue_ended_pending(p_limit integer DEFAULT 300)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE n integer;
BEGIN
  WITH lots AS MATERIALIZED (
    SELECT DISTINCT 'https://www.' || regexp_replace(regexp_replace(ae.source_url, '^https?://(www\.)?', ''), '/?$', '/') AS url,
           ae.auction_end_date
    FROM auction_events ae
    WHERE ae.source = 'mecum' AND ae.outcome = 'pending' AND ae.duplicate_of IS NULL
      AND ae.auction_end_date < now() - interval '1 day'
      AND ae.auction_end_date > now() - interval '120 days'
  ), pick AS (
    SELECT q.id
    FROM lots l
    JOIN import_queue q ON q.listing_url = l.url
    WHERE q.status NOT IN ('pending', 'processing')
      AND coalesce(q.processed_at, q.updated_at, q.created_at) < now() - interval '3 days'
    ORDER BY l.auction_end_date DESC
    LIMIT greatest(least(p_limit, 2000), 1)
  )
  UPDATE import_queue q
  SET status = 'pending', priority = 70, error_message = NULL, locked_at = NULL,
      extractor_version = CASE WHEN q.extractor_version IN ('mecum-upcoming:1', 'mecum-targets:1') THEN q.extractor_version
                               ELSE 'mecum-targets:1' END
  FROM pick WHERE q.id = pick.id;
  GET DIAGNOSTICS n = row_count;
  RETURN n;
END $$;

REVOKE ALL ON FUNCTION public.mecum_corroborate_reverified(integer) FROM public, anon, authenticated;
REVOKE ALL ON FUNCTION public.mecum_requeue_ended_pending(integer) FROM public, anon, authenticated;

COMMENT ON FUNCTION public.mecum_corroborate_reverified(integer) IS
  'Supersedes live low trust on a Mecum event whose lot page re-read confirmed the sale at the vehicle''s price: inserts a normal row (run mecum_reverify_page_v1), retires the low row. Job mecum-reverify-corroborate.';
COMMENT ON FUNCTION public.mecum_requeue_ended_pending(integer) IS
  'Requeues the import_queue row of a Mecum lot whose sale ended 1-120 days ago and is still pending in auction_events, read again at most every 3 days. Job mecum-settle-requeue.';

-- The 254 already confirmed on 2026-10-15.
SELECT public.mecum_corroborate_reverified(2000);

SELECT cron.unschedule(jobid) FROM cron.job
WHERE jobname IN ('mecum-reverify-corroborate', 'mecum-settle-requeue', 'mecum-reverify-enqueue');

SELECT cron.schedule('mecum-reverify-corroborate', '*/15 * * * *', $c$SELECT public.mecum_corroborate_reverified(2000)$c$);
SELECT cron.schedule('mecum-settle-requeue', '41 * * * *', $c$SELECT public.mecum_requeue_ended_pending(300)$c$);
SELECT cron.schedule('mecum-reverify-enqueue', '23 * * * *', $c$
  SELECT net.http_post(
    url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/extract-mecum',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || COALESCE(
        get_service_role_key_for_cron(),
        current_setting('app.settings.service_role_key', true),
        current_setting('app.service_role_key', true)
      )
    ),
    body := '{"action": "enqueue_reverify", "limit": 300}'::jsonb,
    timeout_milliseconds := 120000
  );
$c$);

COMMIT;
