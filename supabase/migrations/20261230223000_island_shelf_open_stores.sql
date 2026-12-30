-- A shop read this month fills its window from its own server too. island_shelf_board_keep() (20261230151800) filled the places left only with
-- photographs on Shopify's image server. Since 20261230194700 eight other stores are read every three days: Kalinas had photographed its whole
-- collection anew, so at its first reading on 2026-12-30 the six chosen pictures left with their old pieces and the window stood empty.
-- The function is as it is live but for "newest": any store read in the last 30 days counts, a copy of about 800 px is taken where
-- the store has one (media.copy, kept by supabase/functions/concierge-partner/store.ts), and an address a phone cannot open as it stands is passed over.
-- island.shelf_photo: Kalinas's six rows name its new pictures; six are added for Carla, which show once its store is read on 31 December.
-- Contract: supabase/sql/test_island_shelf_kept.sql
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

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
  INSERT INTO public.island_shelf_board (shelf_org_id, org_id, offers, pieces, as_of, sections, photos, kinds, read_on, kept_at)
  SELECT c.shelf_org_id, c.org_id, c.offers, c.pieces, c.as_of, c.sections, CASE WHEN c.offers = 'shop' THEN s.photos END,
         CASE WHEN c.offers = 'shop' THEN k.kinds END, r.read_on, now()
    FROM counted c
    LEFT JOIN shown s ON s.org_id = c.shelf_org_id
    LEFT JOIN kind k ON k.org_id = c.shelf_org_id
    LEFT JOIN read r ON r.org_id = c.shelf_org_id
  ON CONFLICT (shelf_org_id) DO UPDATE SET org_id = EXCLUDED.org_id, offers = EXCLUDED.offers, pieces = EXCLUDED.pieces, as_of = EXCLUDED.as_of,
    sections = EXCLUDED.sections, photos = EXCLUDED.photos, kinds = EXCLUDED.kinds, read_on = EXCLUDED.read_on, kept_at = EXCLUDED.kept_at;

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

INSERT INTO island.shelf_photo (org_id, place, on_piece, shown, width, height, basis)
SELECT v.org::uuid, v.place, v.on_piece, v.shown, v.width, v.height, 'chosen by eye; this copy loaded signed out, 2026-12-30'
  FROM (VALUES
  -- Kalinas
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 1, 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0060-collier-ras-du-cou-14-perles-tahiti-porte-plage-04-lumiere-pilote-20261004-4da90869.webp', 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0060-collier-ras-du-cou-14-perles-tahiti-porte-plage-04-lumiere-pilote-20261004-4da90869-768x768.webp', 768, 768),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 2, 'https://kalinasperles.com/wp-content/uploads/2026/09/kal-0231-clous-oreilles-perles-australie-blanches-portes-profil-mer-02.webp', 'https://kalinasperles.com/wp-content/uploads/2026/09/kal-0231-clous-oreilles-perles-australie-blanches-portes-profil-mer-02-768x768.webp', 768, 768),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 3, 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0249-porte-carre-p043-dbe1c21d-retouche-058a6baf.webp', 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0249-porte-carre-p043-dbe1c21d-retouche-058a6baf-768x768.webp', 768, 768),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 4, 'https://kalinasperles.com/wp-content/uploads/2026/09/kal-0179-bracelet-2-rangs-3-perles-baroques-tahiti-porte-poignet-02.webp', 'https://kalinasperles.com/wp-content/uploads/2026/09/kal-0179-bracelet-2-rangs-3-perles-baroques-tahiti-porte-poignet-02-768x768.webp', 768, 768),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 5, 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0219-boucles-oreilles-pendantes-cuir-quatre-perles-tahiti-portees-face-04-lumiere-pilote-20261004-2f151308.webp', 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0219-boucles-oreilles-pendantes-cuir-quatre-perles-tahiti-portees-face-04-lumiere-pilote-20261004-2f151308-768x768.webp', 768, 768),
  ('7f0ad450-53a3-4df5-853a-eb6f95635bcc', 6, 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0062-collier-ras-du-cou-23-perles-blanches-mers-du-sud-porte-02-lumiere-pilote-20261004-7dfb6cf3.webp', 'https://kalinasperles.com/wp-content/uploads/2026/10/kal-0062-collier-ras-du-cou-23-perles-blanches-mers-du-sud-porte-02-lumiere-pilote-20261004-7dfb6cf3-768x768.webp', 768, 768),
  -- Carla
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 1, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/Large-600261VCPP01229_A.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/Large-600261VCPP01229_A-768x905.jpg', 768, 905),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 2, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/SS23-007-005.Ursolina_The-Spy-who-loved-me-Fragola-01-scaled-1.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/SS23-007-005.Ursolina_The-Spy-who-loved-me-Fragola-01-scaled-1-768x1152.jpg', 768, 1152),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 3, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/Large-766016VCPP12943_A.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/Large-766016VCPP12943_A-768x905.jpg', 768, 905),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 4, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/5149_vitty_la-mignon_the-winter-s-tale_01-scaled-1.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/5149_vitty_la-mignon_the-winter-s-tale_01-scaled-1-768x1047.jpg', 768, 1047),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 5, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/DSCF5497.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/DSCF5497-768x1075.jpg', 768, 1075),
  ('535fd1da-5dae-4375-9aaa-4486e08f632c', 6, 'https://carla-saintbarth.com/wp-content/uploads/2026/10/785808V41A11019A-scaled-1.jpg', 'https://carla-saintbarth.com/wp-content/uploads/2026/10/785808V41A11019A-scaled-1-768x904.jpg', 768, 904)
  ) v(org, place, on_piece, shown, width, height)
  JOIN public.organizations o ON o.id = v.org::uuid
ON CONFLICT (org_id, place) DO UPDATE SET on_piece = EXCLUDED.on_piece, shown = EXCLUDED.shown, width = EXCLUDED.width, height = EXCLUDED.height, basis = EXCLUDED.basis;

SELECT public.island_shelf_board_keep();

COMMIT;
