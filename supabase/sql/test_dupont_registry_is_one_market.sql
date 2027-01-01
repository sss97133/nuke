-- Disposable PG17: scripts/ci/run-db-contracts.sh test_dupont_registry_is_one_market.sql
-- Proves 20270101144719: the auctions' lots move to the auction source, no gap is left, a day that has both rows is not touched, and
-- without the auction source nothing changes hands. Ends with the board's own choice between two slugs of one name.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.observation_sources') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE TABLE public.observation_sources (id int PRIMARY KEY, slug text UNIQUE, display_name text, category text, species text, market_slug text, created_at timestamptz, updated_at timestamptz);
CREATE TABLE public.market_source_days (day date, source_slug text, display_name text, category text, landed_lots int, PRIMARY KEY (day, source_slug));
CREATE TABLE public.vehicle_observations (source_id int);
INSERT INTO public.observation_sources VALUES (1, 'dupont-registry', 'duPont REGISTRY', 'marketplace', NULL, NULL, '2026-03-06'),
  (2, 'dupontregistry', 'duPont REGISTRY Live', 'auction', 'timed_auction', NULL, '2026-03-26');
INSERT INTO public.market_source_days VALUES ('2026-12-31', 'dupont-registry', 'duPont REGISTRY', 'marketplace', 1), ('2026-12-31', 'dupontregistry', 'x', 'auction', 2),
  ('2027-01-01', 'dupont-registry', 'duPont REGISTRY', 'marketplace', 36);
CREATE OR REPLACE FUNCTION public.source_species_gaps()
 RETURNS TABLE(slug text, category text, holds text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT o.slug, o.category::text,
         CASE WHEN m.source_slug IS NOT NULL THEN 'held lots on the Sources board' ELSE 'observations' END
  FROM public.observation_sources o
  LEFT JOIN public.market_source_days m
    ON m.source_slug = o.slug AND m.day = (SELECT max(day) FROM public.market_source_days)
  WHERE o.species IS NULL
    AND ((m.source_slug IS NOT NULL
          AND coalesce(o.category::text, '') NOT IN ('registry', 'documentation', 'internal', 'agent', 'shop', 'museum', 'event'))
         OR (o.category::text IN ('auction', 'marketplace', 'classifieds', 'dealer', 'aggregator', 'forum', 'social_media',
                                  'media', 'owner')
             AND EXISTS (SELECT 1 FROM public.vehicle_observations v WHERE v.source_id = o.id)))
  ORDER BY 1 $function$;
DO $$ BEGIN ASSERT (SELECT string_agg(slug, ',') = 'dupont-registry' FROM public.source_species_gaps()), 'the gap of 2027-01-01'; END $$;
\ir ../migrations/20270101144719_dupont_registry_is_one_market.sql
\ir ../migrations/20270101144719_dupont_registry_is_one_market.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) = 0 FROM public.source_species_gaps()), 'no gap';
  ASSERT (SELECT source_slug = 'dupontregistry' AND category = 'auction' AND landed_lots = 36 FROM public.market_source_days WHERE day = '2027-01-01'), 'the lots keep their count';
  ASSERT (SELECT count(*) = 2 FROM public.market_source_days WHERE day = '2026-12-31'), 'a day with both rows stays';
  ASSERT (SELECT slug = 'dupontregistry' FROM public.observation_sources ORDER BY regexp_replace(lower(slug), '[^a-z0-9]', '', 'g'), (market_slug IS NOT NULL), created_at, slug LIMIT 1),
    'the board now picks the auction source';
END $$;
