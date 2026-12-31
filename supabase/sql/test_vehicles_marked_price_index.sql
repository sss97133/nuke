-- Disposable PG17 only. Synthetic rows. The index builds twice without harm, holds only marked, public, priced rows, and
-- answers a make's marked prices alone; the undo removes it.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
END $$;
CREATE TABLE public.vehicles(id bigserial PRIMARY KEY, make text, model text, year integer, sale_price integer, sold_price integer,
  canonical_sold_price numeric, canonical_outcome text, listing_kind text, is_public boolean, deleted_at timestamptz, pad text);
INSERT INTO public.vehicles(make, model, year, sale_price, listing_kind, is_public, deleted_at, pad)
SELECT 'Make' || g % 20, 'Model' || g % 7, 1950 + g % 60, 400 + g % 5000, CASE WHEN g % 50 = 0 THEN 'non_vehicle_item' WHEN g % 3 = 0 THEN NULL ELSE 'vehicle' END,
       g % 11 <> 0, CASE WHEN g % 13 = 0 THEN now() END, repeat('x', 300) FROM generate_series(1, 40000) g;
\ir ../migrations/20261231005845_vehicles_marked_price_index.sql
\ir ../migrations/20261231005845_vehicles_marked_price_index.sql
VACUUM ANALYZE public.vehicles;
DO $$
DECLARE plan text := ''; r record; from_index bigint; from_rows bigint;
BEGIN
  FOR r IN EXECUTE $q$EXPLAIN SELECT COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)), count(*) FROM public.vehicles WHERE is_public AND deleted_at IS NULL
    AND listing_kind = 'non_vehicle_item' AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500 AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000 AND make = 'Make0' GROUP BY 1$q$ LOOP plan := plan || r."QUERY PLAN" || E'\n'; END LOOP;
  IF plan NOT LIKE '%Index Only Scan using idx_vehicles_public_price_not_a_vehicle%' THEN RAISE EXCEPTION 'FAIL: %', plan; END IF;
  SELECT count(*) INTO from_index FROM public.vehicles WHERE is_public AND deleted_at IS NULL AND listing_kind = 'non_vehicle_item'
    AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) > 500 AND COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) < 10000000 AND make = 'Make0';
  SELECT count(*) FILTER (WHERE is_public AND deleted_at IS NULL AND listing_kind = 'non_vehicle_item' AND sale_price > 500) INTO from_rows
    FROM public.vehicles WHERE make = 'Make0';
  IF from_index = 0 OR from_index <> from_rows THEN RAISE EXCEPTION 'FAIL: % from the index, % from the rows', from_index, from_rows; END IF;
  RAISE NOTICE 'PASS';
END $$;
\ir ../rollbacks/20261231005845_vehicles_marked_price_index_down.sql
DO $$ BEGIN IF to_regclass('public.idx_vehicles_public_price_not_a_vehicle') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: undo'; END IF; END $$;
