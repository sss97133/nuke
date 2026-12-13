-- Island audit gaps C and E (2026-12-10): which calendar showed a stay first, and which rate row priced each night.
--
-- E. island.booking_event_rate(event_id, night, listing_key) -> island.rate_period (composite FK): for each night of a
--    live stay and each rate key of its unit (island.unit_property.listing_key: one villa's agency listings form one
--    table), the period that priced it: the shortest period covering the night, bedroom variant matched to the unit
--    (else the largest), a prior-year date when no period covers the night. The stay's value is the sum over nights
--    of the median across keys, in USD (EUR x 1.0880, ECB 2026-12-09; week amounts / 7; 100..60000 a night).
--    This is booking_value.py's agency-table method; on 2026-12-10 it reproduces 14 of the 21 file values exactly and
--    the other 7 within 0.12% (all one villa's sibarth table: the file used the 12-09 fetch, rate_period holds 12-08).
--    The fold fills value_usd only where it is empty (a stated value is never rewritten). Airbnb-only stays have no
--    rate_period rows and keep the file's quote x season value with no rate row.
--
-- C. island.booking_event_source(event_id, property_id) -> island.host: the reads of the snapshot day that showed the
--    flip, with flipped_at = that read's fetched_at. attribution: exclusive (one host showed it), first_flip (the
--    earliest showing host, when another host's read at or after it still showed the old state), shared (otherwise:
--    fetched_at order inside one run is crawl order, not booking order).

SET lock_timeout = '5s';
SET statement_timeout = '120s';

BEGIN;

CREATE TABLE island.booking_event_rate (
  event_id         uuid NOT NULL REFERENCES island.booking_event(id) ON DELETE RESTRICT,
  night            date NOT NULL,
  listing_key      text NOT NULL,
  property_id      uuid NOT NULL,
  rate_source      text NOT NULL,
  rate_fetched_at  timestamptz NOT NULL,
  rate_ordinal     integer NOT NULL,
  usd_per_night    numeric NOT NULL CHECK (usd_per_night BETWEEN 100 AND 60000),
  prior_year_date  boolean NOT NULL,
  computed_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (event_id, night, listing_key),
  FOREIGN KEY (property_id, rate_source, rate_fetched_at, rate_ordinal)
    REFERENCES island.rate_period (property_id, source, fetched_at, ordinal) ON DELETE RESTRICT
);
CREATE INDEX booking_event_rate_period_idx ON island.booking_event_rate (property_id, rate_source, rate_fetched_at, rate_ordinal);
COMMENT ON TABLE island.booking_event_rate IS 'Fold: the published rate period that priced each night of a stay, one row per night and rate key. Written by island_fold_booking_values.';
COMMENT ON COLUMN island.booking_event_rate.event_id IS 'The stay (island.booking_event).';
COMMENT ON COLUMN island.booking_event_rate.night IS 'The night priced.';
COMMENT ON COLUMN island.booking_event_rate.listing_key IS 'The rate key (island.unit_property.listing_key) whose table priced it.';
COMMENT ON COLUMN island.booking_event_rate.property_id IS 'The listing whose period priced it (rate_period key).';
COMMENT ON COLUMN island.booking_event_rate.rate_source IS 'rate_period.source.';
COMMENT ON COLUMN island.booking_event_rate.rate_fetched_at IS 'rate_period.fetched_at.';
COMMENT ON COLUMN island.booking_event_rate.rate_ordinal IS 'rate_period.ordinal.';
COMMENT ON COLUMN island.booking_event_rate.usd_per_night IS 'The period''s amount per night in USD (week / 7; EUR x 1.0880).';
COMMENT ON COLUMN island.booking_event_rate.prior_year_date IS 'Priced from the same date one year earlier (no period covered the night).';
COMMENT ON COLUMN island.booking_event_rate.computed_at IS 'When the fold wrote it.';

