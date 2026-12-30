-- Which villas are free on any of the next 60 nights, in one read: a row per villa on the map, a letter per night.
--
-- v_unit_nights holds the same answer as a row per villa and night. Asking it "which villas are free on this night, and
-- until when" took 7 s on 2026-12-30, and a count per night 7 s more, because it joins every calendar again for every
-- night. This reads each current calendar once and folds it into ranges: 0.1 s for all 528 villas. On that day both gave
-- the same letter for all 31,680 villa-nights, before and after the rule about kept calendars.
--
-- nights is read like v_island_vessel.year_marks, a letter per day, so one drawing serves a yacht's year and a villa's
-- next nights. The rules are the ones v_unit_nights has from 20261230021600:
--   t  a calendar says it is taken; one is enough, however many agencies list the villa
--   c  closed for the season or not on sale
--   f  free: no calendar marks it, and one that is kept covers it (it marks something from today on)
--   u  no calendar read inside 60 hours covers the night, or none that is kept
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE VIEW public.v_island_villa_nights WITH (security_invoker = true) AS
WITH t AS (
  SELECT x.d AS first_night, daterange(x.d, x.d + 60) AS span
    FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date AS d) x
), rd AS MATERIALIZED (  -- the newest reading of each current listing, cut to the 60 nights
  SELECT lv.villa_id, c.property_id, c.fetched_at, daterange(c.horizon_start, c.horizon_end) * t.span AS covers,
         EXISTS (SELECT FROM island.calendar_span k
                  WHERE k.property_id = c.property_id AND k.fetched_at = c.fetched_at
                    AND k.kind <> 'closed_beyond_rate_sheet' AND coalesce(k.end_exclusive, k.start_on + 1) > t.first_night) AS kept
    FROM island.listing_villa lv
    JOIN (SELECT DISTINCT ON (cr.property_id) cr.property_id, cr.fetched_at, cr.status, cr.horizon_start, cr.horizon_end
            FROM island.calendar_read cr ORDER BY cr.property_id, cr.fetched_at DESC) c ON c.property_id = lv.property_id
   CROSS JOIN t
   WHERE lv.superseded_by IS NULL AND c.status IN ('spans', 'open')
), cover AS (
  SELECT rd.villa_id, max(rd.fetched_at) AS read_at,
         range_agg(rd.covers) FILTER (WHERE rd.fetched_at >= now() - interval '60 hours') AS seen,
         range_agg(rd.covers) FILTER (WHERE rd.fetched_at >= now() - interval '60 hours' AND rd.kept) AS vouched
    FROM rd WHERE NOT isempty(rd.covers) GROUP BY rd.villa_id
), held AS (
  SELECT rd.villa_id,
         range_agg(daterange(s.start_on, coalesce(s.end_exclusive, s.start_on + 1)) * rd.covers)
           FILTER (WHERE s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')) AS taken,
         range_agg(daterange(s.start_on, coalesce(s.end_exclusive, s.start_on + 1)) * rd.covers)
           FILTER (WHERE s.kind IN ('seasonal_closure','blocked','closed_not_on_sale')) AS closed
    FROM rd
    JOIN island.calendar_span s ON s.property_id = rd.property_id AND s.fetched_at = rd.fetched_at
   CROSS JOIN t
   WHERE s.start_on < upper(t.span) AND coalesce(s.end_exclusive, s.start_on + 1) > lower(t.span)
   GROUP BY rd.villa_id
)
SELECT v.villa_key AS unit_id,
       (SELECT string_agg(CASE WHEN NOT coalesce(c.seen @> n.night, false) THEN 'u'
                               WHEN h.taken @> n.night THEN 't'
                               WHEN h.closed @> n.night THEN 'c'
                               WHEN c.vouched @> n.night THEN 'f'
                               ELSE 'u' END, '' ORDER BY n.night)
          FROM (SELECT t.first_night + g AS night FROM generate_series(0, 59) g) n) AS nights,
       t.first_night AS nights_from,
       c.read_at
  FROM island.villa v
 CROSS JOIN t
  LEFT JOIN cover c ON c.villa_id = v.id
  LEFT JOIN held h ON h.villa_id = v.id
 WHERE v.lat IS NOT NULL AND v.lon IS NOT NULL;

COMMENT ON VIEW public.v_island_villa_nights IS
  'Concierge app: per villa on the map (unit_id as in v_island_pin), a letter for each of the next 60 island nights from '
  'nights_from: f free, t taken, c closed, u unknown. Same rules and answers as v_unit_nights, in one pass. '
  'read_at = when its newest calendar was read.';

REVOKE ALL ON public.v_island_villa_nights FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_villa_nights TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_villa_nights RESET (security_invoker);

COMMIT;
