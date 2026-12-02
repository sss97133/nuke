-- Prefer marketplace_listings.raw_scrape_data.listing_created_at as the
-- lander board clock so a saved-but-old Facebook listing is not written as a
-- fresh ask. Sighting freshness (skip older observation, is_for_sale 14-day
-- window) stays on last_seen_at / first_seen_at.
-- Does not replace classified_ask_board or classified_listing_seen_at.
--
-- Revert clocks: SELECT public.revert_repair_marketplace_listing_event_clocks('<run_id>');
-- Revert lander body: psql the backup at
--   /workspace/backups/muse_arrival_20261201/land_marketplace_listing_event__pre_posted_at.sql

CREATE OR REPLACE FUNCTION public.marketplace_listing_posted_at(p_raw jsonb)
RETURNS timestamptz
LANGUAGE sql
STABLE
SET search_path TO 'pg_catalog', 'pg_temp'
AS $fn$
  SELECT CASE
    WHEN p_raw IS NULL OR p_raw->'listing_created_at' IS NULL OR p_raw->'listing_created_at' = 'null'::jsonb THEN NULL
    WHEN jsonb_typeof(p_raw->'listing_created_at') = 'number' THEN
      CASE
        WHEN (p_raw->>'listing_created_at')::numeric > 1e12 THEN to_timestamp((p_raw->>'listing_created_at')::numeric / 1000.0)
        WHEN (p_raw->>'listing_created_at')::numeric > 1e9 THEN to_timestamp((p_raw->>'listing_created_at')::numeric)
        ELSE NULL
      END
    WHEN (p_raw->>'listing_created_at') ~ '^[0-9]+(\.[0-9]+)?$' THEN
      CASE
        WHEN (p_raw->>'listing_created_at')::numeric > 1e12 THEN to_timestamp((p_raw->>'listing_created_at')::numeric / 1000.0)
        WHEN (p_raw->>'listing_created_at')::numeric > 1e9 THEN to_timestamp((p_raw->>'listing_created_at')::numeric)
        ELSE NULL
      END
    WHEN pg_input_is_valid(p_raw->>'listing_created_at', 'timestamptz')
      THEN (p_raw->>'listing_created_at')::timestamptz
    ELSE NULL
  END;
$fn$;

