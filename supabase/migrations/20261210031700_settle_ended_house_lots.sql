-- settle_ended_house_lots: scheduled re-reads that settle ended Bonhams and Gooding lots still read upcoming/pending.
--
-- Defect (measured 2026-12-09, read-only):
--   Bonhams: 4,583 vehicle_events (source_platform bonhams, 280 sales, ended 2003-05-10 .. 2026-10-27) still read
--   event_status 'upcoming' after their sale. The search-index walk (bonhams-typesense-land, pass 27, page 610 of 683) re-lands
--   every lot, but lotToExtraction read the outcome from flags.isAuctionEnded, which lot documents do not carry, so a bought-in
--   (status BI) or withdrawn (WD) lot with no hammer was written 'upcoming' again on every pass. The parser fix ships with this
--   migration (extract-bonhams-typesense/lotOutcome.ts); the walk alone would take a full pass (~3.5 days) to reach them all.
--   Gooding: 33 Geneva lots (2026-11-08) and 170 Retromobile New York lots (2026-11-20/21, ended_at NULL because the sale
--   ran two sessions) still read 'pending'. They were landed before the sale; discover_and_enqueue only inserts new URLs and
--   gooding-batch-from-queue is paused, so nothing read a lot again after its sale. Their page-data now carries salePrice.
--
-- Fix:
--   bonhams_settle_due_sales(p_after, p_limit): the next sales (by numeric sale id, after the cursor) with lot ids still
--   'upcoming' 36 h after ended_at. Read by extract-bonhams-typesense mode settle, which reads those lots by id from the
--   search index and lands them through extract-bonhams land_lots; its cursor (source_walk_cursors bonhams/settle_ended)
--   moves past every sale read, also when the index no longer holds a lot.
--   Cron bonhams-settle-ended: every 15 minutes, 4 sales a run (one index request per 100 lots, 2 s apart).
--   Cron gooding-settle-ended: hourly, extract-gooding action settle_ended, 25 lots a run (free page-data JSON).
-- Measure: the 4,583 Bonhams and 203 Gooding open episodes fall; newest sold_at for gooding advances past 2026-08-15.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.bonhams_settle_due_sales(p_after integer DEFAULT 0, p_limit integer DEFAULT 4)
RETURNS TABLE(sale_id integer, lot_ids text[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT d.sale_id, array_agg(DISTINCT d.source_listing_id ORDER BY d.source_listing_id)
  FROM (
    SELECT CASE WHEN e.metadata->>'sale_id' ~ '^[0-9]{1,9}$' THEN (e.metadata->>'sale_id')::integer END AS sale_id,
           e.source_listing_id
    FROM vehicle_events e
    WHERE e.source_platform = 'bonhams'
      AND e.event_status = 'upcoming'
      AND e.ended_at < now() - interval '36 hours'
      AND e.source_listing_id IS NOT NULL
  ) d
  WHERE d.sale_id > coalesce(p_after, 0)
  GROUP BY d.sale_id
  ORDER BY d.sale_id
  LIMIT least(greatest(coalesce(p_limit, 4), 1), 20);
$function$;

REVOKE ALL ON FUNCTION public.bonhams_settle_due_sales(integer, integer) FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bonhams_settle_due_sales(integer, integer) TO service_role;

COMMENT ON FUNCTION public.bonhams_settle_due_sales(integer, integer) IS
  'Next Bonhams sales (numeric sale id > p_after, ascending) whose vehicle_events still read upcoming 36 h after ended_at, '
  'with their lot ids (source_listing_id). Read by extract-bonhams-typesense mode settle (cron bonhams-settle-ended).';

SELECT cron.schedule('bonhams-settle-ended', '9-59/15 * * * *', $c$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/extract-bonhams-typesense',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"mode": "settle", "sales": 4}'::jsonb,
    timeout_milliseconds := 150000
  );
$c$);

SELECT cron.schedule('gooding-settle-ended', '41 * * * *', $c$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/extract-gooding',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "settle_ended", "limit": 25}'::jsonb,
    timeout_milliseconds := 150000
  );
$c$);
