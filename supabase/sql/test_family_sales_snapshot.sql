-- Contract for 20261230231800_family_sales_snapshot in a fresh dm_refinement_* database: the 20261210094100 contract builds the
-- tables and the helper loads the live reader; then a large family is stored, read back by a visitor, and a car that goes private, deleted, merged or away is
-- gone from the visitor's very next read. Fixture rows only. -- ALLOW_RAW_TESTIMONY_WRITE
\ir test_vehicle_model_text_decode.sql
\ir helpers/treemap_family_sales_live_20261230.sql
\set ON_ERROR_STOP on
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5('car' || n)::uuid;

-- Live shapes the migration touches and the earlier contract leaves out: visibility, its row policy, a cron job with an id.
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS is_public boolean DEFAULT true,
  ADD COLUMN IF NOT EXISTS merged_into_vehicle_id uuid;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_anon_public_only ON public.vehicles FOR SELECT TO anon USING (is_public = true);
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon, authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
ALTER TABLE cron.job ADD COLUMN jobid bigint GENERATED ALWAYS AS IDENTITY;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, database text DEFAULT NULL, username text DEFAULT NULL,
  command text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  UPDATE cron.job j SET command = coalesce($5, j.command), schedule = coalesce($2, j.schedule) WHERE j.jobid = $1 $$;
INSERT INTO cron.job (jobname, schedule, command) VALUES ('refresh-family-sales', '10 10 * * *', 'SELECT 1; COMMIT; SELECT 2;');

-- A family of 1,200 sales, each car sold once, and the four-sale Mustang family of the earlier contract, which stays inline.
INSERT INTO public.vehicles (id, make, model, year, listing_title)
  SELECT pg_temp.k(n), 'Porsche', '911', 1987, 'Title of car ' || n FROM generate_series(1, 1200) n;
INSERT INTO public.mv_family_sales (vehicle_id, brand, family_key, model, sale_date, usd, source, year)
  SELECT pg_temp.k(n), 'Porsche', 'k911', '911', current_date - n, 50000 + n, 'Bring a Trailer', 1987 FROM generate_series(1, 1200) n;
SELECT pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure) AS def0,
       (SELECT command FROM cron.job WHERE jobname = 'refresh-family-sales') AS cmd0 \gset
SET ROLE anon;
SELECT public.treemap_family_sales('Porsche', 'k911', 15000)::text AS inline, public.treemap_family_sales('Ford', 'mustang', 100)::text AS small \gset
RESET ROLE;

-- Applied twice: the second run changes nothing.
\ir ../migrations/20261230231800_family_sales_snapshot.sql
SELECT pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure) AS def1 \gset
\ir ../migrations/20261230231800_family_sales_snapshot.sql
SELECT pg_temp.ok('a second apply leaves the reader alone',
  pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure) = :'def1');
SELECT pg_temp.ok('the job fills the table once, in its own transaction', command LIKE 'SELECT 1; COMMIT; SELECT 2; COMMIT; %'
  AND length(command) - length(replace(command, 'snapshot_refresh', '')) = length('snapshot_refresh'))
  FROM cron.job WHERE jobname = 'refresh-family-sales';
SELECT pg_temp.ok('only the large family is stored', count(*) = 1 AND bool_and(family_key = 'k911' AND last_error IS NULL))
  FROM public.treemap_family_sales_snapshot;

-- What a visitor gets.
SET ROLE anon;
SELECT pg_temp.ok('the stored answer is the inline answer', public.treemap_family_sales('Porsche', 'k911')::text = :'inline');
SELECT pg_temp.ok('a small family is still assembled inline', public.treemap_family_sales('Ford', 'mustang', 100)::text = :'small');
SELECT pg_temp.ok('a limit keeps the newest rows and says so', r->>'n' = '1200' AND r->>'returned' = '7' AND (r->>'truncated')::boolean
    AND r->'rows' = jsonb_path_query_array((:'inline')::jsonb->'rows', '$[0 to 6]'))
  FROM public.treemap_family_sales('Porsche', 'k911', 7) r;
DO $$ BEGIN
  PERFORM count(*) FROM public.treemap_family_sales_snapshot;
  RAISE EXCEPTION 'Contract failed: a visitor reads the stored copies past the check';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS a visitor cannot read the table itself';
END $$;
RESET ROLE;

-- Between fills: one car private, one deleted, one merged while still public, one row gone.
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.k(1);
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.k(2);
UPDATE public.vehicles SET merged_into_vehicle_id = pg_temp.k(9) WHERE id = pg_temp.k(3);
DELETE FROM public.vehicles WHERE id = pg_temp.k(4);
SET ROLE anon;
SELECT pg_temp.ok('none of the four is served, by id or title', NOT EXISTS (
    SELECT 1 FROM generate_series(1, 4) n WHERE position(pg_temp.k(n)::text IN r::text) > 0 OR r::text ~ ('Title of car ' || n || '"')))
  FROM public.treemap_family_sales('Porsche', 'k911') r;
SELECT pg_temp.ok('the counts are the rows', r->>'n' = '1196' AND r->>'returned' = '1196' AND NOT (r->>'truncated')::boolean
    AND jsonb_array_length(r->'rows') = 1196) FROM public.treemap_family_sales('Porsche', 'k911') r;
SELECT pg_temp.ok('a limit fills up with cars that may be shown', r->>'n' = '1196' AND r->>'returned' = '3' AND (r->>'truncated')::boolean
    AND (SELECT array_agg((e->>0)::uuid ORDER BY o) FROM jsonb_array_elements(r->'rows') WITH ORDINALITY a(e, o))
        = ARRAY[pg_temp.k(5), pg_temp.k(6), pg_temp.k(7)]) FROM public.treemap_family_sales('Porsche', 'k911', 3) r;
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.ok('a signed-in visitor gets the same', r->>'n' = '1196' AND position(pg_temp.k(1)::text IN r::text) = 0)
  FROM public.treemap_family_sales('Porsche', 'k911') r;
RESET ROLE;
UPDATE public.vehicles SET is_public = true WHERE id = pg_temp.k(1);
SET ROLE anon;
SELECT pg_temp.ok('a car made public again is back', r->>'n' = '1197' AND r->'rows'->0->>0 = pg_temp.k(1)::text)
  FROM public.treemap_family_sales('Porsche', 'k911') r;
RESET ROLE;

-- A copy whose window is over three days old is not served.
UPDATE public.treemap_family_sales_snapshot SET payload = payload || jsonb_build_object('window_from', current_date - 1829, 'n', 5);
SELECT pg_temp.ok('an old copy is passed over', public.treemap_family_sales_stored('Porsche', 'k911', 15000) IS NULL
  AND public.treemap_family_sales('Porsche', 'k911')->>'n' = '1200');

-- Rolled back, twice, it is the reader and the job there were before.
\ir ../rollbacks/20261230231800_family_sales_snapshot_down.sql
\ir ../rollbacks/20261230231800_family_sales_snapshot_down.sql
SELECT pg_temp.ok('the rollback restores the reader', pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure) = :'def0');
SELECT pg_temp.ok('the rollback restores the job', command = :'cmd0') FROM cron.job WHERE jobname = 'refresh-family-sales';
SELECT pg_temp.ok('the rollback removes the table and its functions', to_regclass('public.treemap_family_sales_snapshot') IS NULL
  AND to_regprocedure('public.treemap_family_sales_stored(text,text,integer)') IS NULL
  AND to_regprocedure('public.treemap_family_sales_snapshot_refresh(integer,integer)') IS NULL);
