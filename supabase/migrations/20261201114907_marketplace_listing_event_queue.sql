-- marketplace_listing_event_queue
-- Queue + set-based lander for linked marketplace_listings rows that still
-- have no facebook_marketplace vehicle_events row. Same projection as
-- land_marketplace_listing_event; does not create vehicles or set is_for_sale
-- (stale backfill must not flip vehicles).
-- Revert data: SELECT public.revert_land_marketplace_listing_events(p_run_id);

-- guardrail-allow(testimony-write): land_marketplace_listing_events_queue: set-based path of the same lander for missing linked marketplace_listings rows; same projection, no vehicle create, no is_for_sale flip.
CREATE TABLE IF NOT EXISTS public.marketplace_listing_event_queue (
  run_id text NOT NULL,
  listing_id uuid NOT NULL,
  PRIMARY KEY (run_id, listing_id)
);

ALTER TABLE public.marketplace_listing_event_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_listing_event_queue FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.marketplace_listing_event_queue TO service_role, postgres;

CREATE OR REPLACE FUNCTION public.enqueue_marketplace_listing_events_missing(p_run_id text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  n bigint;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  WITH ev AS MATERIALIZED (
    SELECT DISTINCT source_listing_id AS facebook_id
    FROM public.vehicle_events
    WHERE source_platform = 'facebook_marketplace'
      AND source_listing_id IS NOT NULL
  ),
  ins AS (
    INSERT INTO public.marketplace_listing_event_queue (run_id, listing_id)
    SELECT p_run_id, m.id
    FROM public.marketplace_listings m
    LEFT JOIN ev ON ev.facebook_id = m.facebook_id
    WHERE m.vehicle_id IS NOT NULL
      AND btrim(coalesce(m.facebook_id, '')) <> ''
      AND coalesce(m.platform, 'facebook_marketplace') IN ('facebook_marketplace', 'facebook-marketplace', 'facebook')
      AND ev.facebook_id IS NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.marketplace_listing_event_log l
        WHERE l.run_id = p_run_id AND l.listing_id = m.id
          AND l.action NOT IN ('error', 'skipped_older_observation')
      )
    ON CONFLICT DO NOTHING
    RETURNING listing_id
  )
  SELECT count(*) INTO n FROM ins;
  RETURN n;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.land_marketplace_listing_events_queue(
  p_run_id text,
  p_limit integer DEFAULT 500
) RETURNS TABLE(action text, n bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_limit integer := least(greatest(coalesce(p_limit, 500), 1), 2000);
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


CREATE OR REPLACE PROCEDURE public.land_marketplace_listing_events_queue_run(
  p_run_id text,
  p_batch integer DEFAULT 500,
  p_max_batches integer DEFAULT 10
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $proc$
DECLARE
  i integer := 0;
  v_before bigint;
  v_after bigint;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;
  LOOP
    i := i + 1;
    EXIT WHEN i > greatest(coalesce(p_max_batches, 1), 1);
    SELECT count(*) INTO v_before
    FROM public.marketplace_listing_event_log
    WHERE run_id = p_run_id;
    PERFORM * FROM public.land_marketplace_listing_events_queue(p_run_id, p_batch);
    SELECT count(*) INTO v_after
    FROM public.marketplace_listing_event_log
    WHERE run_id = p_run_id;
    COMMIT;
    EXIT WHEN v_after = v_before;
  END LOOP;
END;
$proc$;

REVOKE ALL ON PROCEDURE public.land_marketplace_listing_events_queue_run(text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE public.land_marketplace_listing_events_queue_run(text, integer, integer) TO service_role, postgres;
