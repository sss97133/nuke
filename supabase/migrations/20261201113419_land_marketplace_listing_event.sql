-- land_marketplace_listing_event
-- Project a marketplace_listings row that already has a vehicle_id into the
-- classified listing episode (vehicle_events, source_platform facebook_marketplace)
-- that classified_ask_board and the Sources rollup read.
--
-- Muse (and any other direct insert) writes marketplace_listings and stops there.
-- extract-facebook-marketplace/integrate.ts and ingest/classifiedEvent.ts only run
-- when the edge function is invoked; the fb-marketplace-* crons that used to call
-- that path are active=false (old collector / rate-limit path; not re-enabled here).
-- This SQL producer fires on INSERT/UPDATE so a direct insert reaches the feed
-- without creating vehicles or merging them.
--
-- Revert: select public.revert_land_marketplace_listing_events('<run_id>');
--         then drop trigger/functions/table, and restore classified_ask_board
--         from classified_ask_board__backup_20261201.

-- guardrail-allow(testimony-write): land_marketplace_listing_event: lands a facebook_marketplace listing episode from an already-stored marketplace_listings row (vehicle_id + facebook_id); writes extracted_at from listing clocks and does not invent endings.
-- guardrail-allow(testimony-write): revert_land_marketplace_listing_events: deletes only vehicle_events with this extraction_method and the given extraction_run_id, then restores is_for_sale from the run log.
-- guardrail-allow(center-key-fk): marketplace_listing_event_log.vehicle_id: the log must record skipped_missing_vehicle rows whose vehicle_id is absent from vehicles, so a foreign key would drop those skips.
CREATE TABLE IF NOT EXISTS public.marketplace_listing_event_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id text NOT NULL,
  listing_id uuid NOT NULL,
  event_id uuid,
  vehicle_id uuid,
  action text NOT NULL,
  detail text,
  prior_is_for_sale boolean,
  created_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.marketplace_listing_event_log IS
  'Run-stamped log for land_marketplace_listing_event; revert_land_marketplace_listing_events reads it.';

ALTER TABLE public.marketplace_listing_event_log ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.marketplace_listing_event_log FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.marketplace_listing_event_log TO service_role, postgres;

CREATE INDEX IF NOT EXISTS marketplace_listing_event_log_run_id_idx
  ON public.marketplace_listing_event_log (run_id);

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

  IF NOT v_gone THEN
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

COMMENT ON FUNCTION public.land_marketplace_listing_event(uuid, text, boolean) IS
  'Write or update the facebook_marketplace listing event for one marketplace_listings row that already has a vehicle_id. Never creates vehicles.';

