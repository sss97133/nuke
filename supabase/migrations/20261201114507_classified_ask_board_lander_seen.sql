-- classified_ask_board_lander_seen
-- Window land_marketplace_listing_event rows on their listing observation clock.
-- Other sources (craigslist, ksl) stay on vehicle_events.created_at: their
-- metadata.source_observed_at is a later revisit clock and would pull old
-- asks into the 24h board.
-- Idempotent if the lander CASE is already present.
--
-- Revert board: restore from classified_ask_board__backup_20261201_created.

DO $do$
DECLARE
  def text;
  newdef text;
  old_select text := $s1$      ve.id, ve.vehicle_id, ve.source_platform, ve.source_url, ve.current_price, ve.created_at,$s1$;
  new_select text := $s2$      ve.id, ve.vehicle_id, ve.source_platform, ve.source_url, ve.current_price, ve.created_at,
      CASE
      WHEN ve.extraction_method = 'land_marketplace_listing_event'
        OR coalesce(ve.metadata->>'source','') = 'marketplace_listings'
      THEN coalesce(
        CASE WHEN ve.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
             THEN (ve.metadata->>'source_observed_at')::timestamptz END,
        ve.extracted_at, ve.created_at)
      ELSE ve.created_at
    END AS seen_at,$s2$;
  old_where text := $s3$      AND ve.ended_at IS NULL
      AND ve.created_at >= v_since
      AND ve.vehicle_id IS NOT NULL
    ORDER BY ve.vehicle_id, ve.created_at DESC, ve.id DESC$s3$;
  new_where text := $s4$      AND ve.ended_at IS NULL
      AND (CASE
      WHEN ve.extraction_method = 'land_marketplace_listing_event'
        OR coalesce(ve.metadata->>'source','') = 'marketplace_listings'
      THEN coalesce(
        CASE WHEN ve.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
             THEN (ve.metadata->>'source_observed_at')::timestamptz END,
        ve.extracted_at, ve.created_at)
      ELSE ve.created_at
    END) >= v_since
      AND ve.vehicle_id IS NOT NULL
    ORDER BY ve.vehicle_id, (CASE
      WHEN ve.extraction_method = 'land_marketplace_listing_event'
        OR coalesce(ve.metadata->>'source','') = 'marketplace_listings'
      THEN coalesce(
        CASE WHEN ve.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
             THEN (ve.metadata->>'source_observed_at')::timestamptz END,
        ve.extracted_at, ve.created_at)
      ELSE ve.created_at
    END) DESC, ve.id DESC$s4$;
  old_listed text := 'least(ev.posted_at, ev.created_at) AS listed_at';
  new_listed text := 'least(ev.posted_at, ev.seen_at) AS listed_at';
  old_newest text := $n1$'newest_seen_at', (SELECT max(created_at) FROM shaped)$n1$;
  new_newest text := $n2$'newest_seen_at', (SELECT max(seen_at) FROM shaped)$n2$;
  old_first text := $n3$'first_seen_at', created_at$n3$;
  new_first text := $n4$'first_seen_at', seen_at$n4$;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO def
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'classified_ask_board'
    AND pg_get_function_identity_arguments(p.oid) =
      'p_hours integer, p_lat double precision, p_lng double precision, p_radius_mi integer, p_min_taste integer, p_tier text, p_sort text, p_limit integer, p_offset integer';

  IF def IS NULL THEN
    RAISE EXCEPTION 'classified_ask_board not found';
  END IF;

  IF def LIKE '%extraction_method = ''land_marketplace_listing_event''%'
     AND def LIKE '%AS seen_at,%' THEN
    RAISE NOTICE 'classified_ask_board already windows lander rows on seen_at';
    RETURN;
  END IF;

  IF def LIKE '%AS seen_at,%'
     AND def NOT LIKE '%extraction_method = ''land_marketplace_listing_event''%' THEN
    IF EXISTS (
      SELECT 1 FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proname = 'classified_ask_board__backup_20261201_created'
    ) THEN
      def := replace(
        (SELECT pg_get_functiondef(p.oid)
         FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND p.proname = 'classified_ask_board__backup_20261201_created'),
        'public.classified_ask_board__backup_20261201_created(',
        'public.classified_ask_board(');
      EXECUTE def;
      SELECT pg_get_functiondef(p.oid) INTO def
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proname = 'classified_ask_board'
        AND pg_get_function_identity_arguments(p.oid) =
          'p_hours integer, p_lat double precision, p_lng double precision, p_radius_mi integer, p_min_taste integer, p_tier text, p_sort text, p_limit integer, p_offset integer';
    ELSE
      RAISE EXCEPTION 'cannot correct a broad seen_at window without classified_ask_board__backup_20261201_created';
    END IF;
  END IF;

  newdef := def;
  newdef := replace(newdef, old_select, new_select);
  newdef := replace(newdef, old_where, new_where);
  newdef := replace(newdef, old_listed, new_listed);
  newdef := replace(newdef, old_newest, new_newest);
  newdef := replace(newdef, old_first, new_first);
  IF newdef = def
     OR position('land_marketplace_listing_event' in newdef) = 0
     OR position('AS seen_at,' in newdef) = 0
     OR position('least(ev.posted_at, ev.seen_at) AS listed_at' in newdef) = 0
     OR position(new_first in newdef) = 0
     OR position(new_newest in newdef) = 0 THEN
    RAISE EXCEPTION 'classified_ask_board lander seen_at patch incomplete; left unchanged';
  END IF;
  EXECUTE newdef;
END;
$do$;
