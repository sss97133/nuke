-- Fresh disposable PG17. Synthetic projections in a read-only view, with
-- the two real cursor bounds. Only the two membership signatures change.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicle_observations') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
 END IF;
END $$;
CREATE FUNCTION public.assert_true(boolean,text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF $1 IS NOT TRUE THEN RAISE EXCEPTION '%',$2; END IF; END $$;
CREATE TABLE public.retained_projection_grading_state AS
 SELECT true id,true census_done,45::bigint census_skipped,0 census_attempts,
 'retained_listing_year_v1:ffffa8f3-49b9-4d21-a95b-6e38b98d346b'::text census_si,
 '53b33c95-7496-45e2-a082-a535beabbec6'::uuid census_id,now()-interval '10 days' backfill_progress_at;
CREATE TABLE examples AS
 SELECT i,
   CASE WHEN i=1 THEN 'ae56d5b4-643a-44de-a5e5-15d527922024'::uuid
        WHEN i=145 THEN '53b33c95-7496-45e2-a082-a535beabbec6'::uuid
        ELSE md5('projection'||i)::uuid END AS id,
   CASE WHEN i=1 THEN 'ffd79ded-4466-4432-9fb4-860102a0473f'::uuid
        WHEN i=145 THEN 'ffffa8f3-49b9-4d21-a95b-6e38b98d346b'::uuid
        ELSE ((CASE WHEN i<=100 THEN 'ffe0' ELSE 'fff5' END)||lpad(i::text,4,'0')||
              '-0000-0000-0000-000000000001')::uuid END AS src,
   md5('car'||i)::uuid AS v,
   CASE WHEN i<=145 THEN '2026-11-15' ELSE '2026-12-01' END::date::timestamp AT TIME ZONE 'UTC' AS t
 FROM generate_series(1,151) i;
CREATE VIEW public.vehicle_observations AS
 SELECT id, 'retained_listing_year_v1:'||src::text AS source_identifier,v AS vehicle_id,t AS ingested_at,
        src AS source_observation_id,NULL::uuid AS merged_from_vehicle_id,
        'retained_listing_property_projection_v1'::text AS extraction_method FROM examples;
CREATE TABLE public.retained_projection_backfill_cars AS
 SELECT v AS vehicle_id,i AS projections,i<>112 AS public_readable,
   CASE WHEN i<=100 THEN '2026-11-29 11:57:02.701+00'::timestamptz ELSE '2026-11-28 05:00+00'::timestamptz END AS censused_at,
   i%3 AS attempts,CASE WHEN i=103 THEN now() END AS graded_at,md5('page'||i)::uuid AS scan_before_id FROM examples;
ALTER TABLE public.retained_projection_backfill_cars ADD PRIMARY KEY(vehicle_id);
CREATE TEMP TABLE saved AS SELECT * FROM public.retained_projection_backfill_cars;
CREATE TEMP TABLE before_state AS SELECT * FROM public.retained_projection_grading_state;

\set migration `sed -e 's/3ba4cc2be7958e630e71eee79d93fb63/1e635afdbedf9f96a7dfc6d7d3844e0f/' -e 's/47b88b566183783d1a3f73c25c8eb4d0/67a8ddaadcc2aa80fc373fa060ccc0da/' supabase/migrations/20261221213600_retained_projection_census_tail.sql`
SELECT substring(:'migration' FROM 'DO [$]repair[$].*[$]repair[$];') AS repair \gset
CREATE FUNCTION pg_temp.must_refuse(sql text, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
   EXECUTE sql;
 EXCEPTION WHEN raise_exception THEN
   IF SQLERRM=msg THEN RETURN; END IF;
   RAISE;
 END;
 RAISE EXCEPTION 'expected refusal %',msg;
END $$;
BEGIN;
ALTER TABLE public.retained_projection_grading_state ADD COLUMN census_tail_repair jsonb;
UPDATE retained_projection_grading_state SET census_skipped=44;
SELECT pg_temp.must_refuse(:'repair','Unexpected historical census boundary');
UPDATE retained_projection_grading_state SET census_skipped=45;
-- Missing predecessor, a late arrival with an ambiguous timestamp,
-- and a swapped projection with no change in count must all stop.
SAVEPOINT pristine;
UPDATE examples SET t=timestamptz '2026-12-01 01:00+00' WHERE i=14;
SELECT pg_temp.must_refuse(:'repair','Skipped census page or preceding commit changed since review');
ROLLBACK TO pristine;
UPDATE examples SET t=NULL WHERE i=149;
SELECT pg_temp.must_refuse(:'repair','Skipped census page or preceding commit changed since review');
ROLLBACK TO pristine;
UPDATE examples SET id=md5('other')::uuid WHERE i=114;
SELECT pg_temp.must_refuse(:'repair','Skipped census page or preceding commit changed since review');
ROLLBACK TO pristine;
UPDATE retained_projection_backfill_cars SET projections=1 WHERE projections=140;
SELECT pg_temp.must_refuse(:'repair','Skipped census page or preceding commit changed since review');
ROLLBACK TO pristine;
CREATE FUNCTION pg_temp.skip_one() RETURNS trigger LANGUAGE plpgsql AS $block$
BEGIN IF OLD.projections=102 THEN RETURN NULL; END IF; RETURN NEW; END $block$;
CREATE TRIGGER skip_one BEFORE UPDATE ON retained_projection_backfill_cars
 FOR EACH ROW EXECUTE PROCEDURE pg_temp.skip_one();
SELECT pg_temp.must_refuse(:'repair','Incomplete census recovery');
SELECT assert_true(NOT EXISTS (SELECT * FROM retained_projection_backfill_cars EXCEPT SELECT * FROM saved),
  'a partial repair cannot commit any increment');
ROLLBACK;

:migration
:migration
SELECT assert_true((SELECT g.census_skipped=0 AND jsonb_array_length(census_tail_repair->'work')=45
   AND (census_tail_repair->>'prior_skipped')::int=45
   AND (to_jsonb(g)-'census_skipped'-'census_tail_repair')=(to_jsonb(s)-'census_skipped')
   FROM retained_projection_grading_state g CROSS JOIN before_state s),'one receipt, no artificial grading progress');
SELECT assert_true(count(*)=151
  AND bool_and(b.projections=s.projections+CASE WHEN s.projections BETWEEN 101 AND 145 THEN 1 ELSE 0 END)
  AND bool_and(to_jsonb(b)-'projections'=to_jsonb(s)-'projections'),
  'recover only the missed keys once, including private cars, without changing any other fields')
 FROM saved s JOIN retained_projection_backfill_cars b USING(vehicle_id);
SELECT assert_true(count(*)=45 AND count(DISTINCT x.projection_id)=45
  AND bool_and(x.prior_count=s.projections AND x.source_observation_id=e.src AND x.vehicle_id=s.vehicle_id),
  'receipt binds every key to its prior count and source')
 FROM retained_projection_grading_state g,
 LATERAL jsonb_to_recordset(g.census_tail_repair->'work') AS x(
   projection_id uuid,vehicle_id uuid,source_observation_id uuid,prior_count integer)
 JOIN examples e ON x.projection_id=e.id JOIN saved s ON s.vehicle_id=e.v;
