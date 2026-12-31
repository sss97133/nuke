-- Disposable PG17 only. Synthetic rows. Proves the two covering indexes serve map_zip_counts without reading either table,
-- leave its rows unchanged, and that both undo files work. The function itself is not changed: it is the live body.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable PG17 database required';
  END IF;
END $$;
DO $$ BEGIN IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF; END $$;
CREATE FUNCTION public.t_assert(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; RAISE NOTICE 'PASS: %', label; END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, make text, status text, asking_price numeric, is_public boolean, deleted_at timestamptz, pad text);
CREATE TABLE public.vehicle_location_observations(id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), county_fips text, postal_code text,
  source_type text, confidence real, pad text);
-- A helper process's pages are not counted by t_table_reads(): with helpers the same read counts 1,184 to 2,397 pages, without them 2,681.
SET max_parallel_workers_per_gather = 0;
SELECT setseed(0.42);
INSERT INTO public.vehicles
SELECT md5(g::text)::uuid, (ARRAY['Alpha',' alpha ','ALPHA','Beta','Gamma','',' ',NULL])[1 + floor(random()*8)::int],
       (ARRAY['active','sold','deleted','merged','rejected','duplicate','',NULL])[1 + floor(random()*8)::int],
       CASE WHEN random() < .5 THEN floor(random()*90000) END, (ARRAY[true,true,true,true,false,NULL])[1 + floor(random()*6)::int],
       CASE WHEN random() < .15 THEN now() END, repeat('x', 300)
FROM generate_series(1, 20000) g;
INSERT INTO public.vehicle_location_observations(vehicle_id, county_fips, postal_code, source_type, confidence, pad)
SELECT md5((1 + floor(random()*20000))::int::text)::uuid,
       (ARRAY['04013','06037','32003','01001','',NULL])[1 + floor(random()*6)::int],
       (ARRAY['85001','85001-1234',' 85001 ','85002','01234','8500','850011','8500x','85001-12','',NULL])[1 + floor(random()*11)::int],
       (ARRAY['listing','exif','auction','sighting',NULL])[1 + floor(random()*5)::int],
       (ARRAY[0,0.49,0.5,0.9,NULL]::real[])[1 + floor(random()*5)::int], repeat('y', 200)
FROM generate_series(1, 60000);
CREATE INDEX idx_vlo_county_fips ON public.vehicle_location_observations (county_fips) WHERE county_fips IS NOT NULL;
CREATE INDEX idx_vehicles_id_public_active_price_cov ON public.vehicles (id) INCLUDE (asking_price) WHERE is_public = true AND deleted_at IS NULL;
VACUUM ANALYZE public.vehicles;
VACUUM ANALYZE public.vehicle_location_observations;
CREATE OR REPLACE FUNCTION public.map_zip_counts(p_fips text[], p_make text DEFAULT NULL::text)
 RETURNS TABLE(county_fips text, zip text, make text, vehicles bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT o.county_fips,
         substring(btrim(o.postal_code) FROM 1 FOR 5) AS zip,
         min(btrim(v.make)) AS make,
         count(DISTINCT v.id) AS vehicles
  FROM public.vehicle_location_observations o
  JOIN public.vehicles v ON v.id = o.vehicle_id
  WHERE o.county_fips = ANY (p_fips)
    AND o.county_fips IS NOT NULL
    AND o.confidence >= 0.5
    AND o.source_type <> 'sighting'
    AND v.is_public = true
    AND v.deleted_at IS NULL
    AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
    AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
    AND (p_make IS NULL OR lower(btrim(v.make)) = lower(btrim(p_make)))
  GROUP BY o.county_fips, substring(btrim(o.postal_code) FROM 1 FOR 5), lower(nullif(btrim(v.make), ''))
$function$;
GRANT EXECUTE ON FUNCTION public.map_zip_counts(text[], text) TO anon;
SELECT public.t_assert(md5(prosrc) = 'afd38e4e182396bd150635e94b72d011', 'the fixture is the live body') FROM pg_proc
 WHERE oid = 'public.map_zip_counts(text[],text)'::regprocedure;

CREATE FUNCTION public.t_rows() RETURNS TABLE(f text, m text, r jsonb) LANGUAGE sql AS $$
  SELECT f::text, m, (SELECT jsonb_agg(to_jsonb(t) ORDER BY t.county_fips, t.zip, lower(btrim(t.make)), t.vehicles)
                        FROM public.map_zip_counts(f, m) t)
  FROM (VALUES ('{04013}'::text[]), ('{06037}'), ('{04013,32003,01001}'), ('{""}'), ('{99999}'), ('{}'), (NULL), ('{04013,NULL}')) c(f),
       unnest(ARRAY[NULL, 'alpha', ' BETA ', '', 'Nope']) m $$;
-- Pages of the two tables asked for so far; the checks below take the difference around a call.
CREATE FUNCTION public.t_table_reads() RETURNS bigint LANGUAGE sql AS $$
  SELECT sum(pg_stat_get_xact_blocks_fetched(o))::bigint
    FROM unnest(ARRAY['public.vehicles'::regclass, 'public.vehicle_location_observations'::regclass]) o $$;
CREATE TABLE public.t_before AS SELECT * FROM public.t_rows();
SELECT public.t_assert(count(*) FILTER (WHERE r IS NOT NULL) >= 10, 'the comparison has rows') FROM public.t_before;
BEGIN;
SELECT public.t_table_reads() AS r0 \gset
SELECT count(*) FROM public.map_zip_counts('{04013}');
SELECT public.t_table_reads() - :r0 AS pages \gset
SELECT public.t_assert(:pages > 1000, 'without the indexes the tables are read');
COMMIT;

\ir ../migrations/20261225100000_vlo_county_zip_counts_index.sql
\ir ../migrations/20261225100500_vehicles_public_id_make_status_index.sql
\ir ../migrations/20261225100000_vlo_county_zip_counts_index.sql
\ir ../migrations/20261225100500_vehicles_public_id_make_status_index.sql
VACUUM ANALYZE public.vehicles;
VACUUM ANALYZE public.vehicle_location_observations;

SELECT public.t_assert(NOT EXISTS ((TABLE public.t_before EXCEPT ALL SELECT * FROM public.t_rows())
  UNION ALL (SELECT * FROM public.t_rows() EXCEPT ALL TABLE public.t_before)), 'same rows with the indexes');
BEGIN;
SELECT public.t_table_reads() AS r0 \gset
SET LOCAL ROLE anon;
SELECT count(*) FROM public.map_zip_counts('{04013}');
SELECT count(*) FROM public.map_zip_counts('{04013}', 'alpha');
RESET ROLE;
SELECT public.t_table_reads() - :r0 AS pages \gset
-- A few pages remain: an index-only read still checks each table's visibility map.
SELECT public.t_assert(:pages < 20, 'signed out, a county is counted without reading rows from either table');
COMMIT;

\ir ../rollbacks/20261225100500_vehicles_public_id_make_status_index_down.sql
\ir ../rollbacks/20261225100000_vlo_county_zip_counts_index_down.sql
SELECT public.t_assert(to_regclass('public.idx_vlo_county_vehicle_zip_cov') IS NULL
  AND to_regclass('public.idx_vehicles_id_public_active_make_status_cov') IS NULL, 'undo removes both indexes');
SELECT public.t_assert(NOT EXISTS ((TABLE public.t_before EXCEPT ALL SELECT * FROM public.t_rows())
  UNION ALL (SELECT * FROM public.t_rows() EXCEPT ALL TABLE public.t_before)), 'same rows after undo');
