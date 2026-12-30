-- Cited model-year production for the Dodge Viper and the Plymouth and Chrysler Prowler.
--
-- vehicle_production_data is the cited production-count table: one row per count, with the source's URL and wording,
-- reviewed by private.card_production_scope_reviews and read by vehicle_card_production_evidence / vehicle_card_scarcity.
-- It held no Viper and no Prowler row, so every one of those cards read "no cited production count". Measured
-- 2026-12-30: 2,415 public Vipers, 595 Plymouth Prowlers and 135 Chrysler Prowlers match a row below by the reader's own
-- family rule.
--
-- Viper: The Viper Registry, "Production Information: By Model Year", read from the page 2026-12-30. It counts U.S.,
-- Canadian and foreign units by body; a year with several bodies is their sum, with the ACRs that a "non ACR" note places
-- inside a body counted once. The 23 years add up to 31,956, the total the registry prints. It built none in 2007, 2011 and
-- 2012, so there is no row for them. A second table (viperclub.de, Produktionszahlen, read the same day) gives the same
-- total for nine of the years; where it differs, its number is carried in the review's uncertainty and shown on the card.
-- The rarity tier is the same under either table in every year but 2013 (1,000 against 999).
-- Prowler: Prowler Owners Association, "Production Figures - As of February 15, 2002 (End of Prowler Production)", read
-- from the archived page 2026-12-30: "Total Built", pilot cars included. The page has one table for 2001, when the car
-- changed badge; its colour rows name the Chrysler ones, so the two badges are added up separately (1,408 and 1,734 of
-- 3,142) and agree with the page's own totals by badge (8,532 and 3,170 of 11,702).
--
-- Left out on purpose: colour, body, market and pilot rows, because four older readers (get_make_model_terminal_by_subject,
-- get_model_market_stats, get_vehicle_rarity_data, compute-vehicle-valuation) take any row for a make, model and year as
-- its total; Ford GT 2005-2006, because about a dozen Mustang GTs are filed as Ford "GT" and would claim its count; and
-- rarity_level, which would move a valuation. One row per make, model and year.
-- Contract: supabase/sql/test_card_production_scope.sql applies this file last. Idempotent.
-- REVERT: supabase/rollbacks/20261230011000_card_production_viper_prowler_years_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TEMP TABLE landing (make text, model text, yr integer, n integer, scope text, geography text, uncertainty text, source text, url text) ON COMMIT DROP;

-- year, count, the bodies it is made of, the second table's count
INSERT INTO landing
SELECT 'Dodge', 'Viper', s.yr, s.n,
       'scope: every Viper built for the model year' || coalesce(': ' || s.bodies, ''),
       'all markets',
       CASE WHEN s.other IS NULL OR s.other = s.n THEN 'reported' ELSE 'a second published table lists ' || to_char(s.other, 'FM9,999') END,
       'The Viper Registry - Production Information by Model Year',
       'https://www.theviperregistry.org/build.php'
  FROM (VALUES
    (1992,  285, NULL, 285),
    (1993, 1043, NULL, 1043),
    (1994, 3083, NULL, 3083),
    (1995, 1577, NULL, 1577),
    (1996, 1887, 'RT/10 721, GTS 1,166', 1887),
    (1997, 1787, 'RT/10 117, GTS 1,670', 1788),
    (1998, 1216, 'RT/10 362, GTS 854', 1216),
    (1999, 1244, 'RT/10 547, GTS 697', 1248),
    (2000, 1775, 'RT/10 839, GTS 936', 1789),
    (2001, 1740, 'RT/10 869, GTS 871', 1751),
    (2002, 1450, 'RT/10 540, GTS 910', 1463),
    (2003, 1875, NULL, 1875),
    (2004, 2435, NULL, 2433),
    (2005, 2011, 'convertible 2,005, coupe 6', 2009),
    (2006, 1869, 'convertible 752, coupe 1,117', 1869),
    (2008, 1596, 'convertible 705, coupe 891', 1579),
    (2009,  660, 'convertible 168, coupe 492', 659),
    (2010,  510, 'convertible 157, coupe 303, ACR-X track car 50', NULL),
    (2013, 1000, 'GTS 782, coupe 218', 999),
    (2014,  985, 'GTS 627, coupe 358', 985),
    (2015,  442, 'coupe 340, GTC 36, GTS 66', 676),
    (2016,  645, 'coupe 152, GTC 185, GTS 18, ACR 290', 590),
    (2017,  841, 'coupe 30, GTC 582, GTS 36, ACR 193', 485)
  ) s(yr, n, bodies, other);

