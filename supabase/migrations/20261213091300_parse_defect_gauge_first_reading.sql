-- vehicle_parse_defect_daily keeps the day's first reading; a new class counts rare makes with no canonical make.
--
--   * record_vehicle_parse_defects replaced the day's row on a second run, so the 2026-12-13 03:21 UTC baseline (taken
--     before 8,206 corrections) would have been erased by the 11:17 UTC cron. first_rows / first_measured_at now hold
--     the first reading of the day and are never updated; rows / measured_at hold the latest.
--   * rare_make_no_canonical: a public row whose make text is held by one or two public rows and has no
--     canonical_make_id. Measured 2026-12-13 07:36 UTC on vehicle-kind rows: 11,100+ rows under ~9,600 make texts,
--     led by facebook_marketplace (4,214), mecum (2,345) and bonhams (1,547); 97% have no canonical make. Most are a
--     title or a lot name read into make ("Abbott And Costello", "/1906 Daimler 30/40hp Tourer").
-- Still one read pass over vehicles (the pass is kept in a CTE and counted twice).
-- Reversal: restore record_vehicle_parse_defects from 20261213031100; drop the two columns.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

BEGIN;

ALTER TABLE public.vehicle_parse_defect_daily
  ADD COLUMN IF NOT EXISTS first_rows integer,
  ADD COLUMN IF NOT EXISTS first_measured_at timestamptz;
UPDATE public.vehicle_parse_defect_daily SET first_rows = rows, first_measured_at = measured_at WHERE first_rows IS NULL;
COMMENT ON COLUMN public.vehicle_parse_defect_daily.first_rows IS
  'The count at the day''s first reading (first_measured_at); never updated. rows is the latest reading of the day.';

CREATE OR REPLACE FUNCTION public.record_vehicle_parse_defects(p_day date DEFAULT (now() AT TIME ZONE 'utc')::date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE v_n integer;
BEGIN
  WITH pass AS MATERIALIZED (
    SELECT coalesce(v.listing_kind, 'vehicle') AS listing_kind,
           public.vehicle_parse_defect_classes(v.year, v.make, v.model, v.vin, v.sale_price,
             coalesce(v.discovery_url, v.listing_url, v.platform_url, v.bat_auction_url)) AS classes,
           nullif(btrim(v.make), '') AS make, v.canonical_make_id IS NULL AS no_canonical
      FROM public.vehicles v
     WHERE v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL),
  rare AS (SELECT make FROM pass WHERE make IS NOT NULL GROUP BY make HAVING count(*) <= 2),
  counted AS (
    SELECT p.listing_kind, c.cls, count(*)::integer AS n
      FROM pass p CROSS JOIN LATERAL unnest(p.classes || ARRAY['_population']) AS c(cls)
     GROUP BY 1, 2
    UNION ALL
    SELECT p.listing_kind, 'rare_make_no_canonical', count(*)::integer
      FROM pass p JOIN rare r ON r.make = p.make
     WHERE p.no_canonical
     GROUP BY 1),
  pop AS (SELECT listing_kind, n FROM counted WHERE cls = '_population'),
  classes AS (
    SELECT unnest(ARRAY['no_make','no_model','no_year','bad_year','long_model','listing_words_in_model','junk_make',
                        'make_repeated_in_model','year_in_model','price_under_500','price_over_30m',
                        'vin_not_17_on_1981_plus','year_in_url_unparsed','rare_make_no_canonical']) AS cls)
  INSERT INTO public.vehicle_parse_defect_daily (day, defect_class, listing_kind, rows, population, measured_at, first_rows, first_measured_at)
  SELECT p_day, k.cls, pop.listing_kind, coalesce(c.n, 0), pop.n, now(), coalesce(c.n, 0), now()
    FROM pop CROSS JOIN classes k
    LEFT JOIN counted c ON c.listing_kind = pop.listing_kind AND c.cls = k.cls
  ON CONFLICT (day, defect_class, listing_kind)
  DO UPDATE SET rows = EXCLUDED.rows, population = EXCLUDED.population, measured_at = EXCLUDED.measured_at;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;
COMMENT ON FUNCTION public.record_vehicle_parse_defects(date) IS
  'Counts the public vehicles in each parse defect class per listing_kind and upserts the day''s rows in vehicle_parse_defect_daily: first_rows keeps the day''s first reading, rows the latest. One read pass over vehicles; run by cron vehicle-parse-defects.';
REVOKE ALL ON FUNCTION public.record_vehicle_parse_defects(date) FROM PUBLIC, anon, authenticated;

COMMIT;
