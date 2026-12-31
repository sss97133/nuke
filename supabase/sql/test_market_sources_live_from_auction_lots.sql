-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_market_sources_lots -f this-file.sql
-- A source's open lots count from auction_events when no monitor is running for it; a running monitor still wins.
\ir test_market_sources_anon_public.sql
CREATE TABLE IF NOT EXISTS public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE IF NOT EXISTS public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles(id));
ALTER TABLE public.auction_events ADD COLUMN IF NOT EXISTS source text, ADD COLUMN IF NOT EXISTS source_url text,
  ADD COLUMN IF NOT EXISTS source_listing_id text, ADD COLUMN IF NOT EXISTS outcome text,
  ADD COLUMN IF NOT EXISTS auction_end_date timestamptz, ADD COLUMN IF NOT EXISTS duplicate_of uuid,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz DEFAULT now();
CREATE FUNCTION pg_temp.live_of(p_slug text) RETURNS bigint LANGUAGE sql AS $$
  SELECT (r ->> (SELECT ord::int - 1 FROM jsonb_array_elements_text(j -> 'columns') WITH ORDINALITY c(name, ord)
                 WHERE name = 'live_lots'))::bigint
  FROM (SELECT public.market_sources_read_all() j) s, jsonb_array_elements(j -> 'rows') r
  WHERE r ->> (SELECT ord::int - 1 FROM jsonb_array_elements_text(j -> 'columns') WITH ORDINALITY c(name, ord)
               WHERE name = 'source') = p_slug
$$;
CREATE TEMP TABLE before_live AS SELECT pg_temp.live_of('bat') AS bat, pg_temp.live_of('cars-and-bids') AS cab;
\ir ../migrations/20261224110000_market_sources_live_from_auction_lots.sql
\ir ../migrations/20261224110000_market_sources_live_from_auction_lots.sql
INSERT INTO public.auction_events (source, source_url, outcome, auction_end_date, duplicate_of) VALUES
  ('cars_and_bids', 'https://example.test/a/1', 'live', now() + interval '1 day', NULL),
  ('cars_and_bids', 'https://example.test/A/1/', 'live', now() + interval '1 day', NULL),             -- same page
  ('cars_and_bids', 'https://example.test/a/2', 'live', now() + interval '2 days', NULL),
  ('cars_and_bids', 'https://example.test/a/3', 'live', now() - interval '1 hour', NULL),             -- past its end
  ('cars_and_bids', 'https://example.test/a/4', 'sold', now() + interval '1 day', NULL),              -- closed
  ('cars_and_bids', 'https://example.test/a/5', 'live', now() + interval '1 day', gen_random_uuid()), -- duplicate
  ('bat', 'https://example.test/b/1', 'live', now() + interval '1 day', NULL);                        -- monitor runs
DO $$
DECLARE b before_live%ROWTYPE; v_bat bigint := pg_temp.live_of('bat'); v_cab bigint := pg_temp.live_of('cars-and-bids');
BEGIN
  SELECT * INTO b FROM before_live;
  IF b.bat IS NULL OR b.bat = 0 THEN RAISE EXCEPTION 'control: the monitored source should start with live lots, got %', b.bat; END IF;
  IF v_bat IS DISTINCT FROM b.bat THEN RAISE EXCEPTION 'monitored source changed: % -> %', b.bat, v_bat; END IF;
  IF coalesce(b.cab, 0) <> 0 THEN RAISE EXCEPTION 'control: the dead monitor should start at 0, got %', b.cab; END IF;
  IF v_cab IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'open auction lots: expected 2, got %', v_cab; END IF;
  RAISE NOTICE 'PASS market_sources_live_from_auction_lots';
END $$;
