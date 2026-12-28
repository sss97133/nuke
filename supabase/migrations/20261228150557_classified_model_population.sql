-- One complete public make/model population, with the same sale basis and
-- price trust checks as profiles. Keep every eligible year/price pair and its
-- multiplicity. Six sales and four active cards remain navigation examples.
-- The exact and folded predicates allow both existing vehicle indexes to participate.
-- Attach a date to make totals only when both counts use the same stored snapshot.
-- No data, schedules, privileges or timeout changes. Revert with
-- supabase/rollbacks/20261228150557_classified_model_population_down.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $model$
DECLARE
  target constant regprocedure := 'public.popup_model_intel(text,text)';
  src text;
  settings jsonb;
  definition text;
  revised text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND p.prolang=(SELECT oid FROM pg_language WHERE lanname='sql')
      AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  IF md5(src)='b6fd64b3985b8732a6247ee5a8d500e8' THEN RETURN; END IF;
  IF md5(src)<>'9955761f5147b232fc515ff5b888fb65' THEN
    RAISE EXCEPTION 'Unexpected % definition, review the changed reader', target;
  END IF;

  revised := $reader$
  WITH population AS MATERIALIZED (
    SELECT id, year, is_for_sale, platform_source, created_at,
           sale_date, sale_price, sale_price_usd, sale_price_currency,
           CASE WHEN sale_price > 0 THEN public.vehicle_sale_basis(sale_status, auction_outcome, canonical_platform, listing_url,
             discovery_url, sale_price::numeric, notes, import_metadata, created_at) END AS sale_basis
    FROM public.vehicles
    WHERE make = p_make AND model = p_model AND is_public = true
      AND lower(make) = lower(p_make) AND lower(model) = lower(p_model)
      AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), sales AS MATERIALIZED (
    SELECT id, year, sale_date, coalesce(sale_price_usd, sale_price) AS amount
    FROM population
    WHERE sale_basis IS NOT NULL AND sale_price > 0
      AND (sale_price_usd > 0 OR (sale_price_usd IS NULL
           AND (sale_price_currency IS NULL OR sale_price_currency = 'USD')))
  ), rejected AS MATERIALIZED (
    SELECT r.vehicle_id
    FROM public.vehicle_sale_price_untrusted_read_batch(
      ARRAY(SELECT id FROM sales)
    ) r
  ), priced AS MATERIALIZED (
    SELECT s.*
    FROM sales s
    WHERE NOT EXISTS (SELECT FROM rejected r WHERE r.vehicle_id = s.id)
  )
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM population),
    'for_sale', (SELECT count(*) FROM population WHERE is_for_sale),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(to_jsonb(sub) ORDER BY sub.sale_date DESC NULLS LAST, sub.id), '[]'::jsonb)
      FROM (
        SELECT v.id, v.year, v.make, v.model, p.amount AS sale_price, v.sale_date,
               v.primary_image_url, v.mileage,
               (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = v.id) AS nuke_estimate
        FROM (
          SELECT id, amount FROM priced ORDER BY sale_date DESC NULLS LAST, id LIMIT 6
        ) p
        JOIN public.vehicles v ON v.id = p.id
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(to_jsonb(sub) - 'created_at' ORDER BY sub.created_at DESC, sub.id), '[]'::jsonb)
      FROM (
        SELECT v.id, v.year, v.make, v.model, v.created_at,
               CASE WHEN v.asking_price > 0 THEN v.asking_price END AS sale_price,
               v.primary_image_url, v.mileage,
               (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = v.id) AS nuke_estimate
        FROM (
          SELECT id FROM population WHERE is_for_sale ORDER BY created_at DESC, id LIMIT 4
        ) p
        JOIN public.vehicles v ON v.id = p.id
      ) sub
    ),
    'price_scatter', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', amount, 'n', n) ORDER BY year, amount)
      FROM (
        SELECT year, amount, count(*) AS n FROM priced WHERE year > 1900 GROUP BY year, amount
      ) sub
    ), '[]'::jsonb),
    'year_range', (
      SELECT jsonb_build_object('min', min(year), 'max', max(year)) FROM population WHERE year > 1900
    ),
    'sources', (
      SELECT COALESCE(jsonb_agg(to_jsonb(sub) ORDER BY sub.cnt DESC, sub.label), '[]'::jsonb)
      FROM (
        SELECT platform_source AS label, count(*) AS cnt FROM population
        WHERE platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC, platform_source
        LIMIT 6
      ) sub
    )
  );
$reader$;
  IF md5(revised) IS DISTINCT FROM 'b6fd64b3985b8732a6247ee5a8d500e8' THEN
    RAISE EXCEPTION 'Incomplete % replacement', target;
  END IF;
  EXECUTE replace(definition,src,revised);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=revised AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings', target;
  END IF;
END
$model$;

DO $make$
DECLARE
  target constant regprocedure := 'public.popup_make_intel(text)';
  src text;
  settings jsonb;
  definition text;
  revised text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND p.prolang=(SELECT oid FROM pg_language WHERE lanname='sql')
      AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  IF md5(src)='1dc8ae93da8b99fdcd50280bd0542bc5' THEN RETURN; END IF;
  IF md5(src)<>'1d3b36b9e34c409c273f93c69a682828' THEN
    RAISE EXCEPTION 'Unexpected % definition, review the changed reader', target;
  END IF;

  revised := replace(src,
    $before$    'total', COALESCE((SELECT s.total$before$,
    $after$    'counted_at', (SELECT s.computed_at FROM public.popup_make_stats s
      WHERE s.make = p_make AND s.computed_at IS NOT NULL AND s.total IS NOT NULL AND s.for_sale IS NOT NULL),
    'total', COALESCE((SELECT s.total$after$);
  IF md5(revised) IS DISTINCT FROM '1dc8ae93da8b99fdcd50280bd0542bc5' THEN
    RAISE EXCEPTION 'Incomplete % replacement', target;
  END IF;
  EXECUTE replace(definition,src,revised);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=revised AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings', target;
  END IF;
END
$make$;

COMMIT;
