-- The feed's shelves carry names a car person knows.
--
-- Read on production 2026-12-25: the app shows card_dress_tiers.cabinet_label as is, on the row of shelves above the
-- feed, over the first car of a shelf and on a car's label (readers card_cabinets, card_cohort). The names were
-- "Top case", "Premium case", "Foil case", "Open shelf" and "Commons", which only a card shop uses. A shelf is earned
-- by price, age and how few were built (card_dress_points). A 12% page sample of vehicle_card_cohort (317,844 rows) held:
--   1  all built before 1975, 77% priced in the market's top 3%
--   2  76% before 1975, 88% in the top 10%
--   3  53% before 1975, plus the most expensive modern cars; middle price about $100,000
--   4  35% before 1975, 20% more over 25 years old; middle price about $45,000
--   5  2% before 1975, 77% under the market's middle price or without one
-- After: "Top cars", "High-end cars", "Collector cars", "Enthusiast cars", "Everyday cars". Only the words change: the
-- order, the points and every car's shelf stay. The app stores a picked shelf by number, never by name.
--
-- Tables touched: public.card_dress_tiers, one column of five rule rows.
-- REVERT: set cabinet_label back to the old names above, by cabinet number.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
DECLARE
  names text;
BEGIN
  SELECT string_agg(t.cabinet || ' ' || t.cabinet_label, ', ' ORDER BY t.cabinet) INTO names FROM public.card_dress_tiers t;
  IF names IS DISTINCT FROM '1 Top case, 2 Premium case, 3 Foil case, 4 Open shelf, 5 Commons'
     AND names IS DISTINCT FROM '1 Top cars, 2 High-end cars, 3 Collector cars, 4 Enthusiast cars, 5 Everyday cars' THEN
    RAISE EXCEPTION 'shelf names changed since 2026-12-25 (%): check them before renaming', coalesce(names, 'none');
  END IF;
END $$;

UPDATE public.card_dress_tiers t
   SET cabinet_label = n.label
  FROM (VALUES (1, 'Top cars'), (2, 'High-end cars'), (3, 'Collector cars'), (4, 'Enthusiast cars'), (5, 'Everyday cars'))
       AS n(cabinet, label)
 WHERE t.cabinet = n.cabinet
   AND t.cabinet_label IS DISTINCT FROM n.label;

COMMIT;
