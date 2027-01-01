-- listing_url_taste: a Craigslist ad whose search card NUKE already holds is ranked by that card's taste, not only by its URL words.
--
-- WHY (prod, read 2027-01-01). poll-listing-feeds reads the preferred ads of a Craigslist search page first, ranked by this
-- function, which scores the URL's words with compute_taste_score and no make or model. A slug that names a model and no make
-- ("surprise-1991-corvette-miles", "mesa-1993-camaro-z28-indianapolis-pace", "1969-corvette-coupe") scores 21-29 there, while
-- the same ad's search card, parsed with its make and model, scores 60-68. Of the 97 live Craigslist cards that score as
-- preferred and were never opened, the URL score reached 60 for 28. Over the 3,000 newest Craigslist cards, 286 score as
-- preferred and the URL score finds 143 of them. So about half the preferred ads wait behind ads of no preference, and the
-- daily read limit goes to those first.
-- WHAT. For a Craigslist share URL (https://www.craigslist.org/view/d/<slug>/<token>), the score is the higher of the URL's and
-- the taste of the held card with the same token in classified_asks_live (index classified_asks_live_craigslist_share; about
-- 0.2 ms a lookup). Every other URL scores as before. Same signature, grants and caller; no read limit changes.
-- Reversal: re-create the function from 20261220193000_listing_url_taste.sql.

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
         greatest(
           public.compute_taste_score(w.words, (substring(' ' || w.words || ' ' FROM ' ((?:19|20)[0-9]{2}) '))::integer, NULL, NULL),
           c.taste)::smallint
  FROM unnest(p_urls[1:2000]) AS u(url)
  CROSS JOIN LATERAL (
    SELECT btrim(regexp_replace(lower(regexp_replace(coalesce(u.url, ''), '^[a-z]+://[^/]+', '', 'i')), '[^a-z0-9]+', ' ', 'g')) AS words
  ) w
  LEFT JOIN LATERAL (
    SELECT max(a.taste) AS taste
      FROM public.classified_asks_live a
     WHERE u.url ~ '^https://www\.craigslist\.org/view/d/[a-z0-9-]+/[A-Za-z0-9]{10,40}$'
       AND a.source_platform = 'craigslist'
       AND split_part(a.card ->> 'url', '/', 7) = split_part(u.url, '/', 7)
  ) c ON true;
$fn$;

COMMENT ON FUNCTION public.listing_url_taste(text[]) IS
'Taste score (compute_taste_score) of each listing URL from the words in its path, for up to 2,000 URLs; for a Craigslist share URL, the higher of that and the taste of the held search card with the same token (20270101200000). Read by poll-listing-feeds to read preferred listings (60 or more) first. Migration 20261220193000.';

REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM PUBLIC;
DO $grants$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM anon; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN REVOKE ALL ON FUNCTION public.listing_url_taste(text[]) FROM authenticated; END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN GRANT EXECUTE ON FUNCTION public.listing_url_taste(text[]) TO service_role; END IF;
END $grants$;

COMMIT;
