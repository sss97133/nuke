-- A stay at a St Barth villa is priced at one agency, not at whichever agency is lowest each night.
--
-- WHY. island.villa_price keeps the lowest price of every night, whoever asks it, and the app averages those nights over a stay. When the
--   lowest price changes hands during the stay, no agency asks that average. Wings, seven nights from 3 January 2027: the list says $8,367 a
--   night, the cheapest agency that prices all seven nights asks $12,551. Read on production 2026-12-30: 1,899 of 107,822 stays of 3, 7, 10
--   or 14 nights that start in the next 60 days are too low this way or priced by no single agency at all, and every fourth of the free stays
--   that cross two prices. Single nights are right.
--   Also: a shortest stay stood beside a price as soon as one agency at that price asked for one. Of 13 villas with one on 20 January, 11 have
--   another agency at the same price that asks for none.
-- WHAT.
--   island.villa_price.agencies      new: the prices by date of each agency that can be the cheapest for some stay, 877 of 1,867. An agency
--                                    that another matches or beats on every night it prices, in price and in shortest stay, is left out.
--   public.island_fold_villa_prices  writes it; seasons says a shortest stay only when every agency at that price asks for one; the daily check
--                                    also holds three stays of a week against the page.
--   public.v_island_villa_price      gains agencies as its last column. The four columns installed apps read are unchanged.
-- Tables written: island.villa_price and island.rate_left_out, by their fold.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

ALTER TABLE island.villa_price ADD COLUMN agencies jsonb;
COMMENT ON COLUMN island.villa_price.agencies IS
  'Array of {agency, seasons}: the prices by date of each agency that can be the cheapest for some stay, seasons as in the column seasons. A stay costs the lowest average among the agencies here that price all its nights. An agency that another matches or beats on every night, in price and in shortest stay, is not here.';
COMMENT ON COLUMN island.villa_price.seasons IS
  'Array by date: from and to = first and last night, night = the lowest published price that night, whole, in currency; min = the shortest stay asked for at that price, only when every agency at that price asks for one over one night. Neighbouring nights with the same price and min are one. Good for one night; a stay is priced from agencies.';

