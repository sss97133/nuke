-- Withdrawn pulses leave the app's readers.
--
-- concierge_pulse.withdrawn_at (#4732) marks a pulse its source stopped publishing; the row stays,
-- dated. Both app readers of the pulse now skip withdrawn rows: v_island_pin's events branch and
-- v_island_tonight. v_island_pin is otherwise unchanged from 20261210235300 (its live definition);
-- re-creating it here, after 20261210233000, also makes a filename-order replay end on this
-- definition.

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
  'Island map pins for the concierge app: villas (island.villa, tonight state from newest spans/open calendar reads), '
  'dining venues (concierge_supply_stbarth, address-grade points; tonight from island.unit_observation table readings) '
  'and tonight''s events (concierge_pulse at their organization''s point). No owner fields.';

CREATE OR REPLACE VIEW public.v_island_tonight AS
SELECT p.id,
       p.org_id,
       p.headline,
       p.note,
       o.name AS venue,
       o.city AS area,
       p.starts_at,
       p.ends_at,
       p.source,
       p.fits
  FROM public.concierge_pulse p
  LEFT JOIN public.organizations o ON o.id = p.org_id
 WHERE p.ends_at > now()
   AND p.withdrawn_at IS NULL
   AND p.starts_at < (((now() AT TIME ZONE 'America/St_Barthelemy')::date + 1)::timestamp + interval '6 hours')
                     AT TIME ZONE 'America/St_Barthelemy';
