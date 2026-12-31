-- The St Barth app can tell a shop on the island from a name that is sold inside another house there, or not on the island at all.
--
-- WHY. v_island_shelf lists 44 shops. Five of them, with 3,911 pieces, have no shop on the island, and three, with 1,965, are sold or used only
-- inside the Eden Rock (island.shelf_place, each with its page, read 2026-12-30). The list said neither: org_id was null for all eight, as it is
-- for the shops nobody has looked up yet. A guest who reads a name under Shopping on St Barth goes looking for the shop.
--
-- WHAT.
--   v_island_shelf        a last column, sold: shop, inside, elsewhere, or null when it is not known. For inside, org_id is the house. No row
--                         leaves the list: installed builds read it, and the app leaves out what is sold elsewhere.
--   island_shelf_count    works it out from the map and island.shelf_place. A place of its own comes before any finding.
--   island_shelf_board    keeps it, and island_shelf_board_keep() writes it. Both are as they were (20261230172500, 20261230223000) but for sold.
-- Contract: supabase/sql/test_island_shops_on_map.sql, supabase/sql/test_island_shelf_kept.sql
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

CREATE OR REPLACE VIEW public.island_shelf_count WITH (security_invoker = true) AS
WITH shelf AS MATERIALIZED (
  SELECT cp.org_id, count(*)::integer AS pieces,
         CASE WHEN count(*) FILTER (WHERE cp.kind IN ('dish', 'drink')) * 2 > count(*) THEN 'menu' ELSE 'shop' END AS offers,
         CASE WHEN bool_or(cp.method = 'publication_ocr') THEN to_char(min(cp.observed_at), 'YYYY')
              ELSE to_char(max(cp.observed_at), 'YYYY-MM') END AS as_of
    FROM public.concierge_shelf_piece cp
   GROUP BY cp.org_id
), section AS MATERIALIZED (
  -- A menu's sections by course, from their names in French, English or Italian, then as its reading wrote them: breakfast,
  -- starters, raw and salads and anything unknown, pasta and pizza, mains, sides, desserts, children, drinks. A page of several
  -- menus ("Creole Menu - Starters", "Creole Menu - Desserts") keeps the order it was written in, drinks last.
  SELECT x.org_id, array_agg(x.section ORDER BY CASE
           WHEN x.drinks THEN 9 WHEN x.several THEN 0
           WHEN x.section ~* '(breakfast|petit.d[ée]jeuner|brunch)' THEN 0
           WHEN x.section ~* '\m(kids?|enfants?|children)' THEN 7
           WHEN x.section ~* '(dessert|douceur|dolci|\mglaces?\M|ice cream|fromage|cheese)' THEN 6
           WHEN x.section ~* '(\msides?\M|accompagn|garniture|contorni)' THEN 5
           WHEN x.section ~* '(entr[ée]e|starter|appeti[sz]er|antipast|\msnacks?\M|to start|to share|partager|sur le pouce|amuse|hors d)' THEN 1
           WHEN x.section ~* '(\mplats?\M|\mmains?\M|viande|\mmeat|poisson|\mfish|\mcarni|\mpesci|grill|\mbbq\M|robata|rotisserie|steak|burger|\mtacos?\M|\mproteins|from the (sea|land)|au four)' THEN 4
           WHEN x.section ~* '(\mp[âa]tes?\M|pasta|\mpaste\M|risott|pizz)' THEN 3
           ELSE 2 END, x.first_at, x.first_row) AS sections
    FROM (SELECT g.*, bool_or(g.alike > 1 AND NOT g.drinks) OVER (PARTITION BY g.org_id) AS several
            FROM (SELECT cp.org_id, cp.section, avg((cp.kind = 'drink')::integer) > 0.5 AS drinks, min(cp.created_at) AS first_at, min(cp.written) AS first_row,
                         count(*) FILTER (WHERE cp.section ~ ' [-–—] ') OVER (PARTITION BY cp.org_id, substring(cp.section FROM '^(.+?) [-–—] ')) AS alike
                    FROM public.concierge_shelf_piece cp WHERE cp.kind IN ('dish', 'drink') AND cp.section IS NOT NULL GROUP BY 1, 2) g) x
   GROUP BY x.org_id
), place AS MATERIALIZED (
  SELECT p.org_id, p.kind, lower(regexp_replace(p.name, '[^[:alnum:]]', '', 'g')) AS called,
         lower(substring(p.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)')) AS site
    FROM public.v_island_place p WHERE p.org_id IS NOT NULL
)
SELECT s.org_id AS shelf_org_id, coalesce(m.org_id, h.org_id) AS org_id, s.offers, s.pieces, s.as_of,
       CASE WHEN s.offers = 'menu' THEN c.sections END AS sections,
       CASE WHEN m.org_id IS NOT NULL THEN 'shop' WHEN h.org_id IS NOT NULL THEN 'inside' WHEN k.found = 'none' THEN 'elsewhere' END AS sold
  FROM shelf s
  LEFT JOIN section c ON c.org_id = s.org_id
  LEFT JOIN public.organizations o ON o.id = s.org_id
  LEFT JOIN island.shelf_place k ON k.shelf_org_id = s.org_id
  LEFT JOIN LATERAL (
    SELECT p.org_id FROM place p
     WHERE NOT (p.kind = 'shop' AND s.offers = 'menu')
       AND (p.org_id = s.org_id OR NOT EXISTS (SELECT 1 FROM shelf own WHERE own.org_id = p.org_id) AND (
         k.found = 'listed' AND p.org_id = k.place_org_id
         OR p.site = lower(substring(o.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)'))
            AND NOT EXISTS (SELECT 1 FROM place other WHERE other.site = p.site AND other.org_id <> p.org_id)
            AND length(p.called) >= 4 AND starts_with(lower(regexp_replace(o.business_name, '[^[:alnum:]]', '', 'g')), p.called)))
     ORDER BY (p.org_id = s.org_id) DESC, (k.found = 'listed' AND p.org_id = k.place_org_id) DESC NULLS LAST LIMIT 1) m ON true
  -- Sold inside another house: that house, while it is listed.
  LEFT JOIN LATERAL (SELECT p.org_id FROM place p WHERE k.found = 'inside' AND p.org_id = k.place_org_id LIMIT 1) h ON true;

ALTER TABLE public.island_shelf_board ADD COLUMN sold text CHECK (sold IN ('shop', 'inside', 'elsewhere'));

CREATE OR REPLACE FUNCTION public.island_shelf_board_keep()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_began timestamptz := clock_timestamp(); v_reading jsonb;
BEGIN
  WITH counted AS MATERIALIZED (
    SELECT * FROM public.island_shelf_count
  ), piece AS MATERIALIZED (
    SELECT p.org_id, p.id, p.name, p.section, p.method, p.observed_at, p.created_at, p.media FROM public.concierge_shelf_piece p
  ), filed AS (
    SELECT p.org_id, p.section, count(*) AS pieces FROM piece p WHERE p.section IS NOT NULL GROUP BY p.org_id, p.section
  ), kind AS (
    -- The shop's own words, as mag_shop_types gives them. Left out: how a web shop or a stock room files a piece, gift cards, a plug-in's
    -- code, and a word that fewer than three pieces or one in a hundred share.
    SELECT k.org_id, array_agg(k.section ORDER BY k.nth) AS kinds
      FROM (SELECT f.org_id, f.section, row_number() OVER (PARTITION BY f.org_id ORDER BY f.pieces DESC, f.section) AS nth
              FROM filed f JOIN counted c ON c.shelf_org_id = f.org_id
             WHERE f.pieces >= 3 AND f.pieces * 100 >= c.pieces
               AND f.section !~* '(^(simple|variable|external|grouped)$|consignment|drop ?ship|hard stock|gift ?card)'
               AND f.section !~ '^[a-z0-9]+(_[a-z0-9]+)+$') k
     WHERE k.nth <= 6
     GROUP BY k.org_id
  ), carried AS MATERIALIZED (
    SELECT p.org_id, split_part(u.address, '?', 1) COLLATE "C" AS at
      FROM piece p
     CROSS JOIN LATERAL jsonb_array_elements_text(jsonb_path_query_array(p.media, '$[*].url') || jsonb_path_query_array(p.media, '$.images[*]')) u(address)
  ), looked_at AS (
    SELECT s.org_id, s.place::bigint AS rank, s.shown FROM island.shelf_photo s
     WHERE EXISTS (SELECT 1 FROM carried h WHERE h.org_id = s.org_id AND h.at = s.on_piece)
  ), newest AS (
    -- Nobody has looked at these. That the shop was read this month vouches that they load, and only names say what they are not.
    -- Shopify's server makes a copy of any width. Another store's gives the copy it has (media.copy), else the photograph itself.
    SELECT n.org_id, 100 + row_number() OVER (PARTITION BY n.org_id ORDER BY n.pieces DESC NULLS LAST, n.section) AS rank,
           n.address || CASE WHEN n.address !~ '^https://cdn\.shopify\.com/' THEN '' WHEN position('?' IN n.address) > 0 THEN '&width=800' ELSE '?width=800' END AS shown
      FROM (SELECT p.org_id, p.section, f.pieces, h.address, split_part(coalesce(p.media #>> '{images,0}', p.media #>> '{0,url}'), '?', 1) COLLATE "C" AS photo,
                   row_number() OVER (PARTITION BY p.org_id, p.section ORDER BY p.created_at DESC, p.id) AS nth
              FROM piece p
             CROSS JOIN LATERAL (SELECT coalesce(p.media #>> '{images,0}', p.media #>> '{0,copy}', p.media #>> '{0,url}') AS address) h
              LEFT JOIN filed f ON f.org_id = p.org_id AND f.section = p.section
             WHERE p.observed_at > now() - interval '30 days' AND h.address ~ '^https://[!-~]+$'
               AND concat_ws(' ', p.name, p.section) !~* '(gift.?card|carte.?cadeau|sample|swatch|shipping)'
               AND h.address !~* '(logo|size.?(chart|guide)|swatch|placeholder|gift.?card)') n
     -- A chosen photograph is in the window already, perhaps as another copy.
     WHERE n.nth = 1 AND NOT EXISTS (SELECT 1 FROM island.shelf_photo s WHERE s.org_id = n.org_id AND s.on_piece = n.photo)
  ), shown AS (
    SELECT w.org_id, array_agg(w.shown ORDER BY w.nth) AS photos
      FROM (SELECT x.org_id, x.shown, row_number() OVER (PARTITION BY x.org_id ORDER BY min(x.rank)) AS nth
              FROM (SELECT * FROM looked_at UNION ALL SELECT * FROM newest) x GROUP BY x.org_id, x.shown) w
     WHERE w.nth <= 4
     GROUP BY w.org_id
  ), read AS (
    SELECT p.org_id, CASE WHEN NOT bool_or(p.method IS NOT DISTINCT FROM 'publication_ocr')
                          THEN (max(p.observed_at) AT TIME ZONE 'America/St_Barthelemy')::date END AS read_on
      FROM piece p GROUP BY p.org_id
  ), gone AS (
    DELETE FROM public.island_shelf_board b WHERE NOT EXISTS (SELECT 1 FROM counted c WHERE c.shelf_org_id = b.shelf_org_id)
  )
  INSERT INTO public.island_shelf_board (shelf_org_id, org_id, offers, pieces, as_of, sections, photos, kinds, read_on, kept_at, sold)
  SELECT c.shelf_org_id, c.org_id, c.offers, c.pieces, c.as_of, c.sections, CASE WHEN c.offers = 'shop' THEN s.photos END,
         CASE WHEN c.offers = 'shop' THEN k.kinds END, r.read_on, now(), c.sold
    FROM counted c
    LEFT JOIN shown s ON s.org_id = c.shelf_org_id
    LEFT JOIN kind k ON k.org_id = c.shelf_org_id
    LEFT JOIN read r ON r.org_id = c.shelf_org_id
  ON CONFLICT (shelf_org_id) DO UPDATE SET org_id = EXCLUDED.org_id, offers = EXCLUDED.offers, pieces = EXCLUDED.pieces, as_of = EXCLUDED.as_of,
    sections = EXCLUDED.sections, photos = EXCLUDED.photos, kinds = EXCLUDED.kinds, read_on = EXCLUDED.read_on, kept_at = EXCLUDED.kept_at, sold = EXCLUDED.sold;

  -- Read back: every piece that is on a shelf is counted on the list.
  SELECT jsonb_build_object('status', CASE WHEN b.shelves > 0 AND b.shelves = p.shelves AND b.pieces = p.pieces THEN 'passed' ELSE 'failed' END,
           'shelves', b.shelves, 'of_shelves', p.shelves, 'pieces', b.pieces, 'of_pieces', p.pieces, 'with_photos', b.with_photos)
    INTO v_reading
    FROM (SELECT count(*) AS shelves, coalesce(sum(x.pieces), 0) AS pieces, count(x.photos) AS with_photos FROM public.island_shelf_board x) b,
         (SELECT count(DISTINCT x.org_id) AS shelves, count(*) AS pieces FROM public.concierge_shelf_piece x) p;
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('island-shelf-board', v_reading, now(), round(extract(epoch FROM clock_timestamp() - v_began) * 1000), now(), NULL, interval '30 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$function$;

CREATE OR REPLACE VIEW public.v_island_shelf WITH (security_invoker = true) AS
SELECT b.shelf_org_id, b.org_id, b.offers, b.pieces, b.as_of, b.sections, b.photos, b.kinds, b.read_on, b.sold FROM public.island_shelf_board b;
COMMENT ON COLUMN public.v_island_shelf.org_id IS 'The listed place to send a guest to: its own, or the house it is sold in (sold = inside). Null when there is none, or none is known.';
COMMENT ON COLUMN public.v_island_shelf.sold IS
  'Where a guest finds it. shop: a listed place of its own, a restaurant''s too. inside: in another house, org_id, with no counter of its own found. elsewhere: its own page names no shop on the island. Null: not known yet. The page and day behind inside and elsewhere are in island.shelf_place.';

SELECT public.island_shelf_board_keep();
COMMIT;
