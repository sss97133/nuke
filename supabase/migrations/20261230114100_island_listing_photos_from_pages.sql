-- 61 more St Barth villas get a photo in the app, and 135 that showed one Sibarth photo get twelve.
--
-- WHY. The calendar run already stores the villa pages it reads, and those pages list the villa's photos. property_images held
-- none for five of these agencies, one that loads per villa for Sibarth, and for Le Barth the pages of July: 19 of the photos
-- shown were dead, and all 19 are gone from its pages. Its only writers were loaders for Eden Rock, Le Barth and WIMCO.
--
-- WHAT.
--   island_land_listing_photos(p)   lands the photos of one listing from its stored page. Called without listings it answers which
--                                   listings want them: the one a villa shows now, and those of villas with fewer than 12 photos.
--                                   It inserts and updates, never deletes: a photo that left the page keeps its row without a place
--                                   (sort_order NULL). An address no size rule of the agency covers is skipped and counted; a listing
--                                   with no other is refused by name.
--   photo_size                      rules for My Villa, Marla, Elan, Corcoran, Bucket List and Terre de St Barth, and a rank: of two
--                                   full galleries, the agency that names its rooms and serves the lighter copies.
--   island_fold_villa_photos(p)     reads placed photos only, through listing links of high confidence only. It reads the names of all
--                                   of a villa's galleries before it picks one: ten photos are enough, one that opens outside or on the
--                                   agency's own cover goes before one that opens on a room, then the agency shown now, then the rank.
--                                   Of equally good first photos the one shown now stays.
-- scripts/island/land_stbarth_island.py reads the pages after the morning calendars; no site is asked for anything new.
-- Agencies that refuse or challenge us (WIMCO, Unique Villas) and Airbnb have no rule. Ici et La serves only originals of up to
-- 2.9 MB, so it has none either. Contract: supabase/sql/test_island_listing_photos.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

ALTER TABLE island.photo_size ADD COLUMN rank smallint NOT NULL DEFAULT 1 CHECK (rank BETWEEN 1 AND 9);
COMMENT ON COLUMN island.photo_size.rank IS
  'Of two galleries that are equally full and open equally well, the agency a villa shows now is kept, else the lower rank is shown: agencies that name their rooms and serve light copies first.';

INSERT INTO island.photo_size (host, address, from_px, wide_px, wide, small_px, small, rank) VALUES
  -- My Villa names the room in the file name.
  ('myvilla', '^https://cdn2?\.myvillainstbarth\.com/[0-9]+/[^?]+$', 0, 1280, '\&?class=hd', 480, '\&?class=rentals', 2),
  ('marlavillas', '^(https://static\.marlavillas\.com/icache/size/)1340c767(/themes/marla/images/catalog/product/[^?]+)$', 0, 1340, '\&', 400, '\1400c252\2', 3),
  ('elan', '^(https://media\.elanvillarental\.com/static/villas/.+)-gallery_preview\.webp$', 0, 1050, '\&', 750, '\1-preview.webp', 4),
  ('corcoran', '^https://www\.corcoranstbarth\.com(/uploads/villa/pictures/[^?]+)$', 0, 1920, '\&', 420, 'https://www.corcoranstbarth.com/media/cache/villa_thumb\1', 5),
  ('bucketlistvilla', '^(https://www\.booking\.bucketlistvilla\.com/vacation/fotos/.+/)([^/?]+)$', 1, 1920, '\&', 650, '\1big\2', 6),
  -- Terre de St Barth's page carries one picture; WordPress names its copies without the "-scaled" of the original.
  ('terredestbarth', '^(https://terredestbarth\.com/wp-content/uploads/.+?)(-scaled)?\.(jpe?g|png|webp)$', 1025, 1024, '\1-1024x{h}.\3', 300, '\1-300x{h}.\3', 7);
-- Sibarth makes no small copy of an original narrower than that copy.
UPDATE island.photo_size SET from_px = 800 WHERE host = 'sibarth';

