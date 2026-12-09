-- mecum_requeue_stuck_lots: re-read ended Mecum lots whose vehicle never settled and that no other job sees.
--
-- Defect (measured 2026-12-09, read-only):
--   5,601 live Mecum lot vehicles, created more than 30 days ago, still carry sale_status 'available' (or null) with no
--   sale_date, and have no auction_events row that settles them: either no Mecum auction_events row at all (the
--   2026-02 and 2026-03 imports) or one still 'pending' whose auction ended more than 120 days ago or has no end date.
--   mecum_requeue_ended_pending (hourly) only looks at auction_events 'pending' that ended 1 to 120 days ago, so these
--   are never re-read. 3,367 have an import_queue row that can be re-queued; 2,084 have none.
--   Example: Mecum's index lists 210 Harley-Davidson lots at Las Vegas Motorcycles 2025, 183 of them sold; the homepage
--   counts 38. Las Vegas Motorcycles 2026 is 83% captured against 20% for 2025, which is the homepage's
--   "Harley-Davidson +71%" headline.
--
-- Fix: once a day, put up to p_limit of those lots back on the import_queue for extract-mecum batch_from_targets
-- (mecum-targets:1, priority 60: below the hourly ended-lot requeue at 70 and upcoming lots at 100). That reader settles
-- an ended lot from its page, or from Mecum's public lot index when the page has no result (PR #4589), and saveVehicle
-- finds the existing vehicle by listing_url or discovery_url spellings. A missing queue row is inserted; an existing
-- one is re-queued only when it is not pending or processing and was last touched 3+ days ago. Newest lots first.
-- Measure: the 5,601 falls by the lots that settle; vehicles with a Mecum result_source event rise.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.mecum_requeue_stuck_lots(p_limit integer DEFAULT 1500)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_source uuid;
  n_new integer := 0;
  n_requeued integer := 0;
  n_candidates integer := 0;
BEGIN
  SELECT q.source_id INTO v_source
  FROM import_queue q
  WHERE q.listing_url LIKE 'https://www.mecum.com/lots/%' AND q.source_id IS NOT NULL
  LIMIT 1;

  CREATE TEMP TABLE IF NOT EXISTS _mecum_stuck (url text PRIMARY KEY, created_at timestamptz) ON COMMIT DROP;
  TRUNCATE _mecum_stuck;

  INSERT INTO _mecum_stuck (url, created_at)
  SELECT DISTINCT ON (u.url) u.url, v.created_at
  FROM vehicles v
  CROSS JOIN LATERAL (SELECT 'https://www.' || normalize_listing_url_key(coalesce(v.listing_url, v.discovery_url)) || '/' AS url) u
  WHERE v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND coalesce(v.listing_url, v.discovery_url) ILIKE '%mecum.com/lots/%'
    AND coalesce(v.sale_status, 'available') IN ('available', 'pending', '')
    AND v.sale_date IS NULL
    AND v.created_at < now() - interval '30 days'
    AND NOT EXISTS (
      SELECT 1 FROM auction_events ae
      WHERE ae.vehicle_id = v.id AND ae.source = 'mecum' AND ae.duplicate_of IS NULL
        AND (ae.outcome IS DISTINCT FROM 'pending' OR ae.auction_end_date >= now() - interval '120 days'))
  ORDER BY u.url, v.created_at DESC;
  GET DIAGNOSTICS n_candidates = row_count;

  WITH pick AS (
    SELECT s.url FROM _mecum_stuck s
    WHERE NOT EXISTS (SELECT 1 FROM import_queue q WHERE q.listing_url = s.url)
    ORDER BY s.created_at DESC
    LIMIT greatest(least(p_limit, 5000), 0)
  ), ins AS (
    INSERT INTO import_queue (listing_url, source_id, status, priority, extractor_version)
    SELECT url, v_source, 'pending', 60, 'mecum-targets:1' FROM pick
    ON CONFLICT (listing_url) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO n_new FROM ins;

  WITH pick AS (
    SELECT q.id
    FROM _mecum_stuck s
    JOIN import_queue q ON q.listing_url = s.url
    WHERE q.status NOT IN ('pending', 'processing')
      AND coalesce(q.processed_at, q.updated_at, q.created_at) < now() - interval '3 days'
    ORDER BY s.created_at DESC
    LIMIT greatest(least(p_limit, 5000) - n_new, 0)
  )
  UPDATE import_queue q
  SET status = 'pending', priority = 60, error_message = NULL, locked_at = NULL,
      extractor_version = CASE WHEN q.extractor_version IN ('mecum-upcoming:1', 'mecum-targets:1') THEN q.extractor_version
                               ELSE 'mecum-targets:1' END
  FROM pick WHERE q.id = pick.id;
  GET DIAGNOSTICS n_requeued = row_count;

  RETURN jsonb_build_object('candidates', n_candidates, 'queued_new', n_new, 'requeued', n_requeued);
END
$function$;

REVOKE ALL ON FUNCTION public.mecum_requeue_stuck_lots(integer) FROM public, anon, authenticated;

COMMENT ON FUNCTION public.mecum_requeue_stuck_lots(integer) IS
  'Daily: queues for re-read (extract-mecum mecum-targets:1, priority 60) up to p_limit live Mecum lot vehicles older '
  'than 30 days with no sale_date and sale_status available/pending/null that no auction_events row settles and that '
  'mecum_requeue_ended_pending (ended 1-120 days, pending) cannot see. Inserts a missing queue row; re-queues an idle one '
  'last touched 3+ days ago. Cron mecum-settle-requeue-stuck.';

SELECT cron.schedule('mecum-settle-requeue-stuck', '17 6 * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '10min'; SET lock_timeout = '5s'; SELECT public.mecum_requeue_stuck_lots(1500)$c$);
