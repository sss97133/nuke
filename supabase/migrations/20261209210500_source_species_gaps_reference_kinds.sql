-- source_species_gaps(): the board branch skips reference kinds, as its own file (the body 20261209200100 put live).
--
-- WHY. 20261209200100 changed the function and the data in one file, and test_source_species.sql (and the three market-sources contracts
-- that include it) apply only the species migration on a fixture whose category is text, so they cannot apply a file that casts to
-- public.source_category. db-contracts failed on #4616 for that reason (the function under test was still the 2026-10-19 body).
-- The function now has a file of its own that the fixture can apply. Same body, with one difference: a source with no category is still asked (coalesce), as before 20261209200100.
BEGIN;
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
COMMIT;
