-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_market_sources_dealer_age -f this-file.sql
-- A dealer's live count needs seller stats calculated in the last 3 days; an older row shows no count.
\ir test_market_sources_live_from_auction_lots.sql
INSERT INTO public.observation_sources (slug, display_name, category, business_id) VALUES
  ('age-fresh', 'Age Fresh', 'dealer', 'dddddddd-0000-0000-0000-0000000000a1'),
  ('age-stale', 'Age Stale', 'dealer', 'dddddddd-0000-0000-0000-0000000000a2');
INSERT INTO public.organization_seller_stats (organization_id, active_listings, calculated_at) VALUES
  ('dddddddd-0000-0000-0000-0000000000a1', 7, now() - interval '2 days'),
  ('dddddddd-0000-0000-0000-0000000000a2', 657, now() - interval '60 days');
INSERT INTO public.market_source_days (day, source_slug, display_name, category, landed_lots, recorded_at, species)
SELECT (SELECT max(day) FROM public.market_source_days), s, s, 'dealer', 5, now(), 'dealer' FROM unnest(ARRAY['age-fresh','age-stale']) s;
DO $$ BEGIN
  IF pg_temp.live_of('age-stale') IS DISTINCT FROM 657 THEN
    RAISE EXCEPTION 'control: the stale dealer should start at 657, got %', pg_temp.live_of('age-stale'); END IF;
END $$;
\ir ../migrations/20261224120000_market_sources_dealer_live_needs_fresh_stats.sql
\ir ../migrations/20261224120000_market_sources_dealer_live_needs_fresh_stats.sql
DO $$ BEGIN
  IF pg_temp.live_of('age-fresh') IS DISTINCT FROM 7 THEN
    RAISE EXCEPTION 'fresh dealer: expected 7, got %', pg_temp.live_of('age-fresh'); END IF;
  IF coalesce(pg_temp.live_of('age-stale'), 0) <> 0 THEN
    RAISE EXCEPTION 'stale dealer: expected none, got %', pg_temp.live_of('age-stale'); END IF;
  IF pg_temp.live_of('cars-and-bids') IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'open auction lots changed: %', pg_temp.live_of('cars-and-bids'); END IF;
  RAISE NOTICE 'PASS market_sources_dealer_live_age';
END $$;