INSERT INTO landing
SELECT s.make, 'Prowler', s.yr, s.n,
       'scope: every ' || s.make || ' Prowler built for the model year, ' || s.pilots || ' pilot cars included',
       'US and Canada',
       CASE WHEN s.yr = 2001 THEN 'added up from the source''s colour rows by badge' ELSE 'reported' END,
       'Prowler Owners Association - Production Figures as of February 15, 2002 (archived)',
       'https://web.archive.org/web/20241211050432/http://www.prowleronline.com/facts.php#production'
  FROM (VALUES
    ('Plymouth', 1997,  457, 61),
    ('Plymouth', 1999, 3921, 21),
    ('Plymouth', 2000, 2746, 22),
    ('Plymouth', 2001, 1408, 11),
    ('Chrysler', 2001, 1734, 4),
    ('Chrysler', 2002, 1436, 5)
  ) s(make, yr, n, pilots);

DO $check$
BEGIN
  IF (SELECT sum(n) FROM landing WHERE model = 'Viper') <> 31956
     OR (SELECT sum(n) FROM landing WHERE model = 'Prowler') <> 11702 THEN
    RAISE EXCEPTION 'the years do not add up to the total each source prints';
  END IF;
END $check$;

INSERT INTO public.vehicle_production_data
  (make, model, year, total_produced, rarity_reason, data_source, source_url, verified_by, verification_date)
SELECT l.make, l.model, l.yr, l.n, l.scope, l.source, l.url, 'production-census-20261230', '2026-12-30'
  FROM landing l
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_production_data p
                    WHERE lower(p.make) = lower(l.make) AND lower(p.model) = lower(l.model) AND p.year = l.yr);

INSERT INTO private.card_production_scope_reviews
  (production_row_id, source_revision, make_id, model_key, model_year, measure, period_kind, geography, geographic_gate,
   scope_kind, disposition, variant_labels, required_body, uncertainty)
SELECT p.id, private.card_production_revision(p), m.id, lower(l.model), l.yr, 'production', 'model_year', l.geography, 'as_reported',
       'model', 'eligible', ARRAY[]::text[], NULL, l.uncertainty
  FROM landing l
  JOIN public.vehicle_production_data p ON p.make = l.make AND p.model = l.model AND p.year = l.yr AND p.source_url = l.url
   AND p.verified_by = 'production-census-20261230'
  JOIN public.canonical_makes m ON lower(m.canonical_name) = lower(l.make) AND m.is_active
 WHERE NOT EXISTS (SELECT 1 FROM private.card_production_scope_reviews r
                    WHERE r.production_row_id = p.id AND r.source_revision = private.card_production_revision(p));

DO $check$
BEGIN
  IF (SELECT count(*) FROM landing) <> (
    SELECT count(*) FROM landing l JOIN public.vehicle_production_data p ON p.make = l.make AND p.model = l.model AND p.year = l.yr AND p.total_produced = l.n
      JOIN private.card_production_scope_reviews r ON r.production_row_id = p.id AND r.source_revision = private.card_production_revision(p)) THEN
    RAISE EXCEPTION 'a landed count has no review, or a row for its make, model and year was already there';
  END IF;
END $check$;
COMMIT;
