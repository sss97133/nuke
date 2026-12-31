-- Listings a person saved are re-read first, and a re-read fills what the save left blank.
--
-- Measured live 2026-12-31: the revisit sweep lands about 190 visits a day, none of them on a saved
-- listing, because marketplace_revisit_due() takes status 'active' and the saves writer lands
-- 'Available' (433 open saves in 45 days, 60 with no price). marketplace_revisit_record() also
-- dropped the price it was handed when the row had none: it stored only a move from an earlier price.
--
--   1. marketplace_revisit_due(): saved listings with no price lead the batch, at most 16 so that
--      unreadable ones cannot fill it; at most 8 other saves follow in their usual turn.
--   2. marketplace_revisit_record(): fills price, location, description, photos and mileage only
--      where the row has none, and names the filled fields in raw_scrape_data.revisits[].
-- No row is written here. The four new arguments are optional, so current callers keep working.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.marketplace_revisit_due(
  p_limit int DEFAULT 24,
  p_now timestamptz DEFAULT now()
)
RETURNS TABLE (
  listing_id uuid,
  facebook_id text,
  url text,
  parsed_year int,
  first_seen_at timestamptz,
  last_seen_at timestamptz,
  ask numeric,
  tier int
)
LANGUAGE sql STABLE SET search_path = public SET statement_timeout = '30s' AS $fn$
  WITH saved AS MATERIALIZED (
    SELECT m.id, m.facebook_id, m.url, m.parsed_year, m.first_seen_at, m.last_seen_at,
           coalesce(m.current_price, m.price) AS ask,
           coalesce(m.current_price, m.price) IS NULL AS blank,
           m.raw_scrape_data ? 'revisits' AS visited
    FROM public.marketplace_listings m
    WHERE m.user_saved
      AND m.platform = 'facebook_marketplace'
      AND m.status IN ('active', 'Available')
      AND m.removed_at IS NULL
      AND m.facebook_id IS NOT NULL
      AND m.first_seen_at >= p_now - interval '45 days'
  ), picked AS (
    (SELECT s.id, s.facebook_id, s.url, s.parsed_year, s.first_seen_at, s.last_seen_at, s.ask, -1 AS tier
     FROM saved s
     WHERE s.blank
       AND (s.visited IS NOT TRUE OR coalesce(s.last_seen_at, s.first_seen_at) <= p_now - interval '24 hours')
     ORDER BY s.visited IS TRUE, s.parsed_year IS NULL, s.first_seen_at DESC
     LIMIT 16)
    UNION ALL
    (SELECT s.id, s.facebook_id, s.url, s.parsed_year, s.first_seen_at, s.last_seen_at, s.ask, 0
     FROM saved s
     WHERE NOT s.blank
       AND coalesce(s.last_seen_at, s.first_seen_at) <= p_now - interval '24 hours'
     ORDER BY coalesce(s.last_seen_at, s.first_seen_at)
     LIMIT 8)
    UNION ALL
    (SELECT m.id, m.facebook_id, m.url, m.parsed_year, m.first_seen_at, m.last_seen_at,
            coalesce(m.current_price, m.price),
            CASE WHEN m.parsed_year BETWEEN 1960 AND 1991 THEN 1 ELSE 2 END
     FROM public.marketplace_listings m
     WHERE m.platform = 'facebook_marketplace'
       AND m.status = 'active'
       AND m.removed_at IS NULL
       AND m.facebook_id IS NOT NULL
       AND m.user_saved IS NOT TRUE
       AND m.first_seen_at <= p_now - interval '3 hours'
       AND m.first_seen_at >= p_now - interval '45 days'
       AND coalesce(m.last_seen_at, m.first_seen_at) <= p_now - interval '24 hours'
     ORDER BY CASE WHEN m.parsed_year BETWEEN 1960 AND 1991 THEN 0 ELSE 1 END, m.first_seen_at DESC
     LIMIT greatest(1, least(coalesce(p_limit, 24), 400)))
  )
  SELECT p.id, p.facebook_id, p.url, p.parsed_year, p.first_seen_at, p.last_seen_at, p.ask,
         p.tier
  FROM picked p
  ORDER BY p.tier, p.first_seen_at DESC
  LIMIT greatest(1, least(coalesce(p_limit, 24), 400));
