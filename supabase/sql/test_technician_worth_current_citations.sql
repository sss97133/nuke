-- PG17, synthetic rows only. Run scripts/ci/run-db-contracts.sh test_technician_worth_current_citations.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Empty disposable PG17 database required'; END IF;
  CREATE ROLE technician_test_viewer NOLOGIN;
END $$;
SET TIME ZONE 'UTC';
CREATE FUNCTION pg_temp.ok(label text, v boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS 'SELECT md5(n::text)::uuid';
CREATE TABLE public.vehicles AS SELECT pg_temp.k(n) id,
  CASE WHEN n IN (3,4) THEN pg_temp.k(1) END merged_into_vehicle_id,
  CASE WHEN n IN (3,4,5) THEN now() END deleted_at,
  CASE WHEN n IN (3,4) THEN 'merged' ELSE 'active' END status FROM generate_series(1,6) n;
ALTER TABLE public.vehicles ADD PRIMARY KEY (id);
CREATE TABLE public.technicians AS
  SELECT pg_temp.k(n) id,'fixture'::text name, 'test'::text tier_inferred,60::numeric claimed_hourly_rate
  FROM generate_series(1,2) n;
ALTER TABLE public.technicians ADD PRIMARY KEY (id);

-- Use the real resolver with synthetic held id 4. Both 3 and 4 point to 1.
ALTER TABLE public.vehicles ADD FOREIGN KEY (merged_into_vehicle_id) REFERENCES public.vehicles(id);
\set resolver `sed -n '/^CREATE OR REPLACE FUNCTION public.vehicle_merge_terminal(/,/^\$function\$;/p' supabase/migrations/20261017021000_device_evidence_files_photos_and_profiles.sql | sed -E "s/ARRAY\\['[a-f0-9-]{36}'\\]/ARRAY[md5('4')]/"`
:resolver
REVOKE EXECUTE ON FUNCTION public.vehicle_merge_terminal(uuid) FROM PUBLIC;
CREATE FUNCTION public.vehicle_full_picture(uuid) RETURNS jsonb STABLE LANGUAGE sql AS $$
 SELECT '{"inferred_value":{"range_low_USD":100,"range_high_USD":200}}'::jsonb
$$;

CREATE TABLE public.vehicle_images AS
SELECT pg_temp.k(n) id,pg_temp.k(car) vehicle_id,('2026-01-01'::date+n-1)::timestamptz taken_at,
  n=4 is_superseded, CASE WHEN n=5 THEN pg_temp.k(1) END superseded_by,
  CASE WHEN n=10 THEN now() END superseded_at, n=6 is_duplicate,
  CASE WHEN n=11 THEN pg_temp.k(1) END duplicate_of
FROM (VALUES (1,1),(2,1),(3,1),(4,1),(5,1),(6,1),(7,3),(8,1),(9,NULL),(10,1),(11,1),(12,5),(13,NULL),(14,1)) f(n,car);
ALTER TABLE public.vehicle_images ADD PRIMARY KEY(id), ADD FOREIGN KEY(vehicle_id) REFERENCES public.vehicles(id);
CREATE TABLE public.technician_work_evidence AS
SELECT pg_temp.k(n) id,pg_temp.k(tech) technician_id,pg_temp.k(photo) derived_from_image_id,pg_temp.k(car) vehicle_id,
       ('2026-01-01'::date+day_no-1)::timestamptz observed_at, mins AS duration_minutes
FROM (VALUES
  (1,1,1,1,1,10), (2,1,2,3,2,20), -- exact and a valid merge
  (3,1,3,4,3,30), (4,1,4,1,4,40), (5,1,5,1,5,50), (6,1,6,1,6,60),
  (7,1,7,3,7,70), (8,1,8,2,8,80), (9,1,9,1,9,90), (10,1,10,1,10,100),
  (11,1,11,1,11,110), (12,1,12,5,12,120), (13,1,NULL,1,1,7), (14,2,1,1,1,99),
  (15,1,13,NULL,15,13), (16,1,14,NULL,14,14) -- unassigned pair and one-sided filing
) f(n,tech,photo,car,day_no,mins);
ALTER TABLE public.technician_work_evidence ADD PRIMARY KEY(id), ADD FOREIGN KEY(technician_id) REFERENCES public.technicians(id),
  ADD FOREIGN KEY(vehicle_id) REFERENCES public.vehicles(id), ADD FOREIGN KEY(derived_from_image_id) REFERENCES public.vehicle_images(id);

-- Original live-only function, with trailing whitespace removed. No live rows.
CREATE OR REPLACE FUNCTION public.technician_worth_proof(p_technician_id uuid, p_from_date date, p_to_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_tech RECORD;
  v_evidence_count INT;
  v_total_minutes INT;
  v_claimed_value NUMERIC;
  v_inferred_low NUMERIC := 0;
  v_inferred_high NUMERIC := 0;
  v_vehicle_breakdown JSONB;
BEGIN
  SELECT * INTO v_tech FROM technicians WHERE id = p_technician_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('error','technician not found'); END IF;

  SELECT count(*)::INT, COALESCE(SUM(duration_minutes), 0)::INT INTO v_evidence_count, v_total_minutes
    FROM technician_work_evidence WHERE technician_id = p_technician_id AND observed_at::date BETWEEN p_from_date AND p_to_date;

  v_claimed_value := COALESCE(v_tech.claimed_hourly_rate, 0) * (v_total_minutes::NUMERIC / 60);

  -- Use vehicle_full_picture range for each touched vehicle/date
  SELECT
    COALESCE(SUM((vehicle_full_picture(uvd.vid)->'inferred_value'->>'range_low_USD')::numeric * (uvd.days_in_period::numeric / NULLIF(uvd.total_days, 0))), 0),
    COALESCE(SUM((vehicle_full_picture(uvd.vid)->'inferred_value'->>'range_high_USD')::numeric * (uvd.days_in_period::numeric / NULLIF(uvd.total_days, 0))), 0)
  INTO v_inferred_low, v_inferred_high
  FROM (
    SELECT
      vi.vehicle_id AS vid,
      count(DISTINCT vi.taken_at::date) FILTER (WHERE vi.taken_at::date BETWEEN p_from_date AND p_to_date) AS days_in_period,
      count(DISTINCT vi.taken_at::date) AS total_days
    FROM vehicle_images vi
    JOIN technician_work_evidence twe ON twe.derived_from_image_id = vi.id
    WHERE twe.technician_id = p_technician_id
    GROUP BY vi.vehicle_id
  ) uvd;

  SELECT jsonb_object_agg(vid::text, jsonb_build_object('days_worked', n_days))
  INTO v_vehicle_breakdown
  FROM (SELECT vi.vehicle_id AS vid, count(DISTINCT vi.taken_at::date) AS n_days
        FROM vehicle_images vi JOIN technician_work_evidence twe ON twe.derived_from_image_id = vi.id
        WHERE twe.technician_id = p_technician_id AND vi.taken_at::date BETWEEN p_from_date AND p_to_date
        GROUP BY vi.vehicle_id) per_vehicle;

  RETURN jsonb_build_object(
    'technician', jsonb_build_object('id', v_tech.id, 'name', v_tech.name, 'tier', v_tech.tier_inferred),
    'period', jsonb_build_object('from', p_from_date, 'to', p_to_date),
    'evidence_atoms', v_evidence_count, 'total_minutes', v_total_minutes, 'total_hours', round(v_total_minutes::NUMERIC / 60, 1),
    'claimed_hourly_rate', v_tech.claimed_hourly_rate,
    'claimed_value', round(v_claimed_value, 2),
    'inferred_value', jsonb_build_object(
      'low_USD', round(v_inferred_low, 2),
      'high_USD', round(v_inferred_high, 2),
      'mid_USD', round((v_inferred_low + v_inferred_high) / 2, 2)
    ),
    'delta', jsonb_build_object(
      'underclaimed_low_USD', round(v_inferred_low - v_claimed_value, 2),
      'underclaimed_high_USD', round(v_inferred_high - v_claimed_value, 2),
      'underclaimed_mid_USD', round((v_inferred_low + v_inferred_high) / 2 - v_claimed_value, 2)
    ),
    'vehicles_touched', COALESCE(v_vehicle_breakdown, '{}'::jsonb)
  );
END;
$function$;

SELECT pg_temp.ok('old reader follows a held image and adds retired minutes',
  (j->>'total_minutes')::int=70 AND j->'vehicles_touched'->pg_temp.k(1)::text->>'days_worked'='2')
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-03','2026-01-04') j) x;
-- Observed on day 15, photographed on day 13. The old reader can return
-- this time when the null vehicle is outside the breakdown's capture period.
SELECT pg_temp.ok('old reader counted unassigned minutes on the observation clock',
  (j->>'total_minutes')::int=13 AND j->'vehicles_touched'='{}'::jsonb)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-15','2026-01-15') j) x;
CREATE TEMP TABLE before_rows AS TABLE public.technician_work_evidence;
CREATE TEMP TABLE before_rpc AS
  SELECT oid,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE proname='technician_worth_proof';
\ir ../migrations/20261213050921_technician_worth_current_citations.sql
\ir ../migrations/20261213050921_technician_worth_current_citations.sql

SELECT pg_temp.ok('only current citations and the unpictured record contribute, with no transfer to a successor',
  (j->>'total_minutes')::int=37 AND (j->>'claimed_value')::numeric=37 AND (j->>'evidence_atoms')::int=3
  AND j->'vehicles_touched'=jsonb_build_object(pg_temp.k(1)::text,jsonb_build_object('days_worked',2)))
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-01','2026-01-12') j) x;
SELECT pg_temp.ok('approved merge only, fraction uses two valid days across the full history',
  (j->>'total_minutes')::int=20 AND (j#>>'{inferred_value,low_USD}')::numeric=50
  AND (j#>>'{inferred_value,high_USD}')::numeric=100 AND (j#>>'{delta,underclaimed_mid_USD}')::numeric=55)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-02','2026-01-02') j) x;
SELECT pg_temp.ok('held, retired, repeated, conflicting, unfiled and inactive sources cannot contribute',
  (j->>'total_minutes')::int=0 AND (j->>'evidence_atoms')::int=0 AND j->'vehicles_touched'='{}'::jsonb
  AND (j#>>'{inferred_value,mid_USD}')::numeric=0)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-03','2026-01-12') j) x;
SELECT pg_temp.ok('separate technician retains their own evidence',
  (public.technician_worth_proof(pg_temp.k(2),'2026-01-01','2026-01-01')->>'total_minutes')::int=99);
SELECT pg_temp.ok('no change to testimony, invoker, privileges or volatility',
  NOT EXISTS (TABLE before_rows EXCEPT TABLE public.technician_work_evidence)
  AND NOT EXISTS (TABLE public.technician_work_evidence EXCEPT TABLE before_rows)
  AND NOT EXISTS (TABLE before_rpc EXCEPT SELECT oid,proacl,prosecdef,provolatile,proconfig FROM pg_proc WHERE proname='technician_worth_proof'));
SELECT pg_temp.ok('unassigned current pair retains time only, one-sided filing gets no credit',
  (j->>'total_minutes')::int=13 AND (j->>'evidence_atoms')::int=1 AND j->'vehicles_touched'='{}'::jsonb
  AND (j#>>'{inferred_value,mid_USD}')::numeric=0)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-13','2026-01-15') j) x;

ALTER TABLE public.technician_work_evidence ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA public TO technician_test_viewer;
GRANT SELECT ON public.technicians,public.technician_work_evidence,public.vehicle_images TO technician_test_viewer;
SET ROLE technician_test_viewer;
SELECT pg_temp.ok('invoker without resolver or RLS-visible testimony receives no credit',
  (public.technician_worth_proof(pg_temp.k(1),'2026-01-01','2026-01-12')->>'evidence_atoms')::int=0);
RESET ROLE;

-- Separate an inaccessible resolver from an inaccessible row. Exercise only
-- column grants on vehicles and leave the resolver restricted throughout.
CREATE POLICY visible_evidence ON public.technician_work_evidence FOR SELECT TO technician_test_viewer USING (true);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
GRANT SELECT (id, status, merged_into_vehicle_id, deleted_at) ON public.vehicles TO technician_test_viewer;
SET ROLE technician_test_viewer;
SELECT pg_temp.ok('hidden parent gives no vehicle credit, unpictured time survives',
  (j->>'total_minutes')::int=7 AND j->'vehicles_touched'='{}'::jsonb)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-01','2026-01-12') j) x;
RESET ROLE;
CREATE POLICY visible_parents ON public.vehicles FOR SELECT TO technician_test_viewer USING (true);
SET ROLE technician_test_viewer;
SELECT pg_temp.ok('visible active direct citation retains time, day and value without resolver',
  has_function_privilege('public.technician_worth_proof(uuid,date,date)','EXECUTE')
  AND NOT has_function_privilege('public.vehicle_merge_terminal(uuid)','EXECUTE')
  AND (j->>'total_minutes')::int=17 AND (j->>'evidence_atoms')::int=2
  AND j->'vehicles_touched'=jsonb_build_object(pg_temp.k(1)::text,jsonb_build_object('days_worked',1))
  AND (j#>>'{inferred_value,low_USD}')::numeric=100)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-01','2026-01-12') j) x;
SELECT pg_temp.ok('no resolver means no merge credit, no inactive or stale fallback',
  (j->>'total_minutes')::int=0 AND j->'vehicles_touched'='{}'::jsonb)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-02','2026-01-12') j) x;
SELECT pg_temp.ok('unassigned current pair needs no resolver and names no vehicle',
  (j->>'total_minutes')::int=13 AND j->'vehicles_touched'='{}'::jsonb)
FROM (SELECT public.technician_worth_proof(pg_temp.k(1),'2026-01-13','2026-01-15') j) x;
RESET ROLE;