CREATE TABLE island.booking_event_source (
  event_id     uuid NOT NULL REFERENCES island.booking_event(id) ON DELETE RESTRICT,
  property_id  uuid NOT NULL REFERENCES public.properties(id) ON DELETE RESTRICT,
  host         text NOT NULL REFERENCES island.host(code),
  flipped_at   timestamptz NOT NULL,
  attribution  text NOT NULL CHECK (attribution IN ('exclusive', 'first_flip', 'shared')),
  computed_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (event_id, property_id),
  FOREIGN KEY (property_id, flipped_at) REFERENCES island.calendar_read (property_id, fetched_at) ON DELETE RESTRICT
);
CREATE INDEX booking_event_source_host_idx ON island.booking_event_source (host);
COMMENT ON TABLE island.booking_event_source IS 'Fold: the calendar reads of a stay''s snapshot day that showed its flip (booked or released), one row per listing. Written by island_fold_booking_sources.';
COMMENT ON COLUMN island.booking_event_source.event_id IS 'The stay (island.booking_event).';
COMMENT ON COLUMN island.booking_event_source.property_id IS 'The listing whose read showed the flip.';
COMMENT ON COLUMN island.booking_event_source.host IS 'Its host (island.host).';
COMMENT ON COLUMN island.booking_event_source.flipped_at IS 'fetched_at of the read that showed the new state (island.calendar_read key).';
COMMENT ON COLUMN island.booking_event_source.attribution IS 'exclusive (one host showed it) | first_flip (earliest, and a later read of another host still showed the old state) | shared.';
COMMENT ON COLUMN island.booking_event_source.computed_at IS 'When the fold wrote it.';

ALTER TABLE island.booking_event_rate ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.booking_event_source ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON island.booking_event_rate, island.booking_event_source TO service_role;

CREATE FUNCTION island.night_rate_picks(p_unit uuid[], p_night date[], p_bed integer[])
RETURNS TABLE (i bigint, listing_key text, property_id uuid, rate_source text, rate_fetched_at timestamptz,
               rate_ordinal integer, usd numeric, prior_year_date boolean)
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  WITH n AS (
    SELECT x.i, x.u AS unit_id, x.d AS night, coalesce(x.b, 0) AS ubed
    FROM unnest(p_unit, p_night, p_bed) WITH ORDINALITY AS x(u, d, b, i)
  ), k AS (
    SELECT DISTINCT up.unit_id, up.listing_key, up.property_id
    FROM island.unit_property up
    WHERE up.host <> 'airbnb' AND up.unit_id IN (SELECT DISTINCT unit_id FROM n)
  ), rp AS (
    SELECT r.property_id, r.source, r.fetched_at, r.ordinal, r.start_on, r.end_on, x.usd,
           coalesce(r.bedrooms::int, (substring(r.label from '(?i)(\d+)\s*(?:br|bd|ch\M|chambres?|bedrooms?)'))::int) AS bed
    FROM island.rate_period r
    JOIN (SELECT property_id, source, max(fetched_at) AS f FROM island.rate_period
          WHERE property_id IN (SELECT property_id FROM k) GROUP BY 1, 2) l
      ON l.property_id = r.property_id AND l.source = r.source AND l.f = r.fetched_at
    CROSS JOIN LATERAL (SELECT ((CASE WHEN r.per ILIKE '%night%' OR r.label ~* 'night|nuit' THEN r.amount ELSE r.amount / 7 END)
                          * CASE WHEN upper(coalesce(r.currency, 'USD')) = 'EUR' THEN 1.0880 ELSE 1 END) AS usd) x
    WHERE r.amount > 0 AND r.start_on IS NOT NULL AND r.end_on > r.start_on AND x.usd BETWEEN 100 AND 60000
  ), m0 AS (
    SELECT n.i, n.ubed, k.listing_key, s.shifted, rp.*
    FROM n
    JOIN k ON k.unit_id = n.unit_id
    CROSS JOIN (VALUES (false), (true)) s(shifted)
    JOIN rp ON rp.property_id = k.property_id
     AND rp.start_on <= CASE WHEN s.shifted THEN (n.night - interval '1 year')::date ELSE n.night END
     AND rp.end_on   >  CASE WHEN s.shifted THEN (n.night - interval '1 year')::date ELSE n.night END
  ), m1 AS (
    SELECT m0.*, bool_or(NOT m0.shifted) OVER (PARTITION BY m0.i, m0.listing_key) AS any_now FROM m0
  ), m2 AS (
    SELECT m1.*, bool_or(m1.bed IS NOT NULL) OVER w AS has_bed, bool_or(m1.bed = m1.ubed) OVER w AS has_same,
           max(m1.bed) OVER w AS max_bed
    FROM m1 WHERE m1.shifted = NOT m1.any_now
    WINDOW w AS (PARTITION BY m1.i, m1.listing_key)
  )
  SELECT DISTINCT ON (m2.i, m2.listing_key) m2.i, m2.listing_key, m2.property_id, m2.source, m2.fetched_at, m2.ordinal,
         m2.usd, m2.shifted
  FROM m2
  WHERE CASE WHEN m2.has_same THEN m2.bed = m2.ubed WHEN m2.has_bed THEN m2.bed = m2.max_bed ELSE true END
  ORDER BY m2.i, m2.listing_key, (m2.end_on - m2.start_on), m2.usd DESC, m2.property_id, m2.ordinal
