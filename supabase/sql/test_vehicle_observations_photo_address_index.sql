-- Contract for 20261225011500: the index holds only our stored photos' rows, a lookup by photo address uses it (also as
-- the prepared statement PostgREST sends), other addresses don't, and a second run changes nothing.
-- The rows below go into a stub table in the contract runner's own throwaway database, never production.
-- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
CREATE TABLE public.vehicle_observations (id int PRIMARY KEY, source_url text);
INSERT INTO public.vehicle_observations
  SELECT n, CASE WHEN n % 100 = 0 THEN 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/vehicle-images/' || gen_random_uuid() || '/facebook_marketplace/' || n || '.jpg'
                 WHEN n % 7 = 0 THEN NULL ELSE 'https://example.com/listing/' || n END
  FROM generate_series(1, 20000) AS n;
\ir ../migrations/20261225011500_vehicle_observations_photo_address_index.sql
ANALYZE public.vehicle_observations;
PREPARE by_address(text) AS SELECT id FROM public.vehicle_observations WHERE source_url = $1;
DO $$
DECLARE plan text; addr text; hits int; i int;
BEGIN
  IF (SELECT reltuples FROM pg_class WHERE oid = 'public.idx_vehicle_observations_photo_address'::regclass) <> 200 THEN
    RAISE EXCEPTION 'expected 200 photo rows in the index';
  END IF;
  SELECT source_url INTO addr FROM public.vehicle_observations WHERE id = 300;
  FOR i IN 1..8 LOOP  -- past the five custom plans, where a generic plan could take over
    EXECUTE format('EXPLAIN (FORMAT json) EXECUTE by_address(%L)', addr) INTO plan;
    IF plan NOT LIKE '%idx_vehicle_observations_photo_address%' THEN RAISE EXCEPTION 'run % skips the index: %', i, plan; END IF;
    EXECUTE format('EXECUTE by_address(%L)', addr) INTO hits;
    IF hits IS DISTINCT FROM 300 THEN RAISE EXCEPTION 'wrong row: %', hits; END IF;
  END LOOP;
  EXECUTE 'EXPLAIN (FORMAT json) EXECUTE by_address(''https://example.com/listing/1'')' INTO plan;
  IF plan LIKE '%idx_vehicle_observations_photo_address%' THEN RAISE EXCEPTION 'index used outside its range'; END IF;
END $$;
\ir ../migrations/20261225011500_vehicle_observations_photo_address_index.sql
\echo 'PASS vehicle_observations photo address index'
