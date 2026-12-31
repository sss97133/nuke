-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicles_public_year_newest_index -f this-file.sql
-- Contract for 20261231005500_vehicles_public_year_newest_index.sql: an INVALID index is refused and left alone, the undo removes
-- it, the build makes a valid one, a repeat is safe, the year search (its query as sent on 2026-12-31) reads it, and every
-- page of every year keeps its cars and their order, equal times and a missing time included.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int4, make text, model text, listing_kind text, is_public bool, deleted_at timestamptz, created_at timestamptz DEFAULT now(), pad text);
CREATE INDEX idx_vehicles_created_at_id ON public.vehicles (created_at, id);
INSERT INTO public.vehicles
SELECT md5(i::text)::uuid, CASE WHEN i % 500 = 0 THEN 1938 ELSE 1960 + i % 60 END, CASE WHEN i % 97 > 0 THEN 'Ford' END, 'M' || i % 7,
  CASE i % 13 WHEN 0 THEN 'non_vehicle_item' WHEN 1 THEN 'vehicle' END, i % 11 > 0, CASE WHEN i % 17 = 0 THEN now() END,
  CASE WHEN i % 401 > 0 THEN timestamptz '2026-01-01' + (i / 40) * interval '1 minute' END, repeat('x', 300)
FROM generate_series(1, 60000) i;
ANALYZE public.vehicles;
CREATE FUNCTION public.year_page(p_year int, p_offset int) RETURNS TABLE(id uuid) LANGUAGE plpgsql STABLE AS $f$
BEGIN
  RETURN QUERY EXECUTE format('SELECT id FROM public.vehicles WHERE is_public = true AND deleted_at IS NULL
    AND (listing_kind IS NULL OR listing_kind <> ''non_vehicle_item'') AND year = %s AND make IS NOT NULL AND model IS NOT NULL
    ORDER BY created_at DESC, id DESC LIMIT 21 OFFSET %s', p_year, p_offset);
END $f$;
CREATE TEMP TABLE before_index AS
SELECT y, o, array(SELECT id FROM public.year_page(y, o)) ids FROM (SELECT 1938 y UNION SELECT generate_series(1960, 2019)) ys, (VALUES (0), (20)) os(o);

CREATE INDEX CONCURRENTLY idx_vehicles_public_year_newest ON public.vehicles (year, created_at DESC, id DESC) WHERE is_public = true AND deleted_at IS NULL;
UPDATE pg_index SET indisvalid = false WHERE indexrelid = 'public.idx_vehicles_public_year_newest'::regclass; -- what an interrupted build leaves
\set ON_ERROR_STOP off
\ir ../migrations/20261231005500_vehicles_public_year_newest_index.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF (SELECT indisvalid FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_year_newest'::regclass) THEN RAISE EXCEPTION 'the unusable index was not refused'; END IF;
END $$;
\ir ../rollbacks/20261231005500_vehicles_public_year_newest_index_down.sql
DO $$ BEGIN
  IF to_regclass('public.idx_vehicles_public_year_newest') IS NOT NULL THEN RAISE EXCEPTION 'the undo left the unusable index'; END IF;
END $$;
\ir ../migrations/20261231005500_vehicles_public_year_newest_index.sql
\ir ../migrations/20261231005500_vehicles_public_year_newest_index.sql
VACUUM ANALYZE public.vehicles;
DO $$
DECLARE l text; p text := '';
BEGIN
  IF NOT (SELECT indisvalid AND indisready FROM pg_index WHERE indexrelid = 'public.idx_vehicles_public_year_newest'::regclass) THEN RAISE EXCEPTION 'the index is unusable'; END IF;
  IF (SELECT count(*) FROM before_index WHERE cardinality(ids) = 21) < 100 THEN RAISE EXCEPTION 'the pages compared are not full'; END IF;
  IF EXISTS (SELECT 1 FROM before_index b WHERE b.ids <> array(SELECT id FROM public.year_page(b.y, b.o))) THEN RAISE EXCEPTION 'a year changed its cars or their order'; END IF;
  FOR l IN EXPLAIN SELECT id FROM public.vehicles WHERE is_public = true AND deleted_at IS NULL AND (listing_kind IS NULL OR listing_kind <> 'non_vehicle_item')
    AND year = 1938 AND make IS NOT NULL AND model IS NOT NULL ORDER BY created_at DESC, id DESC LIMIT 21 LOOP p := p || l || E'\n'; END LOOP;
  IF p !~ 'idx_vehicles_public_year_newest' OR p ~ 'Sort' THEN RAISE EXCEPTION 'the year search does not read its index in order: %', p; END IF;
END $$;
\ir ../rollbacks/20261231005500_vehicles_public_year_newest_index_down.sql
DO $$ BEGIN
  IF to_regclass('public.idx_vehicles_public_year_newest') IS NOT NULL THEN RAISE EXCEPTION 'the undo left the index'; END IF;
END $$;
\echo CONTRACT PASSED
