-- Restore the two prior reader bodies exactly. No stored counts or vehicle rows change.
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
  IF md5(src)='9955761f5147b232fc515ff5b888fb65' THEN RETURN; END IF;
  IF md5(src)<>'b6fd64b3985b8732a6247ee5a8d500e8' THEN
    RAISE EXCEPTION 'Unexpected % definition, review the changed reader', target;
  END IF;

  revised := $reader$
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true),
    'for_sale', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
        ORDER BY sale_date DESC NULLS LAST
        LIMIT 6
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model,
               COALESCE(asking_price, current_value) as sale_price,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_feed_estimates f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'price_scatter', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 100
      ) sub
    ), '[]'::jsonb),
    'year_range', (
      SELECT jsonb_build_object(
        'min', min(year),
        'max', max(year)
      )
      FROM vehicles
      WHERE make = p_make AND model = p_model AND is_public = true AND year > 1900
    ),
    'sources', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    )
  );
$reader$;
  IF md5(revised) IS DISTINCT FROM '9955761f5147b232fc515ff5b888fb65' THEN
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
  IF md5(src)='1d3b36b9e34c409c273f93c69a682828' THEN RETURN; END IF;
  IF md5(src)<>'1dc8ae93da8b99fdcd50280bd0542bc5' THEN
    RAISE EXCEPTION 'Unexpected % definition, review the changed reader', target;
  END IF;

  revised := replace(src,
    $before$    'counted_at', (SELECT s.computed_at FROM public.popup_make_stats s
      WHERE s.make = p_make AND s.computed_at IS NOT NULL AND s.total IS NOT NULL AND s.for_sale IS NOT NULL),
    'total', COALESCE((SELECT s.total$before$,
    $after$    'total', COALESCE((SELECT s.total$after$);
  IF md5(revised) IS DISTINCT FROM '1d3b36b9e34c409c273f93c69a682828' THEN
    RAISE EXCEPTION 'Incomplete % replacement', target;
  END IF;
  EXECUTE replace(definition,src,revised);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=revised AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings', target;
  END IF;
END
$make$;

COMMIT;
