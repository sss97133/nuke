-- Vehicle parse-defect gauge (20261213031100): one row per defect class, listing kind and day over the public vehicles.
--
-- WHY. Owner, 2026-12-12: "find the data thats been badly parsed and clean refine it." Measured that night over
-- 1,189,061 public vehicles: 12,209 with no model, 10,181 with no year, 6,574 with no make, 5,775 priced under $500,
-- 2,912 with a year leading the model, 1,449 with listing words in the model. Nothing stored these counts, so no repair
-- could be read as a falling number.
--
-- ROWS.
--  1. vehicle_parse_defect_classes(year, make, model, vin, sale_price, url): the predicates, in one place. The daily
--     recorder and every repair's target query read this function, so "before" and "after" are the same test.
--     The twelve record-level classes are the ones measured on 2026-12-12 (same expressions). One refined class,
--     year_in_url_unparsed, counts the rows whose year is unknown while the listing URL carries one (BaT replicas
--     and customs have no year at the source: unknown is their answer, and they stay out of the refined class).
--  2. vehicle_parse_defect_daily (day, defect_class, listing_kind) -> rows, population. Split by listing_kind because
--     about half of the low-price, no-year and junk-make rows are automobilia already typed non_vehicle_item; a lot
--     moved to that kind leaves the 'vehicle' row and joins the other.
--  3. record_vehicle_parse_defects(day): the writer (one pass over the public rows, upsert per day).
--  4. cron vehicle-parse-defects, daily 11:17 UTC.
-- Known floor, by class (rows that are right as stored and will not fall): bad_vin holds Japanese-market and other
-- grey-market chassis numbers (Cars & Bids, BaT); year_in_model holds BMW 2002, Datsun 2000, Alfa Romeo 1900/2000;
-- bad_year holds the horse-drawn hearses and the 1884 De Dion.
-- Revert: cron.unschedule('vehicle-parse-defects'); DROP FUNCTION record_vehicle_parse_defects(date),
-- vehicle_parse_defect_classes(integer,text,text,text,numeric,text); DROP TABLE vehicle_parse_defect_daily.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.vehicle_parse_defect_classes(
  p_year integer, p_make text, p_model text, p_vin text, p_sale_price numeric, p_url text)