INSERT INTO island.photo_address (address_md5, left_out_at, basis)
SELECT x.m, now(), 'its agency makes no small copy of it and the cover of this villa is too heavy, so nothing could open the gallery, 2026-12-30' FROM (VALUES
  ('019e89bcd43d186086d2a1eac74c1f2b'), ('052346662cf00797ec5344bebf3710cc'), ('0555835d141d3afe2ec70b3a5522bdbe'), ('062c7036b334a69f8a34dbe27deac93e'),
  ('093d8829668389d751861c1efca1b0c4'), ('0cd80485c65043172a388e6e51821c22'), ('14087100f506abf75ecc63756f4da967'), ('20687835961981170d4b310bc30a50f8'),
  ('276f803e5fe031d9cf6ea314209fda2c'), ('2f284bfb02f91dcea3cc92e08e1a3dd3'), ('32ec1fb5f8402795de4acd8f2be9293f'), ('35f0aabdf9dc69ba8b1cf3b3e05c4fdb'),
  ('364530d5fcd97539616807d42ab47bc1'), ('3b563baff80f1735237c851b48884cab'), ('3d7531b332103f1d156f38a3846cecc1'), ('3e57a5979304e6107e323b02280c4121'),
  ('41339af582d40fd5bdde2b1bfa38d425'), ('426a87797adfd79b4989045e445370cb'), ('435f1b1aacd9b14b56a913d9df998da1'), ('48b0bc88c2e52fb54238ab09b094c38c'),
  ('4f452e68c16a9ca95ae8fb686b206003'), ('561bf797fcbfa1ebbb49c48349e4bc85'), ('59fa66ddb478a85836155211877b76bb'), ('67674976b46ea1c12eef751620937f2e'),
  ('725852dea10ccf049281254075541367'), ('726b673c3e224a46306edc3cb471c1f1'), ('760141f3d4908f7dee44ab4cee66afac'), ('7cadf31825f9643972d6bbc4bece6448'),
  ('7e1f2d40f85c911a028fd2d38d4ababe'), ('8581f2c93d22a7458b305656201d6abc'), ('8d9fea08595479d8cdb791376937390f'), ('925c4c749177abc3f866b049cd9dfeaa'),
  ('946ba4db79d83638f691571816192f58'), ('a2675f1a3cf92ca891e77d89bf2df498'), ('a368e25621b3dfc1c428cfdb2b4cdfae'), ('b0bab19a32c922d670698788c72733c0'),
  ('c782069dacd3009943242c50c1a0d557'), ('c8ec50d0abb35e275289a561c18df97e'), ('c9eb0ad29c2406c1bfbd7dd412f3d65d'), ('d910e667114ecea9cc2e958e681e0338'),
  ('dd860a7527c945c1f030cc105dd7f249'), ('e1053ecafcd58ffcb2c6e4931be11e28'), ('ea6458514dccbede1a26858f2f8db934'), ('ee12fb68956bfc3d4dd54d2411b7018b'),
  ('f4e0dd387bb1bafc1d23628bf7d66407'), ('f76d6722d087e616873b998b85b367bc'), ('f80626c44354761aeb70d1e53d3c91ff'), ('fe3f82e2c474bf335f3782a354fd12a3')
  ) x(m)
ON CONFLICT (address_md5) DO NOTHING;
INSERT INTO island.photo_address (address_md5, left_out_at, basis)
SELECT x.m, now(), 'its agency never made a phone-sized copy of it (4200 px wide), 2026-12-30' FROM (VALUES
  ('54f8d6a8658e2b1a2e144d3733684e91'), ('84b52261a5e7c6798445d9c3999be558')
  ) x(m)
