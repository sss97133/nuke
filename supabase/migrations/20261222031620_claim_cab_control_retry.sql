-- A previous repair reclassified the provider's missing UI control on 176
-- ended auctions. Lease only one exact original at a time, in place of a new
-- target. This function does not dispatch, enqueue, or change the schedule.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '8s';

CREATE OR REPLACE FUNCTION public.claim_cars_bids_control_retry(p_worker uuid)
RETURNS TABLE (queue_id uuid, id bigint, listing_url text)
LANGUAGE sql VOLATILE SECURITY INVOKER
SET search_path = pg_catalog, public
SET timezone = 'UTC'
AS $claim$
  -- The complete historical receipt (including the repair timestamp) binds
  -- this to the reviewed batch, even if a future provider error looks similar.
  WITH candidates AS MATERIALIZED (
    SELECT q.id AS queue_id, q.xmin AS version, q.listing_url, q.created_at,
           t.id AS target_id, split_part(q.listing_url, '/', 5) AS lot
    FROM public.import_queue q
    JOIN public.source_targets t ON t.id = CASE WHEN q.raw_data->>'target_id' ~ '^[0-9]{1,18}$'
      THEN (q.raw_data->>'target_id')::bigint END
      AND t.source_slug = 'cars-and-bids' AND rtrim(t.listing_url, '/') = q.listing_url
    WHERE q.extractor_version = 'carsandbids-targets:1'
      AND q.source_id = '960d1c7f-f711-4f95-9eb5-8e57833f7e0a'
      AND q.created_at >= timestamptz '2026-12-21 19:00+00'
      AND q.created_at < timestamptz '2026-12-22 01:00+00'
      AND q.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+(/[^/?#]+)?$'
      AND q.status = 'revision' AND q.revision_missing = ARRAY['landing']::text[]
      AND q.revision_reason = 'parser_gap' AND q.next_action = 'refetch'
      AND q.revision_source = 'extract-cars-and-bids-core:control-repair'
      AND q.error_message = 'Firecrawl HTTP 500: Action(s) failed to complete. Error code: Failed to scrape the content, err: ActionError: Error in action 1: Element not found'
      AND q.raw_data = jsonb_build_object('target_id', t.id)
      AND q.revision_detail = jsonb_build_object('error', q.error_message,
          'cab_control_miss_v1', jsonb_build_object(
            'queue_id', q.id, 'target_id', t.id, 'lot', split_part(q.listing_url, '/', 5),
            'reason', 'not_found', 'next_action', 'none', 'source', 'extract-cars-and-bids-core',
            'error', q.error_message, 'processed_at', q.processed_at,
            'recorded_at', '2026-12-22T00:36:43.549434+00:00'))
      AND q.processed_at >= q.created_at AND q.vehicle_id IS NULL AND q.snapshot_id IS NULL
      AND q.outcome IS NULL AND q.outcome_at IS NULL AND q.outcome_detail IS NULL
      AND q.attempts = 0 AND coalesce(q.revised_count,0) = 0
      AND q.last_attempt_at IS NULL AND q.next_attempt_at IS NULL AND q.locked_by IS NULL
      AND (q.locked_at IS NULL OR q.locked_at < now() - interval '15 minutes')
      AND (t.sale_at < date_trunc('day',now(),'UTC')
        OR (t.sale_at IS NULL AND t.first_discovered_at < now() - interval '8 days'))
  ),
  eligible AS (
    SELECT q.* FROM candidates q
    WHERE (SELECT count(*) FROM candidates) BETWEEN 1 AND 176
      AND NOT EXISTS (
        SELECT 1 FROM public.source_targets r
        WHERE r.source_slug = 'cars-and-bids'
          AND r.listing_url >= 'https://carsandbids.com/auctions/' || q.lot
          AND r.listing_url < 'https://carsandbids.com/auctions/' || q.lot || 'zzzz'
          AND split_part(split_part(split_part(r.listing_url, '/', 5), '?', 1), '#', 1) = q.lot
          AND r.id <> q.target_id LIMIT 1 OFFSET 0)
      AND NOT EXISTS (
        SELECT 1 FROM public.import_queue i
        WHERE i.listing_url >= 'https://carsandbids.com/auctions/' || q.lot
          AND i.listing_url < 'https://carsandbids.com/auctions/' || q.lot || 'zzzz'
          AND split_part(split_part(split_part(i.listing_url, '/', 5), '?', 1), '#', 1) = q.lot
          AND i.id <> q.queue_id LIMIT 1 OFFSET 0)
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
  ),
  pick AS (
    SELECT r.* FROM eligible r
    JOIN public.import_queue i ON i.id = r.queue_id AND i.xmin = r.version
    WHERE p_worker IS NOT NULL
    ORDER BY r.created_at, r.queue_id
    LIMIT 1 FOR UPDATE OF i SKIP LOCKED
  )
  UPDATE public.import_queue i
  SET locked_by = p_worker::text, locked_at = now(), last_attempt_at = now(),
      attempts = 1, revised_count = 1, next_action = 'wait', updated_at = now(),
      revision_detail = i.revision_detail || jsonb_build_object('cab_control_retry_v1',
        jsonb_build_object('claimed_at', now(), 'worker', p_worker, 'target_id', r.target_id))
  FROM pick r WHERE i.id = r.queue_id AND i.xmin = r.version
  RETURNING i.id, r.target_id::bigint, i.listing_url;
$claim$;

COMMENT ON FUNCTION public.claim_cars_bids_control_retry(uuid) IS
  'Service worker only. Claim one original control-miss revision once after rechecking the native auction, roster and custody. No external requests.';
REVOKE ALL ON FUNCTION public.claim_cars_bids_control_retry(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_cars_bids_control_retry(uuid) TO service_role;

-- Completion, preserving the original failure, and releasing the lease must
-- be one transaction. In particular a late response cannot resolve an identity
-- refusal or a different worker's revision between the two writes.
CREATE OR REPLACE FUNCTION public.finish_cars_bids_control_retry(
  p_id uuid, p_worker uuid, p_receipt jsonb
) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $finish$
DECLARE
  q public.import_queue%ROWTYPE;
  kind text := p_receipt->>'kind';
  c jsonb := p_receipt->'completeness';
  gap text;
  missing text[] := '{}';
  snap uuid;
  car uuid;
BEGIN
  SELECT * INTO q FROM public.import_queue
  WHERE id = p_id AND locked_by = p_worker::text AND status = 'revision' AND outcome IS NULL
    AND extractor_version = 'carsandbids-targets:1'
    AND revision_detail#>>'{cab_control_retry_v1,worker}' = p_worker::text
    AND revision_detail#>>'{cab_control_miss_v1,queue_id}' = p_id::text
    AND listing_url = p_receipt->>'listing_url'
  FOR UPDATE;
  IF NOT FOUND OR kind IS NULL OR kind NOT IN ('landed','failed','dead_page') THEN
    RAISE EXCEPTION 'Invalid or stale C&B retry receipt';
  END IF;

  UPDATE public.import_queue SET locked_at = NULL, locked_by = NULL, updated_at = now()
  WHERE id = p_id;
  IF q.revision_source IS DISTINCT FROM 'extract-cars-and-bids-core:control-repair'
    OR q.next_action IS DISTINCT FROM 'wait' OR q.revision_reason IS DISTINCT FROM 'parser_gap'
    OR q.revision_missing IS DISTINCT FROM ARRAY['landing']::text[]
    OR q.vehicle_id IS NOT NULL OR q.snapshot_id IS NOT NULL THEN
    -- The single-lot writer can have raised a relink or proved the page gone.
    IF (kind = 'dead_page' AND q.revision_source = 'extract-cars-and-bids-core'
      AND q.revision_reason = 'not_found' AND q.next_action = 'none'
      AND q.revision_detail->>'page' = 'gone' AND q.vehicle_id IS NULL
      AND q.snapshot_id = (p_receipt->>'snapshot_id')::uuid) IS NOT TRUE THEN
      RETURN 'superseded';
    END IF;
  END IF;
  UPDATE public.import_queue SET processed_at = now(),
    error_message = left(p_receipt->>'error',500),
    revision_detail = revision_detail || jsonb_build_object('cab_control_retry_receipt_v1',p_receipt)
  WHERE id = p_id;
  IF kind = 'failed' THEN
    UPDATE public.import_queue SET revision_reason = coalesce(p_receipt->>'reason','other'),
      revision_source = 'extract-cars-and-bids-core', next_action = 'wait' WHERE id = p_id;
    RETURN 'held';
  END IF;
  IF kind = 'dead_page' THEN
    IF (p_receipt->>'http' IN ('404','410') OR
      (q.revision_detail->>'page' = 'gone' AND q.snapshot_id IS NOT NULL)) IS NOT TRUE THEN
      RAISE EXCEPTION 'Missing C&B dead-page evidence';
    END IF;
    PERFORM public.resolve_revision_item(p_id,'dead_page',p_receipt);
    RETURN 'dead_page';
  END IF;

  snap := (p_receipt->>'snapshot_id')::uuid;
  car := (p_receipt->>'vehicle_id')::uuid;
  IF car IS NULL OR (p_receipt->>'observation_id')::uuid IS NULL
    OR NOT EXISTS (SELECT FROM public.listing_page_snapshots s WHERE s.id = snap
      AND s.listing_url IN (q.listing_url,q.listing_url||'/') AND s.success
      AND (nullif(s.html,'') IS NOT NULL OR nullif(s.html_storage_path,'') IS NOT NULL))
    OR (p_receipt->>'outcome' IN ('sold','reserve_not_met')
      AND (p_receipt->>'amount')::numeric > 0
      AND (p_receipt->>'ended_at')::timestamptz <= now()) IS NOT TRUE THEN
    RAISE EXCEPTION 'Unproven C&B close';
  END IF;
  FOREACH gap IN ARRAY ARRAY['comments','bids','photos'] LOOP
    IF (jsonb_typeof(c->(gap||'_claimed')) = 'number'
      AND jsonb_typeof(c->(gap||'_landed')) = 'number'
      AND (c->>(gap||'_claimed'))::int >= CASE WHEN gap='comments' THEN 0 ELSE 1 END
      AND c->(gap||'_landed') = c->(gap||'_claimed')) IS NOT TRUE THEN
      missing := array_append(missing,gap);
    END IF;
  END LOOP;
  UPDATE public.import_queue SET snapshot_id = snap, vehicle_id = car, error_message = NULL,
    raw_data = coalesce(c,'{}') || q.raw_data, revision_missing = missing
  WHERE id = p_id;
  IF cardinality(missing) > 0 THEN
    PERFORM public.record_revision_item(q.listing_url,missing,'thin_landing','wait',
      'extract-cars-and-bids-core',snap,'{}',car);
    RETURN 'partial';
  END IF;
  PERFORM public.resolve_revision_item(p_id,'landed_whole',p_receipt);
  RETURN 'landed_whole';
END
$finish$;

REVOKE ALL ON FUNCTION public.finish_cars_bids_control_retry(uuid,uuid,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finish_cars_bids_control_retry(uuid,uuid,jsonb) TO service_role;
COMMIT;
