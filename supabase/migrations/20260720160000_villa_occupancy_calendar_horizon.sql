-- VILLA AVAILABILITY organ, part 4 — THE CALENDAR HORIZON.
--
-- DEFECT REPAIRED (found by adversarial verification, not by review):
--   villa_occupancy() treated calendar_status as a property of the VILLA ("has this villa
--   ever been crawled?") when it is really a property of the (VILLA, WINDOW) PAIR
--   ("did the crawled calendar actually speak about these dates?").
--
--   Measured consequence before this fix:
--     SELECT * FROM villa_occupancy(daterange('2028-01-01','2028-01-08'))
--       -> 318 villas 'covered', 313 of them reporting nights_blocked = 0.
--   No agency publishes a meaningful 2028 calendar. Le Barth's furthest testimony of any
--   kind ends 2027-11-14. So those 313 zeroes were not "we looked and the villa is free" —
--   they were "we never looked", rendered as availability. That is precisely the
--   UNKNOWN-as-ZERO failure this platform exists to prevent, and it is worse than a missing
--   number because it reads as a confident offer on a booking surface.
--
-- THE RULE: absence of a block is evidence of availability ONLY inside the span the source
--   demonstrably published. Outside it, absence is silence.
--
-- HOW THE HORIZON IS DERIVED (evidence, not an invented constant): for each source, take
--   each VILLA's own furthest block, rank them, and use the THIRD furthest. The horizon is
--   the furthest date at least three independent villas testify to.
--
--   Why corroboration rather than the plain corpus max: the plain max lets one row vouch for
--   a whole agency. Measured — Eden Rock's furthest witnesses are 2035-09-30, then
--   2029-10-22, then 2029-09-30. The top witness sits SIX YEARS beyond the second: it is a
--   lone data point, and using it made 132 villas report "0% blocked" for 2030. Le Barth's
--   top three are 2027-11-14 / 11-07 / 10-31 — tightly clustered, so its max is genuine
--   reach and survives the rule almost untouched. The rule therefore removes the artifact
--   without shortening real coverage.
--
--   Three is inside a stable band, not a taste: k=2 gives 2029-10-22 / 2027-11-07 and k=3
--   gives 2029-09-30 / 2027-10-31 — days-to-weeks apart. Only at k>=5 does Eden Rock move
--   materially (7 months). Three is the conventional corroboration bar and sits in the flat
--   part of the curve.
--
--   REJECTED ALTERNATIVE: cutting the horizon where booking DENSITY falls off (measured: a
--   5%-25% villa-participation threshold lands everywhere in 2027-03..2027-09). That rule is
--   wrong in principle — it confuses "few villas are booked then" with "the calendar does not
--   speak about then". Sparse far-out months are exactly where a truthful 0% is most useful.
--
--   Spans are computed live from the corpus, so they widen by themselves as new crawls land.
--   Nothing to maintain, and no hardcoded date that can rot.
--
-- WHY THE INTERSECTION AND NOT THE UNION: occupancy asks "is this villa blocked ANYWHERE?".
--   A villa listed on both Le Barth and Eden Rock is fully attested for a window only where
--   BOTH calendars speak. In 2029 Eden Rock still speaks but Le Barth does not, so a Le Barth
--   booking could exist and be invisible. Intersecting the spans of the villa's own
--   ok-crawled sources is the only way a zero means zero.
--
-- All kinds count toward the span (including 'pending' and 'released'): any published entry
-- proves the calendar reached that date, regardless of what it said about it.

-- CASCADE: v_villa_festive_2026 selects from this function and is recreated below with the
-- two new horizon columns.
DROP FUNCTION IF EXISTS villa_occupancy(daterange, boolean) CASCADE;

CREATE FUNCTION villa_occupancy(p_window daterange, p_include_pending boolean DEFAULT false)
RETURNS TABLE(
  villa_key              text,
  display_name           text,
  calendar_status        text,
  nights_in_window       integer,
  nights_blocked         integer,
  occupancy_pct          numeric,
  block_count            integer,
  calendar_sources       text[],
  horizon_start          date,
  horizon_end            date
)
LANGUAGE sql
STABLE
AS $$
  WITH win AS (SELECT (upper(p_window) - lower(p_window))::int AS n),
  -- Each villa's own furthest testimony, per source.
  vmax AS (
    SELECT source, entity_id, min(lower(blocked)) AS v_lo, max(upper(blocked)) AS v_hi
    FROM villa_availability_observations
    WHERE NOT is_superseded AND blocked IS NOT NULL
    GROUP BY source, entity_id
  ),
  ranked AS (
    SELECT source, v_lo, v_hi,
           row_number() OVER (PARTITION BY source ORDER BY v_hi DESC) AS r_hi,
           row_number() OVER (PARTITION BY source ORDER BY v_lo ASC)  AS r_lo
    FROM vmax
  ),
  -- Corroborated reach: the 3rd-furthest witness in each direction. FILTER + min/max
  -- degrades correctly for a source with fewer than 3 villas (it just uses what exists).
  src_span AS (
    SELECT source,
           max(v_lo) FILTER (WHERE r_lo <= 3) AS span_start,
           min(v_hi) FILTER (WHERE r_hi <= 3) AS span_end
    FROM ranked GROUP BY source
  ),
  -- Per villa: the span over which ALL of its ok-crawled sources speak.
  villa_span AS (
    SELECT cov.villa_key,
           max(s.span_start) AS horizon_start,
           min(s.span_end)   AS horizon_end
    FROM v_villa_calendar_coverage cov
    CROSS JOIN LATERAL unnest(cov.calendar_sources) AS cs(source)
    JOIN src_span s ON s.source = cs.source
    WHERE cov.calendar_status = 'covered'
    GROUP BY cov.villa_key
  ),
  blocks AS (
    SELECT l.villa_key, range_agg(a.blocked * p_window) AS mr, count(*)::int AS block_count
    FROM villa_availability_observations a
    JOIN v_villa_listing l ON l.property_id = a.entity_id
    WHERE NOT a.is_superseded AND a.blocked IS NOT NULL AND a.blocked && p_window
      AND (a.kind = 'unavailable' OR (p_include_pending AND a.kind = 'pending'))
    GROUP BY l.villa_key
  ),
  nights AS (
    SELECT b.villa_key, b.block_count,
           (SELECT COALESCE(sum((upper(r) - lower(r))::int), 0) FROM unnest(b.mr) r) AS nights_blocked
    FROM blocks b
  ),
  status AS (
    SELECT cov.villa_key, cov.display_name, cov.calendar_sources,
           vs.horizon_start, vs.horizon_end,
           CASE
             WHEN cov.calendar_status <> 'covered' OR vs.villa_key IS NULL THEN 'unknown'
             -- window sits wholly inside what the calendars actually published
             WHEN lower(p_window) >= vs.horizon_start AND upper(p_window) <= vs.horizon_end
               THEN 'covered'
             -- window and testimony do not touch at all
             WHEN upper(p_window) <= vs.horizon_start OR lower(p_window) >= vs.horizon_end
               THEN 'beyond_horizon'
             ELSE 'partial_horizon'
           END AS calendar_status
    FROM v_villa_calendar_coverage cov
    LEFT JOIN villa_span vs ON vs.villa_key = cov.villa_key
  )
  SELECT st.villa_key, st.display_name, st.calendar_status, win.n,
         CASE WHEN st.calendar_status = 'covered' THEN COALESCE(n.nights_blocked, 0) END,
         CASE WHEN st.calendar_status = 'covered'
              THEN round(100.0 * COALESCE(n.nights_blocked, 0) / NULLIF(win.n, 0), 1) END,
         CASE WHEN st.calendar_status = 'covered' THEN COALESCE(n.block_count, 0) END,
         st.calendar_sources, st.horizon_start, st.horizon_end
  FROM status st
  CROSS JOIN win
  LEFT JOIN nights n ON n.villa_key = st.villa_key;
$$;

-- Recreated for the two new columns; `taken` stays NULL wherever nights_blocked is NULL,
-- so an unknown or beyond-horizon villa is never rendered as "not taken".
CREATE VIEW v_villa_festive_2026 AS
SELECT villa_key, display_name, calendar_status, nights_in_window, nights_blocked,
       occupancy_pct, block_count, calendar_sources, horizon_start, horizon_end,
       (nights_blocked >= 4) AS taken
FROM villa_occupancy(daterange('2026-12-27'::date, '2027-01-03'::date));

COMMENT ON FUNCTION villa_occupancy IS
$c$Occupancy over a window, as an interval UNION across every agency that published a
calendar for the villa (never a SUM — the same fortnight testified to by two agencies is one
booking, and summing overstates: villa 3H measures 69 nights by union vs 83 by sum).

calendar_status is a property of the (villa, window) pair, not of the villa:
  covered         - every source for this villa published a calendar spanning this window.
                    A zero here means observed-free. Only this status carries numbers.
  partial_horizon - the window runs past where at least one source stops speaking. Numbers
                    are NULL: the visible blocks are real but the total would be understated.
  beyond_horizon  - no source published anything covering this window. NULL.
  unknown         - no successful calendar crawl for this villa at all (Sibarth and WIMCO
                    publish no calendar, so ~285 of 603 villas are permanently unknown).
horizon_start/horizon_end expose the attested span so a surface can say WHY it has no number.

BLOCKED IS NOT BOOKED. These calendars conflate paid stays, owner use and maintenance
closures. "41% of comparable villas are gone for New Year" is a statement about what can be
offered, not a measurement of demand. Do not label it occupancy or demand on a guest surface.$c$;
