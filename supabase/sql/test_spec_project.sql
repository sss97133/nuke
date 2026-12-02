-- Contract for 20261201203000_spec_project (empty disposable PG17; dependencies stubbed, fixtures synthetic).
-- Asserts: null spec columns fill from a single winning active membership; a filled column is left alone;
-- a kind with two set_keys is skipped; dry run writes nothing; apply is revertible; the migration is idempotent.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PG17 database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY,
  deleted_at timestamptz,
  engine_code text,
  engine_source text,
  engine_displacement text,
  transmission_model text,
  transmission_speeds integer,
  paint_code text,
  transmission_type text,
  model text,
  trim text
);
CREATE TABLE public.data_sets (
  id uuid PRIMARY KEY,
  set_kind text NOT NULL,
  set_key text NOT NULL,
  rule_version text NOT NULL DEFAULT 'data_set_keys_v1'
);
CREATE TABLE public.data_set_members (
  id bigserial PRIMARY KEY,
  set_id uuid NOT NULL REFERENCES public.data_sets(id),
  member_type text NOT NULL,
  member_id uuid NOT NULL,
  vehicle_id uuid REFERENCES public.vehicles(id),
  confidence numeric(4,3) NOT NULL,
  state text NOT NULL DEFAULT 'active'
);

INSERT INTO public.vehicles (id, engine_code, paint_code) VALUES
  ('10000000-0000-4000-8000-000000000001', NULL, NULL),   -- fillable
  ('10000000-0000-4000-8000-000000000002', 'EXISTING', NULL), -- engine_code already filled; paint fillable
  ('10000000-0000-4000-8000-000000000003', NULL, NULL);  -- trans_model conflict

INSERT INTO public.data_sets (id, set_kind, set_key) VALUES
  ('20000000-0000-4000-8000-000000000001', 'engine_code', 'engine_code:ls6'),
  ('20000000-0000-4000-8000-000000000002', 'engine_cid', 'engine_cid:455'),
  ('20000000-0000-4000-8000-000000000003', 'trans_model', 'trans_model:m22'),
  ('20000000-0000-4000-8000-000000000004', 'trans_speeds', 'trans_speeds:4'),
  ('20000000-0000-4000-8000-000000000005', 'paint_code', 'paint_code:wa'),
  ('20000000-0000-4000-8000-000000000006', 'trans_type', 'trans_type:manual'),
  ('20000000-0000-4000-8000-000000000007', 'trans_model', 'trans_model:muncie'),
  ('20000000-0000-4000-8000-000000000008', 'engine_code', 'engine_code:ls6'); -- same key as 001, for vehicle 2

INSERT INTO public.data_set_members (set_id, member_type, member_id, vehicle_id, confidence, state) VALUES
  ('20000000-0000-4000-8000-000000000001', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.90, 'active'),
  ('20000000-0000-4000-8000-000000000002', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.85, 'active'),
  ('20000000-0000-4000-8000-000000000003', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.80, 'active'),
  ('20000000-0000-4000-8000-000000000004', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.80, 'active'),
  ('20000000-0000-4000-8000-000000000005', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.70, 'active'),
  ('20000000-0000-4000-8000-000000000006', 'vehicle', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 0.70, 'active'),
  ('20000000-0000-4000-8000-000000000008', 'vehicle', '10000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 0.90, 'active'),
  ('20000000-0000-4000-8000-000000000005', 'vehicle', '10000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 0.70, 'active'),
  ('20000000-0000-4000-8000-000000000003', 'vehicle', '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003', 0.80, 'active'),
  ('20000000-0000-4000-8000-000000000007', 'vehicle', '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003', 0.80, 'active');


\ir ../migrations/20261201203000_spec_project.sql
\ir ../migrations/20261201203000_spec_project.sql
\ir ../migrations/20261201211000_spec_project_slice.sql
\ir ../migrations/20261201211000_spec_project_slice.sql
\ir ../migrations/20261201230000_producer_drain_crons.sql
\ir ../migrations/20261201230000_producer_drain_crons.sql

DO $$
DECLARE rec jsonb;
BEGIN
  ASSERT public.spec_project_value_v1('engine_code:ls6', 'tail_upper') = 'LS6', 'tail_upper';
  ASSERT public.spec_project_value_v1('engine_cid:455', 'tail') = '455', 'tail';
  ASSERT public.spec_project_value_v1('trans_speeds:4', 'tail_int') = '4', 'tail_int';

  rec := public.spec_project_v1(true, 500, 'test-dry', NULL);
  ASSERT (rec->>'dry_run')::boolean AND (rec->>'eligible_fills')::int = 7,
    'six fills on vehicle 1 plus paint on vehicle 2; engine_code on 2 is already set; trans_model on 3 conflicts';
  ASSERT (SELECT engine_code IS NULL AND paint_code IS NULL FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000001'),
    'dry run writes no vehicles columns';

  rec := public.spec_project_v1(true, 500, 'test-dry-slice', NULL, 16);
  ASSERT (rec->>'eligible_fills')::int = 7, 'slice 16 holds the three test vehicles (ids start with 10)';
  rec := public.spec_project_v1(true, 500, 'test-dry-slice0', NULL, 0);
  ASSERT (rec->>'eligible_fills')::int = 0, 'slice 0 is empty';

  rec := public.spec_project_v1(false, 500, 'test-apply', NULL);
  ASSERT (rec->>'filled')::int = 7, 'seven columns filled';
  BEGIN
    PERFORM public.spec_project_v1(false, 500, 'test-apply', NULL);
    RAISE EXCEPTION 'expected reused spec run_id to fail';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM NOT LIKE '%already has a stored receipt%' THEN RAISE; END IF;
  END;
  ASSERT (SELECT engine_code = 'LS6' AND engine_displacement = '455' AND transmission_model = 'M22'
               AND transmission_speeds = 4 AND paint_code = 'WA' AND transmission_type = 'MANUAL'
               AND engine_source = 'spec_project_v1:test-apply'
            FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000001'),
    'vehicle 1 null columns filled from memberships';
  ASSERT (SELECT engine_code = 'EXISTING' AND engine_source IS NULL AND paint_code = 'WA'
            FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000002'),
    'existing engine_code left alone; paint filled; engine_source not rewritten';
  ASSERT (SELECT transmission_model IS NULL FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000003'),
    'conflicting trans_model is not projected';

  rec := public.spec_project_v1(false, 500, 'test-apply-2', NULL);
  ASSERT (rec->>'filled')::int = 0, 'second apply is a no-op';

  rec := public.spec_project_revert_v1('test-apply');
  ASSERT (rec->>'restored')::int = 7, 'revert restores seven columns';
  ASSERT (SELECT engine_code IS NULL AND engine_displacement IS NULL AND transmission_model IS NULL
               AND transmission_speeds IS NULL AND paint_code IS NULL AND transmission_type IS NULL
               AND engine_source IS NULL
            FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000001'),
    'vehicle 1 is empty again';
  ASSERT (SELECT engine_code = 'EXISTING' AND paint_code IS NULL
            FROM public.vehicles WHERE id = '10000000-0000-4000-8000-000000000002'),
    'vehicle 2 paint reverted; pre-existing engine_code remains';
  ASSERT NOT has_function_privilege('anon', 'public.spec_project_v1(boolean,integer,text,uuid,integer)', 'EXECUTE'),
    'anon cannot execute the producer';
END $$;
\echo spec_project: ok
