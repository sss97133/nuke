-- Disposable PG17: scripts/ci/run-db-contracts.sh test_vehicle_has.sql
-- Proves 20270101201341: only tables with a row for this car are named, and a row the caller may not see does not count.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF; END LOOP; END $$;
GRANT USAGE ON SCHEMA public TO anon;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['analysis_signals','auction_events','auction_events_canonical','build_activity_snapshots','image_sets','ownership_verifications','receipts_public_summary','vehicle_build_manifest','vehicle_comments_unified','vehicle_condition_scores','vehicle_documents','vehicle_listings','vehicle_valuations','vehicle_wiring_overlays'] LOOP
    EXECUTE format('CREATE TABLE public.%I (vehicle_id uuid REFERENCES public.vehicles(id), hidden boolean DEFAULT false)', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon', t);
  END LOOP;
END $$;
ALTER TABLE public.ownership_verifications ENABLE ROW LEVEL SECURITY;
CREATE POLICY seen ON public.ownership_verifications FOR SELECT TO anon USING (NOT hidden);
\ir ../migrations/20270101201341_what_a_car_has.sql
\ir ../migrations/20270101201341_what_a_car_has.sql
INSERT INTO public.vehicles VALUES ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
INSERT INTO public.image_sets VALUES ('00000000-0000-0000-0000-000000000001');
INSERT INTO public.ownership_verifications VALUES ('00000000-0000-0000-0000-000000000001', true), ('00000000-0000-0000-0000-000000000002', false);
SET ROLE anon;
DO $$ BEGIN
  ASSERT public.vehicle_has('00000000-0000-0000-0000-000000000001') = ARRAY['image_sets'], 'a hidden row is not told';
  ASSERT public.vehicle_has('00000000-0000-0000-0000-000000000002') = ARRAY['ownership_verifications'], 'only its own';
  ASSERT public.vehicle_has('00000000-0000-0000-0000-000000000003') = ARRAY[]::text[], 'nothing is an empty list, not null';
END $$;
RESET ROLE;
\ir ../rollbacks/20270101201341_what_a_car_has_down.sql
DO $$ BEGIN ASSERT to_regprocedure('public.vehicle_has(uuid)') IS NULL, 'the undo'; END $$;