CREATE OR REPLACE FUNCTION public.island_fold_villa_prices(p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_began timestamptz := clock_timestamp();
  v_from date := (now() AT TIME ZONE 'America/St_Barthelemy')::date;
  v_to date := v_from + 119;
  v_before int; v_after int; v_changed int; v_removed int; v_cut int; v_uncut int; v_reading jsonb;
BEGIN
  PERFORM set_config('app.writer', 'island_fold_villa_prices', true);
  DROP TABLE IF EXISTS pg_temp._rate, pg_temp._out, pg_temp._left, pg_temp._size, pg_temp._offer, pg_temp._price;

  -- every rate still running. usd serves only to compare agencies, with the euro as the stays' values count it (1.088, ECB 2026-12-09, island.night_rate_picks)
  CREATE TEMP TABLE _rate ON COMMIT DROP AS
  SELECT row_number() OVER (ORDER BY r.property_id, r.source, r.ordinal)::int AS n, r.villa_id, r.villa_rooms, r.rooms,
         r.property_id, r.source, r.fetched_at, r.ordinal, r.host, r.label, r.amount, r.currency, r.per, r.min_nights, r.start_on, r.end_on,
         r.per_night * CASE r.currency WHEN 'EUR' THEN 1.088 ELSE 1 END AS usd,
         coalesce(r.label ~* 'new year|nouvel an|\mnye\M|festive', false) AS new_year
    FROM island.v_rate_latest r;
  ANALYZE _rate;

  -- first the agency's own word
  CREATE TEMP TABLE _out ON COMMIT DROP AS
  WITH season AS (
    SELECT DISTINCT r.host, r.property_id, r.source, r.rooms, r.start_on, r.end_on
      FROM _rate r WHERE r.rooms IS NOT NULL AND r.start_on < r.end_on
  ), turn AS (
    -- does an agency's next season start on the day the last one ends, or on the day after? The same day: its night sells in either
    SELECT a.host, count(*) FILTER (WHERE g.days = 0) > 2 * count(*) FILTER (WHERE g.days = 1) AS same_day
      FROM season a
     CROSS JOIN (VALUES (0), (1)) g(days)
      JOIN season b ON b.property_id = a.property_id AND b.source = a.source AND b.rooms = a.rooms
                   AND b.start_on = a.end_on + g.days AND b.end_on > a.end_on
     GROUP BY a.host
  ), dated AS (
    SELECT r.*, daterange(r.start_on, r.end_on, CASE WHEN t.same_day THEN '[)' ELSE '[]' END) AS own
      FROM _rate r LEFT JOIN turn t ON t.host = r.host
     WHERE r.rooms IS NOT NULL AND r.start_on < r.end_on
  ), eve AS (
    -- the last days of December a season spans, for the seasons that span New Year whole
    SELECT d.n, make_date(y.y, 12, 31) AS eve
      FROM dated d
     CROSS JOIN LATERAL generate_series(extract(year FROM d.start_on)::int, extract(year FROM d.end_on)::int) y(y)
     WHERE d.start_on <= make_date(y.y, 12, 27) AND d.end_on >= make_date(y.y + 1, 1, 2)
  ), usual AS (
    -- the New Year season most of an agency's listings have
    SELECT d.host, make_date(y.y, 12, 31) AS eve, mode() WITHIN GROUP (ORDER BY d.own) AS nights
      FROM dated d
     CROSS JOIN LATERAL generate_series(extract(year FROM d.start_on)::int, extract(year FROM d.end_on)::int) y(y)
     WHERE d.new_year AND d.own @> make_date(y.y, 12, 31)
     GROUP BY 1, 2
  ), apart AS (
    SELECT r.host, count(DISTINCT r.property_id) FILTER (WHERE r.new_year) >= 0.9 * count(DISTINCT r.property_id) AS as_a_rule
      FROM _rate r WHERE r.rooms IS NOT NULL GROUP BY 1
  )
  SELECT s.n, 'said twice'::text AS why, '{(,)}'::datemultirange AS nights, NULL::numeric AS asks_usd, NULL::numeric AS others_usd, NULL::int AS others
    FROM (SELECT r.n, row_number() OVER (PARTITION BY r.property_id, r.source, lower(r.label), r.rooms, r.start_on, r.end_on, r.amount, r.currency, r.per, r.min_nights
                                         ORDER BY r.ordinal) AS time FROM _rate r) s
   WHERE s.time > 1
  UNION ALL
  SELECT r.n, 'no price', '{(,)}', r.usd, 100, NULL FROM _rate r WHERE r.usd < 100
  UNION ALL
  SELECT o.n, 'own shorter season', range_agg(i.own), NULL, NULL, NULL
    FROM dated o
    JOIN dated i ON i.property_id = o.property_id AND i.source = o.source AND i.rooms = o.rooms AND i.currency = o.currency
                AND i.start_on >= o.start_on AND i.end_on <= o.end_on AND i.end_on - i.start_on < o.end_on - o.start_on
   GROUP BY o.n
  UNION ALL
  SELECT o.n, 'new year apart', range_agg(u.nights), NULL, NULL, NULL
    FROM eve e
    JOIN dated o ON o.n = e.n AND NOT o.new_year
    JOIN usual u ON u.host = o.host AND u.eve = e.eve
    JOIN apart a ON a.host = o.host
   WHERE (a.as_a_rule OR EXISTS (SELECT 1 FROM _rate f WHERE f.property_id = o.property_id AND f.source = o.source AND f.rooms = o.rooms AND f.new_year))
     AND NOT EXISTS (SELECT 1 FROM dated f WHERE f.property_id = o.property_id AND f.source = o.source AND f.rooms = o.rooms AND f.currency = o.currency
                                             AND f.new_year AND f.own @> e.eve)
   GROUP BY o.n;

  -- what is left of each season from today on. A rate that names no rooms can speak for the whole villa, at its dearest
  CREATE TEMP TABLE _left ON COMMIT DROP AS
  SELECT r.n, r.villa_id, r.villa_rooms, r.host, r.rooms, coalesce(r.rooms, r.villa_rooms) AS stands_for, r.usd, x.nights
    FROM _rate r
    LEFT JOIN (SELECT o.n, range_agg(u.nights) AS nights FROM _out o, unnest(o.nights) u(nights) GROUP BY o.n) c ON c.n = r.n
   CROSS JOIN LATERAL unnest(datemultirange(daterange(greatest(r.start_on, v_from), r.end_on, '[]')) - coalesce(c.nights, '{}'::datemultirange)) x(nights)
   WHERE r.start_on < v_from + 500 AND r.end_on >= v_from;
  CREATE INDEX ON _left (villa_id, stands_for);
  ANALYZE _left;
  -- the middle price of whole villas by size, for one night a week
  CREATE TEMP TABLE _size ON COMMIT DROP AS
  SELECT l.rooms, s.day, percentile_cont(0.5) WITHIN GROUP (ORDER BY l.usd)::numeric AS usd, count(DISTINCT l.villa_id)::int AS villas
    FROM _left l
    JOIN (SELECT v_from + 7 * g.g AS day FROM generate_series(0, 71) g(g)) s ON l.nights @> s.day
   WHERE l.rooms = l.villa_rooms
   GROUP BY 1, 2 HAVING count(DISTINCT l.villa_id) >= 5;

  -- then each rate against the other agencies, for the same villa and rooms, night by night. Only a rate beyond anything
  -- they ask at any time, with or without dates, can be an error: a season that starts a week earlier than theirs is not.
  -- Where a single other agency prices a whole villa, one of the two is wrong: the one farther from the villas of that size
  INSERT INTO _out (n, why, nights, asks_usd, others_usd, others)
  WITH ask AS (
    SELECT r.villa_id, coalesce(r.rooms, r.villa_rooms) AS stands_for, r.host, min(r.usd) AS low, max(r.usd) AS high
      FROM _rate r WHERE coalesce(r.rooms, r.villa_rooms) IS NOT NULL AND r.usd >= 100 GROUP BY 1, 2, 3
  ), field AS (
    SELECT a.villa_id, a.stands_for, array_agg(a.low ORDER BY a.low) AS lows, array_agg(a.high ORDER BY a.high DESC) AS highs
      FROM ask a GROUP BY 1, 2 HAVING count(*) > 1
  ), odd AS (
    SELECT l.n, l.villa_id, l.host, l.rooms, CASE WHEN l.rooms = l.villa_rooms THEN l.rooms END AS whole, l.usd, l.nights, b.low, b.high
      FROM _left l
      JOIN ask a ON a.villa_id = l.villa_id AND a.stands_for = l.rooms AND a.host = l.host
      JOIN field f ON f.villa_id = l.villa_id AND f.stands_for = l.rooms
     CROSS JOIN LATERAL (SELECT f.lows[CASE WHEN a.low = f.lows[1] THEN 2 ELSE 1 END] AS low, f.highs[CASE WHEN a.high = f.highs[1] THEN 2 ELSE 1 END] AS high) b
     WHERE (l.usd < 0.8 * b.low AND l.usd < 0.3 * b.high) OR (l.usd > 1.25 * b.high AND l.usd > 5 * b.low)
  ), said AS (
    SELECT o.n, o.usd, o.whole, o.low, o.high, lower(o.nights) + g.g AS night, h.host,
           coalesce(min(h.usd) FILTER (WHERE h.rooms IS NOT NULL), max(h.usd)) AS theirs
      FROM odd o
     CROSS JOIN LATERAL generate_series(0, upper(o.nights) - lower(o.nights) - 1) g(g)
      LEFT JOIN _left h ON h.villa_id = o.villa_id AND h.stands_for = o.rooms AND h.host <> o.host AND h.nights @> (lower(o.nights) + g.g)
     GROUP BY 1, 2, 3, 4, 5, 6, 7
  ), held AS (
    SELECT s.n, s.usd, s.whole, s.low, s.high, s.night, min(s.theirs) AS lowest, max(s.theirs) AS highest, count(s.theirs) AS others FROM said s GROUP BY 1, 2, 3, 4, 5, 6
  ), judged AS (
    SELECT h.n, h.usd, h.whole, h.low, h.high, count(*) AS nights, count(h.lowest) AS priced, max(h.others)::int AS others,
           percentile_disc(0.5) WITHIN GROUP (ORDER BY h.lowest) AS lowest, percentile_disc(0.5) WITHIN GROUP (ORDER BY h.highest) AS highest,
           percentile_disc(0.5) WITHIN GROUP (ORDER BY m.usd) AS size
      FROM held h LEFT JOIN _size m ON m.rooms = h.whole AND m.day = h.night GROUP BY 1, 2, 3, 4, 5
  )
  SELECT j.n, w.why, '{(,)}', j.usd, CASE WHEN w.why = 'far below the others' THEN j.lowest ELSE j.highest END, j.others
    FROM judged j
   CROSS JOIN LATERAL (SELECT CASE WHEN j.usd < 0.3 * j.lowest AND j.usd < 0.8 * j.low THEN 'far below the others'
                                   WHEN j.usd > 5 * j.highest AND j.usd > 1.25 * j.high THEN 'far above the others' END AS why) w
   WHERE w.why IS NOT NULL AND j.priced * 3 >= j.nights
     AND (j.others > 1 OR j.whole IS NULL OR abs(ln(j.usd / j.size)) > abs(ln(j.lowest / j.size)));

  -- last, a whole villa no other agency vouches for, against the villas of its size
  INSERT INTO _out (n, why, nights, asks_usd, others_usd, others)
  SELECT DISTINCT ON (l.n) l.n, CASE WHEN l.usd < m.usd THEN 'far below its size' ELSE 'far above its size' END, '{(,)}'::datemultirange, l.usd, m.usd, m.villas
    FROM _left l
   CROSS JOIN LATERAL (SELECT (lower(l.nights) - v_from) + (upper(l.nights) - lower(l.nights)) / 2 AS days) half
    JOIN _size m ON m.rooms = l.rooms AND m.day = v_from + half.days - half.days % 7
   WHERE l.rooms = l.villa_rooms AND (l.usd < m.usd / 8 OR l.usd > m.usd * 10)
     AND NOT EXISTS (SELECT 1 FROM _left o WHERE o.villa_id = l.villa_id AND o.stands_for = l.rooms AND o.host <> l.host
                                             AND o.nights && l.nights AND o.usd BETWEEN l.usd / 2 AND l.usd * 2)
     AND NOT EXISTS (SELECT 1 FROM _out x WHERE x.n = l.n AND x.why LIKE 'far %')
   ORDER BY l.n, upper(l.nights) - lower(l.nights) DESC;

  INSERT INTO island.rate_left_out AS k (property_id, source, fetched_at, ordinal, why, nights, asks_usd, others_usd, others)
  SELECT r.property_id, r.source, r.fetched_at, r.ordinal, o.why, o.nights, o.asks_usd, o.others_usd, o.others
    FROM _out o JOIN _rate r ON r.n = o.n
  ON CONFLICT (property_id, source, fetched_at, ordinal, why) DO UPDATE
     SET nights = EXCLUDED.nights, asks_usd = EXCLUDED.asks_usd, others_usd = EXCLUDED.others_usd, others = EXCLUDED.others, changed_at = now()
   WHERE (k.nights, k.asks_usd, k.others_usd, k.others) IS DISTINCT FROM (EXCLUDED.nights, EXCLUDED.asks_usd, EXCLUDED.others_usd, EXCLUDED.others);
  GET DIAGNOSTICS v_cut = ROW_COUNT;
  DELETE FROM island.rate_left_out k
   USING _rate r
   WHERE r.property_id = k.property_id AND r.source = k.source AND r.fetched_at = k.fetched_at AND r.ordinal = k.ordinal
     AND NOT EXISTS (SELECT 1 FROM _out o WHERE o.n = r.n AND o.why = k.why);
  GET DIAGNOSTICS v_uncut = ROW_COUNT;

  -- the list's prices, from the very rows a villa's page reads and by its rule: both dates given, as many rooms as the villa has.
  -- _offer: what each agency asks for each night, its lowest rate, with the shortest stay it sells at that rate (1 = it names none)
  CREATE TEMP TABLE _offer ON COMMIT DROP AS
  WITH whole AS (
    SELECT v.id AS villa_id, r.host, r.agency, r.currency, r.rate_per_night AS price, greatest(coalesce(r.min_nights, 1), 1) AS min_stay,
           greatest(r.season_start, v_from) AS a, least(r.season_end, v_to) AS z, (r.observed_at AT TIME ZONE 'America/St_Barthelemy')::date AS read_on
      FROM public.v_unit_rates r
      JOIN island.villa v ON v.villa_key = r.unit_id AND v.superseded_by IS NULL
     WHERE r.season_start <= v_to AND r.season_end >= v_from AND r.currency IN ('USD', 'EUR')
       AND island.rate_rooms(r.season_label, r.bedrooms) = v.bedrooms
  ), money AS (
    SELECT w.villa_id, CASE WHEN bool_or(w.currency = 'USD') THEN 'USD' ELSE 'EUR' END AS currency FROM whole w GROUP BY 1
  )
  SELECT DISTINCT ON (w.villa_id, w.host, w.a + g.g) w.villa_id, w.host, w.agency, w.currency, w.a + g.g AS night, w.price, w.min_stay, w.read_on
    FROM whole w
    JOIN money m ON m.villa_id = w.villa_id AND m.currency = w.currency
   CROSS JOIN LATERAL generate_series(0, w.z - w.a) g(g)
   ORDER BY w.villa_id, w.host, w.a + g.g, w.price, w.min_stay, w.read_on;
  ANALYZE _offer;

  CREATE TEMP TABLE _price ON COMMIT DROP AS
  WITH night AS (
    -- the lowest price of the night, whoever asks it. A shortest stay is said only when every agency at that price asks for one
    SELECT DISTINCT ON (o.villa_id, o.night) o.villa_id, NULL::text AS host, NULL::text AS agency, o.currency, o.night, o.price, o.min_stay, o.read_on
      FROM _offer o ORDER BY o.villa_id, o.night, o.price, o.min_stay, o.read_on
  ), many AS (
    SELECT o.villa_id, o.host, count(*) AS nights FROM _offer o GROUP BY 1, 2
  ), beaten AS (
    -- on every night the first agency prices, the second asks no more and no longer a stay
    SELECT o.villa_id, o.host, b.host AS by_host
      FROM _offer o
      JOIN _offer b ON b.villa_id = o.villa_id AND b.night = o.night AND b.host <> o.host
      JOIN many m ON m.villa_id = o.villa_id AND m.host = o.host
     GROUP BY o.villa_id, o.host, b.host, m.nights
    HAVING count(*) FILTER (WHERE b.price <= o.price AND b.min_stay <= o.min_stay) = m.nights
  ), asked AS (
    -- the agencies that can be the cheapest for some stay. Of several that ask the same throughout, the first by its code
    SELECT o.*
      FROM _offer o
     WHERE NOT EXISTS (SELECT 1 FROM beaten x
                        WHERE x.villa_id = o.villa_id AND x.host = o.host
                          AND (x.by_host < o.host
                               OR NOT EXISTS (SELECT 1 FROM beaten y WHERE y.villa_id = x.villa_id AND y.host = x.by_host AND y.by_host = x.host)))
  ), run AS (
    SELECT n.*, n.night - row_number() OVER (PARTITION BY n.villa_id, n.host, n.price, n.min_stay ORDER BY n.night)::int AS stretch
      FROM (SELECT * FROM night UNION ALL SELECT a.villa_id, a.host, a.agency, a.currency, a.night, a.price, a.min_stay, a.read_on FROM asked a) n
  ), season AS (
    SELECT r.villa_id, r.host, r.agency, r.currency, r.price, r.min_stay, min(r.night) AS a, max(r.night) AS z, min(r.read_on) AS read_on
      FROM run r GROUP BY r.villa_id, r.host, r.agency, r.currency, r.price, r.min_stay, r.stretch
  ), list AS (
    SELECT s.villa_id, s.host, s.agency, s.currency, min(s.read_on) AS read_on,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object('from', s.a, 'to', s.z, 'night', s.price, 'min', CASE WHEN s.min_stay > 1 THEN s.min_stay END)) ORDER BY s.a) AS seasons
      FROM season s GROUP BY 1, 2, 3, 4
  )
  SELECT l.villa_id, l.currency, l.read_on, l.seasons,
         (SELECT jsonb_agg(jsonb_build_object('agency', k.agency, 'seasons', k.seasons) ORDER BY k.host)
            FROM list k WHERE k.villa_id = l.villa_id AND k.host IS NOT NULL) AS agencies
    FROM list l WHERE l.host IS NULL;

  SELECT count(*) INTO v_before FROM island.villa_price;
  SELECT count(*) INTO v_after FROM _price;
  -- a half-loaded read must not empty the list
  IF v_after < v_before * 0.9 AND p ->> 'accept_fewer' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'island_fold_villa_prices: % villas have a price now, this run finds only %; nothing was changed', v_before, v_after;
  END IF;

  INSERT INTO island.villa_price AS k (villa_id, currency, seasons, agencies, read_on)
  SELECT o.villa_id, o.currency, o.seasons, o.agencies, o.read_on FROM _price o
  ON CONFLICT (villa_id) DO UPDATE SET currency = EXCLUDED.currency, seasons = EXCLUDED.seasons, agencies = EXCLUDED.agencies, read_on = EXCLUDED.read_on, changed_at = now()
   WHERE (k.currency, k.seasons, k.agencies, k.read_on) IS DISTINCT FROM (EXCLUDED.currency, EXCLUDED.seasons, EXCLUDED.agencies, EXCLUDED.read_on);
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  DELETE FROM island.villa_price k WHERE NOT EXISTS (SELECT 1 FROM _price o WHERE o.villa_id = k.villa_id);
  GET DIAGNOSTICS v_removed = ROW_COUNT;

  -- the output check, both sides read afresh: what the list now says on five nights against the lowest line of the page, and what it
  -- says for three stays of a week against the cheapest single agency on the page that prices all seven nights
  WITH stay AS (
    SELECT v_from + s.s AS a FROM unnest(ARRAY[3, 12, 47]) s(s)
  ), n AS (
    SELECT v_from + d.d AS night FROM unnest(ARRAY[0, 12, 47, 91, 119]) d(d)
  ), wanted AS (
    SELECT n.night FROM n UNION SELECT s.a + g.g FROM stay s CROSS JOIN generate_series(0, 6) g(g)
  ), line AS MATERIALIZED (
    SELECT r.unit_id, r.host, w.night, min(r.rate_per_night) AS price
      FROM wanted w
      JOIN public.v_unit_rates r ON w.night BETWEEN r.season_start AND r.season_end
      JOIN island.villa v ON v.villa_key = r.unit_id AND v.superseded_by IS NULL AND v.bedrooms = island.rate_rooms(r.season_label, r.bedrooms)
      LEFT JOIN island.villa_price k ON k.villa_id = v.id
     WHERE r.currency = coalesce(k.currency, r.currency)
     GROUP BY 1, 2, 3
  ), page AS (
    SELECT l.unit_id, l.night AS a, 1 AS nights, min(l.price) AS price FROM line l JOIN n USING (night) GROUP BY 1, 2
    UNION ALL
    SELECT x.unit_id, x.a, 7, min(x.price)
      FROM (SELECT l.unit_id, l.host, s.a, sum(l.price) AS price FROM stay s JOIN line l ON l.night BETWEEN s.a AND s.a + 6 GROUP BY 1, 2, 3 HAVING count(*) = 7) x
     GROUP BY 1, 2
  ), list AS (
    SELECT v.villa_key AS unit_id, n.night AS a, 1 AS nights, (s.s ->> 'night')::numeric AS price
      FROM island.villa_price k
      JOIN island.villa v ON v.id = k.villa_id
     CROSS JOIN LATERAL jsonb_array_elements(k.seasons) s(s)
      JOIN n ON n.night BETWEEN (s.s ->> 'from')::date AND (s.s ->> 'to')::date
    UNION ALL
    SELECT x.unit_id, x.a, 7, min(x.price)
      FROM (SELECT v.villa_key AS unit_id, o.n, s.a, sum((q.q ->> 'night')::numeric) AS price
              FROM island.villa_price k
              JOIN island.villa v ON v.id = k.villa_id
             CROSS JOIN LATERAL jsonb_array_elements(k.agencies) WITH ORDINALITY o(o, n)
             CROSS JOIN LATERAL jsonb_array_elements(o.o -> 'seasons') q(q)
             CROSS JOIN stay s
             CROSS JOIN generate_series(0, 6) g(g)
             WHERE s.a + g.g BETWEEN (q.q ->> 'from')::date AND (q.q ->> 'to')::date
             GROUP BY 1, 2, 3 HAVING count(*) = 7) x
     GROUP BY 1, 2
  )
  SELECT jsonb_build_object('status', CASE WHEN count(*) > 0 AND count(*) = count(*) FILTER (WHERE page.price = list.price) THEN 'passed' ELSE 'failed' END,
           'compared', count(*) FILTER (WHERE nights = 1), 'differ', count(*) FILTER (WHERE nights = 1 AND page.price IS DISTINCT FROM list.price),
           'stays_compared', count(*) FILTER (WHERE nights = 7), 'stays_differ', count(*) FILTER (WHERE nights = 7 AND page.price IS DISTINCT FROM list.price),
           'tonight', count(*) FILTER (WHERE nights = 1 AND a = v_from AND list.price IS NOT NULL))
    INTO v_reading
    FROM page FULL JOIN list USING (unit_id, a, nights);
  SELECT v_reading || jsonb_build_object('villas', v_after, 'changed', v_changed, 'removed', v_removed, 'before', v_before,
           'agencies', (SELECT sum(jsonb_array_length(k.agencies)) FROM island.villa_price k), 'cuts_changed', v_cut, 'cuts_dropped', v_uncut,
           'cuts', (SELECT jsonb_object_agg(c.why, c.n) FROM (SELECT o.why, count(*) AS n FROM _out o GROUP BY 1) c),
           'oldest_read_days', v_from - (SELECT min(k.read_on) FROM island.villa_price k))
    INTO v_reading;
  INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES ('island-fold-villa-prices', v_reading, clock_timestamp(), (extract(epoch FROM clock_timestamp() - v_began) * 1000)::int, v_began, interval '1 day', interval '27 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
     attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$$;

CREATE OR REPLACE VIEW public.v_island_villa_price WITH (security_invoker = true) AS
SELECT v.villa_key AS unit_id,
       k.currency,
       k.seasons,
       k.read_on,
       k.agencies
  FROM island.villa_price k
  JOIN island.villa v ON v.id = k.villa_id
 WHERE v.superseded_by IS NULL;
COMMENT ON COLUMN public.v_island_villa_price.agencies IS
  'Array of {agency, seasons}: the agencies that can be the cheapest for some stay, each with its own prices by date. The price of a stay is the lowest average among those that price all its nights.';
REVOKE ALL ON public.v_island_villa_price FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_villa_price TO anon, authenticated, service_role;
ALTER VIEW public.v_island_villa_price RESET (security_invoker);

DO $first$
DECLARE v_reading jsonb := public.island_fold_villa_prices();
BEGIN
  IF v_reading ->> 'status' IS DISTINCT FROM 'passed' THEN RAISE EXCEPTION 'the villa list and the villa page disagree: %', v_reading; END IF;
  RAISE NOTICE 'island_fold_villa_prices: %', v_reading;
END
$first$;
ALTER TABLE island.villa_price ALTER COLUMN agencies SET NOT NULL,
  ADD CONSTRAINT villa_price_agencies_check CHECK (jsonb_typeof(agencies) = 'array' AND agencies <> '[]');

COMMIT;
