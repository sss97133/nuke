-- 20261220193000_listing_url_taste.sql
--
-- Preferred vehicles first. The owner's preference is already a function in the database:
-- compute_taste_score (title, year, make, model), built from the owner's saved listings; NUKE's own
-- readers count a score of 60 or more as a match (taste_geographic_coverage). Until now only
-- marketplace_listings carried it, and every feed read the listings it found in page order,
-- so the per-run read budget went mostly to cars outside that preference.
--
-- listing_url_taste(urls) scores each discovered listing URL from the words in its path
-- (Craigslist, Cars & Bids, dealer and auction slugs carry year, make and model) with that same
-- function. poll-listing-feeds orders a page's unread listings by it before choosing what to
-- read. It reads nothing but its argument and writes nothing; a URL with no words scores as
-- its path does (an id-only URL keeps its place).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.listing_url_taste(p_urls text[])
RETURNS TABLE(url text, taste smallint)
LANGUAGE sql
STABLE
PARALLEL SAFE
SET search_path = public, pg_temp
AS $fn$
  SELECT u.url,
         public.compute_taste_score(w.words, (substring(' ' || w.words || ' ' FROM ' ((?:19|20)[0-9]{2}) '))::integer, NULL, NULL)
  FROM unnest(p_urls[1:2000]) AS u(url)
  CROSS JOIN LATERAL (
    SELECT btrim(regexp_replace(lower(regexp_replace(coalesce(u.url, ''), '^[a-z]+://[^/]+', '', 'i')), '[^a-z0-9]+', ' ', 'g')) AS words
  ) w;
$fn$;

COMMENT ON FUNCTION public.listing_url_taste(text[]) IS
'Taste score (compute_taste_score) of each listing URL from the words in its path, for up to 2,000 URLs. Read by poll-listing-feeds to read preferred listings (60 or more) first. Migration 20261220193000.';

REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM PUBLIC;
DO $grants$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM anon; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM authenticated; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN GRANT EXECUTE ON FUNCTION public.listing_url_taste(text[]) TO service_role; END IF;
END $grants$;

COMMIT;