REVOKE ALL ON FUNCTION public.marketplace_listing_posted_at(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.marketplace_listing_posted_at(jsonb) TO service_role, postgres, authenticated, anon;

-- guardrail-allow(testimony-write): land_marketplace_listing_event: lands a facebook_marketplace listing episode from an already-stored marketplace_listings row; board clock prefers listing_created_at when present; does not invent endings.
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
  v_posted_at timestamptz;
  v_sighted_at timestamptz;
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

  v_posted_at := public.marketplace_listing_posted_at(m.raw_scrape_data);

  BEGIN
    v_sighted_at := coalesce(
      (nullif(btrim(m.raw_scrape_data->>'retrieved_at_utc'), ''))::timestamptz,
      m.last_seen_at,
      m.first_seen_at,
      m.scraped_at,
      m.created_at,
      now()
    );
  EXCEPTION WHEN others THEN
    v_sighted_at := coalesce(m.last_seen_at, m.first_seen_at, m.scraped_at, m.created_at, now());
  END;

  -- Board window (classified_listing_seen_at reads source_observed_at / extracted_at).
  -- Use the listing's own posted time when Muse provided it; never treat save time as the post date.
  v_observed_at := coalesce(v_posted_at, v_sighted_at);

  v_price := coalesce(m.current_price, m.price::numeric);
  IF v_price IS NOT NULL AND v_price <= 0 THEN
    v_price := NULL;
  END IF;

  v_gone := lower(coalesce(m.status, '')) IN ('sold', 'removed', 'ended')
            OR m.removed_at IS NOT NULL;
  v_ended_at := CASE WHEN v_gone THEN coalesce(m.removed_at, m.last_seen_at, v_sighted_at) END;

  SELECT ve.id, ve.event_status, ve.sold_at, ve.ended_at, ve.metadata
    INTO v_event_id, v_live_status, v_sold_at, v_ended_live, v_meta
  FROM public.vehicle_events ve
  WHERE ve.vehicle_id = m.vehicle_id
    AND ve.source_platform = 'facebook_marketplace'
    AND ve.source_listing_id = btrim(m.facebook_id)
  LIMIT 1;

  IF v_event_id IS NOT NULL THEN
    -- Sighting freshness, not the posted-at board clock.
    v_prior := CASE
      WHEN v_meta ? 'source_sighted_at'
           AND (v_meta->>'source_sighted_at') ~ '^[0-9]{4}-'
      THEN (v_meta->>'source_sighted_at')::timestamptz
      WHEN v_meta ? 'source_observed_at'
           AND (v_meta->>'source_observed_at') ~ '^[0-9]{4}-'
           AND coalesce(v_meta->>'source_observed_at_is_posted_at', '') IS DISTINCT FROM 'true'
      THEN (v_meta->>'source_observed_at')::timestamptz
    END;
    IF v_prior IS NOT NULL AND v_sighted_at < v_prior THEN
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
      'source_sighted_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
      'source_observed_at_is_posted_at', (v_posted_at IS NOT NULL),
      'marketplace_listing_id', m.id
    );
    IF v_posted_at IS NOT NULL THEN
      v_meta := v_meta || jsonb_build_object(
        'listing_posted_at', to_char(v_posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      );
    END IF;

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
        'source_sighted_at', to_char(v_sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'source_observed_at_is_posted_at', (v_posted_at IS NOT NULL),
        'marketplace_listing_id', m.id
      ) || CASE WHEN v_posted_at IS NOT NULL THEN jsonb_build_object(
        'listing_posted_at', to_char(v_posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
      ) ELSE '{}'::jsonb END
    )
    RETURNING id INTO v_event_id;
    v_action := CASE WHEN v_gone THEN 'inserted_ended' ELSE 'inserted' END;
  END IF;

  -- Only mark the vehicle for sale when this listing was seen recently.
  -- A late backfill of October (or older) rows must not flip is_for_sale.
  -- Use the sighting clock, not the posted-at board clock.
  v_seen_recently := coalesce(m.last_seen_at, v_sighted_at) >= now() - interval '14 days';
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

CREATE TABLE IF NOT EXISTS public.marketplace_listing_event_clock_log (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  run_id text NOT NULL,
  event_id uuid NOT NULL,
  listing_id uuid,
  prior_extracted_at timestamptz,
  prior_source_observed_at text,
  new_extracted_at timestamptz,
  new_source_observed_at text,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.marketplace_listing_event_clock_log ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS marketplace_listing_event_clock_log_run_id_idx
  ON public.marketplace_listing_event_clock_log (run_id);

GRANT SELECT, INSERT, DELETE ON public.marketplace_listing_event_clock_log TO service_role, postgres;
GRANT USAGE, SELECT ON SEQUENCE public.marketplace_listing_event_clock_log_id_seq TO service_role, postgres;

-- guardrail-allow(testimony-write): repair_marketplace_listing_event_clocks: rewrites extracted_at and metadata.source_observed_at on land_marketplace_listing_event rows to listing_created_at when Muse provided it; logs priors for revert.
CREATE OR REPLACE FUNCTION public.repair_marketplace_listing_event_clocks(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_n int := 0;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  WITH muse AS (
    SELECT m.id,
           m.vehicle_id,
           m.facebook_id,
           m.last_seen_at,
           m.first_seen_at,
           m.scraped_at,
           public.marketplace_listing_posted_at(m.raw_scrape_data) AS posted_at
    FROM public.marketplace_listings m
    WHERE m.vehicle_id IS NOT NULL
      AND m.facebook_id IS NOT NULL
      AND m.raw_scrape_data ? 'listing_created_at'
  ), tgt AS (
    SELECT ve.id AS event_id,
           muse.id AS listing_id,
           ve.extracted_at AS prior_extracted_at,
           ve.metadata->>'source_observed_at' AS prior_source_observed_at,
           muse.posted_at,
           coalesce(muse.last_seen_at, muse.first_seen_at, muse.scraped_at, ve.extracted_at) AS sighted_at
    FROM muse
    JOIN public.vehicle_events ve
      ON ve.vehicle_id = muse.vehicle_id
     AND ve.source_listing_id = muse.facebook_id
     AND ve.source_platform = 'facebook_marketplace'
     AND ve.event_type = 'listing'
     AND ve.extraction_method = 'land_marketplace_listing_event'
    WHERE muse.posted_at IS NOT NULL
      AND (
        ve.extracted_at IS DISTINCT FROM muse.posted_at
        OR coalesce(ve.metadata->>'source_observed_at_is_posted_at', '') IS DISTINCT FROM 'true'
      )
  ), upd AS (
    UPDATE public.vehicle_events ve
    SET extracted_at = tgt.posted_at,
        metadata = coalesce(ve.metadata, '{}'::jsonb) || jsonb_build_object(
          'source_observed_at', to_char(tgt.posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
          'source_sighted_at', to_char(tgt.sighted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
          'source_observed_at_is_posted_at', true,
          'listing_posted_at', to_char(tgt.posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
        )
    FROM tgt
    WHERE ve.id = tgt.event_id
    RETURNING ve.id, tgt.listing_id, tgt.prior_extracted_at, tgt.prior_source_observed_at, tgt.posted_at
  )
  INSERT INTO public.marketplace_listing_event_clock_log (
    run_id, event_id, listing_id, prior_extracted_at, prior_source_observed_at,
    new_extracted_at, new_source_observed_at
  )
  SELECT p_run_id, id, listing_id, prior_extracted_at, prior_source_observed_at,
         posted_at, to_char(posted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
  FROM upd;

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('run_id', p_run_id, 'repaired', v_n);
END;
$fn$;

-- guardrail-allow(testimony-write): revert_repair_marketplace_listing_event_clocks: restores extracted_at and source_observed_at from marketplace_listing_event_clock_log for a run_id.
CREATE OR REPLACE FUNCTION public.revert_repair_marketplace_listing_event_clocks(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_n int := 0;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  WITH tgt AS (
    SELECT DISTINCT ON (event_id) *
    FROM public.marketplace_listing_event_clock_log
    WHERE run_id = p_run_id
    ORDER BY event_id, id
  ), upd AS (
    UPDATE public.vehicle_events ve
    SET extracted_at = tgt.prior_extracted_at,
        metadata = coalesce(ve.metadata, '{}'::jsonb)
          || jsonb_build_object(
               'source_observed_at', tgt.prior_source_observed_at,
               'source_observed_at_is_posted_at', false
             )
          - 'listing_posted_at'
          - 'source_sighted_at'
    FROM tgt
    WHERE ve.id = tgt.event_id
    RETURNING ve.id
  )
  SELECT count(*) INTO v_n FROM upd;

  DELETE FROM public.marketplace_listing_event_clock_log WHERE run_id = p_run_id;

  RETURN jsonb_build_object('run_id', p_run_id, 'restored', v_n);
END;
$fn$;

REVOKE ALL ON FUNCTION public.repair_marketplace_listing_event_clocks(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revert_repair_marketplace_listing_event_clocks(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.repair_marketplace_listing_event_clocks(text) TO service_role, postgres;
GRANT EXECUTE ON FUNCTION public.revert_repair_marketplace_listing_event_clocks(text) TO service_role, postgres;
