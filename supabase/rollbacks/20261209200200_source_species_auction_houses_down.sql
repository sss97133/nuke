-- Clears the species set by 20261209200200 (only rows still carrying its 2026-12-09 evidence).
BEGIN;
UPDATE public.observation_sources
   SET species = NULL, species_set = NULL, species_evidence = NULL, updated_at = now()
 WHERE slug IN ('branson-auctions','carlisle','silver-auctions','kruse','gpk-auctions','leake','h-and-h','palm-springs-exotic','curated') AND species_evidence ->> 'examined_at' = '2026-12-09';
COMMIT;
