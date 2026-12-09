-- Cited Corvette model-year production for the years the cited index page lists and the table lacked.
--
-- The production table (vehicle_production_data, reviewed by private.card_production_scope_reviews, read by
-- vehicle_card_production_evidence / vehicle_card_scarcity) is the cited production-count table keyed by make, model,
-- year and trim, with the source's URL and wording on every row: no second table. Measured 2026-12-09 on the 10,909 cards
-- with a make, model and year: 765 match a cited row, 230 are selected, the rest yield by rule (384 US-assembly rows
-- whose cars have no VIN and so no proven plant country, 148 variant rows whose cars have no trim, 179 reference-only
-- measures such as sales). 10,100 cards have no cited row at all, mostly 2021-2024 mass-market models for which no maker
-- publishes model-year production.
--
-- The one source on the page of a family that is both large and fully tabulated is the CorvSport index already cited for
-- the 1953-1982 rows: GM's model-year production reports as recorded by the National Corvette Museum and the NCRS. The
-- table carried only 14 of its years. This adds every other year the page gives a number for (1958-62, 66, 71-77, 79-81,
-- 84-2025), read from the page on 2026-12-09; it skips years the table already holds (the page differs from the table on
-- 1965: 23,564 against 23,562, left as it is), the years the page gives no number for (1956, 1964), 1983 (never sold),
-- and 2026 (the page calls it an unofficial VIN tally). The 1984 count includes pre-production cars GM counted as
-- saleable (the page says so); its review carries that as its uncertainty.
-- Each review is measure 'production', model-year period, geography not stated, so the figure is taken as reported (the
-- count is every Corvette built in the model year). Reviews are bound to the row's digest, like every other.
-- REVERT: supabase/rollbacks/20261209031000_card_production_corvette_years_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

WITH src(yr, n) AS (
 VALUES
  (1958, 9168),
  (1959, 9670),
  (1960, 10261),
  (1961, 10939),
  (1962, 14531),
  (1966, 27720),
  (1971, 21801),
  (1972, 27004),
  (1973, 30464),
  (1974, 37502),
  (1975, 38465),
  (1976, 46558),
  (1977, 49213),
  (1979, 53807),
  (1980, 40614),
  (1981, 40606),
  (1984, 51547),
  (1985, 39729),
  (1986, 35109),
  (1987, 30632),
  (1988, 22789),
  (1989, 26412),
  (1990, 23646),
  (1991, 20639),
  (1992, 20479),
  (1993, 21590),
  (1994, 23330),
  (1995, 20742),
  (1996, 21536),
  (1997, 9752),
  (1998, 31084),
  (1999, 33270),
  (2000, 33682),
  (2001, 35627),
  (2002, 35767),
  (2003, 35469),
  (2004, 34064),
  (2005, 37372),
  (2006, 34021),
  (2007, 40561),
  (2008, 35310),
  (2009, 16956),
  (2010, 12194),
  (2011, 13596),
  (2012, 11647),
  (2013, 13466),
  (2014, 37288),
  (2015, 34240),
  (2016, 40689),
  (2017, 32782),
  (2018, 9686),
  (2019, 34822),
  (2020, 20368),
  (2021, 26216),
  (2022, 25831),
  (2023, 53785),
  (2024, 42934),
  (2025, 25835)
)
  INSERT INTO public.vehicle_production_data
    (make, model, year, total_produced, rarity_reason, data_source, source_url, verified_by)
  SELECT 'Chevrolet', 'Corvette', s.yr, s.n,
         CASE WHEN s.yr = 1984 THEN 'scope: all Corvettes built in the model year; the count includes pre-production cars GM counted as saleable (per the source)'
              ELSE 'scope: all Corvettes built in the model year (GM model-year production reports as recorded by the National Corvette Museum and NCRS, per the source)' END,
         'CorvSport - Corvette Production Numbers (All Years)',
         'https://www.corvsport.com/corvette-research/corvette-production-numbers/',
         'card-zone-gaps-20261209'
  FROM src s
  WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_production_data p
                    WHERE lower(p.make) = 'chevrolet' AND lower(p.model) = 'corvette' AND p.year = s.yr AND p.source_url = 'https://www.corvsport.com/corvette-research/corvette-production-numbers/')
;

INSERT INTO private.card_production_scope_reviews
  (production_row_id, source_revision, make_id, model_key, model_year, measure, period_kind, geography, geographic_gate,
   scope_kind, disposition, variant_labels, required_body, uncertainty)
SELECT p.id, private.card_production_revision(p), m.id, 'corvette', p.year, 'production', 'model_year', 'not_stated', 'as_reported',
       'model', 'eligible', ARRAY[]::text[], NULL,
       CASE WHEN p.year = 1984 THEN 'reported; includes pre-production cars counted as saleable' ELSE 'reported' END
FROM public.vehicle_production_data p
JOIN public.canonical_makes m ON lower(m.canonical_name) = 'chevrolet' AND m.is_active
WHERE p.verified_by = 'card-zone-gaps-20261209'
  AND p.source_url = 'https://www.corvsport.com/corvette-research/corvette-production-numbers/'
  AND NOT EXISTS (SELECT 1 FROM private.card_production_scope_reviews r
                  WHERE r.production_row_id = p.id AND r.source_revision = private.card_production_revision(p));

COMMIT;
