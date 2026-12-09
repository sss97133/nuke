-- Restores the board branch that asked every category (the 2026-10-19 body).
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
    AND (m.source_slug IS NOT NULL
         OR (o.category::text IN ('auction', 'marketplace', 'classifieds', 'dealer', 'aggregator', 'forum', 'social_media',
                                  'media', 'owner')
             AND EXISTS (SELECT 1 FROM public.vehicle_observations v WHERE v.source_id = o.id)))
  ORDER BY 1 $function$;
COMMIT;
