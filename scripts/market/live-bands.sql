-- Title -> BaT model page (cohort), learned from the archive. Reused for backtest and live.
CREATE OR REPLACE TEMP MACRO title_year(t) AS try_cast(regexp_extract(t, '\b((?:19|20)\d{2})\b', 1) AS INTEGER);
CREATE OR REPLACE TEMP MACRO after_year(t) AS trim(regexp_extract(t, '\b(?:19|20)\d{2}\b\s+(.*)$', 1));
CREATE OR REPLACE TEMP TABLE known_makes AS
  SELECT make, lower(make) AS lmake, length(make) AS len FROM (SELECT DISTINCT make FROM lots WHERE make IS NOT NULL AND length(make) > 1);
-- candidate pool: archive lots with a model page. Cars are matched first; motorcycles and other vehicles are in the
-- pool only for a title no car page matches (cars_only = false).
CREATE OR REPLACE TEMP TABLE pool AS
  SELECT slug, year, lower(make) AS lmake, lower(model) AS lmodel, cohort, end_ts, kind
  FROM lots JOIN sales USING (slug) WHERE kind <> 'parts' AND cohort IS NOT NULL AND make IS NOT NULL AND model IS NOT NULL;
CREATE OR REPLACE TEMP MACRO map_cohorts(targets, cars_only) AS TABLE
WITH t AS (
  SELECT *, title_year(title) AS ty, lower(after_year(title)) AS rest FROM query_table(targets)
), m AS (   -- the longest known make the post-year text starts with
  SELECT t.*, k.lmake, row_number() OVER (PARTITION BY t.key ORDER BY k.len DESC) AS rn
  FROM t JOIN known_makes k ON starts_with(t.rest, k.lmake || ' ')
), tm AS (
  SELECT key, ty, lmake, trim(substr(rest, length(lmake) + 2)) AS lmodel_t FROM m WHERE rn = 1
), cand AS (   -- same make, year within 3, same first model word; score = leading words in common
  SELECT tm.key, p.cohort, p.year, tm.ty,
         (SELECT count(*) FROM (SELECT unnest(string_split(tm.lmodel_t, ' ')) w, generate_subscripts(string_split(tm.lmodel_t, ' '), 1) i) a
            JOIN (SELECT unnest(string_split(p.lmodel, ' ')) w, generate_subscripts(string_split(p.lmodel, ' '), 1) i) b USING (i, w)) AS lead_words
  FROM tm JOIN pool p ON p.lmake = tm.lmake AND abs(p.year - tm.ty) <= 3
   AND split_part(p.lmodel, ' ', 1) = split_part(tm.lmodel_t, ' ', 1)
   AND (p.slug <> tm.key) AND (p.kind = 'car' OR NOT cars_only)
), best AS (
  SELECT key, max(lead_words) AS bw FROM cand GROUP BY key
), votes AS (
  SELECT c.key, c.cohort, count(*) AS n, sum(CASE WHEN c.year = c.ty THEN 1 ELSE 0 END) AS same_year
  FROM cand c JOIN best b ON b.key = c.key AND c.lead_words = b.bw GROUP BY ALL
), ranked AS (
  SELECT *, n::DOUBLE / sum(n) OVER (PARTITION BY key) AS share,
         sum(same_year) OVER (PARTITION BY key) AS n_same_year,
         same_year::DOUBLE / nullif(sum(same_year) OVER (PARTITION BY key), 0) AS share_same_year,
         row_number() OVER (PARTITION BY key ORDER BY same_year DESC, n DESC, cohort) AS r
  FROM votes
)
SELECT key, cohort, n AS votes, round(share, 3) AS share, n_same_year, round(share_same_year, 3) AS share_same_year FROM ranked WHERE r = 1;

-- Title-only features: what a live lot's title and BaT's live page give before the lot page is read.
CREATE OR REPLACE TEMP MACRO title_drive(t) AS CASE
  WHEN regexp_matches(lower(t), '4x4|4×4|\b4wd\b|\bawd\b|four-wheel|\bk[0-9]{1,4}\b|\bv[0-9]{2}\b') THEN '4wd'
  WHEN regexp_matches(lower(t), '\bc[0-9]{2,4}\b|\br[0-9]{2}\b|\b2wd\b|\brwd\b') THEN '2wd' END;
