-- Contract for 20261213145300_popup_source_intel_stored in a fresh database: the one-pass computation returns the
-- popup's keys, the refresh stores the big sources, and the reader answers from the stored row.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["market-stats-cache-refresh"]}');
CREATE TABLE public.market_stats_cache (reader text, key text, result jsonb, computed_at timestamptz, failed_at timestamptz,
  PRIMARY KEY (reader, key));
GRANT SELECT ON public.market_stats_cache TO anon;
CREATE TABLE public.canonical_make_labels (make_l text PRIMARY KEY, display_name text);
INSERT INTO public.canonical_make_labels VALUES ('ford', 'Ford'), ('chevy', 'Chevrolet'), ('chevrolet', 'Chevrolet');
GRANT SELECT ON public.canonical_make_labels TO anon;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year int, make text, model text, platform_source text,
  is_public boolean DEFAULT true, is_for_sale boolean DEFAULT false, sale_date timestamptz, sale_price numeric, sale_price_usd numeric,
  asking_price numeric, current_value numeric, primary_image_url text, created_at timestamptz DEFAULT now());
GRANT SELECT ON public.vehicles TO anon;
CREATE TABLE public.vehicle_events (vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE, price_verification text);
GRANT SELECT ON public.vehicle_events TO anon;
-- fixture rule: a price of 666 is untrusted when the car has a verification event
CREATE FUNCTION public.vehicle_sale_price_untrusted(p_vehicle_id uuid, p_sale_price numeric) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT p_sale_price = 666 $$;

INSERT INTO public.vehicles (year, make, model, platform_source, is_for_sale, sale_date, sale_price, asking_price, created_at) VALUES
  (1967, 'Ford', 'Mustang', 'bringatrailer', false, now() - interval '2 days', 50000, NULL, now() - interval '9 days'),
  (1968, 'FORD', 'Bronco', 'bringatrailer', false, now() - interval '10 days', 40000, NULL, now() - interval '20 days'),
  (1969, 'Chevy', 'Camaro', 'bringatrailer', false, now() - interval '40 days', 30000, NULL, now() - interval '50 days'),
  (1970, 'Chevrolet', 'Chevelle', 'bringatrailer', true, NULL, NULL, 25000, now() - interval '1 day'),
  (1971, 'Chevrolet', 'Nova', 'bringatrailer', true, NULL, NULL, 15000, now() - interval '3 days'),
  (1972, 'Dodge', 'Dart', 'bringatrailer', false, now() - interval '1 day', 666, NULL, now() - interval '5 days'),
  (1973, 'Ford', 'Hidden', 'bringatrailer', false, now() - interval '1 day', 99999, NULL, now());
UPDATE public.vehicles SET is_public = false WHERE model = 'Hidden';
INSERT INTO public.vehicle_events SELECT id, 'flagged' FROM public.vehicles WHERE model = 'Dart';
INSERT INTO public.vehicles (year, make, model, platform_source, sale_date, sale_price) VALUES
  (1990, 'Mazda', 'Miata', 'tinysource', now() - interval '3 days', 9000),
  (2001, 'Honda', 'S2000', 'BaT', now() - interval '3 days', 30000),
  (2002, 'Honda', 'Civic', '', NULL, NULL), (2003, 'Honda', 'Civic', '', NULL, NULL), (2004, 'Honda', 'Civic', '', NULL, NULL);

\ir ../migrations/20261213145300_popup_source_intel_stored.sql