ON CONFLICT (address_md5) DO NOTHING;
INSERT INTO island.photo_address (address_md5, left_out_at, basis)
SELECT x.m, now(), 'its copies weigh more than a phone should load (600 kB large, 120 kB small), 2026-12-30' FROM (VALUES
  ('0535edcbd76b28beb16fbc1cf2260be7'), ('257fca1072be88c8033afc7010c4767a'), ('412f31a4f63c4b0129c85c9e150db08e'), ('454909d968c123740d910271a8fe6802'),
  ('471b478da91bb4f358ebaace5c743210'), ('51dc756772d86207b19f6fa363fa4d24'), ('5adb6282ef3ef231ce5556547af1e537'), ('5e9318b07df09e001db455754ab5189a'),
  ('620d930975b3ce7daded340077e270bf'), ('7e2d1ceede85b26ad2661d9a56888b84'), ('7f58ac0219eb14ac9bba1c2ca6060ffe'), ('8704c94a472b42d7137a609e46bd4caf'),
  ('9d90a6d2fdd4e5892793d4e8ef962a7c'), ('9ddb6318695114bbe09c870b6fc82a19'), ('ba1a8b96b26170fbddf6b2fe635235e0'), ('bcd129acbdc93fca5fd37cad95ab4371'),
  ('bfeb6415c03139e2a8596a4748c43af2'), ('c918e6b71b3136210133a2d02b2336e6'), ('cfc406959302b4e626816d136f1b8a8d'), ('cfe8ede08e1927734491cbf948c780ef'),
  ('d5c51c5c99fdae2808e2d7f8a69fde5e'), ('e40ea39b061bd865203ae2dc7dd6dc66'), ('e4a48fbf319734e8999fd1e9f9719ea2')
  ) x(m)
ON CONFLICT (address_md5) DO NOTHING;

COMMENT ON TABLE public.property_images IS
  'Images of concierge properties: one row per image with address, caption, category (the agency''s room label) and order (grain: property x image). Written by public.island_land_listing_photos(), daily, from the villa pages the St Barth calendar run stores; before 2026-07-20 by the loaders of Eden Rock, Le Barth and WIMCO. sort_order NULL: no longer on the agency''s page. The St Barth app shows them through island.villa_photo.';

