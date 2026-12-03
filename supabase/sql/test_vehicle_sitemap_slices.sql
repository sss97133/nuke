-- Disposable local PostgreSQL fixture only. Run from the repo root: scripts/ci/run-db-contracts.sh test_vehicle_sitemap_slices.sql
-- vehicle_sitemap_slices holds exactly the public, undeleted vehicles of each id slice, in id order, with their UTC
-- updated_at day; the writer rebuilds missing slices first, then only slices 20 hours old, and stops at p_slices.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, updated_at timestamptz);
INSERT INTO public.vehicles VALUES
 ('00000000-0000-4000-8000-000000000002', true,  NULL,  '2026-12-01 23:30-05'),  -- UTC day 2026-12-02
 ('00000000-0000-4000-8000-000000000001', true,  NULL,  '2026-11-30 12:00+00'),
 ('00ffffff-ffff-4fff-8fff-ffffffffffff', true,  NULL,  NULL),
 ('00000000-0000-4000-8000-000000000003', false, NULL,  '2026-11-30 12:00+00'),  -- private
 ('00000000-0000-4000-8000-000000000004', true,  now(), '2026-11-30 12:00+00'),  -- deleted
 ('01000000-0000-4000-8000-000000000001', true,  NULL,  '2026-11-30 12:00+00'),
 ('ff000000-0000-4000-8000-000000000001', true,  NULL,  '2026-11-30 12:00+00'),
 ('ffffffff-ffff-4fff-8fff-ffffffffffff', true,  NULL,  '2026-11-29 12:00+00');
\ir ../migrations/20261203081347_vehicle_sitemap_slices.sql
DO $t$
DECLARE n integer; r record;
BEGIN
  n := public.vehicle_sitemap_slices_run(2);
  IF n <> 2 OR (SELECT count(*) FROM public.vehicle_sitemap_slices) <> 2 THEN RAISE EXCEPTION 'p_slices caps a run: % built', n; END IF;
  SELECT * INTO r FROM public.vehicle_sitemap_slices WHERE slice = 0;
  IF r.ids <> ARRAY['00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00ffffff-ffff-4fff-8fff-ffffffffffff']::uuid[]
     OR r.lastmods IS DISTINCT FROM ARRAY['2026-11-30','2026-12-02',NULL]::date[] OR r.url_count <> 3 THEN
    RAISE EXCEPTION 'slice 0 holds only public undeleted ids in order with UTC days: % %', r.ids, r.lastmods;
  END IF;
  IF (SELECT url_count FROM public.vehicle_sitemap_slices WHERE slice = 1) <> 1 THEN RAISE EXCEPTION 'slice 1 has its one id'; END IF;
  n := public.vehicle_sitemap_slices_run(300);
  IF n <> 254 OR (SELECT count(*) FROM public.vehicle_sitemap_slices) <> 256 THEN RAISE EXCEPTION 'missing slices fill first: %', n; END IF;
  IF (SELECT ids FROM public.vehicle_sitemap_slices WHERE slice = 255)
     <> ARRAY['ff000000-0000-4000-8000-000000000001','ffffffff-ffff-4fff-8fff-ffffffffffff']::uuid[] THEN
    RAISE EXCEPTION 'the last slice reaches ffffffff';
  END IF;
  IF public.vehicle_sitemap_slices_run(4) <> 0 THEN RAISE EXCEPTION 'fresh slices are not rebuilt'; END IF;
  UPDATE public.vehicle_sitemap_slices SET built_at = now() - interval '21 hours' WHERE slice IN (7, 9);
  UPDATE public.vehicles SET is_public = false WHERE id = '00000000-0000-4000-8000-000000000001';
  IF public.vehicle_sitemap_slices_run(4) <> 2 THEN RAISE EXCEPTION 'only stale slices are rebuilt'; END IF;
  IF (SELECT url_count FROM public.vehicle_sitemap_slices WHERE slice = 0) <> 3 THEN RAISE EXCEPTION 'slice 0 was fresh and kept'; END IF;
  IF has_table_privilege('anon', 'public.vehicle_sitemap_slices', 'INSERT')
     OR NOT has_table_privilege('anon', 'public.vehicle_sitemap_slices', 'SELECT')
     OR has_function_privilege('anon', 'public.vehicle_sitemap_slices_run(integer, interval)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon reads the slices and cannot write or run the writer';
  END IF;
END $t$;
SELECT 'PASS: vehicle_sitemap_slices' AS result;
