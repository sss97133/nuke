-- Moves the three builder sources to the existing 'shop' category and stops the species gate asking about reference kinds on the board.
--
-- WHY. supabase-deploy "Every source holding data declares its species with evidence" still fails for atp-restoration,
-- firehouse-vintage and highline-classics. They were registered 2026-12-08 as category 'dealer', but their own pages (read 2026-12-09)
-- are restoration and custom-build shops, not listing sites: species describe how a listing lives on a source and none fits
-- (extraction.md "Source species"). Nuke already files such businesses under category 'shop' (gunther-werks, icon-4x4, ringbrothers,
-- roadster-shop, arkonik, gateway-bronco, kindred-motorworks ...). No category is invented.
--
-- THE GAP FUNCTION. source_species_gaps() says in its own comment that registry, documentation, internal, agent, shop, museum and event
-- kinds "have no listing physics and are not asked", but its board branch asked every source on the latest market_source_days, whatever
-- the category (a source with landed events joins the board, and the board row snapshots the category). The board branch now skips those
-- kinds, as the comment says. Nothing else changes: same signature, definer, search_path and grants.
--
-- EVIDENCE is appended to observation_sources.notes and the 2026-12-09 board rows take the new category.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

UPDATE public.observation_sources o
   SET category = 'shop'::public.source_category,
       notes = concat_ws(E'\n', nullif(o.notes, ''), '2026-12-09 reclassified dealer -> shop (builder, not a listing site). Evidence: ' || v.ev),
       updated_at = now()
  FROM (VALUES
  ('atp-restoration', 'https://www.atprestoration.com/ (Across The Pond Restoration, a restoration shop) and /projects (a portfolio of finished restoration projects; no prices, no for-sale or inventory page). Landed events are /projects/... pages.'),
  ('firehouse-vintage', 'https://www.firehousevintage.com/ (nav About Our Process, For Sale, Restoration, Builds, Gallery). /for-sale and /inventory return 404 (2026-12-09); the landed blog and story URLs return 404. No priced vehicle page seen.'),
  ('highline-classics', 'https://www.highlineclassics.com/custom-builds (Custom Classic Ford Bronco Builds, From $189K, a configurator) and /inventory (The HighLine Collection: Available Now reads ''All spoken for. All current vehicles have sold.''; the rest are previously sold builds). A builder that restores customer Broncos; no stock for sale seen.')
  ) AS v(slug, ev)
 WHERE o.slug = v.slug AND o.category::text = 'dealer' AND o.species IS NULL;

UPDATE public.market_source_days
   SET category = 'shop'
 WHERE day = (SELECT max(day) FROM public.market_source_days)
   AND source_slug IN ('atp-restoration', 'firehouse-vintage', 'highline-classics');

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
          AND o.category::text NOT IN ('registry', 'documentation', 'internal', 'agent', 'shop', 'museum', 'event'))
         OR (o.category::text IN ('auction', 'marketplace', 'classifieds', 'dealer', 'aggregator', 'forum', 'social_media',
                                  'media', 'owner')
             AND EXISTS (SELECT 1 FROM public.vehicle_observations v WHERE v.source_id = o.id)))
  ORDER BY 1 $function$;
COMMIT;