CREATE FUNCTION public.island_land_listing_photos(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE l jsonb; v_id uuid; v_host text; v_odd text[]; a int; b int; c int; n_listings int := 0; n_new int := 0; n_placed int := 0; n_left int := 0;
        n_odd int := 0; v_refused jsonb := '[]'::jsonb;
BEGIN
  IF p -> 'listings' IS NULL THEN
    RETURN (
      SELECT jsonb_build_object('wanted', coalesce(jsonb_agg(jsonb_build_object('property_id', pr.id, 'host', pr.listing_host, 'url', pr.source_url) ORDER BY pr.id), '[]'::jsonb))
        FROM island.listing_villa lv
        JOIN island.villa v ON v.id = lv.villa_id AND v.superseded_by IS NULL
        JOIN public.properties pr ON pr.id = lv.property_id AND pr.source_url IS NOT NULL
        LEFT JOIN island.villa_photo k ON k.villa_id = lv.villa_id
       WHERE lv.superseded_by IS NULL AND lv.confidence = 'high'
         AND EXISTS (SELECT 1 FROM island.photo_size z WHERE z.host = pr.listing_host)
         AND (coalesce(cardinality(k.photos), 0) < 12 OR k.property_id = pr.id));
  END IF;
  PERFORM set_config('app.writer', 'island_land_listing_photos', true);
  FOR l IN SELECT * FROM jsonb_array_elements(p -> 'listings') LOOP
   BEGIN  -- one listing that cannot land is named in the answer and does not hold up the others
    v_id := NULL;
    SELECT pr.id, pr.listing_host INTO v_id, v_host FROM public.properties pr WHERE pr.id = (l ->> 'property_id')::uuid;
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'no listing %', l ->> 'property_id' USING ERRCODE = '23503';
    END IF;
    IF coalesce(jsonb_array_length(l -> 'photos'), 0) NOT BETWEEN 1 AND 60 THEN
      RAISE EXCEPTION '% photos, expected 1 to 60', coalesce(jsonb_array_length(l -> 'photos'), 0) USING ERRCODE = '22023';
    END IF;
    SELECT array_agg(DISTINCT x.url) INTO v_odd FROM jsonb_to_recordset(l -> 'photos') x(url text)
     WHERE NOT EXISTS (SELECT 1 FROM island.photo_size z WHERE z.host = v_host AND x.url ~ z.address);
    IF NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(l -> 'photos') x(url text) WHERE x.url <> ALL (coalesce(v_odd, '{}'))) THEN
      RAISE EXCEPTION 'no size rule of % covers %', v_host, v_odd[1] USING ERRCODE = '23514';
    END IF;
    WITH page AS (
      SELECT o.url, o.label, o.width, o.height, row_number() OVER (ORDER BY o.n)::int AS n, coalesce(o.cover, row_number() OVER (ORDER BY o.n) = 1) AS cover
        FROM (SELECT DISTINCT ON (x.url) x.url, nullif(btrim(x.label), '') AS label, x.width, x.height, x.cover, e.n
                FROM jsonb_array_elements(l -> 'photos') WITH ORDINALITY e(o, n)
               CROSS JOIN LATERAL jsonb_to_record(e.o) AS x(url text, label text, width int, height int, cover boolean)
               WHERE x.url <> ALL (coalesce(v_odd, '{}'))
               ORDER BY x.url, e.n) o
    ), placed AS (
      UPDATE public.property_images i
         SET category = coalesce(g.label, i.category), sort_order = g.n, is_primary = g.cover, width = coalesce(g.width, i.width), height = coalesce(g.height, i.height)
        FROM page g
       WHERE i.property_id = v_id AND i.url = g.url
         AND (i.category, i.sort_order, i.is_primary, i.width, i.height)
             IS DISTINCT FROM (coalesce(g.label, i.category), g.n, g.cover, coalesce(g.width, i.width), coalesce(g.height, i.height))
      RETURNING 1
    ), added AS (
      INSERT INTO public.property_images (property_id, url, category, sort_order, is_primary, width, height)
      SELECT v_id, g.url, g.label, g.n, g.cover, g.width, g.height FROM page g
       WHERE NOT EXISTS (SELECT 1 FROM public.property_images i WHERE i.property_id = v_id AND i.url = g.url)
      RETURNING 1
    ), gone AS (
      UPDATE public.property_images i SET sort_order = NULL, is_primary = false
       WHERE i.property_id = v_id AND i.sort_order IS NOT NULL AND NOT EXISTS (SELECT 1 FROM page g WHERE g.url = i.url)
      RETURNING 1
    )
    SELECT (SELECT count(*) FROM placed), (SELECT count(*) FROM added), (SELECT count(*) FROM gone) INTO a, b, c;
    n_listings := n_listings + 1; n_placed := n_placed + a; n_new := n_new + b; n_left := n_left + c;
    n_odd := n_odd + coalesce(cardinality(v_odd), 0);
   EXCEPTION WHEN foreign_key_violation OR check_violation OR invalid_parameter_value THEN
    v_refused := v_refused || jsonb_build_object('property_id', l ->> 'property_id', 'why', SQLERRM);
   END;
  END LOOP;
  RETURN jsonb_build_object('listings', n_listings, 'photos_new', n_new, 'photos_placed', n_placed, 'photos_left_page', n_left, 'photos_without_size', n_odd, 'refused', v_refused);
END
$$;
COMMENT ON FUNCTION public.island_land_listing_photos(jsonb) IS
  'Writer: the photos of agency listings from their stored villa pages into property_images, in the page''s order. {} answers {"wanted": [{property_id, host, url}]}; {"listings": [{property_id, photos: [{url, label, width, height, cover}]}]} lands them; without cover marks the first photo is the cover. Inserts and updates only; a photo no longer among the first 60 of its page gets sort_order NULL. Addresses that no size rule of the agency covers are skipped and counted; a listing that cannot land is named under refused. service_role only.';
