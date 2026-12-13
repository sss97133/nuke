-- v_island_pin: restaurant pins take tonight's state and fill from the venue's newest table reading
-- (island.unit kind table_shift, island.unit_observation, highest witness rank, then newest), the
-- same current reading v_venue_night shows. taken -> full, free -> open, request_only, blocked ->
-- closed; no reading for tonight stays unknown. Columns unchanged; villa and event rows unchanged.
--
-- v_island_pin and v_unit_nights read each listing's newest calendar read inline from
-- island.calendar_read instead of through island.v_calendar_latest: that view is security_invoker,
-- so through it these owner-run views asked anon for island.calendar_read and answered 42501.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_island_pin AS
WITH t AS (
  SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d
),
rd AS (
  SELECT lv.villa_id, c.property_id, c.fetched_at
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
       CASE vn.state WHEN 'taken' THEN 'full'
                     WHEN 'free' THEN 'open'
                     WHEN 'request_only' THEN 'request_only'
                     WHEN 'blocked' THEN 'closed'
                     ELSE 'unknown' END,
       vn.fill,
       vn.observed_at,
       s.org_id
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
  'Island map pins for the concierge app: villas (island.villa, tonight state from newest spans/open calendar reads), '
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
rd AS (
  SELECT lv.villa_id, c.property_id, c.fetched_at, c.horizon_start, c.horizon_end
    FROM island.listing_villa lv
    JOIN (SELECT DISTINCT ON (cr.property_id) cr.property_id, cr.fetched_at, cr.status, cr.horizon_start, cr.horizon_end
            FROM island.calendar_read cr ORDER BY cr.property_id, cr.fetched_at DESC) c ON c.property_id = lv.property_id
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
