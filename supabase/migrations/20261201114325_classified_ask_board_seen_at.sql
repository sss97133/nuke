-- classified_ask_board_seen_at
-- Window and sort classified asks on the listing observation clock
-- (metadata.source_observed_at, else extracted_at, else created_at), not on
-- vehicle_events.created_at. A late backfill must not appear as a fresh ask.
-- Also: is_for_sale is set only when the listing was seen in the last 14 days,
-- so a legacy backfill does not mark stale vehicles for sale.
-- land_marketplace_listing_events_missing backfills linked rows that still
-- have no facebook_marketplace vehicle_events row.
--
-- Revert board: restore from classified_ask_board__backup_20261201_created.
-- Revert backfill: SELECT public.revert_land_marketplace_listing_events('<run_id>');

-- guardrail-allow(testimony-write): land_marketplace_listing_event: same lander as 20261201113419; this file only replaces the function to gate is_for_sale on a 14-day last_seen clock.
CREATE OR REPLACE FUNCTION public.land_marketplace_listing_event(
  p_listing_id uuid,
  p_run_id text DEFAULT NULL,
  p_raise boolean DEFAULT true
) RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  m public.marketplace_listings%ROWTYPE;
  v_run text;
  v_url text;
  v_observed_at timestamptz;
  v_price numeric;
  v_gone boolean;
  v_ended_at timestamptz;
  v_prior timestamptz;
  v_event_id uuid;
  v_status text;
  v_live_status text;
  v_sold_at timestamptz;
  v_ended_live timestamptz;
  v_meta jsonb;
  v_locked boolean;
  v_action text;
  v_prior_for_sale boolean;
  v_for_sale_set boolean := false;
  v_seen_recently boolean;