REVOKE ALL ON FUNCTION public.island_land_listing_photos(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_listing_photos(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.island_fold_villa_photos(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_before int; v_after int; v_changed int; v_removed int;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_villa_photos', true);
  DROP TABLE IF EXISTS pg_temp._held, pg_temp._single, pg_temp._said, pg_temp._shown;

  -- every photo that still stands on the page of a villa's current, surely matched listings, that its agency serves at phone
  -- size and that still loads
  CREATE TEMP TABLE _held ON COMMIT DROP AS
  SELECT lv.villa_id, v.canonical_name AS called, lv.property_id, p.listing_host AS host, i.url, i.category, s.wide, s.small, s.rank,
         regexp_replace(regexp_replace(i.url, '^.*/', ''), '\.\w+$', '') AS file,
         row_number() OVER (PARTITION BY lv.property_id ORDER BY i.is_primary DESC NULLS LAST, i.sort_order, i.id) AS stored_place,
         count(*) OVER (PARTITION BY lv.property_id) AS stored,
         count(*) FILTER (WHERE i.is_primary) OVER (PARTITION BY lv.property_id) AS covers
    FROM island.listing_villa lv
    JOIN island.villa v ON v.id = lv.villa_id AND v.superseded_by IS NULL
    JOIN public.properties p ON p.id = lv.property_id
    JOIN public.property_images i ON i.property_id = lv.property_id AND i.sort_order IS NOT NULL
    LEFT JOIN island.photo_address a ON a.address_md5 = md5(i.url)
   CROSS JOIN LATERAL (SELECT coalesce(i.width, a.width) AS w, coalesce(i.height, a.height) AS h) px
   CROSS JOIN LATERAL (
     SELECT replace(regexp_replace(i.url, z.address, z.wide), '{h}', coalesce(round(z.wide_px * px.h::numeric / px.w)::text, '{h}')) AS wide,
            replace(regexp_replace(i.url, z.address, z.small), '{h}', coalesce(round(z.small_px * px.h::numeric / px.w)::text, '{h}')) AS small, z.rank
       FROM island.photo_size z
      WHERE z.host = p.listing_host AND coalesce(px.w, 0) >= z.from_px AND i.url ~ z.address
      ORDER BY z.from_px DESC
      LIMIT 1
   ) s
   WHERE lv.superseded_by IS NULL AND lv.confidence = 'high' AND a.left_out_at IS NULL AND strpos(s.wide || s.small, '{h}') = 0;
  ANALYZE _held;

  -- a picture on three or more villas' pages is an advert or a logo; one stored twice under the same name counts once
  CREATE TEMP TABLE _single ON COMMIT DROP AS
  SELECT o.* FROM (
    SELECT h.*, row_number() OVER (PARTITION BY h.property_id, CASE WHEN length(t.stem) >= 8 THEN t.stem ELSE h.url END ORDER BY h.stored_place) AS twin
      FROM _held h
     CROSS JOIN LATERAL (SELECT lower(regexp_replace(h.file, '_[0-9a-f]{10}$', '')) AS stem) t
     WHERE h.url NOT IN (SELECT m.url FROM _held m GROUP BY m.url HAVING count(DISTINCT m.villa_id) > 2)
  ) o WHERE o.twin = 1;
  ANALYZE _single;

  -- the room label and the file name as plain words, without the villa's own name, and what they say
  CREATE TEMP TABLE _said ON COMMIT DROP AS
  SELECT s.villa_id, s.property_id, s.host, s.wide, s.small, s.rank, s.stored, s.stored_place, s.covers,
         (SELECT d.shows FROM island.photo_word d WHERE q.label ~ d.words ORDER BY d.step LIMIT 1) AS by_label,
         (SELECT d.shows FROM island.photo_word d WHERE q.file ~ d.words ORDER BY d.step LIMIT 1) AS by_file
    FROM _single s
   CROSS JOIN LATERAL (
     SELECT max(r.t) FILTER (WHERE r.k = 1) AS label, max(r.t) FILTER (WHERE r.k = 2) AS file
       FROM (SELECT x.k, replace(replace(replace(replace(w.words, own.words, ' '), ' sun bed', ' sunbed'), ' day bed', ' daybed'), ' pool table ', ' billiard ') AS t
               FROM (VALUES (1, s.category), (2, s.file)) x(k, said)
              CROSS JOIN LATERAL (SELECT ' ' || btrim(regexp_replace(translate(lower(regexp_replace(regexp_replace(x.said,
                  '(?=[a-z0-9]*[0-9])[a-z0-9]{24,}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{22,}|_[0-9a-f]{10}$', ' ', 'g'),
                  '([a-z])([A-Z])', '\1 \2', 'g')), 'àâäáãåéèêëíîïìóôöõòúûüùçñ', 'aaaaaaeeeeiiiiooooouuuucn'), '[^a-z]+', ' ', 'g')) || ' ' AS words) w
              CROSS JOIN LATERAL (SELECT CASE WHEN length(s.called) > 2 THEN ' ' || btrim(regexp_replace(translate(lower(s.called),
                  'àâäáãåéèêëíîïìóôöõòúûüùçñ', 'aaaaaaeeeeiiiiooooouuuucn'), '[^a-z]+', ' ', 'g')) || ' ' ELSE '~' END AS words) own) r
     OFFSET 0
   ) q;
  ANALYZE _said;

  CREATE TEMP TABLE _shown ON COMMIT DROP AS
  WITH placed AS (
    SELECT s.*, CASE WHEN 'bathroom' IN (s.by_label, s.by_file) THEN 'bathroom' ELSE coalesce(s.by_label, s.by_file) END AS shows,
           row_number() OVER (PARTITION BY s.villa_id, s.property_id ORDER BY s.stored_place) AS place
      FROM _said s
     WHERE s.by_label IS DISTINCT FROM 'no photo' AND s.by_file IS DISTINCT FROM 'no photo'
  ), ranked AS (
    -- the agency's one marked cover when its name says nothing, then what a name says is outside, a bathroom last
    SELECT l.*, CASE WHEN l.place = 1 AND l.covers = 1 AND l.shows IS NULL THEN 0 WHEN l.shows = 'outside' THEN 1 WHEN l.shows = 'bathroom' THEN 3 ELSE 2 END AS opens
      FROM placed l
  ), chosen AS (
    -- one listing per villa, so one credit covers the gallery. Ten photos are a full gallery; of the full ones, one that opens on
    -- a cover or outside goes before one that opens on a room, then the agency shown now, then the agency's rank.
    SELECT DISTINCT ON (c.villa_id) c.villa_id, c.property_id
      FROM (SELECT r.villa_id, r.property_id, count(*) AS n, min(r.opens) AS opens, min(r.rank) AS rank, max(r.stored) AS stored FROM ranked r GROUP BY 1, 2) c
      LEFT JOIN island.villa_photo was ON was.villa_id = c.villa_id AND was.property_id = c.property_id
     ORDER BY c.villa_id, least(c.n, 10) DESC, (c.opens <= 1) DESC, (was.villa_id IS NOT NULL) DESC, c.rank, c.stored DESC, c.property_id
  ), led AS (
    -- of equally good ones the photo it opens on now stays, so a page that shuffles its gallery changes nothing in the app
    SELECT r.*, row_number() OVER (PARTITION BY r.villa_id ORDER BY r.opens, (r.wide IS NOT DISTINCT FROM was.photos[1]) DESC, r.place) AS lead
      FROM ranked r JOIN chosen c ON c.villa_id = r.villa_id AND c.property_id = r.property_id
      LEFT JOIN island.villa_photo was ON was.villa_id = r.villa_id
  ), seated AS (
    SELECT l.*, row_number() OVER (PARTITION BY l.villa_id ORDER BY (l.lead = 1) DESC, l.place) AS seat FROM led l
  )
  SELECT s.villa_id, s.property_id, regexp_replace(h.domain, '^(www2?|fr|booking)\.', '') AS site,
         array_agg(s.wide ORDER BY s.seat) AS photos, max(s.small) FILTER (WHERE s.seat = 1) AS photo_thumb,
         max(s.shows) FILTER (WHERE s.seat = 1) AS first_shows
    FROM seated s
    JOIN island.host h ON h.code = s.host AND h.domain IS NOT NULL
   WHERE s.seat <= 12
   GROUP BY s.villa_id, s.property_id, h.domain;

  SELECT count(*) INTO v_before FROM island.villa_photo;
  SELECT count(*) INTO v_after FROM _shown;
  -- a half-loaded property_images must not empty the app
  IF v_after < v_before * 0.9 AND p ->> 'accept_fewer' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'island_fold_villa_photos: % villas have photos now, this run finds only %; nothing was changed', v_before, v_after;
  END IF;

  INSERT INTO island.villa_photo AS k (villa_id, property_id, site, photos, photo_thumb, first_shows)
  SELECT o.villa_id, o.property_id, o.site, o.photos, o.photo_thumb, o.first_shows FROM _shown o
  ON CONFLICT (villa_id) DO UPDATE SET property_id = EXCLUDED.property_id, site = EXCLUDED.site, photos = EXCLUDED.photos,
     photo_thumb = EXCLUDED.photo_thumb, first_shows = EXCLUDED.first_shows, changed_at = now()
   WHERE (k.property_id, k.site, k.photos, k.photo_thumb, k.first_shows)
         IS DISTINCT FROM (EXCLUDED.property_id, EXCLUDED.site, EXCLUDED.photos, EXCLUDED.photo_thumb, EXCLUDED.first_shows);
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  DELETE FROM island.villa_photo k WHERE NOT EXISTS (SELECT 1 FROM _shown o WHERE o.villa_id = k.villa_id);
  GET DIAGNOSTICS v_removed = ROW_COUNT;
  RETURN jsonb_build_object('villas', v_after, 'changed', v_changed, 'removed', v_removed, 'before', v_before);
END
$$;
COMMENT ON FUNCTION public.island_fold_villa_photos(jsonb) IS
  'Fold: island.villa_photo from property_images (photos with a place, listings linked with high confidence), photo_size, photo_word and photo_address; changed villas only. One listing per villa: ten photos are a full gallery; a full one that opens outside or on the agency''s own cover goes first, then the agency shown now, then photo_size.rank. Of equally good first photos the one shown now stays. Refuses to drop more than a tenth of the villas unless {"accept_fewer": true}. Daily by pg_cron island-fold-villa-photos. service_role only.';

-- What is left can reach zero: a listing that is off its agency's site has no calendar read this week, and one whose photos are all
-- left out (photo_address says why) is not counted.
UPDATE public.done_checks
   SET expectation = 'Every St Barth villa with a listing read this week on the page of an agency whose photos come in phone size shows one in the app.',
       count_sql = $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM island.villa_photo k WHERE k.villa_id = t.villa_id)) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT lv.villa_id FROM island.listing_villa lv
                JOIN island.villa v ON v.id = lv.villa_id AND v.superseded_by IS NULL
                JOIN public.properties p ON p.id = lv.property_id
               WHERE lv.superseded_by IS NULL AND lv.confidence = 'high'
                 AND EXISTS (SELECT 1 FROM island.photo_size z WHERE z.host = p.listing_host)
                 AND EXISTS (SELECT 1 FROM island.calendar_read c WHERE c.property_id = p.id AND c.fetched_at > now() - interval '7 days')
                 AND NOT (EXISTS (SELECT 1 FROM public.property_images i WHERE i.property_id = p.id AND i.sort_order IS NOT NULL)
                      AND NOT EXISTS (SELECT 1 FROM public.property_images i LEFT JOIN island.photo_address a ON a.address_md5 = md5(i.url)
                                       WHERE i.property_id = p.id AND i.sort_order IS NOT NULL AND a.left_out_at IS NULL))) t$q$,
       said_done_in = 'supabase/migrations/20261230114100_island_listing_photos_from_pages.sql'
 WHERE key = 'sbh-villas-show-a-photo';

COMMIT;
