-- v_island_shelf: which listed places have a shop or a menu the St Barth app can open.
--
-- Missing link: concierge_products holds the public shelves of 82 businesses (30,322 live rows on 2026-12-30) and
-- mag_shop_products already serves one shelf to any caller. Nothing says which place in v_island_place a shelf belongs to,
-- so no place page could offer its shop or its menu.
--
-- One row per shelf, counted by the rule mag_shop_products serves by. org_id is the listed place: the same organization,
-- or, when that place has no shelf of its own, the one place with the same website whose name begins the same (a business
-- held twice, as La Guerite is). Null when no listed place matches: the magazine opens those by shelf_org_id.
-- offers: 'menu' when most rows are dishes or drinks, else 'shop'. A menu filed under a shop is a misread page and matches
-- no place. as_of: the month of the newest reading, or the year of a printed guide, so an old menu says how old it is.
-- It is computed on each read: 46 ms for the whole table by EXPLAIN ANALYZE on production, 2026-12-30.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
CREATE VIEW public.v_island_shelf AS
WITH shelf AS MATERIALIZED (
  SELECT cp.org_id, count(*)::integer AS pieces,
         CASE WHEN count(*) FILTER (WHERE cp.kind IN ('dish', 'drink')) * 2 > count(*) THEN 'menu' ELSE 'shop' END AS offers,
         CASE WHEN bool_and(cp.method = 'publication_ocr') THEN to_char(max(cp.observed_at), 'YYYY')
              ELSE to_char(max(cp.observed_at) FILTER (WHERE cp.method IS DISTINCT FROM 'publication_ocr'), 'YYYY-MM') END AS as_of
    FROM public.concierge_products cp
   WHERE cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
   GROUP BY cp.org_id
), place AS MATERIALIZED (
  SELECT p.org_id, p.kind, lower(regexp_replace(p.name, '[^[:alnum:]]', '', 'g')) AS called,
         lower(substring(p.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)')) AS site
    FROM public.v_island_place p WHERE p.org_id IS NOT NULL
)
SELECT s.org_id AS shelf_org_id, m.org_id, s.offers, s.pieces, s.as_of
  FROM shelf s
  LEFT JOIN public.organizations o ON o.id = s.org_id
  LEFT JOIN LATERAL (
    SELECT p.org_id FROM place p
     WHERE NOT (p.kind = 'shop' AND s.offers = 'menu')
       AND (p.org_id = s.org_id OR (
         p.site = lower(substring(o.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)'))
         AND NOT EXISTS (SELECT 1 FROM shelf own WHERE own.org_id = p.org_id)
         AND NOT EXISTS (SELECT 1 FROM place other WHERE other.site = p.site AND other.org_id <> p.org_id)
         AND length(p.called) >= 4 AND starts_with(lower(regexp_replace(o.business_name, '[^[:alnum:]]', '', 'g')), p.called)))
     ORDER BY (p.org_id = s.org_id) DESC LIMIT 1) m ON true;
COMMENT ON VIEW public.v_island_shelf IS
  'One row per public shop or menu (concierge_products, the rule of mag_shop_products) and the listed island place it belongs to. Open it with mag_shop_products(shelf_org_id).';
COMMENT ON COLUMN public.v_island_shelf.org_id IS 'v_island_place.org_id of the place that offers it; null when no listed place matches.';
COMMENT ON COLUMN public.v_island_shelf.offers IS 'menu or shop.';
COMMENT ON COLUMN public.v_island_shelf.as_of IS 'YYYY-MM of the newest reading, or YYYY when all of it comes from a printed guide.';
REVOKE ALL ON public.v_island_shelf FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_shelf TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
