-- Contract: 20261230235920 records the BaT currency fill exactly as production runs it, and the fill never contradicts a
-- writer that states the lot's currency itself.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
\set ON_ERROR_STOP on
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_platform text, source_url text UNIQUE,
  event_status text, current_price numeric, final_price numeric, hammer_price numeric, starting_price numeric,
  currency_code text, currency_source text, metadata jsonb NOT NULL DEFAULT '{}');
\ir ../migrations/20261025190000_vehicle_events_currency_guard.sql
\ir ../migrations/20261230235920_bat_listing_currency_fill_definition.sql
\ir ../migrations/20261230235920_bat_listing_currency_fill_definition.sql

DO $t$
DECLARE got text;
BEGIN
  SELECT string_agg(proname || ' ' || md5(prosrc), ', ' ORDER BY proname) INTO got FROM pg_proc
   WHERE proname IN ('vehicle_events_bat_listing_currency_fill', 'bat_listing_url_key');
  IF got <> 'bat_listing_url_key 51a3f9409df0d77c939073b7c08d033d, vehicle_events_bat_listing_currency_fill cac9486379edf1a7e1199f6490f87e22' THEN
    RAISE EXCEPTION 'a body is not the one production ran on 2026-12-30: %', got; END IF;
  SELECT pg_get_triggerdef(oid) INTO got FROM pg_trigger WHERE tgname = 'trg_vehicle_events_bat_listing_currency';
  IF got IS DISTINCT FROM 'CREATE TRIGGER trg_vehicle_events_bat_listing_currency BEFORE INSERT OR UPDATE OF source_url, currency_code ON public.vehicle_events FOR EACH ROW WHEN (((new.source_platform = ''bat''::text) AND (new.currency_code IS NULL))) EXECUTE FUNCTION vehicle_events_bat_listing_currency_fill()' THEN
    RAISE EXCEPTION 'the trigger is not the one production ran: %', got; END IF;
END $t$;

INSERT INTO public.bat_listing_currency_v1 (listing_url, currency_code, source_url, source_quote, run_id)
  SELECT 'https://bringatrailer.com/listing/' || s, 'EUR', 'https://bringatrailer.com/api', 'item.currency=EUR', 'run' FROM unnest(ARRAY['a','b','c','d']) s;

-- a: no writer states a currency, so the register does. b: the page states the same. c: the page states another one, code
-- and metadata together, as extract-bat-core writes them. e: not in the register. f: another house.
INSERT INTO public.vehicle_events (source_platform, source_url, final_price, currency_code, currency_source, metadata) VALUES
  ('bat', 'https://www.bringatrailer.com/listing/a/?x=1', 100, NULL, NULL, '{}'),
  ('bat', 'https://bringatrailer.com/listing/b/', 100, 'EUR', 'bat lot page: auction record', '{"currency":"EUR"}'),
  ('bat', 'https://bringatrailer.com/listing/c/', 100, 'GBP', 'bat lot page: auction record', '{"currency":"GBP"}'),
  ('bat', 'https://bringatrailer.com/listing/e/', 100, NULL, NULL, '{}'),
  ('mecum', 'https://bringatrailer.com/listing/d', 100, NULL, NULL, '{}');
-- the register filled a; then the page is read again and states GBP: both fields move together
UPDATE public.vehicle_events SET currency_code = 'GBP', currency_source = 'bat lot page: bid form', metadata = '{"currency":"GBP"}'
 WHERE source_url LIKE '%/listing/a/%';
-- a page that states none writes neither field: the label on the row stays
UPDATE public.vehicle_events SET final_price = 110, metadata = '{}' WHERE source_url LIKE '%/listing/b/';

DO $t$
DECLARE got text;
BEGIN
  SELECT string_agg(right(rtrim(split_part(source_url, '?', 1), '/'), 1) || ' ' || coalesce(currency_code, '-') || ' ' || coalesce(left(currency_source, 12), '-'), ', ' ORDER BY split_part(source_url, '/listing/', 2)) INTO got FROM public.vehicle_events;
  IF got <> 'a GBP bat lot page, b EUR bat lot page, c GBP bat lot page, d - -, e - -' THEN RAISE EXCEPTION 'labels: %', got; END IF;

  -- the one shape that is refused: metadata alone names a currency the register contradicts
  BEGIN
    INSERT INTO public.vehicle_events (source_platform, source_url, final_price, metadata) VALUES ('bat', 'https://bringatrailer.com/listing/d/', 100, '{"currency":"GBP"}');
    RAISE EXCEPTION 'metadata alone against the register was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $t$;
SELECT 'ok' AS bat_listing_currency_fill;
