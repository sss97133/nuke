-- St Barth island: Airbnb calendars corroborate, they do not vote, where an agency calendar covers the villa.
-- Measured 2026-12-09 after landing 1,961 Airbnb listings: villa-week conflicts rose 209 -> 239 (week 12-19);
-- 42 of the 239 had Airbnb as the only source on one side. Airbnb "unavailable" covers bookings and host blocks,
-- and a matched listing may rent part of the villa (name+400m tier). Airbnb calendars posted by an agency account
-- agree with that agency's own calendar on a median 99.4% of days, so they add a repeat read, not a second source.
-- Rule: an Airbnb read counts toward v_villa_week only for a villa-week no other live host has read.
-- Columns are unchanged (CREATE OR REPLACE keeps grants and comments).
BEGIN;
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW island.v_villa_week AS
 WITH weeks AS (
         SELECT (w_1.w)::date AS week_start
           FROM generate_series(('2026-12-19'::date)::timestamp with time zone, ('2027-04-17'::date)::timestamp with time zone, '7 days'::interval) w_1(w)
        ), src0 AS (
         SELECT lw.villa_id,
            lw.upstream_host,
            lw.week_start,
                CASE
                    WHEN bool_or((lw.state = 'booked'::text)) THEN 'booked'::text
                    WHEN bool_or((lw.state = 'open'::text)) THEN 'open'::text
                    ELSE 'unknown'::text
                END AS state
           FROM island.v_listing_week lw
          WHERE ((lw.villa_id IS NOT NULL) AND lw.identity_counts AND (lw.upstream_calendar_quality = 'live'::text))
          GROUP BY lw.villa_id, lw.upstream_host, lw.week_start
        ), src AS (
         SELECT s.villa_id, s.upstream_host, s.week_start, s.state
           FROM src0 s
          WHERE s.upstream_host <> 'airbnb'::text
             OR NOT EXISTS (SELECT 1 FROM src0 o
                             WHERE o.villa_id = s.villa_id AND o.week_start = s.week_start
                               AND o.upstream_host <> 'airbnb'::text AND o.state <> 'unknown'::text)
        ), agg AS (
         SELECT src.villa_id,
            src.week_start,
            count(*) FILTER (WHERE (src.state = 'open'::text)) AS n_open,
            count(*) FILTER (WHERE (src.state = 'booked'::text)) AS n_booked,
            count(*) FILTER (WHERE (src.state = 'unknown'::text)) AS n_unknown,
            array_agg(src.upstream_host ORDER BY src.upstream_host) FILTER (WHERE (src.state = 'open'::text)) AS sources_open,
            array_agg(src.upstream_host ORDER BY src.upstream_host) FILTER (WHERE (src.state = 'booked'::text)) AS sources_booked
           FROM src
          GROUP BY src.villa_id, src.week_start
        )
 SELECT v.id AS villa_id,
    v.villa_key,
    v.canonical_name,
    v.area,
    v.bedrooms,
    w.week_start,
        CASE
            WHEN ((a.n_booked > 0) AND (a.n_open > 0)) THEN 'conflict'::text
            WHEN (a.n_booked > 0) THEN 'booked'::text
            WHEN (a.n_open >= 2) THEN 'open_confirmed'::text
            WHEN (a.n_open = 1) THEN 'open_one_source'::text
            ELSE 'unknown'::text
        END AS status,
    COALESCE(a.n_open, (0)::bigint) AS n_sources_open,
    COALESCE(a.n_booked, (0)::bigint) AS n_sources_booked,
    COALESCE(a.n_unknown, (0)::bigint) AS n_sources_unknown,
    COALESCE(a.sources_open, '{}'::text[]) AS sources_open,
    COALESCE(a.sources_booked, '{}'::text[]) AS sources_booked
   FROM ((island.villa v
     CROSS JOIN weeks w)
     LEFT JOIN agg a ON (((a.villa_id = v.id) AND (a.week_start = w.week_start))));

COMMIT;
