-- The St Barth villa list can show, filter and sort by the price of a night: one row per villa for the next 120 nights.
--
-- WHY. v_unit_rates holds 68,994 published season rates of 514 villas, and only a villa's own page could use them: a list would
-- have to read them all. Holding the agencies against each other for the list showed four faults (read of 2026-12-08):
--   Hamaka     every rate stood in euros, by our parser. Its page says "Rates are weekly, in USD", and 93% of its villa nights
--              equal another agency's dollar price.
--   Elan       1,226 of its 1,322 rates on our villas had fallen out as ended: our parser took dates left over in the page's code,
--              mostly last winter's. The page itself prints one calendar for every villa.
--   New Year   an agency's winter season also spans the New Year season it prices apart, so 31 December showed the winter price.
--   typing     amounts for a night in a field for a week, a digit missing, a digit too many.
--
-- WHAT.
--   island.rate_correction       what our reading of an agency got wrong, one row per agency and season name, with the page that
--                                says so. The landed rates are testimony and stay as they are.
--   island.v_rate_latest         every rate still running, from the newest read of each listing, corrected by those rows.
--   island.rate_left_out         the nights of a rate that are not its price, with the reason. Written by the fold.
--   public.v_unit_rates          same 15 columns, now v_rate_latest without the nights left out. So a villa's page and the list
--                                read the same rates, and a season cut in two comes back as two rows.
--   island.villa_price           the answer: per villa its currency and its prices by date.
--   public.island_fold_villa_prices()   writes both, once a day after midnight on the island, and checks the list against the page.
--   public.v_island_villa_price  the list's reader, open to guests.
-- Touches v_unit_rates (read by the L'Officiel app only). No rate row, villa or listing is written.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

CREATE TABLE island.rate_correction (
  host        text NOT NULL REFERENCES island.host (code),
  season      text NOT NULL DEFAULT '',
  read_before timestamptz NOT NULL,
  currency    text CHECK (currency IN ('USD', 'EUR')),
  start_on    date,
  end_on      date,
  why         text NOT NULL,
  source_url  text NOT NULL CHECK (source_url LIKE 'https://%'),
  seen_on     date NOT NULL,
  PRIMARY KEY (host, season),
  CHECK (season = lower(btrim(season))),
  CHECK (CASE WHEN season = '' THEN currency IS NOT NULL AND start_on IS NULL AND end_on IS NULL
              ELSE currency IS NULL AND start_on IS NOT NULL AND end_on IS NOT NULL AND start_on <= end_on END)
);
COMMENT ON TABLE island.rate_correction IS
  'Rule rows: what our reading of an agency''s rates got wrong, corrected by what its own page prints. Read through island.v_rate_latest; island.rate_period keeps the rates as they landed. Rows come by migration.';
COMMENT ON COLUMN island.rate_correction.host IS 'The agency (island.host).';
COMMENT ON COLUMN island.rate_correction.season IS 'The season''s name in the label, in lower case and without the rooms. Empty = every rate of the agency, for its currency.';
COMMENT ON COLUMN island.rate_correction.read_before IS 'Only reads fetched before this moment are corrected; a later read has to be right by itself. infinity = the agency''s feed never says it, so every read needs it.';
COMMENT ON COLUMN island.rate_correction.currency IS 'The currency the agency quotes in.';
COMMENT ON COLUMN island.rate_correction.start_on IS 'The first night the agency prints for this season.';
COMMENT ON COLUMN island.rate_correction.end_on IS 'The last night the agency prints for this season.';
COMMENT ON COLUMN island.rate_correction.why IS 'What was wrong and what shows it.';
COMMENT ON COLUMN island.rate_correction.source_url IS 'A page of the agency that prints it.';
COMMENT ON COLUMN island.rate_correction.seen_on IS 'The day that page was read.';

INSERT INTO island.rate_correction (host, season, read_before, currency, start_on, end_on, why, source_url, seen_on) VALUES
  ('hamaka', '', 'infinity', 'USD', NULL, NULL,
   'The agency''s feed names no currency and our parser wrote EUR. Its page says "Rates are weekly, in USD". On 13,824 villa nights other agencies price in dollars, 12,834 carry the same number and none matches after conversion.',
   'https://www.hamaka.com/en/villas-for-rent/villa-linda', '2026-12-30');
INSERT INTO island.rate_correction (host, season, read_before, currency, start_on, end_on, why, source_url, seen_on)
SELECT 'elan', x.season, '2026-12-09 00:00+00', NULL, x.a::date, x.z::date,
       format('Our parser took dates left over in the page''s code. The rate table of %s of 187 villa pages prints these, and no page prints others.', x.pages),
       'https://www.elanvillarental.com/villas/' || x.page || '/', '2026-12-09'
  FROM (VALUES
    ('summer season',  '2026-04-15', '2026-12-14', 187, 'a-view'),
    ('winter season',  '2026-12-15', '2027-04-14', 187, 'a-view'),
    ('festive',        '2026-12-21', '2027-01-04', 144, 'a-view'),
    ('thanksgiving',   '2026-11-23', '2026-11-30',  76, 'alpaka'),
    ('new year''s eve','2026-12-28', '2027-01-04',  57, 'agave-azul'),
    ('christmas',      '2026-12-21', '2026-12-28',  55, 'agave-azul'),
    ('bucket regatta', '2027-03-17', '2027-03-21',  34, 'agave-azul'),
    ('quiet summer',   '2026-09-01', '2026-10-14',  14, 'aura'),
    ('before festive', '2026-01-03', '2026-01-09',   7, 'bohemian-blue'),
    ('after festive',  '2026-01-03', '2026-01-09',   5, 'bohemian-blue'),
    ('president week', '2027-02-13', '2027-02-20',   1, 'ayana')
  ) x(season, a, z, pages, page);

-- the rooms a rate is for: its own column, else the one number of rooms its season's name gives. As in the app (RateRow.roomCount).
CREATE FUNCTION island.rate_rooms(label text, bedrooms integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
  SELECT CASE
    WHEN bedrooms > 0 THEN bedrooms
    WHEN regexp_count(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 'i') = 1
     AND left(label, regexp_instr(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 1, 0, 'i', 1) - 1)
         !~* '\y\d{1,2}\s*(?:[&/,\-–]|to|or|à)\s*$'
    THEN regexp_substr(label, '\y([1-9]\d?)\s*(?:brs?|bed(?:room)?s?|ch(?:ambres?)?\.?)(?![a-z])', 1, 1, 'i', 1)::integer
  END
$$;
COMMENT ON FUNCTION island.rate_rooms(text, integer) IS
  'The rooms a published rate is for: its bedrooms column, else the only number of rooms in its season''s name ("5 br", "3 ch.", "4 Bedrooms"). A range ("1 & 2 BR") or two numbers give null. The app''s RateRow.roomCount reads labels the same way.';
REVOKE ALL ON FUNCTION island.rate_rooms(text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION island.rate_rooms(text, integer) TO service_role;

CREATE VIEW island.v_rate_latest AS
SELECT v.id AS villa_id,
       v.villa_key AS unit_id,
       v.bedrooms::int AS villa_rooms,
       rp.property_id, rp.source, rp.fetched_at, rp.ordinal,
       p.listing_host AS host,
       coalesce(h.name, p.listing_host) AS agency,
       h.organization_id AS org_id,
       p.source_url,
       rp.label,
       rp.amount,
       coalesce(c.currency, rp.currency) AS currency,
       coalesce(rp.per, 'week') AS per,
       round(CASE WHEN coalesce(rp.per, 'week') = 'week' THEN rp.amount / 7 ELSE rp.amount END, 0) AS per_night,
       CASE WHEN d.host IS NOT NULL THEN d.start_on WHEN rp.start_on > rp.end_on THEN NULL ELSE rp.start_on END AS start_on,
       CASE WHEN d.host IS NOT NULL THEN d.end_on WHEN rp.start_on > rp.end_on THEN NULL ELSE rp.end_on END AS end_on,
       rp.bedrooms::int AS bedrooms,
       island.rate_rooms(rp.label, rp.bedrooms::int) AS rooms,
       rp.min_nights::int AS min_nights
  FROM island.villa v
  JOIN island.listing_villa lv ON lv.villa_id = v.id AND lv.superseded_by IS NULL
  JOIN public.properties p ON p.id = lv.property_id
  LEFT JOIN island.host h ON h.code = p.listing_host
  JOIN LATERAL (SELECT r.source, max(r.fetched_at) AS fetched_at
                  FROM island.rate_period r
                 WHERE r.property_id = lv.property_id
                 GROUP BY r.source) lr ON true
  JOIN island.rate_period rp
    ON rp.property_id = lv.property_id AND rp.source = lr.source AND rp.fetched_at = lr.fetched_at
  LEFT JOIN island.rate_correction c ON c.host = p.listing_host AND c.season = '' AND rp.fetched_at < c.read_before
  LEFT JOIN island.rate_correction d
    ON d.host = p.listing_host AND d.season <> '' AND rp.fetched_at < d.read_before
   AND d.season = lower(btrim(regexp_replace(rp.label, '\s*\d+\s*BR$', '', 'i')))
 WHERE rp.amount IS NOT NULL AND rp.amount > 0
   AND (coalesce(d.end_on, rp.end_on) IS NULL OR coalesce(d.end_on, rp.end_on) >= (now() AT TIME ZONE 'America/St_Barthelemy')::date);
COMMENT ON VIEW island.v_rate_latest IS
  'Every published rate still running, from the newest read of each listing and source, with its currency and dates corrected by island.rate_correction. rooms = what the rate is for (island.rate_rooms), villa_rooms = what the villa has. A season printed as ending before it starts has no dates here. For island_fold_villa_prices and v_unit_rates; nights to leave out are in island.rate_left_out.';
REVOKE ALL ON island.v_rate_latest FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.v_rate_latest TO service_role;

CREATE TABLE island.rate_left_out (
  property_id uuid NOT NULL,
  source      text NOT NULL,
  fetched_at  timestamptz NOT NULL,
  ordinal     integer NOT NULL,
  why         text NOT NULL CHECK (why IN ('said twice', 'no price', 'own shorter season', 'new year apart',
                'far below the others', 'far above the others', 'far below its size', 'far above its size')),
  nights      datemultirange NOT NULL CHECK (NOT isempty(nights)),
  asks_usd    numeric(12,0),
  others_usd  numeric(12,0),
  others      integer CHECK (others > 0),
  changed_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (property_id, source, fetched_at, ordinal, why),
  FOREIGN KEY (property_id, source, fetched_at, ordinal) REFERENCES island.rate_period (property_id, source, fetched_at, ordinal) ON DELETE CASCADE
);
COMMENT ON TABLE island.rate_left_out IS
  'Fold: the nights on which a published rate is not the price, and why, so v_unit_rates and the villa list leave them out. The rate itself stays in island.rate_period. Written only by island_fold_villa_prices(); the rows of a rate that has ended or was read again stay as a record.';
COMMENT ON COLUMN island.rate_left_out.property_id IS 'The listing; with source, fetched_at and ordinal the key of the rate (island.rate_period).';
COMMENT ON COLUMN island.rate_left_out.source IS 'Part of the rate''s key.';
COMMENT ON COLUMN island.rate_left_out.fetched_at IS 'Part of the rate''s key: the read it came with.';
COMMENT ON COLUMN island.rate_left_out.ordinal IS 'Part of the rate''s key.';
COMMENT ON COLUMN island.rate_left_out.why IS
  'said twice = the listing repeats the rate | no price = under 100 US dollars a night | own shorter season = a shorter season of the same listing and rooms prices these nights | new year apart = the agency prices New Year apart, here or on nine of ten of its listings, and gives no dated New Year price here | far below / above the others = under 0.3 of the lowest other agency or over 5 times the highest, on most of the nights they price, and beyond anything they ask at any time; for a whole villa against a single agency, only the one of the two that is farther from the villas of its size | far below / above its size = under an eighth or over ten times the middle price of whole villas of that size that week, and no other agency asks anything near it.';
COMMENT ON COLUMN island.rate_left_out.nights IS 'The nights left out. {(,)} = the whole rate.';
COMMENT ON COLUMN island.rate_left_out.asks_usd IS 'What the rate comes to a night, in US dollars. Null when the agency''s own other seasons decide.';
COMMENT ON COLUMN island.rate_left_out.others_usd IS 'What it was held against, in US dollars a night: the lowest (or highest) other agency, the middle price of its size, or the floor of 100.';
COMMENT ON COLUMN island.rate_left_out.others IS 'How many agencies (or villas of its size) that is.';
COMMENT ON COLUMN island.rate_left_out.changed_at IS 'When the fold last changed this row.';

CREATE TABLE island.villa_price (
  villa_id   uuid PRIMARY KEY REFERENCES island.villa (id) ON DELETE CASCADE,
  currency   text NOT NULL CHECK (currency IN ('USD', 'EUR')),
  seasons    jsonb NOT NULL CHECK (jsonb_typeof(seasons) = 'array' AND seasons <> '[]'),
  read_on    date NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE island.villa_price IS
  'Fold: what the whole villa costs a night over the next 120 nights, one row per villa an agency prices with as many rooms as it has. Written only by island_fold_villa_prices(), changed villas only. Read through v_island_villa_price.';
COMMENT ON COLUMN island.villa_price.villa_id IS 'The villa (island.villa).';
COMMENT ON COLUMN island.villa_price.currency IS 'USD where any rate behind the prices is in dollars, else EUR. Nothing is converted.';
COMMENT ON COLUMN island.villa_price.seasons IS
  'Array by date: from and to = first and last night, night = the lowest published price that night, whole, in currency; min = the shortest stay that price asks for, only when over one night. Neighbouring nights with the same price and stay are one entry. A gap = nobody publishes a price for the whole villa.';
COMMENT ON COLUMN island.villa_price.read_on IS 'The oldest day on which the rates behind these prices were read from the agencies.';
COMMENT ON COLUMN island.villa_price.changed_at IS 'When the fold last changed this row.';

ALTER TABLE island.rate_correction ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.rate_left_out ENABLE ROW LEVEL SECURITY;
ALTER TABLE island.villa_price ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.rate_correction, island.rate_left_out, island.villa_price FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.rate_correction, island.rate_left_out, island.villa_price TO service_role;

CREATE OR REPLACE VIEW public.v_unit_rates AS
SELECT r.unit_id,
       r.agency,
       r.amount AS rate,
       r.currency,
       r.per AS rate_unit,
       r.per_night AS rate_per_night,
       r.label AS season_label,
       lower(part.nights) AS season_start,
       upper(part.nights) - 1 AS season_end,
       r.bedrooms,
       r.min_nights,
       r.source_url,
       r.fetched_at AS observed_at,
       r.org_id,
       r.host
  FROM island.v_rate_latest r
  LEFT JOIN LATERAL (
    SELECT range_agg(x.nights) AS nights
      FROM island.rate_left_out o, unnest(o.nights) x(nights)
     WHERE o.property_id = r.property_id AND o.source = r.source AND o.fetched_at = r.fetched_at AND o.ordinal = r.ordinal
  ) cut ON true
 CROSS JOIN LATERAL unnest(datemultirange(daterange(r.start_on, r.end_on, '[]')) - coalesce(cut.nights, '{}'::datemultirange)) part(nights)
 WHERE upper(part.nights) IS NULL OR upper(part.nights) > (now() AT TIME ZONE 'America/St_Barthelemy')::date;
COMMENT ON VIEW public.v_unit_rates IS
  'Per villa, the published rates still running, from the newest read of each listing and source (island.v_rate_latest), without the nights on which a rate is not the price (island.rate_left_out holds each with its reason). A season with nights left out in the middle comes as two rows. '
  'agency = the listing''s host (properties.listing_host -> island.host), with its code (host) and organization id (org_id).';

CREATE FUNCTION public.island_fold_villa_prices(p jsonb DEFAULT '{}'::jsonb)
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
  DROP TABLE IF EXISTS pg_temp._rate, pg_temp._out, pg_temp._left, pg_temp._size, pg_temp._price;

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

  -- the list's prices, from the very rows a villa's page reads and by its rule: both dates given, as many rooms as the villa has,
  -- the lowest price of the night
  CREATE TEMP TABLE _price ON COMMIT DROP AS
  WITH whole AS (
    SELECT v.id AS villa_id, r.currency, r.rate_per_night AS price, CASE WHEN r.min_nights > 1 THEN r.min_nights END AS min_stay,
           greatest(r.season_start, v_from) AS a, least(r.season_end, v_to) AS z, (r.observed_at AT TIME ZONE 'America/St_Barthelemy')::date AS read_on
      FROM public.v_unit_rates r
      JOIN island.villa v ON v.villa_key = r.unit_id AND v.superseded_by IS NULL
     WHERE r.season_start <= v_to AND r.season_end >= v_from AND r.currency IN ('USD', 'EUR')
       AND island.rate_rooms(r.season_label, r.bedrooms) = v.bedrooms
  ), money AS (
    SELECT w.villa_id, CASE WHEN bool_or(w.currency = 'USD') THEN 'USD' ELSE 'EUR' END AS currency FROM whole w GROUP BY 1
  ), night AS (
    SELECT DISTINCT ON (w.villa_id, w.a + g.g) w.villa_id, w.currency, w.a + g.g AS night, w.price, w.min_stay, w.read_on
      FROM whole w
      JOIN money m ON m.villa_id = w.villa_id AND m.currency = w.currency
     CROSS JOIN LATERAL generate_series(0, w.z - w.a) g(g)
     ORDER BY w.villa_id, w.a + g.g, w.price, w.min_stay NULLS LAST, w.read_on
  ), run AS (
    SELECT n.*, n.night - row_number() OVER (PARTITION BY n.villa_id, n.price, n.min_stay ORDER BY n.night)::int AS stretch FROM night n
  ), season AS (
    SELECT r.villa_id, r.currency, r.price, r.min_stay, min(r.night) AS a, max(r.night) AS z, min(r.read_on) AS read_on
      FROM run r GROUP BY r.villa_id, r.currency, r.price, r.min_stay, r.stretch
  )
  SELECT s.villa_id, s.currency, min(s.read_on) AS read_on,
         jsonb_agg(jsonb_strip_nulls(jsonb_build_object('from', s.a, 'to', s.z, 'night', s.price, 'min', s.min_stay)) ORDER BY s.a) AS seasons
    FROM season s GROUP BY 1, 2;

  SELECT count(*) INTO v_before FROM island.villa_price;
  SELECT count(*) INTO v_after FROM _price;
  -- a half-loaded read must not empty the list
  IF v_after < v_before * 0.9 AND p ->> 'accept_fewer' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'island_fold_villa_prices: % villas have a price now, this run finds only %; nothing was changed', v_before, v_after;
  END IF;

  INSERT INTO island.villa_price AS k (villa_id, currency, seasons, read_on)
  SELECT o.villa_id, o.currency, o.seasons, o.read_on FROM _price o
  ON CONFLICT (villa_id) DO UPDATE SET currency = EXCLUDED.currency, seasons = EXCLUDED.seasons, read_on = EXCLUDED.read_on, changed_at = now()
   WHERE (k.currency, k.seasons, k.read_on) IS DISTINCT FROM (EXCLUDED.currency, EXCLUDED.seasons, EXCLUDED.read_on);
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  DELETE FROM island.villa_price k WHERE NOT EXISTS (SELECT 1 FROM _price o WHERE o.villa_id = k.villa_id);
  GET DIAGNOSTICS v_removed = ROW_COUNT;

  -- the output check: what the list now says on five nights against the lowest line of the page, both read afresh
  WITH n AS (
    SELECT v_from + d.d AS night FROM unnest(ARRAY[0, 12, 47, 91, 119]) d(d)
  ), page AS (
    SELECT r.unit_id, n.night, min(r.rate_per_night) AS price
      FROM n
      JOIN public.v_unit_rates r ON n.night BETWEEN r.season_start AND r.season_end
      JOIN island.villa v ON v.villa_key = r.unit_id AND v.superseded_by IS NULL AND v.bedrooms = island.rate_rooms(r.season_label, r.bedrooms)
      LEFT JOIN island.villa_price k ON k.villa_id = v.id
     WHERE r.currency = coalesce(k.currency, r.currency)
     GROUP BY 1, 2
  ), list AS (
    SELECT v.villa_key AS unit_id, n.night, (s.s ->> 'night')::numeric AS price
      FROM island.villa_price k
      JOIN island.villa v ON v.id = k.villa_id
     CROSS JOIN LATERAL jsonb_array_elements(k.seasons) s(s)
      JOIN n ON n.night BETWEEN (s.s ->> 'from')::date AND (s.s ->> 'to')::date
  )
  SELECT jsonb_build_object('status', CASE WHEN count(*) > 0 AND count(*) = count(*) FILTER (WHERE page.price = list.price) THEN 'passed' ELSE 'failed' END,
           'compared', count(*), 'differ', count(*) FILTER (WHERE page.price IS DISTINCT FROM list.price),
           'tonight', count(*) FILTER (WHERE n_night = v_from AND list.price IS NOT NULL))
    INTO v_reading
    FROM page FULL JOIN list USING (unit_id, night) CROSS JOIN LATERAL (SELECT night AS n_night) x;
  SELECT v_reading || jsonb_build_object('villas', v_after, 'changed', v_changed, 'removed', v_removed, 'before', v_before,
           'cuts_changed', v_cut, 'cuts_dropped', v_uncut,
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
COMMENT ON FUNCTION public.island_fold_villa_prices(jsonb) IS
  'Fold: island.rate_left_out (the nights on which a published rate is not the price, and why) and island.villa_price (the price a night of every villa for 120 nights) from island.v_rate_latest. Changed rows only. Refuses to drop more than a tenth of the villas unless {"accept_fewer": true}. Ends by holding the list against v_unit_rates and stores that in job_assay_readings. Daily by pg_cron island-fold-villa-prices. service_role only.';
REVOKE ALL ON FUNCTION public.island_fold_villa_prices(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_fold_villa_prices(jsonb) TO service_role;

CREATE VIEW public.v_island_villa_price WITH (security_invoker = true) AS
SELECT v.villa_key AS unit_id,
       k.currency,
       k.seasons,
       k.read_on
  FROM island.villa_price k
  JOIN island.villa v ON v.id = k.villa_id
 WHERE v.superseded_by IS NULL;
COMMENT ON VIEW public.v_island_villa_price IS
  'What a villa costs a night over the next 120 nights, for the villa list: the lowest published rate for the whole villa, by date, as its own page shows it. seasons = [{from, to, night, min?}] by date: first and last night, price a night in currency, shortest stay when over one night. A gap = no published price. read_on = the oldest day the agencies'' rates behind it were read. A villa without a price has no row. Kept in island.villa_price by island_fold_villa_prices(). Reads its tables as the view''s owner: a security_invoker view in here would come back empty for guests.';
REVOKE ALL ON public.v_island_villa_price FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_villa_price TO anon, authenticated, service_role;
ALTER VIEW public.v_island_villa_price RESET (security_invoker);

-- 04:38 UTC = 00:38 on the island, when a new night begins
DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'island-fold-villa-prices';
  PERFORM cron.schedule('island-fold-villa-prices', '38 4 * * *', $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.island_fold_villa_prices()$cmd$);
END
$job$;
SELECT public.job_registry_register('island-fold-villa-prices', 'skylar',
  'Works out what every St Barth villa costs a night for the next 120 nights, so the app''s list can show, filter and sort by it.',
  60000, 2, 0.34, interval '7 days', 0.002,
  'Measured read-only on production 2026-12-30: one read of all rates with their corrections 3.1 s, one of v_unit_rates 2.5 s. A run makes one of the first and two of the second; the rest took 4 s on a copy on a loaded laptop. One run a day.',
  'migration 20261230124500_island_villa_price_by_night', false, 3, 'supabase/migrations/20261230124500_island_villa_price_by_night.sql');

-- the first fold. No rate of the corrected Elan read may keep its left-over dates, and the list must agree with the page
DO $first$
DECLARE v_reading jsonb; v_stray text;
BEGIN
  SELECT string_agg(DISTINCT rp.label, ', ') INTO v_stray
    FROM island.rate_period rp
    JOIN public.properties p ON p.id = rp.property_id AND p.listing_host = 'elan'
   WHERE rp.fetched_at < '2026-12-09 00:00+00'
     AND NOT EXISTS (SELECT 1 FROM island.rate_correction d WHERE d.host = 'elan' AND d.season = lower(btrim(regexp_replace(rp.label, '\s*\d+\s*BR$', '', 'i'))));
  IF v_stray IS NOT NULL THEN RAISE EXCEPTION 'Elan seasons without corrected dates: %', v_stray; END IF;
  v_reading := public.island_fold_villa_prices();
  IF v_reading ->> 'status' IS DISTINCT FROM 'passed' THEN RAISE EXCEPTION 'the villa list and the villa page disagree: %', v_reading; END IF;
  RAISE NOTICE 'island_fold_villa_prices: %', v_reading;
END
$first$;

-- what this leaves undone
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('sbh-villa-prices-read-again', 'The rates behind every St Barth villa price were read from the agencies within the last 45 days.',
   $q$SELECT count(*) FILTER (WHERE read_on < current_date - 45) AS left_n, count(*) AS of_n FROM public.v_island_villa_price$q$,
   'supabase/migrations/20261230124500_island_villa_price_by_night.sql'),
  ('sbh-stay-values-on-corrected-rates', 'No St Barth stay is valued with a rate whose currency or dates island.rate_correction has corrected since.',
   $q$SELECT count(*) FILTER (WHERE EXISTS (SELECT 1 FROM island.rate_correction c WHERE c.host = p.listing_host AND r.fetched_at < c.read_before
               AND (c.currency <> r.currency OR (c.season = lower(btrim(regexp_replace(r.label, '\s*\d+\s*BR$', '', 'i')))
                                                 AND (c.start_on, c.end_on) IS DISTINCT FROM (r.start_on, r.end_on))))) AS left_n, count(*) AS of_n
        FROM island.booking_event_rate b
        JOIN public.properties p ON p.id = b.property_id
        JOIN island.rate_period r ON r.property_id = b.property_id AND r.source = b.rate_source AND r.fetched_at = b.rate_fetched_at AND r.ordinal = b.rate_ordinal$q$,
   'supabase/migrations/20261230124500_island_villa_price_by_night.sql')
ON CONFLICT (key) DO NOTHING;

COMMIT;