RETURNS text[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $fn$
  SELECT array_remove(ARRAY[
    CASE WHEN nullif(btrim(p_make), '') IS NULL THEN 'no_make' END,
    CASE WHEN nullif(btrim(p_model), '') IS NULL THEN 'no_model' END,
    CASE WHEN p_year IS NULL THEN 'no_year' END,
    CASE WHEN p_year < 1885 OR p_year > 2028 THEN 'bad_year' END,
    CASE WHEN length(p_model) > 60 THEN 'long_model' END,
    CASE WHEN p_model ~* '(for sale|\$[0-9]|sold|no reserve|miles|owner|http|[0-9]{4,}-mile)' THEN 'listing_words_in_model' END,
    CASE WHEN p_make ~ '^[0-9]' OR p_make ~* '^(the|a|an|my|one|rare|clean|classic|custom|used|new)$' OR length(p_make) > 25
         THEN 'junk_make' END,
    CASE WHEN p_model ILIKE p_make || ' %' THEN 'make_repeated_in_model' END,
    CASE WHEN p_model ~ '^(19|20)[0-9]{2}\M' THEN 'year_in_model' END,
    CASE WHEN p_sale_price > 0 AND p_sale_price < 500 THEN 'price_under_500' END,
    CASE WHEN p_sale_price > 30000000 THEN 'price_over_30m' END,
    CASE WHEN p_year >= 1981 AND length(p_vin) <> 17 THEN 'vin_not_17_on_1981_plus' END,
    CASE WHEN p_year IS NULL AND p_url ~ '[/-](18[89][0-9]|19[0-9]{2}|20[0-2][0-9])([/-]|$)' THEN 'year_in_url_unparsed' END
  ], NULL)
$fn$;
COMMENT ON FUNCTION public.vehicle_parse_defect_classes(integer, text, text, text, numeric, text) IS
  'Record-level parse defect classes of one vehicle row (no_make, no_model, no_year, bad_year, long_model, listing_words_in_model, junk_make, make_repeated_in_model, year_in_model, price_under_500, price_over_30m, vin_not_17_on_1981_plus, year_in_url_unparsed). Read by record_vehicle_parse_defects and by each repair''s target query.';

CREATE TABLE IF NOT EXISTS public.vehicle_parse_defect_daily (
  day          date        NOT NULL,
  defect_class text        NOT NULL,
  listing_kind text        NOT NULL,
  rows         integer     NOT NULL,
  population   integer     NOT NULL,
  measured_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (day, defect_class, listing_kind)
);
COMMENT ON TABLE public.vehicle_parse_defect_daily IS
  'Daily count of public vehicles (is_public, not deleted, not merged) in each parse defect class of vehicle_parse_defect_classes, per listing_kind (grain: day, defect_class, listing_kind). rows = vehicles in the class, population = public vehicles of that listing_kind that day. Written only by record_vehicle_parse_defects (cron vehicle-parse-defects, daily). Each count should fall as extractors and rules are repaired.';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.day IS 'UTC day of the measurement.';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.defect_class IS 'Class name returned by vehicle_parse_defect_classes.';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.listing_kind IS 'vehicles.listing_kind of the counted rows (vehicle or non_vehicle_item).';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.rows IS 'Public vehicles of this listing_kind in the class.';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.population IS 'All public vehicles of this listing_kind at the measurement (the denominator).';
COMMENT ON COLUMN public.vehicle_parse_defect_daily.measured_at IS 'When the pass that wrote the row ran.';
ALTER TABLE public.vehicle_parse_defect_daily ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_parse_defect_daily FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.record_vehicle_parse_defects(p_day date DEFAULT (now() AT TIME ZONE 'utc')::date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE v_n integer;
BEGIN
  WITH counted AS (
    SELECT coalesce(v.listing_kind, 'vehicle') AS listing_kind, c.cls, count(*)::integer AS n
      FROM public.vehicles v
     CROSS JOIN LATERAL unnest(public.vehicle_parse_defect_classes(v.year, v.make, v.model, v.vin, v.sale_price,
              coalesce(v.discovery_url, v.listing_url, v.platform_url, v.bat_auction_url)) || ARRAY['_population']) AS c(cls)
     WHERE v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     GROUP BY 1, 2),
  pop AS (SELECT listing_kind, n FROM counted WHERE cls = '_population'),
  classes AS (
    SELECT unnest(ARRAY['no_make','no_model','no_year','bad_year','long_model','listing_words_in_model','junk_make',
                        'make_repeated_in_model','year_in_model','price_under_500','price_over_30m',
                        'vin_not_17_on_1981_plus','year_in_url_unparsed']) AS cls)
  INSERT INTO public.vehicle_parse_defect_daily (day, defect_class, listing_kind, rows, population, measured_at)
  SELECT p_day, k.cls, pop.listing_kind, coalesce(c.n, 0), pop.n, now()
    FROM pop CROSS JOIN classes k
    LEFT JOIN counted c ON c.listing_kind = pop.listing_kind AND c.cls = k.cls
  ON CONFLICT (day, defect_class, listing_kind)
  DO UPDATE SET rows = EXCLUDED.rows, population = EXCLUDED.population, measured_at = EXCLUDED.measured_at;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;
COMMENT ON FUNCTION public.record_vehicle_parse_defects(date) IS
  'Counts the public vehicles in each parse defect class per listing_kind and upserts the day''s rows in vehicle_parse_defect_daily. One read pass over vehicles; run by cron vehicle-parse-defects.';
REVOKE ALL ON FUNCTION public.record_vehicle_parse_defects(date) FROM PUBLIC, anon, authenticated;

DO $cron$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'vehicle-parse-defects';
  PERFORM cron.schedule('vehicle-parse-defects', '17 11 * * *',
    $job$SET client_min_messages = error; SET statement_timeout = '170s'; SELECT public.record_vehicle_parse_defects();$job$);
END $cron$;

COMMIT;

-- the first reading (the baseline every repair is measured against)
SET statement_timeout = '170s';
SELECT public.record_vehicle_parse_defects();
RESET statement_timeout;
