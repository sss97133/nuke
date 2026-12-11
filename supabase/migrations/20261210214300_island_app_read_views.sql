-- Island app read views: what the L'Officiel concierge iOS app reads for its map,
-- villa pages and request control. Anon-readable, read-only, over the island
-- schema (landed 2026-12-09) and the existing concierge supply.
--
--   v_island_pin     one row per bookable thing with a point: villas (island.villa)
--                    with tonight's state from each listing's newest calendar read,
--                    dining venues (concierge_supply_stbarth, address-grade points), and
--                    tonight's events (concierge_pulse rows still running that start before island midnight,
--                    placed at their organization's point).
--   v_unit_nights    per villa, the next 60 nights: taken | closed | free | unknown.
--   v_unit_rates     per villa, every agency's published rate periods still running.
--   v_unit_listing   per villa: name, area, bedrooms, sleeps, agency lead image and
--                    its source host, and which agencies list it.
--
-- Villa points are rounded to 0.001 degree (about 110 m): enough to place the pin on its
-- hillside, not a door. Dining venues are businesses (organizations' points are public).
-- Never exposed: island.villa.owner_company / owner_siren, any Airbnb image, host or
-- guest name, and private_booking_testimony (not read here).
--
-- Tonight is the island's date (America/St_Barthelemy, UTC-4). A listing's read
-- counts when its status is 'spans' or 'open' (stale, unmaintained and
-- all-blocked calendars say nothing about bookings). A night is taken when any
-- counted read blocks it with a booking class (booked, unavailable, blackout,
-- contract, locked, reserved, busy, option); closed when only closure classes
-- block it (seasonal_closure, blocked, closed_not_on_sale); free when a counted
-- read covers it with no block; unknown when no counted read covers it.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_pin AS
WITH t AS (
  SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d
),
rd AS (
  SELECT lv.villa_id, c.property_id, c.fetched_at
    FROM island.listing_villa lv
    JOIN island.v_calendar_latest c ON c.property_id = lv.property_id
   CROSS JOIN t
   WHERE lv.superseded_by IS NULL
     AND c.status IN ('spans', 'open')
     AND (c.horizon_start IS NULL OR c.horizon_start <= t.d)
     AND (c.horizon_end IS NULL OR c.horizon_end > t.d)
),
st AS (
  SELECT rd.villa_id,
         max(rd.fetched_at) AS as_of,
         bool_or(s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')) AS taken,
         bool_or(s.kind IN ('seasonal_closure','blocked','closed_not_on_sale')) AS closed
    FROM rd
   CROSS JOIN t
    LEFT JOIN island.calendar_span s
      ON s.property_id = rd.property_id AND s.fetched_at = rd.fetched_at
     AND s.start_on <= t.d AND coalesce(s.end_exclusive, s.start_on + 1) > t.d
   GROUP BY rd.villa_id
)
SELECT v.villa_key AS unit_id,
       'villa'::text AS kind,
       v.canonical_name AS name,
       initcap(replace(v.area, '-', ' ')) AS area,
       round(v.lat, 3)::float8 AS lat,
       round(v.lon, 3)::float8 AS lon,
       v.bedrooms::int AS bedrooms,
       CASE WHEN st.taken THEN 'taken'
            WHEN st.closed THEN 'closed'
            WHEN st.villa_id IS NOT NULL THEN 'free'
            ELSE 'unknown' END AS tonight_state,
       NULL::numeric AS tonight_fill,
       st.as_of,
       NULL::uuid AS org_id
  FROM island.villa v
  LEFT JOIN st ON st.villa_id = v.id
 WHERE v.lat IS NOT NULL AND v.lon IS NOT NULL
UNION ALL
SELECT 'org:' || s.org_id::text,
       'restaurant',
       s.name,
       s.city,
       o.latitude::float8,
       o.longitude::float8,
       NULL::int,
       'unknown',
       NULL::numeric,
       NULL::timestamptz,
       s.org_id
  FROM concierge_supply_stbarth s
  JOIN organizations o ON o.id = s.org_id
 WHERE s.concierge_category = 'dining_nightlife'
   AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL
   AND coalesce(o.metadata->'geocode'->>'precision', 'address') NOT IN ('locality', 'city_fallback')
UNION ALL
SELECT 'pulse:' || p.id::text,
       'event',
       p.headline,
       o.city,
       o.latitude::float8,
       o.longitude::float8,
       NULL::int,
       'live',
       NULL::numeric,
       p.created_at,
       p.org_id
  FROM concierge_pulse p
  JOIN organizations o ON o.id = p.org_id
 WHERE p.ends_at > now()
   AND p.starts_at < ((now() AT TIME ZONE 'America/St_Barthelemy')::date + 1)::timestamp AT TIME ZONE 'America/St_Barthelemy'
   AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL;

COMMENT ON VIEW public.v_island_pin IS
  'Island map pins for the concierge app: villas (island.villa, tonight state from newest spans/open calendar reads) '
  'and dining venues (concierge_supply_stbarth, address-grade points). No owner fields.';

CREATE OR REPLACE VIEW public.v_unit_nights AS
WITH t AS (
  SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d
),
n AS (
  SELECT v.id AS villa_id, v.villa_key, (t.d + g)::date AS night
    FROM island.villa v CROSS JOIN t CROSS JOIN generate_series(0, 59) g
),
rd AS (
  SELECT lv.villa_id, c.property_id, c.fetched_at, c.horizon_start, c.horizon_end
    FROM island.listing_villa lv
    JOIN island.v_calendar_latest c ON c.property_id = lv.property_id
   WHERE lv.superseded_by IS NULL AND c.status IN ('spans', 'open')
)
SELECT n.villa_key AS unit_id,
       n.night,
       CASE WHEN bool_or(s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')) THEN 'taken'
            WHEN bool_or(s.kind IN ('seasonal_closure','blocked','closed_not_on_sale')) THEN 'closed'
            WHEN count(rd.property_id) > 0 THEN 'free'
            ELSE 'unknown' END AS state,
       count(DISTINCT rd.property_id)::int AS calendars,
       max(rd.fetched_at) AS as_of
  FROM n
  LEFT JOIN rd ON rd.villa_id = n.villa_id
   AND (rd.horizon_start IS NULL OR rd.horizon_start <= n.night)
   AND (rd.horizon_end IS NULL OR rd.horizon_end > n.night)
  LEFT JOIN island.calendar_span s
    ON s.property_id = rd.property_id AND s.fetched_at = rd.fetched_at
   AND s.start_on <= n.night AND coalesce(s.end_exclusive, s.start_on + 1) > n.night
 GROUP BY n.villa_key, n.night;

COMMENT ON VIEW public.v_unit_nights IS
  'Per villa (unit_id = island.villa.villa_key), the next 60 island nights: taken | closed | free | unknown, '
  'from the newest spans/open calendar read of each current listing.';

CREATE OR REPLACE VIEW public.v_unit_rates AS
SELECT v.villa_key AS unit_id,
       coalesce(h.name, rp.source) AS agency,
       rp.amount AS rate,
       rp.currency,
       coalesce(rp.per, 'week') AS rate_unit,
       round(CASE WHEN coalesce(rp.per, 'week') = 'week' THEN rp.amount / 7 ELSE rp.amount END, 0) AS rate_per_night,
       rp.label AS season_label,
       rp.start_on AS season_start,
       rp.end_on AS season_end,
       rp.bedrooms::int AS bedrooms,
       rp.min_nights::int AS min_nights,
       p.source_url,
       rp.fetched_at AS observed_at
  FROM island.villa v
  JOIN island.listing_villa lv ON lv.villa_id = v.id AND lv.superseded_by IS NULL
  JOIN island.rate_period rp ON rp.property_id = lv.property_id
  LEFT JOIN properties p ON p.id = lv.property_id
  LEFT JOIN island.host h ON h.code = rp.source
 WHERE rp.amount IS NOT NULL AND rp.amount > 0
   AND (rp.end_on IS NULL OR rp.end_on >= (now() AT TIME ZONE 'America/St_Barthelemy')::date)
   AND rp.fetched_at = (SELECT max(r2.fetched_at) FROM island.rate_period r2
                         WHERE r2.property_id = rp.property_id AND r2.source = rp.source);

COMMENT ON VIEW public.v_unit_rates IS
  'Per villa, the published rate periods still running from the newest read of each listing and source.';

CREATE OR REPLACE VIEW public.v_unit_listing AS
SELECT v.villa_key AS unit_id,
       v.canonical_name AS name,
       initcap(replace(v.area, '-', ' ')) AS area,
       v.bedrooms::int AS bedrooms,
       vv.sleeps AS guests,
       CASE WHEN vv.lead_image !~* '(airbnb|muscache)' THEN vv.lead_image END AS lead_image,
       CASE WHEN vv.lead_image !~* '(airbnb|muscache)'
            THEN regexp_replace(substring(vv.lead_image FROM '//([^/]+)/'), '^(www|cms|backend|media)\.', '') END AS lead_image_source,
       (SELECT array_agg(DISTINCT coalesce(h.name, p.listing_host))
          FROM island.listing_villa lv
          JOIN properties p ON p.id = lv.property_id
          LEFT JOIN island.host h ON h.code = p.listing_host
         WHERE lv.villa_id = v.id AND lv.superseded_by IS NULL) AS listed_by,
       NULL::uuid AS org_id
  FROM island.villa v
  LEFT JOIN LATERAL (
    SELECT x.lead_image, x.sleeps FROM v_villa x WHERE x.villa_key = v.legacy_property_id::text
  ) vv ON true;

COMMENT ON VIEW public.v_unit_listing IS
  'Per villa: name, area, bedrooms, sleeps, the agency lead image and its host (never Airbnb), listing agencies. No owner fields.';

REVOKE ALL ON public.v_island_pin, public.v_unit_nights, public.v_unit_rates, public.v_unit_listing FROM anon, authenticated;
GRANT SELECT ON public.v_island_pin, public.v_unit_nights, public.v_unit_rates, public.v_unit_listing TO anon, authenticated;
