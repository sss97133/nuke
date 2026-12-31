-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_car_detail_rows_follow_vehicle_visibility.sql
-- Proves 20261223130000_car_detail_rows_follow_vehicle_visibility.sql: before it a visitor reads a private car's rows in
-- the three tables; after it a visitor and a stranger read only public cars (merged ones included), a tied user keeps
-- their own private car, service_role reads everything, a second run is harmless, and an unexpected read policy is refused.
-- Fixture cars: A public, B private (user 1's), C public but deleted, D public and merged into A. Synthetic rows only.
-- guardrail-allow(testimony-write): fixture: synthetic rows in a disposable database
-- guardrail-allow(center-key-fk): vehicle_intelligence: stub without its foreign key so an orphan row can exist, as live
\ir fixtures/photo_reading_select_base.sql

-- vehicles as live 2026-12-22: the columns, helper and three read policies the new policies inherit
ALTER TABLE public.vehicles ADD COLUMN merged_into_vehicle_id uuid;
GRANT SELECT ON public.vehicles TO anon, authenticated;
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged_into_vehicle_id uuid)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL) $$;
DROP POLICY vehicles_public_select ON public.vehicles;
DROP POLICY vehicles_private_select ON public.vehicles;
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT
  USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR auth.role() = 'service_role');
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT
  USING (NOT public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) AND (SELECT auth.uid()) IS NOT NULL
     AND ((SELECT auth.uid()) = user_id OR (SELECT auth.uid()) = owner_id OR (SELECT auth.uid()) = uploaded_by
          OR public.vehicle_user_has_access(id, (SELECT auth.uid()))));

\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''
\set D '''d0000000-0000-0000-0000-0000000000dd'''
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id) VALUES (:D, true, now(), :A);

CREATE TABLE public.description_discoveries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles (id));
CREATE TABLE public.vehicle_intelligence (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL);
CREATE TABLE public.vehicle_card_numbers (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), n integer);
ALTER TABLE public.description_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_intelligence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_card_numbers ENABLE ROW LEVEL SECURITY;
CREATE POLICY discovery_select ON public.description_discoveries FOR SELECT USING (true);
CREATE POLICY discovery_service ON public.description_discoveries USING (auth.role() = 'service_role');
CREATE POLICY vehicle_intelligence_select ON public.vehicle_intelligence FOR SELECT USING (true);
CREATE POLICY vehicle_intelligence_service ON public.vehicle_intelligence USING (auth.role() = 'service_role');
CREATE POLICY vehicle_card_numbers_read ON public.vehicle_card_numbers FOR SELECT USING (true);
GRANT SELECT ON public.description_discoveries, public.vehicle_intelligence, public.vehicle_card_numbers
  TO anon, authenticated, service_role;
-- one row per car in each table, and one on a vehicle_id with no vehicles row
INSERT INTO public.description_discoveries (vehicle_id) SELECT id FROM public.vehicles;
INSERT INTO public.vehicle_intelligence (vehicle_id)
  SELECT id FROM public.vehicles UNION ALL SELECT 'e0000000-0000-0000-0000-0000000000ee'::uuid;
INSERT INTO public.vehicle_card_numbers (vehicle_id) SELECT id FROM public.vehicles;

CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  reader text NOT NULL DEFAULT '', sample_filter text, PRIMARY KEY (relation, subject_kind, subject_column, reader));
-- the distinct cars a table shows the caller, against the cars the caller can read in vehicles
CREATE FUNCTION public.t_cars(rel text) RETURNS uuid[] LANGUAGE plpgsql AS $$
  DECLARE r uuid[]; BEGIN EXECUTE format('SELECT array_agg(DISTINCT vehicle_id ORDER BY vehicle_id) FROM public.%I', rel) INTO r; RETURN r; END $$;
CREATE FUNCTION public.t_readable() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(id ORDER BY id) FROM public.vehicles $$;
CREATE VIEW public.t_rels AS SELECT unnest(ARRAY['description_discoveries', 'vehicle_intelligence', 'vehicle_card_numbers']) r;
GRANT SELECT ON public.t_rels TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(bool_and(:B = ANY (t_cars(r))), 'before: anon reads the private car in all three tables (the defect)') FROM t_rels;
RESET ROLE;

\ir ../migrations/20261223130000_car_detail_rows_follow_vehicle_visibility.sql
\ir ../migrations/20261223130000_car_detail_rows_follow_vehicle_visibility.sql
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE sample_filter IS NOT NULL) = 3, 'three probes, once each');

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(:A = ANY (t_readable()) AND :D = ANY (t_readable()) AND NOT :B = ANY (t_readable()), 'anon can read A and merged D, not B');
SELECT t_assert(bool_and(t_cars(r) = t_readable()), 'anon: each table shows exactly the readable cars') FROM t_rels;
RESET ROLE;

SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(NOT :B = ANY (t_readable()) AND bool_and(t_cars(r) = t_readable()), 'a stranger: exactly the readable cars, without B') FROM t_rels;
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(bool_and(:B = ANY (t_cars(r))), 'the owner keeps their private car in all three') FROM t_rels;
RESET ROLE;

SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert(bool_and(cardinality(t_cars(r)) >= (SELECT count(*) FROM vehicles)), 'service_role reads every car') FROM t_rels;
RESET ROLE; SELECT t_claims('');

-- the migration's own guard refuses an extra read policy before any DDL (run from the repository root)
\set guard `sed -n '/^DO \$g\$/,/^END \$g\$;/p' supabase/migrations/20261223130000_car_detail_rows_follow_vehicle_visibility.sql`
:guard
SELECT t_assert(:'guard' LIKE 'DO $g$%END $g$;', 'the guard passes on the state it was written for');
CREATE POLICY someone_elses ON public.vehicle_intelligence FOR SELECT USING (false);
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'another read policy would keep rows open%', 'an extra read policy is refused');
SELECT 'done' AS car_detail_rows_visibility_contract;