$$;
COMMENT ON FUNCTION island.night_rate_picks(uuid[], date[], integer[]) IS 'For each (stay unit, night, unit bedrooms) i and each of the unit''s agency rate keys: the published period that prices the night (shortest covering, bedroom variant matched else largest, prior-year date when none covers it), in USD per night (week / 7; EUR x 1.0880; 100..60000). Shared by the stay value and season value folds.';

CREATE FUNCTION public.island_fold_booking_values(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n_rates int; n_val int;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_booking_values', true);
  -- live stays with a unit and no rate row yet (a stay none of whose nights could be priced is tried again)
  CREATE TEMP TABLE _n ON COMMIT DROP AS
  SELECT row_number() OVER () AS rn, e.id AS event_id, e.unit_id, coalesce(e.bedrooms, 0) AS ubed,
         (e.night_start + g)::date AS night
  FROM island.booking_event e CROSS JOIN generate_series(0, e.nights - 1) g
  WHERE e.superseded_at IS NULL AND e.unit_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM island.booking_event_rate r WHERE r.event_id = e.id);

  INSERT INTO island.booking_event_rate (event_id, night, listing_key, property_id, rate_source, rate_fetched_at,
                                         rate_ordinal, usd_per_night, prior_year_date)
  SELECT n.event_id, n.night, pk.listing_key, pk.property_id, pk.rate_source, pk.rate_fetched_at, pk.rate_ordinal,
         pk.usd, pk.prior_year_date
  FROM (SELECT array_agg(unit_id ORDER BY rn) AS u, array_agg(night ORDER BY rn) AS d, array_agg(ubed::int ORDER BY rn) AS b
        FROM _n) a
  CROSS JOIN LATERAL island.night_rate_picks(a.u, a.d, a.b) pk
  JOIN _n n ON n.rn = pk.i
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n_rates = ROW_COUNT;

  UPDATE island.booking_event e
  SET value_usd = v.value_usd,
      value_method = 'island_fold_booking_values: nights x median across the unit''s rate keys of the shortest covering agency period (bedroom-matched; prior-year date when none); week / 7; EUR x 1.0880; list price before fees',
      value_rate_source = CASE WHEN v.shifted THEN 'agency table (prior-year dates)' ELSE 'agency table' END,
      unpriced_nights = e.nights - v.priced
  FROM (SELECT event_id, round(sum(med)) AS value_usd, count(*)::int AS priced, bool_or(sh) AS shifted
        FROM (SELECT event_id, night, percentile_cont(0.5) WITHIN GROUP (ORDER BY usd_per_night) AS med,
                     bool_or(prior_year_date) AS sh
              FROM island.booking_event_rate GROUP BY 1, 2) x
        GROUP BY 1) v
  WHERE v.event_id = e.id AND e.value_usd IS NULL AND e.superseded_at IS NULL;
  GET DIAGNOSTICS n_val = ROW_COUNT;
  RETURN jsonb_build_object('nights_considered', (SELECT count(*) FROM _n), 'rate_rows', n_rates, 'values_filled', n_val);