DO $t$
DECLARE j jsonb; k jsonb;
BEGIN
  IF public.popup_source_norm('BaT') <> 'bringatrailer' OR public.popup_source_norm('carsandbids') <> 'cars-and-bids'
     OR public.popup_source_norm('Mecum') <> 'mecum' OR public.popup_source_norm('eBay') <> 'ebay-motors' THEN RAISE EXCEPTION 'norm'; END IF;

  -- One pass: 6 public rows, 2 for sale, the untrusted 666 sale is not counted or listed, makes fold.
  j := public.popup_source_intel_compute('bat');
  IF (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(j) x)
       <> ARRAY['for_sale', 'live_now', 'recent_sales', 'sold_this_month', 'sold_this_week', 'top_makes', 'total'] THEN
    RAISE EXCEPTION 'keys: %', j;
  END IF;
  IF (j ->> 'total')::int <> 6 OR (j ->> 'for_sale')::int <> 2 OR (j ->> 'sold_this_week')::int <> 1 OR (j ->> 'sold_this_month')::int <> 2 THEN
    RAISE EXCEPTION 'counts: %', j - 'recent_sales' - 'live_now';
  END IF;
  IF (SELECT string_agg(e ->> 'model', ',') FROM jsonb_array_elements(j -> 'recent_sales') e) <> 'Mustang,Bronco,Camaro'
     OR (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(j -> 'recent_sales' -> 0) x)
          <> ARRAY['id', 'make', 'model', 'sale_date', 'sale_price', 'thumbnail', 'year'] THEN
    RAISE EXCEPTION 'recent_sales: %', j -> 'recent_sales';
  END IF;
  IF (SELECT string_agg(e ->> 'model', ',') FROM jsonb_array_elements(j -> 'live_now') e) <> 'Chevelle,Nova'
     OR (j -> 'live_now' -> 0 ->> 'price')::int <> 25000
     OR (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(j -> 'live_now' -> 0) x) <> ARRAY['id', 'make', 'model', 'price', 'thumbnail', 'year'] THEN
    RAISE EXCEPTION 'live_now: %', j -> 'live_now';
  END IF;
  IF (j -> 'top_makes') <> '[{"cnt": 3, "label": "Chevrolet", "for_sale": 2}, {"cnt": 2, "label": "Ford", "for_sale": 0}, {"cnt": 1, "label": "Dodge", "for_sale": 0}]'::jsonb THEN
    RAISE EXCEPTION 'top_makes: %', j -> 'top_makes';
  END IF;

  -- Nothing stored yet: the reader computes. The refresh stores sources of 3+ rows whose name is its own normal form
  -- (not tinysource, not the alias spelling BaT, not the empty source), then the reader returns the stored row even
  -- after the data moves.
  IF public.popup_source_intel('bat') <> j THEN RAISE EXCEPTION 'reader without a stored row differs'; END IF;
  k := public.popup_source_intel_refresh(3, interval '6 hours');
  IF k ->> 'stored' <> 'bringatrailer' THEN RAISE EXCEPTION 'refresh: %', k; END IF;
  -- one source per call, and none younger than 6 h: the second call stores nothing
  k := public.popup_source_intel_refresh(3, interval '6 hours');
  IF k ->> 'stored' IS NOT NULL OR (SELECT count(*) FROM public.market_stats_cache WHERE reader = 'source') <> 1 THEN
    RAISE EXCEPTION 'second refresh: %', k; END IF;
  DELETE FROM public.vehicles WHERE model = 'Mustang';
  SET LOCAL ROLE anon;
  IF (public.popup_source_intel('BaT') ->> 'total')::int <> 6 THEN RAISE EXCEPTION 'reader did not use the stored row'; END IF;
  IF (public.popup_source_intel('tinysource') ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'small source not computed'; END IF;
  RESET ROLE;
  UPDATE public.market_stats_cache SET computed_at = now() - interval '7 hours' WHERE reader = 'source';
  k := public.popup_source_intel_refresh(3, interval '6 hours');
  IF k ->> 'stored' <> 'bringatrailer' OR (public.popup_source_intel('bat') ->> 'total')::int <> 5 THEN
    RAISE EXCEPTION 'refresh did not replace the stored row: %', k; END IF;
  -- A cancelled marker row (no result) does not answer.
  INSERT INTO public.market_stats_cache (reader, key, failed_at) VALUES ('source', 'tinysource', now());
  IF (public.popup_source_intel('tinysource') ->> 'total')::int <> 1 THEN RAISE EXCEPTION 'marker row answered'; END IF;

  IF has_function_privilege('anon', 'public.popup_source_intel_refresh(integer, interval)', 'EXECUTE') THEN RAISE EXCEPTION 'anon can refresh'; END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname = 'popup-source-intel-refresh' AND schedule = '29,59 * * * *'
         AND command LIKE 'SET client_min_messages = error;%auction_close_yield(''popup-source-intel-refresh'');') <> 1
     OR NOT (SELECT (config_value -> 'jobs') ? 'popup-source-intel-refresh' FROM public.platform_config WHERE config_key = 'auction_close_yield') THEN
    RAISE EXCEPTION 'job or yield rule missing';
  END IF;
END
$t$;
SELECT 'popup_source_intel_stored contract ok' AS result;
