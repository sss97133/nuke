-- Undo of 20270101020000_a_sold_ad_says_so: the two earlier texts, and no trigger, reader or count. What the landings wrote stays: the reason an ad
-- ended and the day it was read are true of it with or without the words on the page.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP TRIGGER IF EXISTS trg_01_sold_clock ON public.marketplace_listings;
DROP FUNCTION IF EXISTS public.marketplace_listing_sold_clock();

-- guardrail-allow(testimony-write): land_marketplace_listing_event: the text it had before.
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

CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(p_vehicle_id uuid, p_head jsonb)
RETURNS jsonb
LANGUAGE sql STABLE
SET search_path TO ''
AS $function$
  WITH ads AS MATERIALIZED (SELECT * FROM public.vehicle_ask_ads(ARRAY[p_vehicle_id]) a WHERE a.amount > 0),
  car AS MATERIALIZED (
    SELECT v.user_id IS NOT NULL OR v.owner_id IS NOT NULL OR v.uploaded_by IS NOT NULL AS held,
      (p_head#>>'{price,value}')::numeric AS amount, (p_head#>>'{price,observed_at}')::timestamptz AS as_of
    FROM public.vehicles v WHERE v.id = p_vehicle_id),
  ad AS (
    SELECT a.*, c.amount IS NULL AS blank FROM ads a CROSS JOIN car c
    WHERE CASE WHEN c.amount IS NULL
          -- A header without a price: what was asked last. An ad that is up states the price of the car itself (vehicle_price_facts).
          THEN NOT c.held AND NOT EXISTS (SELECT FROM ads o WHERE o.state = 'seen')
          ELSE a.amount = c.amount END
    ORDER BY a.state = 'seen' DESC, a.checked_at DESC NULLS LAST, a.event_id DESC
    LIMIT 1)
  SELECT jsonb_build_object(
    'priceLabel', CASE WHEN a.blank THEN 'Last ask' || CASE WHEN a.currency IS NULL THEN ' · currency unrecorded' ELSE '' END
                       WHEN a.state = 'seen' THEN p_head->>'priceLabel' ELSE replace(p_head->>'priceLabel', 'Asking', 'Last ask') END,
    'price', CASE WHEN a.blank THEN jsonb_build_object('value', a.amount, 'unit', coalesce(a.currency, ''), 'trust', 0.5, 'observed_at', a.amount_at,
                    'source', jsonb_build_object('kind', 'listing', 'method', 'ask', 'url', a.url, 'label', upper(translate(a.site, '-_', '  '))))
                  ELSE p_head->'price' END
      || CASE WHEN a.amount_at IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('observed_at', a.amount_at) END
      -- The header's own link stays when it opens this ad.
      || CASE WHEN a.blank OR a.url IS NULL
                OR rtrim(replace(a.url, '://www.', '://'), '/') = rtrim(replace(p_head#>>'{price,source,url}', '://www.', '://'), '/')
              THEN '{}'::jsonb
              ELSE jsonb_build_object('source', (p_head#>'{price,source}')
                || jsonb_build_object('url', a.url, 'label', upper(translate(a.site, '-_', '  ')))) END
      || CASE a.state WHEN 'seen' THEN '{}'::jsonb ELSE jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
           'limitation', CASE a.state WHEN 'ended' THEN 'The ad has ended. Sale outcome unknown.'
                                      ELSE 'The ad has not been seen since. Sale outcome unknown.' END)) END,
    'header_form', jsonb_build_object('kind', 'classified_ask', 'method', 'ad_ask_v1', 'vehicle_id', p_vehicle_id, 'event_id', a.event_id,
      'site', a.site, 'url', a.url, 'checked_at', a.checked_at, 'status', a.state))
  FROM ad a
  UNION ALL
  -- No ad on file states the price: it was read once, and nothing says that it is still asked.
  SELECT jsonb_build_object(
    'priceLabel', replace(p_head->>'priceLabel', 'Asking', 'Last ask'),
    'price', (p_head->'price') || jsonb_build_object('qualification', jsonb_build_object('role', 'Last observed ask',
      'limitation', 'No ad on file states this price now. Sale outcome unknown.')))
  FROM car c
  WHERE c.amount IS NOT NULL AND public.ask_is_up(NULL, c.as_of, c.held) IS FALSE
    AND NOT EXISTS (SELECT FROM ads a WHERE a.amount = c.amount)
$function$;
DROP FUNCTION IF EXISTS public.ad_marked_sold(jsonb);

UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The words this counted were taken back (undo of 20270101020000).'
WHERE key = 'facebook-ads-say-what-was-seen' AND closed_at IS NULL;
COMMIT;