END
$$;
COMMENT ON FUNCTION public.island_fold_booking_values(jsonb) IS 'Fold: island.booking_event_rate for live stays not yet priced, then value_usd where empty (agency-table method, see the table comment). service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_booking_values(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_fold_booking_values(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_booking_values(jsonb) TO service_role;

CREATE FUNCTION public.island_fold_booking_sources(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE n_src int;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_booking_sources', true);
  -- each listing read of the stay's snapshot day (island date), and whether it shows the new state
  CREATE TEMP TABLE _r ON COMMIT DROP AS
  SELECT e.id AS event_id, e.change, e.seen_by, up.property_id, up.host, cr.fetched_at,
         CASE WHEN e.change = 'booked'
              THEN NOT EXISTS (  -- every night taken
                SELECT 1 FROM generate_series(e.night_start, e.night_end - 1, interval '1 day') d
                WHERE NOT EXISTS (SELECT 1 FROM island.calendar_span s
                                  WHERE s.property_id = cr.property_id AND s.fetched_at = cr.fetched_at
                                    AND s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')
                                    AND s.start_on <= d::date AND coalesce(s.end_exclusive, s.start_on + 1) > d::date))
              ELSE NOT EXISTS (  -- no night taken
                SELECT 1 FROM island.calendar_span s
                WHERE s.property_id = cr.property_id AND s.fetched_at = cr.fetched_at
                  AND s.kind IN ('booked','unavailable','blackout','contract','locked','reserved','busy','option')
                  AND s.start_on < e.night_end AND coalesce(s.end_exclusive, s.start_on + 1) > e.night_start)
         END AS shows_new
  FROM island.booking_event e
  JOIN island.unit_property up ON up.unit_id = e.unit_id
  JOIN island.calendar_read cr ON cr.property_id = up.property_id AND cr.status IN ('spans', 'open')
   AND (cr.fetched_at AT TIME ZONE 'America/St_Barthelemy')::date = e.observed_on
  WHERE e.superseded_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM island.booking_event_source x WHERE x.event_id = e.id);

  INSERT INTO island.booking_event_source (event_id, property_id, host, flipped_at, attribution)
  SELECT f.event_id, f.property_id, f.host, f.fetched_at,
         CASE WHEN f.n_hosts = 1 THEN 'exclusive'
              WHEN f.fetched_at = f.first_at AND EXISTS (
                     SELECT 1 FROM _r o WHERE o.event_id = f.event_id AND o.host <> f.host
                       AND NOT o.shows_new AND o.fetched_at >= f.first_at) THEN 'first_flip'
              ELSE 'shared' END
  FROM (SELECT r.*, dense_rank() OVER (PARTITION BY r.event_id ORDER BY r.host) + dense_rank() OVER (PARTITION BY r.event_id ORDER BY r.host DESC) - 1 AS n_hosts,
               min(r.fetched_at) OVER (PARTITION BY r.event_id) AS first_at
        FROM (SELECT DISTINCT ON (event_id, property_id) * FROM _r
              WHERE shows_new AND host = ANY (seen_by) ORDER BY event_id, property_id, fetched_at) r) f
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n_src = ROW_COUNT;
  RETURN jsonb_build_object('reads_considered', (SELECT count(*) FROM _r), 'source_rows', n_src);
END
$$;
COMMENT ON FUNCTION public.island_fold_booking_sources(jsonb) IS 'Fold: island.booking_event_source for live stays without one: the reads of the stay''s snapshot day (seen_by hosts) that show its new state, attributed exclusive | first_flip | shared. service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_booking_sources(jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.island_fold_booking_sources(jsonb) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_booking_sources(jsonb) TO service_role;

COMMIT;

SELECT public.island_fold_booking_values();
SELECT public.island_fold_booking_sources();

NOTIFY pgrst, 'reload schema';
