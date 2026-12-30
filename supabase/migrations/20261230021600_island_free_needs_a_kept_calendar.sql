-- A villa is free only by a calendar somebody keeps.
--
-- On 30 December, New Year's week, the app counted 12 villas free tonight. Nine of them had not one booking on any calendar
-- for the next 60 nights. The two agencies' readers behind most such calendars run every day and have never returned a
-- booking (sbhrealty, 139 calendars; terredestbarth, 108), and Le Barth's blocks for some villas end in 2021.
-- island.host.calendar_quality already says it of a whole agency: "stale = calendar read but not maintained (empty or last
-- edited long ago)". The three views the apps read take the same rule for each calendar:
--
--   kept = read inside 60 hours, and marking something from today on
--
-- A night is free when no calendar marks it and a kept one covers it. Without a kept one it is unknown. Taken and closed do
-- not change: one calendar saying so is enough, as before. On that day free went from 12 to 3 tonight, 14 to 4 on New Year's
-- Eve and 135 to 126 on 9 January. closed_beyond_rate_sheet is left out because it says nothing about bookings
-- (island.calendar_kind). Columns, names and grants stay as they are.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_pin AS
WITH t AS (
  SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d
),
rd AS (
  SELECT lv.villa_id, c.property_id, c.fetched_at,
         c.fetched_at >= now() - interval '60 hours' AND EXISTS (
           SELECT FROM island.calendar_span k
            WHERE k.property_id = c.property_id AND k.fetched_at = c.fetched_at
              AND k.kind <> 'closed_beyond_rate_sheet' AND coalesce(k.end_exclusive, k.start_on + 1) > t.d) AS kept
    FROM island.listing_villa lv
    JOIN (SELECT DISTINCT ON (cr.property_id) cr.property_id, cr.fetched_at, cr.status, cr.horizon_start, cr.horizon_end
            FROM island.calendar_read cr ORDER BY cr.property_id, cr.fetched_at DESC) c ON c.property_id = lv.property_id
   CROSS JOIN t
   WHERE lv.superseded_by IS NULL
     AND c.status IN ('spans', 'open')
     AND (c.horizon_start IS NULL OR c.horizon_start <= t.d)
     AND (c.horizon_end IS NULL OR c.horizon_end > t.d)
),
st AS (
  SELECT rd.villa_id,
         max(rd.fetched_at) AS as_of,
         bool_or(rd.kept) AS kept,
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
       CASE WHEN st.as_of < now() - interval '60 hours' THEN 'unknown'
            WHEN st.taken THEN 'taken'
            WHEN st.closed THEN 'closed'
            WHEN st.kept THEN 'free'
            ELSE 'unknown' END AS tonight_state,
       NULL::numeric AS tonight_fill,
       st.as_of,
       NULL::uuid AS org_id
  FROM island.villa v
  LEFT JOIN st ON st.villa_id = v.id
 WHERE v.lat IS NOT NULL AND v.lon IS NOT NULL
UNION ALL
SELECT unit_id, kind, name, area, lat, lon, bedrooms, tonight_state, tonight_fill, as_of, org_id
  FROM (
    SELECT DISTINCT ON (r.folded) r.*
      FROM (
        SELECT 'org:' || s.org_id::text AS unit_id,
               'restaurant' AS kind,
               CASE WHEN s.name ~ ' - [A-ZÀ-Ý''-]{2,} [A-ZÀ-Ý][a-zà-ÿ''-]+$' THEN split_part(s.name, ' - ', 1) ELSE s.name END AS name,
               s.city AS area,
               o.latitude::float8 AS lat,
               o.longitude::float8 AS lon,
               NULL::int AS bedrooms,
               CASE vn.state WHEN 'taken' THEN 'full'
                             WHEN 'free' THEN 'open'
                             WHEN 'request_only' THEN 'request_only'
                             WHEN 'blocked' THEN 'closed'
                             ELSE 'unknown' END AS tonight_state,
               vn.fill AS tonight_fill,
               vn.observed_at AS as_of,
               s.org_id,
               regexp_replace(upper(s.name), '[^A-Z0-9]', '', 'g') AS folded,
               (vn.state IS NOT NULL) AS has_reading,
               (s.name ~ '''') AS has_apostrophe
          FROM concierge_supply_stbarth s
          JOIN organizations o ON o.id = s.org_id
          LEFT JOIN LATERAL (
            SELECT ob.state, ob.fill, ob.observed_at
              FROM island.unit u
              JOIN island.unit_observation ob ON ob.unit_id = u.id
              JOIN island.witness_rank w ON w.witness_class = ob.witness_class
             WHERE u.kind = 'table_shift' AND u.org_id = s.org_id
               AND lower(ob.span) = (now() AT TIME ZONE 'America/St_Barthelemy')::date
             ORDER BY w.rank DESC, ob.observed_at DESC
             LIMIT 1
          ) vn ON true
         WHERE s.concierge_category = 'dining_nightlife'
           AND s.name IS NOT NULL
           AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL
           AND coalesce(o.metadata->'geocode'->>'precision', 'address') NOT IN ('locality', 'city_fallback')
           ) r
     ORDER BY r.folded, r.has_reading DESC, r.has_apostrophe DESC, r.org_id
  ) venue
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
   AND p.withdrawn_at IS NULL
   AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL;

COMMENT ON VIEW public.v_island_pin IS
  'Island map pins for the concierge app: villas (island.villa, tonight state from newest spans/open calendar reads, '
  'unknown once the newest is 60 hours old, free only by a calendar that is kept), '
  'dining venues (concierge_supply_stbarth, address-grade points; tonight from island.unit_observation table readings) '
  'and tonight''s events (concierge_pulse at their organization''s point). No owner fields.';

CREATE OR REPLACE VIEW public.v_unit_nights AS
WITH t AS (
  SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d
),
n AS (
  SELECT v.id AS villa_id, v.villa_key, (t.d + g)::date AS night
    FROM island.villa v CROSS JOIN t CROSS JOIN generate_series(0, 59) g
),
rd AS MATERIALIZED (
  SELECT lv.villa_id, c.property_id, c.fetched_at, c.horizon_start, c.horizon_end,
         c.fetched_at >= now() - interval '60 hours' AND EXISTS (
           SELECT FROM island.calendar_span k
            WHERE k.property_id = c.property_id AND k.fetched_at = c.fetched_at
              AND k.kind <> 'closed_beyond_rate_sheet' AND coalesce(k.end_exclusive, k.start_on + 1) > t.d) AS kept
    FROM island.listing_villa lv
    JOIN (SELECT DISTINCT ON (cr.property_id) cr.property_id, cr.fetched_at, cr.status, cr.horizon_start, cr.horizon_end
            FROM island.calendar_read cr
           ORDER BY cr.property_id, cr.fetched_at DESC) c ON c.property_id = lv.property_id
   CROSS JOIN t
   WHERE lv.superseded_by IS NULL AND c.status IN ('spans', 'open')
)
SELECT n.villa_key AS unit_id,
       n.night,
       CASE WHEN max(rd.fetched_at) < now() - interval '60 hours' THEN 'unknown'
            WHEN bool_or(s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')) THEN 'taken'
            WHEN bool_or(s.kind IN ('seasonal_closure','blocked','closed_not_on_sale')) THEN 'closed'
            WHEN bool_or(rd.kept) THEN 'free'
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
  'from the newest spans/open calendar read of each current listing; unknown once the newest is 60 hours old. '
  'Free takes a calendar that is kept: one that marks something from today on.';

COMMIT;
