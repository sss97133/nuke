-- Provider failure during the first optional browser action. A missing
-- control was misclassified as a missing auction. Correct only the issue.
-- No dispatch or lease, and no change to the original target or attempt.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $repair$
DECLARE
  r record;
  saved uuid;
  corrected integer := 0;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    WHERE p.oid = 'public.record_revision_item(text,text[],text,text,text,uuid,jsonb,uuid)'::regprocedure
      AND md5(p.prosrc) = '9a0715e7ac8dea698f404de090479f24'
  ) THEN RAISE EXCEPTION 'Revision writer changed since review'; END IF;

  -- Keep case-sensitive native IDs even when the title slug has changed.
  -- An exact active listing alone does not establish a final result.
  FOR r IN
  WITH candidates AS MATERIALIZED (
    SELECT q.id, q.listing_url, q.created_at, q.processed_at, q.revision_reason, q.next_action,
           q.revision_source, q.error_message, q.locked_at, t.id AS target_id,
           split_part(q.listing_url, '/', 5) AS lot
    FROM public.import_queue q
    JOIN public.source_targets t ON t.id = CASE WHEN q.raw_data->>'target_id' ~ '^[0-9]{1,18}$'
      THEN (q.raw_data->>'target_id')::bigint END
      AND t.source_slug = 'cars-and-bids' AND rtrim(t.listing_url, '/') = q.listing_url
    WHERE q.extractor_version = 'carsandbids-targets:1'
      AND q.source_id = '960d1c7f-f711-4f95-9eb5-8e57833f7e0a'
      AND q.created_at >= timestamptz '2026-12-21 19:00:00+00'
      AND q.created_at < timestamptz '2026-12-22 01:00:00+00'
      AND q.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+(/[^/?#]+)?$'
      AND q.status = 'revision' AND q.revision_missing = ARRAY['landing']::text[]
      AND q.revision_reason = 'not_found' AND q.next_action = 'none'
      AND q.revision_source = 'extract-cars-and-bids-core'
      AND q.error_message = 'Firecrawl HTTP 500: Action(s) failed to complete. Error code: Failed to scrape the content, err: ActionError: Error in action 1: Element not found'
      AND q.revision_detail = jsonb_build_object('error', q.error_message)
      AND q.processed_at >= q.created_at AND q.vehicle_id IS NULL AND q.snapshot_id IS NULL
      AND q.outcome IS NULL AND q.outcome_at IS NULL AND q.outcome_detail IS NULL
      AND q.attempts = 0 AND coalesce(q.revised_count,0) = 0
      AND q.next_attempt_at IS NULL AND q.locked_by IS NULL
      AND (q.locked_at IS NULL OR q.locked_at < now() - interval '15 minutes')
      AND (t.sale_at < date_trunc('day',now(),'UTC')
        OR (t.sale_at IS NULL AND t.first_discovered_at < now() - interval '8 days'))
    ORDER BY q.created_at, q.id LIMIT 301
    FOR UPDATE OF q NOWAIT
  )
  SELECT q.*, (SELECT count(*) FROM candidates) AS population FROM candidates q
  WHERE NOT EXISTS (
        SELECT 1 FROM public.import_queue i
        WHERE i.listing_url >= 'https://carsandbids.com/auctions/' || q.lot
          AND i.listing_url < 'https://carsandbids.com/auctions/' || q.lot || 'zzzz'
          AND split_part(split_part(split_part(i.listing_url, '/', 5), '?', 1), '#', 1) = q.lot
          AND i.id <> q.id LIMIT 1 OFFSET 0)
      AND NOT EXISTS (
        SELECT 1 FROM public.listing_page_snapshots s
        WHERE s.listing_url >= 'https://carsandbids.com/auctions/' || q.lot
          AND s.listing_url < 'https://carsandbids.com/auctions/' || q.lot || 'zzzz'
          AND split_part(split_part(split_part(s.listing_url, '/', 5), '?', 1), '#', 1) = q.lot LIMIT 1 OFFSET 0)
      AND NOT EXISTS (
        SELECT 1 FROM public.vehicle_events e
        WHERE e.source_platform IN ('cars_and_bids','carsandbids','cars-and-bids')
          AND e.source_listing_id = q.lot
          AND (e.event_status IS DISTINCT FROM 'active' OR e.source_url IS DISTINCT FROM q.listing_url)
        LIMIT 1 OFFSET 0)
      AND NOT EXISTS (
        SELECT 1 FROM public.auction_events a
        WHERE a.source_url >= 'https://carsandbids.com/auctions/' || q.lot
          AND a.source_url < 'https://carsandbids.com/auctions/' || q.lot || 'zzzz'
          AND split_part(split_part(split_part(a.source_url, '/', 5), '?', 1), '#', 1) = q.lot LIMIT 1 OFFSET 0)
  LOOP
    corrected := corrected + 1;
    IF r.population > 300 THEN RAISE EXCEPTION 'Review expanded C&B control issue population'; END IF;
    saved := public.record_revision_item(
      p_url => r.listing_url, p_missing => ARRAY['landing'], p_reason => 'parser_gap',
      p_next_action => 'refetch', p_raised_by => 'extract-cars-and-bids-core:control-repair',
      p_detail => jsonb_build_object('cab_control_miss_v1', jsonb_build_object(
        'queue_id', r.id, 'target_id', r.target_id, 'lot', r.lot,
        'reason', r.revision_reason, 'next_action', r.next_action, 'source', r.revision_source,
        'error', r.error_message, 'processed_at', r.processed_at, 'recorded_at', now())));
    IF saved IS DISTINCT FROM r.id OR NOT EXISTS (
      SELECT 1 FROM public.import_queue i WHERE i.id = r.id AND i.listing_url = r.listing_url
        AND i.status = 'revision' AND i.next_action = 'refetch' AND i.revision_reason = 'parser_gap'
        AND i.error_message = r.error_message AND i.revision_detail#>>'{cab_control_miss_v1,lot}' = r.lot
    ) THEN RAISE EXCEPTION 'Cars and Bids revision receipt mismatch'; END IF;
  END LOOP;
  RAISE NOTICE 'Cars and Bids control failures corrected: %', corrected;
END
$repair$;
COMMIT;
