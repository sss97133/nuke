-- A Facebook ad is looked at again until it has sold, and an ad that is still up counts when we say how long ads last.
--
-- Measured live 2026-12-31. The looks (marketplace_revisit_queue, 48 every 6 hours) went to the newest ads that were a day old,
-- so each of the 1,387 ads looked at since Dec 23 got one look, 24 to 35 hours after we first saw it: 56 were marked Sold, 90 were
-- not there, 1,241 were up. Nothing could be known about an ad after its first day. classified_ask_sources_measure() then took the
-- ended ones alone, called 31 hours the time a Facebook ad lasts, and since Dec 30 the market feed drops an ad after 31 hours
-- (168 before) while the car's page calls its price a last ask.
--
--   1. The log of looks says what each look saw: fb_listing_sightings.state (alive, sold, gone).
--   2. The ages at which an ad is looked at again are a rule row: classified_ask_sources.look_again_hours.
--   3. marketplace_revisit_due() follows the ads it has looked at up that ladder and adds a few new ones by lot. The same 48 looks.
--      What #6143 gives saved ads is unchanged. An ad that was not there is looked at once more a day later: on Dec 30, 41 of
--      them were back within minutes.
--   4. marketplace_ad_survival() folds the log: how many ads are still up and how many were marked Sold by each age. An ad still up
--      at its last look counts for the time it was up.
--   5. classified_ask_sources_measure() takes a followed source's lifetime from that curve, and has none while the curve is short.
--      A lifetime that moves by more than a tenth restates the feed's rows that were given the old one.
-- Tables touched: fb_listing_sightings (a column, an index, 1,452 rows' new column), classified_ask_sources (a column, one row),
-- classified_asks_live (live_until of about 2,500 Facebook rows, a fold).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
DECLARE v text;
BEGIN
  -- Both functions are written out below from the bodies they had on 2026-12-31 (#6143). A newer one is not to be put back.
  SELECT string_agg(p.proname, ', ') INTO v FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace AND (p.proname, md5(p.prosrc)) NOT IN (
      ('marketplace_revisit_due', '89a6267e0fda6f969b57262345649f86'), ('marketplace_revisit_record', 'd66d47d60dce378977b61d7f8fca08dd'),
      ('marketplace_revisit_due', '3eb51c3ecd1b26814c871f4ba4fc5746'), ('marketplace_revisit_record', '773091329774c372b45b2accbfb90362'))
    AND p.proname IN ('marketplace_revisit_due', 'marketplace_revisit_record');
  IF v IS NOT NULL THEN RAISE EXCEPTION '% changed since this was written: build this file on the current body', v; END IF;
END
$guard$;

-- The feed's fold reads the rule row and holds rows of the feed for up to 50 s a run: wait for the one that is on, and none starts before this is through.
SET LOCAL lock_timeout = '55s';
SELECT pg_advisory_xact_lock(hashtext('classified_asks_live_refold'));
SET LOCAL lock_timeout = '5s';

-- 1. What a look saw.
ALTER TABLE public.fb_listing_sightings ADD COLUMN IF NOT EXISTS state text;
ALTER TABLE public.fb_listing_sightings DROP CONSTRAINT IF EXISTS fb_listing_sightings_state_check;
ALTER TABLE public.fb_listing_sightings ADD CONSTRAINT fb_listing_sightings_state_check CHECK (state IN ('alive', 'sold', 'gone'));
CREATE INDEX IF NOT EXISTS fb_listing_sightings_looks ON public.fb_listing_sightings (listing_id, seen_at) INCLUDE (state)
  WHERE source = 'revisit_sweep';
COMMENT ON COLUMN public.fb_listing_sightings.state IS
'What a look at the ad itself saw (source revisit_sweep): alive, sold (Facebook shows it as Sold) or gone (the ad was not there, which does not say it sold). Null for a sighting in a list of results.';

UPDATE public.fb_listing_sightings s SET state = r.value->>'state'
FROM public.marketplace_listings m
CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(m.raw_scrape_data->'revisits') = 'array' THEN m.raw_scrape_data->'revisits' END) r
WHERE s.source = 'revisit_sweep' AND s.state IS NULL AND m.id = s.listing_id AND r.value->>'state' IN ('alive', 'sold', 'gone')
  AND s.seen_at = CASE WHEN pg_input_is_valid(r.value->>'observed_at', 'timestamptz') THEN (r.value->>'observed_at')::timestamptz END;

-- The recorder as #6143 left it, and the state in its line of the log.
CREATE OR REPLACE FUNCTION public.marketplace_revisit_record(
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
  INSERT INTO public.fb_listing_sightings (id, listing_id, sweep_job_id, price_at_sighting, seen_at, source, submitted_by, state)
  VALUES (gen_random_uuid(), m.id, NULL,
          coalesce(p_price, v_prev_price),
          p_observed_at, 'revisit_sweep', 'marketplace_revisit_record', p_state);

  DELETE FROM public.marketplace_revisit_queue WHERE listing_id = m.id;

  RETURN jsonb_build_object(
    'found', true, 'applied', true, 'listing_id', m.id, 'facebook_id', p_facebook_id,
    'state', p_state, 'price_changed', v_price_changed,
    'filled', to_jsonb(v_filled),
    'prev_price', v_prev_price,
    'new_price', CASE WHEN v_price_changed OR 'price' = ANY (v_filled) THEN p_price ELSE v_prev_price END);
END $fn$;

-- 2. The ladder.
ALTER TABLE public.classified_ask_sources ADD COLUMN IF NOT EXISTS look_again_hours integer[];
ALTER TABLE public.classified_ask_sources DROP CONSTRAINT IF EXISTS classified_ask_sources_look_again_check;
ALTER TABLE public.classified_ask_sources ADD CONSTRAINT classified_ask_sources_look_again_check
  CHECK (look_again_hours IS NULL OR (cardinality(look_again_hours) BETWEEN 1 AND 12 AND 0 < ALL (look_again_hours)
    AND array_position(look_again_hours, NULL) IS NULL));
COMMENT ON COLUMN public.classified_ask_sources.look_again_hours IS
'The ages, in hours after we first saw an ad, at which it is looked at again until it has ended, in rising order. Set for a source whose ads are looked at one by one: its lifetime is then read from those looks (marketplace_ad_survival), ads still up included. Null: endings are recorded for every ad and the lifetime is their quantile.';
UPDATE public.classified_ask_sources SET look_again_hours = '{4,24,72,168,336,720}', updated_at = now()
WHERE source_platform = 'facebook_marketplace';

-- 3. Which ads get the looks.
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
  WITH ladder AS MATERIALIZED (
    SELECT coalesce((SELECT s.look_again_hours FROM public.classified_ask_sources s WHERE s.source_platform = 'facebook_marketplace'),
      '{24}'::int[]) AS ages, greatest(1, least(coalesce(p_limit, 24), 400)) AS n
  ), saved AS MATERIALIZED (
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
  ), kept AS MATERIALIZED (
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
  ), room AS MATERIALIZED (
    SELECT greatest(l.n - (SELECT count(*) FROM kept)::int, 0) AS n FROM ladder l
  ), looked AS MATERIALIZED (
    SELECT s.listing_id, max(s.seen_at) AS at, (array_agg(s.state ORDER BY s.seen_at DESC))[1:2] AS saw
    FROM public.fb_listing_sightings s
    WHERE s.source = 'revisit_sweep' AND s.seen_at > p_now - interval '45 days' AND s.seen_at <= p_now
    GROUP BY s.listing_id
  ), due AS (
    -- Up at its last look: due since the newest age of the ladder it has reached without one.
    SELECT m.id, 'up' AS kind, max(m.first_seen_at + make_interval(hours => a)) <= p_now - interval '6 hours' AS late
    FROM looked k JOIN public.marketplace_listings m ON m.id = k.listing_id CROSS JOIN ladder l CROSS JOIN LATERAL unnest(l.ages) a
    WHERE m.platform = 'facebook_marketplace' AND m.status = 'active' AND m.removed_at IS NULL
      AND m.facebook_id IS NOT NULL AND m.user_saved IS NOT TRUE
      AND m.first_seen_at + make_interval(hours => a) > k.at AND m.first_seen_at + make_interval(hours => a) <= p_now
    GROUP BY m.id
    UNION ALL
    -- Not there at its last look, and there at the one before: due once more, a day later.
    SELECT m.id, 'gone', false
    FROM looked k JOIN public.marketplace_listings m ON m.id = k.listing_id
    WHERE k.saw[1] = 'gone' AND k.saw[2] IS DISTINCT FROM 'gone' AND k.at BETWEEN p_now - interval '4 days' AND p_now - interval '24 hours'
      AND m.platform = 'facebook_marketplace' AND m.removal_reason = 'revisit_unavailable'
      AND m.facebook_id IS NOT NULL AND m.user_saved IS NOT TRUE
    UNION ALL
    -- Never looked at, and at the first age for no more than six hours (one round of looks). 1960-1991 goes first.
    SELECT m.id, 'new', (m.parsed_year BETWEEN 1960 AND 1991) IS NOT TRUE
    FROM public.marketplace_listings m CROSS JOIN ladder l
    WHERE m.platform = 'facebook_marketplace' AND m.status = 'active' AND m.removed_at IS NULL
      AND m.facebook_id IS NOT NULL AND m.user_saved IS NOT TRUE
      AND m.last_seen_at > p_now - make_interval(hours => l.ages[1] + 6) AND m.last_seen_at <= p_now - make_interval(hours => l.ages[1])
      AND m.first_seen_at > p_now - make_interval(hours => l.ages[1] + 6)
      AND NOT EXISTS (SELECT FROM public.fb_listing_sightings s WHERE s.listing_id = m.id AND s.source = 'revisit_sweep')
  ), turn AS (
    -- By lot, and an ad keeps its number: those that start are the ones followed to the end. A fifth of the looks starts new ads
    -- (one ad takes about five), at most a fifth checks the ones that were not there, the rest follows; what is left over goes to
    -- the first two again.
    SELECT c.id
    FROM (SELECT d.id, d.kind, row_number() OVER (PARTITION BY d.kind ORDER BY d.late, hashtextextended(d.id::text, 0)) AS n FROM due d) c
    CROSS JOIN room r
    ORDER BY c.kind = 'up' OR c.n > ceil(r.n / 5.0), c.kind <> 'up', c.n, c.id
    LIMIT (SELECT r.n FROM room r)
  )
  SELECT p.id, p.facebook_id, p.url, p.parsed_year, p.first_seen_at, p.last_seen_at, p.ask, p.tier
  FROM (
    SELECT k.* FROM kept k
    UNION ALL
    SELECT m.id, m.facebook_id, m.url, m.parsed_year, m.first_seen_at, m.last_seen_at, coalesce(m.current_price, m.price),
      CASE WHEN m.parsed_year BETWEEN 1960 AND 1991 THEN 1 ELSE 2 END
    FROM turn t JOIN public.marketplace_listings m ON m.id = t.id) p
  ORDER BY p.tier, p.first_seen_at DESC
  LIMIT (SELECT l.n FROM ladder l);
$fn$;
COMMENT ON FUNCTION public.marketplace_revisit_due(int, timestamptz) IS
'revisit-v3: the ads the next looks go to, at most p_limit. Tier -1 = saved ads with no price (16 at most), 0 = other saves (8 at most), as in v2. The rest (tier 1 = 1960-1991, 2 = other years) follows ads up the ladder of classified_ask_sources.look_again_hours until they have ended: one look in five starts a new ad, drawn by lot among those that reached the first age in the last six hours, the others go to ads already looked at whose next age has come, latest due first. An ad that was not there is looked at once more a day later.';

-- 4. What the looks say.
CREATE OR REPLACE FUNCTION public.marketplace_ad_survival(p_since interval DEFAULT interval '90 days')
RETURNS TABLE (from_hours int, to_hours int, seen_up_after bigint, marked_sold numeric, not_there numeric, hours_watched numeric,
  still_up double precision, sold_by double precision)
LANGUAGE sql STABLE SET search_path = '' AS $fn$
  WITH step AS (
    SELECT i.k, coalesce(s.look_again_hours[i.k - 1], 0)::float8 AS a, s.look_again_hours[i.k]::float8 AS b
    FROM public.classified_ask_sources s CROSS JOIN LATERAL generate_subscripts(s.look_again_hours, 1) i(k)
    WHERE s.source_platform = 'facebook_marketplace'
  ), look AS (
    SELECT s.listing_id, s.seen_at, s.state, max(s.seen_at) FILTER (WHERE s.state = 'alive') OVER (PARTITION BY s.listing_id) AS up
    FROM public.fb_listing_sightings s WHERE s.source = 'revisit_sweep' AND s.state IS NOT NULL
  ), ad AS MATERIALIZED (
    -- Hours from first sight to the last look that saw it up, and to the first one after that which did not.
    SELECT extract(epoch FROM greatest(k.up, m.first_seen_at) - m.first_seen_at)::float8 / 3600 AS up,
      extract(epoch FROM k.ended - m.first_seen_at)::float8 / 3600 AS fin, k.sold
    FROM (SELECT l.listing_id, max(l.up) AS up, min(l.seen_at) FILTER (WHERE l.state <> 'alive' AND l.seen_at > coalesce(l.up, '-infinity')) AS ended,
            bool_or(l.state = 'sold' AND l.seen_at > coalesce(l.up, '-infinity')) AS sold
          FROM look l GROUP BY l.listing_id) k
    JOIN public.marketplace_listings m ON m.id = k.listing_id
    WHERE m.user_saved IS NOT TRUE AND m.first_seen_at >= now() - p_since
  ), cell AS (
    -- It ended at an unknown hour between those two: it is spread evenly over them, and half of them count as watched.
    SELECT s.k, s.a, s.b, count(*) FILTER (WHERE d.up >= s.b) AS past,
      coalesce(sum(greatest(least(d.up, s.b) - s.a, 0) + coalesce(x.part, 0) / 2), 0) AS hours,
      coalesce(sum(x.part / (d.fin - d.up)) FILTER (WHERE d.sold), 0) AS sold,
      coalesce(sum(x.part / (d.fin - d.up)) FILTER (WHERE NOT d.sold), 0) AS gone
    FROM step s CROSS JOIN ad d
    CROSS JOIN LATERAL (SELECT CASE WHEN d.fin > d.up THEN greatest(least(d.fin, s.b) - greatest(d.up, s.a), 0) END AS part) x
    GROUP BY s.k, s.a, s.b
  ), risk AS (
    SELECT c.*, (c.sold + c.gone) / nullif(c.hours, 0) * (c.b - c.a) AS h, c.sold / nullif(c.sold + c.gone, 0) AS share FROM cell c
  ), curve AS (
    SELECT r.*, exp(-sum(r.h) OVER w) AS ends, exp(coalesce(r.h, 0) - sum(r.h) OVER w) AS starts FROM risk r WINDOW w AS (ORDER BY r.k)
  )
  SELECT c.a::int, c.b::int, c.past, round(c.sold::numeric, 1), round(c.gone::numeric, 1), round(c.hours::numeric), c.ends,
    sum((c.starts - c.ends) * coalesce(c.share, 0)) OVER (ORDER BY c.k)
  FROM curve c ORDER BY c.k
$fn$;
COMMENT ON FUNCTION public.marketplace_ad_survival(interval) IS
'How long Facebook ads stay up: those first seen in the last p_since that were looked at again, by the ages of classified_ask_sources.look_again_hours. still_up and sold_by are the shares still up, and marked Sold on Facebook, at the end of each step; an ad still up at its last look counts for the hours it was up. Ages run from when we first saw the ad, a median 74 minutes after it was posted (2026-12-31), so the ones gone before we came are not in it. Saved ads are left out: a person chose those. seen_up_after = ads seen up at or past the end of the step: a step with fewer than 50 is a guess and is not to be shown. not_there is an ending of its own, never a sale. Service role only.';
REVOKE ALL ON FUNCTION public.marketplace_ad_survival(interval) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_ad_survival(interval) TO service_role;

-- 5. How long an unseen ad is taken to be up.
CREATE OR REPLACE FUNCTION public.classified_ask_sources_measure(p_platform text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r public.classified_ask_sources%ROWTYPE;
  v_n integer;
  v_h integer;
  v_known integer;
  v_left float8;
  v_now integer;
  v_restated integer := 0;
BEGIN
  SELECT * INTO r FROM public.classified_ask_sources WHERE source_platform = p_platform FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no rule row for %', p_platform USING ERRCODE = '22023'; END IF;
  IF r.look_again_hours IS NOT NULL THEN
    -- The hour at which lifetime_quantile of the ads have ended, on the part of the curve that 50 ads were seen up past. While the
    -- curve has not come down that far, ads last at least as long as it is known.
    v_left := 1 - r.lifetime_quantile::float8;
    SELECT round(sum(c.marked_sold + c.not_there)), max(c.to_hours) FILTER (WHERE c.known),
           ceil(min(c.from_hours + (c.to_hours - c.from_hours) * ln(c.starts / v_left) / ln(c.starts / c.still_up))
                  FILTER (WHERE c.known AND c.starts > v_left AND c.still_up <= v_left))
      INTO v_n, v_known, v_h
    FROM (SELECT s.*, coalesce(lag(s.still_up) OVER w, 1) AS starts, bool_and(s.seen_up_after >= 50) OVER w AS known
          FROM public.marketplace_ad_survival() s WINDOW w AS (ORDER BY s.to_hours)) c;
    IF v_h IS NULL AND v_known > r.fallback_live_hours THEN v_h := v_known; END IF;
  ELSE
    SELECT count(*), percentile_disc(r.lifetime_quantile::float8) WITHIN GROUP (
             ORDER BY ceil(extract(epoch FROM ve.ended_at - ve.created_at) / 3600))::integer
      INTO v_n, v_h
    FROM public.vehicle_events ve
    WHERE ve.source_platform = p_platform AND ve.created_at >= now() - interval '90 days'
      AND ve.event_type = 'listing' AND ve.ended_at IS NOT NULL AND ve.ended_at > ve.created_at;
  END IF;
  UPDATE public.classified_ask_sources
     SET measured_endings = v_n, measured_live_hours = CASE WHEN v_h IS NOT NULL THEN least(greatest(v_h, 1), 2160) END, measured_at = now(), updated_at = now()
   WHERE source_platform = p_platform
  RETURNING live_hours INTO v_now;
  -- A row of the feed keeps the end it was folded with, and the sweep that a longer lifetime starts passes over ads already there.
  -- So a lifetime that moves by more than a tenth is given to the rows folded with about the old one (classified_ask_live_until).
  IF abs(v_now - r.live_hours) > r.live_hours / 10.0 THEN
    UPDATE public.classified_asks_live f
       SET live_until = CASE WHEN f.ends_at >= f.seen_at THEN least(f.ends_at, f.seen_at + make_interval(hours => v_now))
                             ELSE f.seen_at + make_interval(hours => v_now) END
     WHERE f.source_platform = p_platform
       AND f.live_until BETWEEN f.seen_at + make_interval(mins => r.live_hours * 54) AND f.seen_at + make_interval(mins => r.live_hours * 66);
    GET DIAGNOSTICS v_restated = ROW_COUNT;
  END IF;
  RETURN jsonb_build_object('platform', p_platform, 'endings', v_n, 'quantile', r.lifetime_quantile, 'hours', v_h,
    'live_hours', v_now, 'restated', v_restated);
END
$function$;
COMMENT ON FUNCTION public.classified_ask_sources_measure(text) IS
'How long a source''s ad is taken to be up without being seen again (classified_ask_sources.live_hours), measured once a day by the feed''s fold. A source with look_again_hours: from marketplace_ad_survival, which counts the ads still up; no answer, and so fallback_live_hours, until 50 ads were seen up past a longer age. Any other source: lifetime_quantile of the lifetimes of the ads that ended in the last 90 days. A lifetime that moves by more than a tenth is given to the feed''s rows folded with about the old one; a longer one also starts the source''s sweep (classified_ask_sources_rule_widened), which brings back the ads dropped too soon.';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('facebook-ads-are-followed',
  'At least half of the looks at Facebook ads nobody saved go to ads that were looked at before, so the time from listed to sold can be read past the first day',
  $q$with l as (
    select s.listing_id, s.seen_at from public.fb_listing_sightings s join public.marketplace_listings m on m.id = s.listing_id
    where s.source = 'revisit_sweep' and s.seen_at >= now() - interval '2 days' and m.user_saved is not true)
  select greatest(ceil(count(*) / 2.0) - count(*) filter (where exists (select from public.fb_listing_sightings p
      where p.listing_id = l.listing_id and p.source = 'revisit_sweep' and p.seen_at < l.seen_at - interval '3 hours')), 0)::bigint as left_n,
    count(*)::bigint as of_n from l$q$,
  '20270101010000_facebook_ads_are_followed', 3)
ON CONFLICT (key) DO NOTHING;

SELECT public.classified_ask_sources_measure('facebook_marketplace');
COMMIT;
