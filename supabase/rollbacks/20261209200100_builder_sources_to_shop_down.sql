-- Restores the three sources to category 'dealer' (their notes line is removed) and the board branch of source_species_gaps() that asked every category.
BEGIN;
UPDATE public.observation_sources
   SET category = 'dealer'::public.source_category,
       notes = nullif(regexp_replace(coalesce(notes, ''), E'\n?2026-12-09 reclassified dealer -> shop[^\n]*', ''), ''),
       updated_at = now()
 WHERE slug IN ('atp-restoration', 'firehouse-vintage', 'highline-classics') AND category::text = 'shop';
UPDATE public.market_source_days SET category = 'dealer'
 WHERE day = (SELECT max(day) FROM public.market_source_days) AND source_slug IN ('atp-restoration', 'firehouse-vintage', 'highline-classics');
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
