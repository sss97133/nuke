-- Raise set-based lander batch cap from 2000 to 8000 for gentle large backfills.

-- guardrail-allow(testimony-write): land_marketplace_listing_events_queue: same set-based lander as 20261201114907; this file only raises the batch cap to 8000.
CREATE OR REPLACE FUNCTION public.land_marketplace_listing_events_queue(
  p_run_id text,
  p_limit integer DEFAULT 500
) RETURNS TABLE(action text, n bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_limit integer := least(greatest(coalesce(p_limit, 500), 1), 8000);
  v_cleared integer;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  PERFORM set_config('app.writer', 'land_marketplace_listing_event', true);
  PERFORM set_config('app.run_id', p_run_id, true);

  WITH batch AS (
    SELECT q.listing_id
    FROM public.marketplace_listing_event_queue q
    WHERE q.run_id = p_run_id
    ORDER BY q.listing_id
    LIMIT v_limit
  ),
  src AS (
    SELECT
      m.id AS listing_id,
      m.vehicle_id,
      btrim(m.facebook_id) AS facebook_id,
      m.status,
      m.removed_at,
      m.last_seen_at,
      m.current_price,
      m.price,
      CASE
        WHEN nullif(btrim(m.raw_scrape_data->>'retrieved_at_utc'), '') ~ '^[0-9]{4}-'
        THEN (m.raw_scrape_data->>'retrieved_at_utc')::timestamptz
        ELSE coalesce(m.first_seen_at, m.scraped_at, m.created_at)
      END AS observed_at,
      (lower(coalesce(m.status, '')) IN ('sold', 'removed', 'ended') OR m.removed_at IS NOT NULL) AS gone,
      (v.id IS NULL) AS missing_vehicle
    FROM batch b
    JOIN public.marketplace_listings m ON m.id = b.listing_id
    LEFT JOIN public.vehicles v ON v.id = m.vehicle_id
  ),
  skipped AS (
    INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
    SELECT p_run_id, listing_id, vehicle_id, 'skipped_missing_vehicle', 'vehicle_id not in vehicles'
    FROM src
    WHERE missing_vehicle
    RETURNING listing_id
  ),
  landed AS (
    INSERT INTO public.vehicle_events (
      vehicle_id, source_platform, source_listing_id, source_url,
      event_type, event_status, current_price, ended_at, extracted_at,
      extraction_method, extraction_run_id, metadata
    )
    SELECT
      s.vehicle_id,
      'facebook_marketplace',
      s.facebook_id,
      'https://www.facebook.com/marketplace/item/' || s.facebook_id || '/',
      'listing',
      CASE WHEN s.gone THEN 'ended' ELSE 'unknown' END,
      CASE WHEN coalesce(s.current_price, s.price::numeric) > 0
           THEN coalesce(s.current_price, s.price::numeric) END,
      CASE WHEN s.gone THEN coalesce(s.removed_at, s.last_seen_at, s.observed_at) END,
      s.observed_at,
      'land_marketplace_listing_event',
      p_run_id,
      jsonb_build_object(
        'source', 'marketplace_listings',
        'source_observed_at', to_char(s.observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'marketplace_listing_id', s.listing_id
      )
    FROM src s
    WHERE NOT s.missing_vehicle
    ON CONFLICT (vehicle_id, source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL
    DO NOTHING
    RETURNING id, vehicle_id, source_listing_id, event_status
  ),
  logged AS (
    INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, event_id, vehicle_id, action)
    SELECT p_run_id, s.listing_id, l.id, s.vehicle_id,
           CASE WHEN s.gone THEN 'inserted_ended' ELSE 'inserted' END
    FROM landed l
    JOIN src s ON s.facebook_id = l.source_listing_id AND s.vehicle_id = l.vehicle_id
    RETURNING listing_id
  ),
  leftover AS (
    INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
    SELECT p_run_id, s.listing_id, s.vehicle_id, 'skipped_existing_event', 'already had facebook_marketplace event'
    FROM src s
    WHERE NOT s.missing_vehicle
      AND NOT EXISTS (SELECT 1 FROM logged lg WHERE lg.listing_id = s.listing_id)
    RETURNING listing_id
  ),
  done AS (
    SELECT listing_id FROM skipped
    UNION ALL
    SELECT listing_id FROM logged
    UNION ALL
    SELECT listing_id FROM leftover
  ),
  cleared AS (
    DELETE FROM public.marketplace_listing_event_queue q
    WHERE q.run_id = p_run_id
      AND q.listing_id IN (SELECT listing_id FROM done)
    RETURNING listing_id
  )
  SELECT count(*) INTO v_cleared FROM cleared;

  RETURN QUERY
  SELECT lg.action, count(*)::bigint
  FROM public.marketplace_listing_event_log lg
  WHERE lg.run_id = p_run_id
  GROUP BY lg.action
  ORDER BY count(*) DESC;
END;
$fn$;

REVOKE ALL ON FUNCTION public.enqueue_marketplace_listing_events_missing(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.land_marketplace_listing_events_queue(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.enqueue_marketplace_listing_events_missing(text) TO service_role, postgres;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_events_queue(text, integer) TO service_role, postgres;

REVOKE ALL ON FUNCTION public.land_marketplace_listing_events_queue(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_events_queue(text, integer) TO service_role, postgres;