CREATE OR REPLACE TEMP MACRO title_miles(t) AS CASE
  WHEN regexp_matches(t, '([0-9][0-9,.]*)k-Mile') THEN try_cast(replace(regexp_extract(t, '([0-9][0-9,.]*)k-Mile', 1), ',', '') AS DOUBLE) * 1000
  WHEN regexp_matches(t, '([0-9][0-9,]*)-Mile') THEN try_cast(replace(regexp_extract(t, '([0-9][0-9,]*)-Mile', 1), ',', '') AS DOUBLE) END;
CREATE OR REPLACE TEMP MACRO title_trans(t) AS CASE
  WHEN regexp_matches(t, '\b[3-7]-Speed\b') AND NOT regexp_matches(lower(t), 'automatic|auto\b') THEN 'manual'
  WHEN regexp_matches(lower(t), 'automatic') THEN 'auto' END;

-- Model words: the first 1-4 words after the make ("360 challenge stradale ..."), compared position by position.
CREATE OR REPLACE TEMP MACRO pfx(m, k) AS CASE WHEN len(string_split(m, ' ')) >= k THEN array_to_string(string_split(m, ' ')[1:k], ' ') END;

-- Live lots (live-bands.mjs fills in __LIVE_TSV__, __BANDS_CSV__ and __NOW__, the board's synced_at) -> model page ->
-- CompBase band as of that read.
-- BaT's titles can arrive with HTML entities ("4&#215;4"), which the 4x4 filter and the word match cannot read.
CREATE OR REPLACE TEMP TABLE live AS
  SELECT vid AS key, replace(replace(replace(replace(title, '&#215;', '×'), '&#8217;', '’'), '&#8242;', '′'), '&amp;', '&') AS title, try_cast(bid AS DOUBLE) AS bid, nr = 'true' AS no_reserve
  FROM read_csv('__LIVE_TSV__', delim = '\t', header = false, quote = '',
                columns = {'vid': 'VARCHAR', 'bid': 'VARCHAR', 'nr': 'VARCHAR', 'title': 'VARCHAR'});
CREATE OR REPLACE TEMP TABLE live_map AS SELECT * FROM map_cohorts('live', true);
CREATE OR REPLACE TEMP TABLE live_map_any AS SELECT * FROM map_cohorts('live', false);
CREATE OR REPLACE TEMP TABLE live_words AS
WITH r AS (SELECT key, lower(after_year(title)) AS rest FROM live),
m AS (SELECT r.key, k.lmake, trim(substr(r.rest, length(k.lmake) + 2)) AS lm, row_number() OVER (PARTITION BY r.key ORDER BY k.len DESC) AS rn
      FROM r JOIN known_makes k ON starts_with(r.rest, k.lmake || ' '))
SELECT key, lmake, pfx(lm, 1) AS t1, pfx(lm, 2) AS t2, pfx(lm, 3) AS t3, pfx(lm, 4) AS t4 FROM m WHERE rn = 1;
CREATE OR REPLACE TEMP TABLE comp_words AS
  SELECT slug, pfx(lower(model), 1) AS m1, pfx(lower(model), 2) AS m2, pfx(lower(model), 3) AS m3, pfx(lower(model), 4) AS m4
  FROM lots WHERE model IS NOT NULL;
-- Every sold vehicle lot. comp_base holds the cars that have a model page; the rest (motorcycles, other vehicles, cars
-- without a page) are read here with comp_base's own rules (scripts/bat-archive.sql).
CREATE OR REPLACE TEMP TABLE comps_all AS
  SELECT c.slug, c.cohort, c.end_ts, c.price, c.year, c.drive, c.trans, c.miles, c.no_reserve, lower(l.make) AS lmake, true AS car_page
  FROM comp_base c JOIN lots l USING (slug)
  UNION ALL
  SELECT l.slug, l.cohort, s.end_ts, coalesce(ls.sale_record_amount, s.reported_sale_usd)::DOUBLE, l.year,
         coalesce(title_drive(l.title), CASE WHEN l.drivetrain IN ('4WD', 'AWD') THEN '4wd' WHEN l.drivetrain IN ('RWD', 'FWD') THEN '2wd' END),
         CASE WHEN l.transmission ILIKE '%manual%' THEN 'manual' WHEN l.transmission ILIKE '%automatic%' THEN 'auto' END,
         CASE WHEN l.mileage_unit = 'kilometers' THEN l.mileage * 0.621371 WHEN l.mileage_unit = 'miles' THEN l.mileage END,
         s.no_reserve, lower(l.make), false
  FROM lots l JOIN v_catalog_results s USING (slug) LEFT JOIN lot_stats ls USING (slug)
  WHERE s.sold AND l.kind <> 'parts' AND l.make IS NOT NULL AND l.model IS NOT NULL
    AND coalesce(ls.sale_record_amount, s.reported_sale_usd) > 0 AND NOT EXISTS (SELECT 1 FROM comp_base c WHERE c.slug = l.slug);

-- Model version 31: the page's comps, weighted toward the lot's own variant. lw = leading model words shared with the
-- title; the variant is the most specific level holding >= 5 effective comps, and the rest of the page together carries
-- at most half the variant's weight (a 360 Challenge Stradale is priced mostly from Challenge Stradales, not Modenas).
-- Backtest, 10,065 cars sold 2026-06-27..09-26 priced from earlier sales with title-only features, v30 (page) -> v31:
-- 80% band caught 77.6% -> 77.5%, 50% band 48.6% -> 49.3%, width 1.16 -> 1.09, median miss 27.3% -> 25.5%, sold above
-- 2x the middle 6.5% -> 5.6%; on the 900 whose variant is under 10% of its page, median miss 33.6% -> 29.6%.
--
-- Where the comps come from (basis). The first one that holds enough comps prices the lot; none of them reads its bids.
--   1 page            one car page holds >= 60% of the title's matches
--   2 page_same_year  no page does, but one holds >= 60% of the matches of the same model year (3 or more of them):
--                     two generations share a name (a 2012 Cayenne Turbo) and the year tells them apart
--   3 page_any_kind   no car page matches and one page does once motorcycles and other vehicles are in the pool
--   4 model_words     same make and first model word, year within 5, on any page; needs two model words and 10 effective comps
-- Chosen on 14,640 lots closed 2026-07..09, scored once on 11,139 closed 2026-10-01..12-29, each priced as of 7 days
-- before its close: lots with a value 81.5% -> 92.2%. Held-out sales inside the range / above its top / median miss:
-- basis 1: 78.0% / 8.3% / 26.7% (6,803); bases 2-4: 77.8% / 7.6% / 27.6% (943). Tried and refused on the tuning
-- quarter: make and year alone (65% inside, 69% miss), 3 to 5 effective comps (56% inside).
COPY (
  WITH t AS (SELECT l.*, title_year(l.title) AS ty, title_drive(l.title) AS td, title_miles(l.title) AS tmi,
                    title_trans(l.title) AS ttr, w.lmake, w.t1, w.t2, w.t3, w.t4
             FROM live l LEFT JOIN live_words w USING (key)),
  sources AS (SELECT key, CASE WHEN share >= 0.6 THEN 1 ELSE 2 END AS b, cohort, share
              FROM live_map WHERE share >= 0.6 OR (share_same_year >= 0.6 AND n_same_year >= 3)
              UNION ALL
              SELECT a.key, 3, a.cohort, a.share FROM live_map_any a ANTI JOIN live_map c USING (key) WHERE a.share >= 0.6),
  from_comps AS (SELECT s.key, s.b, c.slug FROM sources s JOIN comps_all c ON c.cohort = s.cohort AND (c.car_page OR s.b = 3)
                 UNION ALL
                 SELECT t.key, 4, c.slug FROM t JOIN comp_words cw ON cw.m1 = t.t1
                 JOIN comps_all c ON c.slug = cw.slug AND c.lmake = t.lmake AND abs(c.year - t.ty) <= 5),
  pairs AS (SELECT t.key, f.b, c.price,
                   comp_weight(epoch(TIMESTAMPTZ '__NOW__') - epoch(c.end_ts), t.td, c.drive, t.ty, c.year, t.tmi, c.miles, t.ttr, c.trans,
                               NULL, NULL, t.no_reserve, c.no_reserve, NULL, 1, NULL, 1) AS w,
                   CASE WHEN cw.m4 = t.t4 THEN 4 WHEN cw.m3 = t.t3 THEN 3 WHEN cw.m2 = t.t2 THEN 2 WHEN cw.m1 = t.t1 THEN 1 ELSE 0 END AS lw
            FROM from_comps f JOIN t USING (key) JOIN comps_all c ON c.slug = f.slug AND c.end_ts >= TIMESTAMPTZ '__NOW__' - INTERVAL 10 YEAR
                                    AND (t.td IS NULL OR c.drive IS NULL OR c.drive = t.td)
                   LEFT JOIN comp_words cw ON cw.slug = c.slug),
  levels AS (SELECT p.key, p.b, L.L, power(sum(p.w), 2) / sum(p.w * p.w) AS n_eff
             FROM pairs p JOIN (SELECT unnest([1, 2, 3, 4]) AS L) L ON p.lw >= L.L WHERE p.w > 0 GROUP BY ALL),
  best AS (SELECT key, b, max(L) FILTER (WHERE n_eff >= 5) AS lvl FROM levels GROUP BY ALL),
  tagged AS (SELECT p.key, p.b, p.price, p.w, b.lvl IS NULL OR p.lw >= b.lvl AS in_variant FROM pairs p LEFT JOIN best b USING (key, b) WHERE p.w > 0),
  sums AS (SELECT key, b, sum(w) FILTER (WHERE in_variant) AS wv, sum(w) FILTER (WHERE NOT in_variant) AS wo FROM tagged GROUP BY ALL),
  weighted AS (SELECT t.key, t.b, t.price, t.w * CASE WHEN t.in_variant THEN 1.0 ELSE least(1.0, 0.5 * s.wv / s.wo) END AS w
               FROM tagged t JOIN sums s USING (key, b)),
  cum AS (SELECT *, sum(w) OVER (PARTITION BY key, b ORDER BY price ROWS UNBOUNDED PRECEDING) / sum(w) OVER (PARTITION BY key, b) AS cf
          FROM weighted),
  band AS (SELECT key, b, count(*) AS n_comps, power(sum(w), 2) / sum(w * w) AS n_eff,
                  min(price) FILTER (WHERE cf >= 0.10) AS p10, min(price) FILTER (WHERE cf >= 0.25) AS p25,
                  min(price) FILTER (WHERE cf >= 0.50) AS p50, min(price) FILTER (WHERE cf >= 0.75) AS p75,
                  min(price) FILTER (WHERE cf >= 0.90) AS p90
           FROM cum GROUP BY ALL)
  -- share is the page's share of all the title's matches on every basis: under 0.6 marks basis 2, no cohort marks basis 4
  SELECT b.key AS vehicle_id, ['page', 'page_same_year', 'page_any_kind', 'model_words'][b.b] AS basis,
         s.cohort, s.share, b.n_comps, round(b.n_eff, 1) AS n_eff, b.p10, b.p25, b.p50, b.p75, b.p90, l.bid,
         coalesce(bs.lvl, 0) AS variant_level,
         replace(CASE bs.lvl WHEN 4 THEN w.t4 WHEN 3 THEN w.t3 WHEN 2 THEN w.t2 WHEN 1 THEN w.t1 END, ',', ' ') AS variant_words
  FROM band b JOIN live l USING (key) LEFT JOIN sources s USING (key, b) LEFT JOIN best bs USING (key, b) LEFT JOIN live_words w USING (key)
  -- under 5 effective comps (10 and two model words for basis 4): "not priced yet", no band
  WHERE b.n_eff >= 5 AND (b.b < 4 OR (b.n_eff >= 10 AND bs.lvl >= 2))
  QUALIFY row_number() OVER (PARTITION BY b.key ORDER BY b.b) = 1
) TO '__BANDS_CSV__' (HEADER);
