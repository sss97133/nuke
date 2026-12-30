-- A guest's phone got no photo and no guest count for any of the 600 villas; the database holds 28,187 photos of 592 of them.
--
-- v_unit_listing runs as its owner, but it took lead_image and guests from v_villa, which is security_invoker. Postgres
-- checks such a view as the person asking, wherever it is read from, and row security on properties gives anon none of
-- those rows. So both columns were NULL for every signed-out reader and filled in for whoever checked them as postgres.
--
-- Now both come from the villa's current listings, read here as the owner, like listed_by beside them:
--   photos              up to 12, from the one listing with the most of them, in its own order, so one credit covers all
--   lead_image          the first of them
--   photo_thumb         the same picture for a list row
--   lead_image_source   the site they are on
--   guests              the most any agency's page says it sleeps, never Airbnb's
--
-- Each address asks the agency's own server for a phone-sized copy: Eden Rock's originals average 9 MB, its 1200 px
-- copies 184 kB; Le Barth's large_ copies 109 kB (14 of each, 2026-12-30; 120 of 120 small ones loaded). Le Barth has
-- a large_ copy only of pictures wider than 1000 px. Sibarth serves only its 5 MB originals and WIMCO refuses the
-- request, so their pictures are left out rather than shown broken.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_unit_listing AS
SELECT v.villa_key AS unit_id,
       v.canonical_name AS name,
       initcap(replace(v.area, '-', ' ')) AS area,
       v.bedrooms::int AS bedrooms,
       ag.guests,
       pic.photos[1] AS lead_image,
       regexp_replace(substring(pic.photos[1] FROM '//([^/]+)/'), '^(www|cms|backend|media)\.', '') AS lead_image_source,
       ag.listed_by,
       NULL::uuid AS org_id,
       ag.listed_by_org_ids,
       ag.listed_by_hosts,
       pic.photos,
       pic.photo_thumb
  FROM island.villa v
  LEFT JOIN LATERAL (
    SELECT array_agg(DISTINCT coalesce(h.name, p.listing_host)) AS listed_by,
           array_agg(DISTINCT h.organization_id) FILTER (WHERE h.organization_id IS NOT NULL) AS listed_by_org_ids,
           array_agg(DISTINCT p.listing_host) AS listed_by_hosts,
           max((SELECT max(s.said::int) FROM (VALUES (p.specs ->> 'capacity'), (p.specs ->> 'sleeps'), (p.specs ->> 'max_guests')) s(said)
                 WHERE s.said ~ '^[1-9][0-9]?$')) FILTER (WHERE p.listing_host <> 'airbnb') AS guests
      FROM island.listing_villa lv
      JOIN public.properties p ON p.id = lv.property_id
      LEFT JOIN island.host h ON h.code = p.listing_host
     WHERE lv.villa_id = v.id AND lv.superseded_by IS NULL
  ) ag ON true
  LEFT JOIN LATERAL (
    SELECT array_agg(y.wide ORDER BY y.place) FILTER (WHERE y.place <= 12) AS photos,
           min(y.small) FILTER (WHERE y.place = 1) AS photo_thumb
      FROM (
        SELECT lv.property_id, s.wide, s.small,
               row_number() OVER (PARTITION BY lv.property_id ORDER BY i.is_primary DESC NULLS LAST, i.sort_order, i.id) AS place
          FROM island.listing_villa lv
          JOIN public.property_images i ON i.property_id = lv.property_id
         CROSS JOIN LATERAL (
           SELECT i.url || '?width=1200&quality=75' AS wide, i.url || '?width=400&quality=70' AS small
            WHERE i.url LIKE 'https://www.edenrockvillarental.com/media/%'
           UNION ALL
           SELECT regexp_replace(i.url, '/([^/]+)$', '/large_\1'), regexp_replace(i.url, '/([^/]+)$', '/small_\1')
            WHERE i.url LIKE 'https://backend.lebarthvillas.com/uploads/%' AND i.width > 1000
         ) s
         WHERE lv.villa_id = v.id AND lv.superseded_by IS NULL
      ) y
     GROUP BY y.property_id
     ORDER BY count(*) DESC, y.property_id
     LIMIT 1
  ) pic ON true
 WHERE v.superseded_by IS NULL;

COMMENT ON VIEW public.v_unit_listing IS
  'Per villa: name, area, bedrooms, how many it sleeps, up to 12 phone-sized agency photos (photos), the first of them '
  '(lead_image, and photo_thumb for a list) and the site they are on (never Airbnb), and the listing agencies as names '
  '(listed_by), organization ids (listed_by_org_ids) and host codes (listed_by_hosts). Current villas only '
  '(superseded_by IS NULL). No owner fields. Reads its tables as the view''s owner: a security_invoker view in here '
  'would come back empty for guests.';