BEGIN
  SELECT * INTO m FROM public.marketplace_listings WHERE id = p_listing_id;
  IF NOT FOUND THEN
    RETURN 'skipped_missing_listing';
  END IF;

  IF m.vehicle_id IS NULL OR btrim(coalesce(m.facebook_id, '')) = '' THEN
    RETURN 'skipped_no_vehicle';
  END IF;

  IF coalesce(m.platform, 'facebook_marketplace') NOT IN ('facebook_marketplace', 'facebook-marketplace', 'facebook') THEN
    RETURN 'skipped_platform';
  END IF;

  v_run := nullif(btrim(coalesce(p_run_id, current_setting('app.run_id', true), '')), '');
  IF v_run IS NULL THEN
    v_run := 'land_marketplace_listing_event:' || to_char(timezone('UTC', now()), 'YYYY-MM-DD') || ':' || txid_current()::text;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = m.vehicle_id) THEN
    INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
    VALUES (v_run, m.id, m.vehicle_id, 'skipped_missing_vehicle', 'vehicle_id not in vehicles');
    RETURN 'skipped_missing_vehicle';
  END IF;

  v_url := 'https://www.facebook.com/marketplace/item/' || btrim(m.facebook_id) || '/';

  BEGIN
    v_observed_at := coalesce(
      (nullif(btrim(m.raw_scrape_data->>'retrieved_at_utc'), ''))::timestamptz,
      m.first_seen_at,
      m.scraped_at,
      m.created_at,
      now()
    );
  EXCEPTION WHEN others THEN
    v_observed_at := coalesce(m.first_seen_at, m.scraped_at, m.created_at, now());
  END;

  v_price := coalesce(m.current_price, m.price::numeric);
  IF v_price IS NOT NULL AND v_price <= 0 THEN
    v_price := NULL;
  END IF;

  v_gone := lower(coalesce(m.status, '')) IN ('sold', 'removed', 'ended')
            OR m.removed_at IS NOT NULL;
  v_ended_at := CASE WHEN v_gone THEN coalesce(m.removed_at, m.last_seen_at, v_observed_at) END;

  SELECT ve.id, ve.event_status, ve.sold_at, ve.ended_at, ve.metadata
    INTO v_event_id, v_live_status, v_sold_at, v_ended_live, v_meta
  FROM public.vehicle_events ve
  WHERE ve.vehicle_id = m.vehicle_id
    AND ve.source_platform = 'facebook_marketplace'
    AND ve.source_listing_id = btrim(m.facebook_id)
  LIMIT 1;

  IF v_event_id IS NOT NULL THEN
    v_prior := CASE
      WHEN v_meta ? 'source_observed_at'
           AND (v_meta->>'source_observed_at') ~ '^[0-9]{4}-'
      THEN (v_meta->>'source_observed_at')::timestamptz
    END;
    IF v_prior IS NOT NULL AND v_observed_at < v_prior THEN
      INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, event_id, vehicle_id, action, detail)
      VALUES (v_run, m.id, v_event_id, m.vehicle_id, 'skipped_older_observation', v_prior::text);
      RETURN 'skipped_older_observation';
    END IF;

    v_locked := coalesce((v_meta->>'clock_locked_by_supersession')::boolean, false)
                OR (jsonb_typeof(v_meta->'episode_supersessions') = 'array'
                    AND jsonb_array_length(v_meta->'episode_supersessions') > 0);

    v_meta := coalesce(v_meta, '{}'::jsonb) || jsonb_build_object(
      'source', 'marketplace_listings',
      'source_observed_at', to_char(v_observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'marketplace_listing_id', m.id
    );

    UPDATE public.vehicle_events
    SET source_url = v_url,
        current_price = COALESCE(v_price, current_price),
        event_status = CASE
          WHEN v_gone AND coalesce(event_status, '') NOT IN ('ended', 'sold') THEN 'ended'
          ELSE event_status
        END,
        ended_at = CASE
          WHEN v_locked OR ended_at IS NOT NULL OR NOT v_gone THEN ended_at
          ELSE v_ended_at
        END,
        extracted_at = COALESCE(extracted_at, v_observed_at),
        metadata = v_meta
    WHERE id = v_event_id;

    v_action := CASE WHEN v_gone THEN 'ended' ELSE 'updated' END;
  ELSE
    v_status := CASE WHEN v_gone THEN 'ended' ELSE 'unknown' END;
    INSERT INTO public.vehicle_events (
      vehicle_id,
      source_platform,
      source_listing_id,
      source_url,
      event_type,
      event_status,
      current_price,
      ended_at,
      extracted_at,
      extraction_method,
      extraction_run_id,
      metadata
    ) VALUES (
      m.vehicle_id,
      'facebook_marketplace',
      btrim(m.facebook_id),
      v_url,
      'listing',
      v_status,
      v_price,
      v_ended_at,
      v_observed_at,
      'land_marketplace_listing_event',
      v_run,
      jsonb_build_object(
        'source', 'marketplace_listings',
        'source_observed_at', to_char(v_observed_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'marketplace_listing_id', m.id
      )
    )
    RETURNING id INTO v_event_id;
    v_action := CASE WHEN v_gone THEN 'inserted_ended' ELSE 'inserted' END;
  END IF;

  -- Only mark the vehicle for sale when this listing was seen recently.
  -- A late backfill of October (or older) rows must not flip is_for_sale.
  v_seen_recently := coalesce(m.last_seen_at, v_observed_at) >= now() - interval '14 days';
  IF NOT v_gone AND v_seen_recently THEN
    SELECT is_for_sale INTO v_prior_for_sale
    FROM public.vehicles
    WHERE id = m.vehicle_id;

    IF v_prior_for_sale IS NOT TRUE THEN
      UPDATE public.vehicles
      SET is_for_sale = true
      WHERE id = m.vehicle_id
        AND is_for_sale IS NOT TRUE;
      IF FOUND THEN
        v_for_sale_set := true;
      END IF;
    END IF;
  END IF;

  INSERT INTO public.marketplace_listing_event_log (
    run_id, listing_id, event_id, vehicle_id, action, prior_is_for_sale
  ) VALUES (
    v_run, m.id, v_event_id, m.vehicle_id, v_action,
    CASE WHEN v_for_sale_set THEN v_prior_for_sale END
  );

  IF v_for_sale_set THEN
    INSERT INTO public.marketplace_listing_event_log (
      run_id, listing_id, event_id, vehicle_id, action, prior_is_for_sale
    ) VALUES (
      v_run, m.id, v_event_id, m.vehicle_id, 'for_sale_set', v_prior_for_sale
    );
  END IF;

  RETURN v_action;
EXCEPTION WHEN others THEN
  INSERT INTO public.marketplace_listing_event_log (run_id, listing_id, vehicle_id, action, detail)
  VALUES (coalesce(v_run, p_run_id, 'error'), p_listing_id, m.vehicle_id, 'error', SQLERRM);
  IF p_raise THEN
    RAISE;
  END IF;
  RAISE WARNING 'land_marketplace_listing_event %: %', p_listing_id, SQLERRM;
  RETURN 'error';
END;
$fn$;


CREATE OR REPLACE FUNCTION public.land_marketplace_listing_events_missing(
  p_run_id text,
  p_limit integer DEFAULT 50
) RETURNS TABLE(action text, n bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r record;
  v_action text;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 500);
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  PERFORM set_config('app.writer', 'land_marketplace_listing_event', true);
  PERFORM set_config('app.run_id', p_run_id, true);

  FOR r IN
    WITH ev AS MATERIALIZED (
      SELECT DISTINCT source_listing_id AS facebook_id
      FROM public.vehicle_events
      WHERE source_platform = 'facebook_marketplace'
        AND source_listing_id IS NOT NULL
    )
    SELECT m.id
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
    ORDER BY m.created_at, m.id
    LIMIT v_limit
  LOOP
    v_action := public.land_marketplace_listing_event(r.id, p_run_id, true);
  END LOOP;

  RETURN QUERY
  SELECT l.action, count(*)::bigint
  FROM public.marketplace_listing_event_log l
  WHERE l.run_id = p_run_id
  GROUP BY l.action
  ORDER BY count(*) DESC;
END;
$fn$;

REVOKE ALL ON FUNCTION public.land_marketplace_listing_events_missing(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_events_missing(text, integer) TO service_role, postgres;

-- Board window is in 20261201114507_classified_ask_board_lander_seen.sql.
-- An earlier draft of this migration patched every source onto
-- metadata.source_observed_at; that was reverted on production
-- (classified_ask_board__backup_20261201_created) because Craigslist
-- revisit clocks inflated the 24h board.