$fn$;
COMMENT ON FUNCTION public.marketplace_revisit_due(int, timestamptz) IS
  'revisit-v2: bounded due batch. Tier -1 = saved listings with no price (16 at most, due at once), tier 0 = other saves (8 at most), tier 1 = 1960-1991, tier 2 = the rest; newest first-seen first; every 24 h, 45-day horizon, open listings only.';

DROP FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text);
CREATE FUNCTION public.marketplace_revisit_record(
  p_facebook_id text,
  p_observed_at timestamptz,
  p_state text,
  p_price numeric DEFAULT NULL,
  p_window text DEFAULT 'revisit-sweep',
  p_basis text DEFAULT NULL,
  p_location text DEFAULT NULL,
  p_description text DEFAULT NULL,
  p_photos text[] DEFAULT NULL,
  p_mileage int DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SET search_path = public SET statement_timeout = '30s' AS $fn$
DECLARE
  m public.marketplace_listings%ROWTYPE;
  v_first_ask numeric;
  v_prev_price numeric;
  v_price_changed boolean := false;
  v_reason text;
  v_status text;
  v_entry jsonb;
  v_filled text[] := '{}';
BEGIN
  IF p_state NOT IN ('alive', 'gone', 'sold') THEN
    RAISE EXCEPTION 'marketplace_revisit_record: p_state must be alive|gone|sold, got %', p_state USING ERRCODE = '22023';
  END IF;

  SELECT * INTO m FROM public.marketplace_listings
  WHERE facebook_id = p_facebook_id AND platform = 'facebook_marketplace'
  ORDER BY created_at DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'facebook_id', p_facebook_id);
  END IF;

  -- isLatest guard (direct.ts): an older observation never regresses the row.
  IF p_observed_at < coalesce(m.last_seen_at, m.first_seen_at, m.created_at) THEN
    RETURN jsonb_build_object('found', true, 'applied', false, 'reason', 'stale',
                              'listing_id', m.id, 'facebook_id', p_facebook_id);
  END IF;

  v_first_ask := m.price;
  v_prev_price := coalesce(m.current_price, m.price);
  -- Fill-only: a blank the visit could read. A value already held never moves here.
  IF p_state = 'alive' THEN
    IF v_prev_price IS NULL AND p_price > 0 THEN v_filled := v_filled || 'price'::text; END IF;
    IF nullif(btrim(m.location), '') IS NULL AND nullif(btrim(p_location), '') IS NOT NULL THEN v_filled := v_filled || 'location'::text; END IF;
    IF nullif(btrim(m.description), '') IS NULL AND nullif(btrim(p_description), '') IS NOT NULL THEN v_filled := v_filled || 'description'::text; END IF;
    IF m.image_url IS NULL AND coalesce(cardinality(m.all_images), 0) = 0 AND cardinality(p_photos) > 0 THEN v_filled := v_filled || 'photos'::text; END IF;
    IF m.mileage IS NULL AND p_mileage > 0 THEN v_filled := v_filled || 'mileage'::text; END IF;
  END IF;
  v_entry := jsonb_strip_nulls(jsonb_build_object(
    'capture_id', coalesce(p_window, 'revisit-sweep'),
    'observed_at', p_observed_at,
    'state', p_state,
    'price', p_price,
    'basis', p_basis,
    'filled', CASE WHEN cardinality(v_filled) > 0 THEN to_jsonb(v_filled) END,
    'via', 'marketplace_revisit_record'
  ));

  IF p_state = 'alive' THEN
    v_price_changed := p_price IS NOT NULL AND v_prev_price IS NOT NULL AND p_price <> v_prev_price;
    UPDATE public.marketplace_listings SET
      last_seen_at = p_observed_at,
      price = CASE WHEN 'price' = ANY (v_filled) THEN round(p_price)::int ELSE price END,
      current_price = CASE WHEN v_price_changed OR 'price' = ANY (v_filled) THEN p_price ELSE current_price END,
      location = CASE WHEN 'location' = ANY (v_filled) THEN btrim(p_location) ELSE location END,
      description = CASE WHEN 'description' = ANY (v_filled) THEN btrim(p_description) ELSE description END,
      image_url = CASE WHEN 'photos' = ANY (v_filled) THEN p_photos[1] ELSE image_url END,
      all_images = CASE WHEN 'photos' = ANY (v_filled) THEN p_photos ELSE all_images END,
      mileage = CASE WHEN 'mileage' = ANY (v_filled) THEN p_mileage ELSE mileage END,
      -- a live page on a previously removed row is a relist: clear the
      -- removal (fill-only in reverse is the trigger's 'relisted' outcome).
      status = CASE WHEN removed_at IS NOT NULL THEN 'active' ELSE status END,
      removed_at = CASE WHEN removed_at IS NOT NULL THEN NULL ELSE removed_at END,
      removal_reason = CASE WHEN removed_at IS NOT NULL THEN NULL ELSE removal_reason END,
      raw_scrape_data = coalesce(raw_scrape_data, '{}'::jsonb) ||
        jsonb_build_object('revisits', coalesce(raw_scrape_data -> 'revisits', '[]'::jsonb) || v_entry)
    WHERE id = m.id;

    IF v_price_changed AND v_first_ask IS NOT NULL AND v_first_ask > 0 THEN
      -- market.price_change: value_text cut|raise vs the previous ask,
      -- value_num = pct change from first ask (type definition, 2026-12-09).
      -- uq_listing_obs_ml dedupes to the first cut / first raise per listing
      -- for this extractor; the full price history lives in
      -- listing_outcomes + fb_listing_sightings.
      INSERT INTO public.listing_observations
        (marketplace_listing_id, vehicle_id, type_key, value_text, value_num,
         evidence_kind, source_field, confidence, extractor)
      VALUES
        (m.id, m.vehicle_id, 'market.price_change',
         CASE WHEN p_price < v_prev_price THEN 'cut' ELSE 'raise' END,
         round(100.0 * (p_price - v_first_ask) / v_first_ask, 2),
         'field', 'marketplace_listings.current_price', 1.0, 'revisit-v1')
      ON CONFLICT DO NOTHING;
    END IF;

  ELSE  -- gone | sold: a removal, written the way direct.ts writes it.
    v_reason := CASE WHEN p_state = 'sold' THEN 'displayed_sold' ELSE 'revisit_unavailable' END;
    v_status := CASE WHEN p_state = 'sold' THEN 'sold' ELSE 'removed' END;
    UPDATE public.marketplace_listings SET
      last_seen_at = p_observed_at,
      status = v_status,
      removed_at = coalesce(removed_at, p_observed_at),  -- fill-only
      removal_reason = v_reason,
      raw_scrape_data = coalesce(raw_scrape_data, '{}'::jsonb) ||
        jsonb_build_object('revisits', coalesce(raw_scrape_data -> 'revisits', '[]'::jsonb) || v_entry)
    WHERE id = m.id;
  END IF;

  -- The visit ledger (same table the browser-capture lane wrote until it
  -- went silent on 2026-10-23).
  INSERT INTO public.fb_listing_sightings (id, listing_id, sweep_job_id, price_at_sighting, seen_at, source, submitted_by)
  VALUES (gen_random_uuid(), m.id, NULL,
          coalesce(p_price, v_prev_price),
          p_observed_at, 'revisit_sweep', 'marketplace_revisit_record');

  DELETE FROM public.marketplace_revisit_queue WHERE listing_id = m.id;

  RETURN jsonb_build_object(
    'found', true, 'applied', true, 'listing_id', m.id, 'facebook_id', p_facebook_id,
    'state', p_state, 'price_changed', v_price_changed,
    'filled', to_jsonb(v_filled),
    'prev_price', v_prev_price,
    'new_price', CASE WHEN v_price_changed OR 'price' = ANY (v_filled) THEN p_price ELSE v_prev_price END);
END $fn$;
COMMENT ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text, text, text, text[], int) IS
  'revisit-v2: records one revisit of a held Facebook listing. alive: last_seen_at, a price move (market.price_change), and any of price, location, description, photos, mileage the row had blank (fill-only; the names go in raw_scrape_data.revisits[].filled). gone/sold: fill-only removed_at + removal_reason. Always one fb_listing_sightings row.';
REVOKE ALL ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text, text, text, text[], int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text, text, text, text[], int) TO service_role;
COMMIT;
