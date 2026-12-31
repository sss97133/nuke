-- Keep a changed Craigslist ask searchable while the older display price catches up.
-- Revert with supabase/rollbacks/20261223045311_classified_price_snapshot_down.sql
-- Reader only. No listing, feed, saved search, access or stored price changes.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $patch$
DECLARE
  target regprocedure := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)'::regprocedure;
  initial constant text := 'ddc5feae988150d4aef9a24b1750708a';
  expected constant text := '67e343eb08e2f012821f4f1acc737054';
  original text;
  replacement text;
  previous_acl aclitem[];
  previous_owner oid;
  settings constant text[] := ARRAY['search_path=pg_catalog, public', 'plan_cache_mode=force_custom_plan'];
BEGIN
  SELECT p.prosrc, p.proacl, p.proowner INTO STRICT original, previous_acl, previous_owner
  FROM pg_proc p JOIN pg_language l ON p.prolang = l.oid
  WHERE p.oid = target AND l.lanname = 'plpgsql' AND p.provolatile = 's'
    AND NOT p.prosecdef AND p.prokind = 'f' AND p.proretset AND p.proconfig = settings;
  IF md5(original) = expected THEN RETURN; END IF;
  IF md5(original) IS DISTINCT FROM initial THEN
    RAISE EXCEPTION 'Classified reader has changed. Check its current text before patching.';
  END IF;

  replacement := original;
  replacement := replace(replacement,
    $before$  WITH band AS MATERIALIZED (
    SELECT s.*,$before$,
    $after$  WITH band AS MATERIALIZED (
    SELECT s.*, quote.ad_ask,$after$);
  replacement := replace(replacement,
    $before$    FROM public.mv_vehicle_search_feed s
    WHERE s.is_for_sale IS TRUE AND s.display_price > 0
      AND (p_price_min IS NULL OR s.display_price >= p_price_min)
      AND (p_price_max IS NULL OR s.display_price <= p_price_max)$before$,
    $after$    FROM public.mv_vehicle_search_feed s
    -- clean_vehicle_prices can still show the previous price after the
    -- search feed has folded the new ask. Filter on the price we will
    -- display. An exception to the usual equality requires proof below.
    CROSS JOIN LATERAL (VALUES (
      -- Keep indexed display-price bounds when this source is excluded.
      CASE WHEN (p_sources IS NULL OR cardinality(p_sources) = 0 OR 'craigslist' = ANY (p_sources))
             AND s.discovery_source = 'craigslist' THEN s.asking_price ELSE s.display_price END
    )) quote(ad_ask)
    WHERE s.is_for_sale IS TRUE AND s.display_price > 0 AND quote.ad_ask > 0
      AND (p_price_min IS NULL OR quote.ad_ask >= p_price_min)
      AND (p_price_max IS NULL OR quote.ad_ask <= p_price_max)$after$);
  replacement := replace(replacement,
    $before$        s.price_source = 'asking_price' AND s.asking_price = s.display_price$before$,
    $after$        s.price_source = 'asking_price' AND (s.asking_price = s.display_price OR
          (s.discovery_source = 'craigslist' AND s.sale_status IN ('available', 'for_sale')))$after$);
  replacement := replace(replacement,
    $before$  -- The feed supplies the indexed price slice. Recheck the surviving ads
  -- against the existing source-specific expiry clock and the exact episode.
  -- A changed price, replaced page or closed ad waits for the next fold.$before$,
    $after$  -- Bind the price to one current, unexpired listing. A changed ask
  -- waits for the board, vehicle, event and public report to agree.$after$);
  replacement := replace(replacement,
    $before$      s.display_price AS ad_ask, seller.headline, seller.description, capture.bound$before$,
    $after$      s.ad_ask, seller.headline, seller.description, capture.bound$after$);
  replacement := replace(replacement,
    $before$        AND x.current_price = s.display_price$before$,
    $after$        AND x.current_price = s.ad_ask$after$);
  replacement := replace(replacement,
    $before$        AND o.structured_data->'listing_asking_price' = to_jsonb(s.display_price)$before$,
    $after$        AND o.structured_data->'listing_asking_price' = to_jsonb(s.ad_ask)$after$);
  replacement := replace(replacement,
    $before$        AND x.is_for_sale IS TRUE AND x.asking_price = s.display_price$before$,
    $after$        AND x.is_for_sale IS TRUE AND x.asking_price = s.ad_ask
        AND (s.asking_price = s.display_price OR x.sale_status IN ('available', 'for_sale'))$after$);
  replacement := replace(replacement,
    $before$        AND a.current_price = s.display_price$before$,
    $after$        AND a.current_price = s.ad_ask$after$);
  replacement := replace(replacement,
    $before$    WHERE s.classified$before$,
    $after$    WHERE s.classified
      -- Neither a legacy description nor a stale or private capture
      -- can justify overriding a lagging display price.
      AND (s.asking_price = s.display_price OR (capture.bound AND seller.description IS NOT NULL))$after$);
  replacement := replace(replacement,
    $before$    SELECT c.*, c.display_price AS ad_ask, ARRAY[upper(c.make),upper(c.model)] AS model_key$before$,
    $after$    SELECT c.*, ARRAY[upper(c.make),upper(c.model)] AS model_key$after$);
  replacement := replace(replacement,
    $before$      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.display_price) AS cohort_median_price,$before$,
    $after$      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.ad_ask) AS cohort_median_price,$after$);
  replacement := replace(replacement,
    $before$    c.display_price, c.asking_price, c.discovery_source,$before$,
    $after$    c.ad_ask, c.asking_price, c.discovery_source,$after$);
  replacement := replace(replacement,
    $before$    (c.display_price - co.cohort_median_price::numeric) AS price_vs_cohort_median,$before$,
    $after$    (c.ad_ask - co.cohort_median_price::numeric) AS price_vs_cohort_median,$after$);
  replacement := replace(replacement,
    $before$    CASE WHEN p_sort = 'lowest' THEN c.display_price END,$before$,
    $after$    CASE WHEN p_sort = 'lowest' THEN c.ad_ask END,$after$);
  IF md5(replacement) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected classified price body';
  END IF;

  EXECUTE replace(pg_get_functiondef(target), original, replacement);
  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid = target AND p.prosrc = replacement
      AND p.proconfig = settings AND p.provolatile = 's' AND NOT p.prosecdef
      AND p.proowner = previous_owner AND p.proacl IS NOT DISTINCT FROM previous_acl
  ) THEN RAISE EXCEPTION 'Reader or access changed unexpectedly'; END IF;
END
$patch$;
COMMIT;