CREATE OR REPLACE FUNCTION public.land_marketplace_listing_events(
  p_run_id text,
  p_ingested_by_like text DEFAULT 'Muse%',
  p_limit integer DEFAULT 50
) RETURNS TABLE(action text, n bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r record;
  v_action text;
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  PERFORM set_config('app.writer', 'land_marketplace_listing_event', true);
  PERFORM set_config('app.run_id', p_run_id, true);

  FOR r IN
    SELECT m.id
    FROM public.marketplace_listings m
    WHERE m.raw_scrape_data->>'ingested_by' LIKE p_ingested_by_like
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

CREATE OR REPLACE FUNCTION public.revert_land_marketplace_listing_events(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_for_sale integer := 0;
  v_events integer := 0;
  v_log integer := 0;
BEGIN
  IF p_run_id IS NULL OR btrim(p_run_id) = '' THEN
    RAISE EXCEPTION 'p_run_id is required' USING ERRCODE = '22023';
  END IF;

  UPDATE public.vehicles v
  SET is_for_sale = l.prior_is_for_sale
  FROM public.marketplace_listing_event_log l
  WHERE l.run_id = p_run_id
    AND l.action = 'for_sale_set'
    AND v.id = l.vehicle_id
    AND l.prior_is_for_sale IS NOT NULL;
  GET DIAGNOSTICS v_for_sale = ROW_COUNT;

  DELETE FROM public.vehicle_events ve
  WHERE ve.extraction_run_id = p_run_id
    AND ve.extraction_method = 'land_marketplace_listing_event';
  GET DIAGNOSTICS v_events = ROW_COUNT;

  DELETE FROM public.marketplace_listing_event_log
  WHERE run_id = p_run_id;
  GET DIAGNOSTICS v_log = ROW_COUNT;

  RETURN jsonb_build_object(
    'run_id', p_run_id,
    'is_for_sale_restored', v_for_sale,
    'events_deleted', v_events,
    'log_rows_deleted', v_log
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.trg_land_marketplace_listing_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF NEW.vehicle_id IS NULL OR btrim(coalesce(NEW.facebook_id, '')) = '' THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.platform, 'facebook_marketplace') NOT IN ('facebook_marketplace', 'facebook-marketplace', 'facebook') THEN
    RETURN NEW;
  END IF;
  PERFORM public.land_marketplace_listing_event(NEW.id, NULL, false);
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS trg_land_marketplace_listing_event ON public.marketplace_listings;
CREATE TRIGGER trg_land_marketplace_listing_event
  AFTER INSERT OR UPDATE OF vehicle_id, facebook_id, url, price, current_price, status, removed_at, first_seen_at, last_seen_at
  ON public.marketplace_listings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_land_marketplace_listing_event();

REVOKE ALL ON FUNCTION public.land_marketplace_listing_event(uuid, text, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.land_marketplace_listing_events(text, text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revert_land_marketplace_listing_events(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_event(uuid, text, boolean) TO service_role, postgres;
GRANT EXECUTE ON FUNCTION public.land_marketplace_listing_events(text, text, integer) TO service_role, postgres;
GRANT EXECUTE ON FUNCTION public.revert_land_marketplace_listing_events(text) TO service_role, postgres;

-- Snapshot classified_ask_board, then exclude ended/sold listing events so a
-- just-written ended Sold row is not an ask. Live Craigslist asks keep event_status
-- 'unknown' and are unchanged in the 24h window.
DO $do$
DECLARE
  def text;
  backup_def text;
  newdef text;
  old_pat text :=
    E'    FROM public.vehicle_events ve\n'
    || E'    WHERE ve.source_platform IN (''craigslist'', ''facebook_marketplace'', ''ksl'')\n'
    || E'      AND ve.created_at >= v_since\n'
    || E'      AND ve.vehicle_id IS NOT NULL';
  new_pat text :=
    E'    FROM public.vehicle_events ve\n'
    || E'    WHERE ve.source_platform IN (''craigslist'', ''facebook_marketplace'', ''ksl'')\n'
    || E'      AND ve.event_type = ''listing''\n'
    || E'      AND coalesce(ve.event_status, ''unknown'') NOT IN (''ended'', ''sold'', ''removed'')\n'
    || E'      AND ve.ended_at IS NULL\n'
    || E'      AND ve.created_at >= v_since\n'
    || E'      AND ve.vehicle_id IS NOT NULL';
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

  IF position('classified_ask_board__backup_20261201(' in def) = 0 THEN
    backup_def := replace(def, 'public.classified_ask_board(', 'public.classified_ask_board__backup_20261201(');
    EXECUTE backup_def;
  END IF;

  IF def LIKE '%AND ve.event_type = ''listing''%' AND def LIKE '%NOT IN (''ended'', ''sold'', ''removed'')%' THEN
    RAISE NOTICE 'classified_ask_board already filters ended listing events';
  ELSE
    newdef := replace(def, old_pat, new_pat);
    IF newdef = def THEN
      RAISE EXCEPTION 'classified_ask_board WHERE pattern not found; left unchanged';
    END IF;
    EXECUTE newdef;
  END IF;
END;
$do$;

REVOKE ALL ON FUNCTION public.classified_ask_board__backup_20261201(integer, double precision, double precision, integer, integer, text, text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.classified_ask_board__backup_20261201(integer, double precision, double precision, integer, integer, text, text, integer, integer) TO service_role, postgres;
