-- Disposable PostgreSQL only. Proves 20261222133000_nuke_grade_v1.sql: the migration adds tables, seeds a draft formula
-- and grades nothing by itself; a refresh with no active formula writes nothing; with the formula active a car with no
-- lot is ungraded, the same car is graded once a closed lot arrives, a missing price files one backfill request that
-- closes when the price lands; the public reader hides private and deleted vehicles; API roles reach only the reader.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'disposable database only'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
-- Same default privileges as live: new public tables are granted to the API roles unless a migration revokes them.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated;

-- The columns the collector reads, with their live types (read 2026-12-22).
CREATE TYPE public.source_category AS ENUM ('auction', 'marketplace', 'registry', 'owner', 'internal');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.field_evidence_source_type_map (raw_source_type text, observation_source_slug text, method text, basis text NOT NULL);
CREATE TABLE public.field_evidence (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), field_name text, proposed_value text,
  source_type text, status text, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_vin_evidence (id bigint GENERATED ALWAYS AS IDENTITY, vehicle_id uuid REFERENCES public.vehicles (id), vin_value text, source_url text, retired_at timestamptz);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text, category public.source_category);
CREATE TABLE public.vehicle_observations (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), source_id uuid, source_url text,
  source_vin text, structured_data jsonb, is_superseded boolean);
CREATE TABLE public.auction_events (id uuid DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), source text, source_url text, source_listing_id text,
  canonical_listing_url text, auction_end_date timestamptz, outcome text, hammer_price numeric, winning_bid numeric, high_bid numeric,
  comments_count integer, duplicate_of uuid);
CREATE TABLE public.auction_event_duplicate_mark (event_id uuid, scope text, retired_at timestamptz);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, source text, source_url text,
  is_duplicate boolean, is_superseded boolean, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_listing_documents (id bigint, vehicle_id uuid REFERENCES public.vehicles (id), image_id uuid REFERENCES public.vehicle_images (id), revoked_at timestamptz);
CREATE TABLE public.vehicle_documents (id uuid, vehicle_id uuid REFERENCES public.vehicles (id), uploaded_by uuid, privacy_level text, created_at timestamptz);
-- Class only: the live function also normalizes and checks digits.
CREATE FUNCTION public.vin_format_check(p_vin text, p_year integer, OUT vin_normalized text, OUT vin_format_class text, OUT check_digit_valid boolean)
LANGUAGE sql IMMUTABLE AS $$ SELECT p_vin, CASE WHEN p_year >= 1981 THEN 'wrong_length_post1980' ELSE 'pre1981_chassis' END, NULL::boolean $$;

INSERT INTO public.vehicles VALUES
  ('10000000-0000-0000-0000-000000000001', 1970, true, NULL, NULL),
  ('10000000-0000-0000-0000-000000000002', 1970, false, NULL, NULL),
  ('10000000-0000-0000-0000-000000000003', 1970, true, now(), NULL),
  ('10000000-0000-0000-0000-000000000004', 1970, true, now(), '10000000-0000-0000-0000-000000000001');
INSERT INTO public.vehicle_documents VALUES
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'private', now()),
  ('30000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'organization', now()),
  ('30000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'public', now());
INSERT INTO public.vehicle_images (vehicle_id, user_id, source) VALUES
  ('10000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'fixture_capture');
INSERT INTO public.observation_sources VALUES ('20000000-0000-0000-0000-000000000001', 'fixture-auction', 'auction');
INSERT INTO public.field_evidence (vehicle_id, field_name, proposed_value, source_type, status)
  VALUES ('10000000-0000-0000-0000-000000000001', 'vin', 'FIXTURE00001', 'fixture_listing', 'pending');

\ir ../migrations/20261215204500_reference_citations.sql
\ir ../migrations/20261222133000_nuke_grade_v1.sql

-- 1. Installed and off.
DO $$ BEGIN
  ASSERT (SELECT count(*) = 1 AND bool_and(status = 'draft') FROM public.nuke_grade_formulas), 'one formula, draft';
  ASSERT (SELECT count(*) FROM public.nuke_vehicle_grades) + (SELECT count(*) FROM public.nuke_grade_queue)
       + (SELECT count(*) FROM public.nuke_grade_backfill_requests) = 0, 'no grade, queue or request rows';
  PERFORM public.nuke_vehicle_grade_refresh('10000000-0000-0000-0000-000000000001');
  ASSERT (SELECT count(*) FROM public.nuke_vehicle_grades) = 0, 'a refresh with no active formula writes nothing';
  ASSERT public.nuke_vehicle_grade_read('10000000-0000-0000-0000-000000000001') ->> 'ungraded_reason' = 'no_active_formula', 'reader is off';
END $$;

SELECT table_name, problem FROM public.reference_table_registry_violations();
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE table_name LIKE 'nuke%'), 'the rule table is registered with its citation column';
END $$;

-- 2. API roles reach the reader only.
DO $$
DECLARE t text; f regprocedure;
BEGIN
  FOREACH t IN ARRAY ARRAY['nuke_grade_formulas', 'nuke_grade_scrutiny_rules', 'nuke_vehicle_grades', 'nuke_grade_queue',
                           'nuke_grade_gap_kinds', 'nuke_grade_backfill_requests'] LOOP
    ASSERT NOT has_table_privilege('anon', 'public.' || t, 'SELECT, INSERT, UPDATE, DELETE')
       AND NOT has_table_privilege('authenticated', 'public.' || t, 'SELECT, INSERT, UPDATE, DELETE'), t || ' is closed to API roles';
    ASSERT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || t)::regclass), t || ' has row security';
  END LOOP;
  FOR f IN SELECT oid::regprocedure FROM pg_proc WHERE proname LIKE 'nuke\_grade\_%' OR proname LIKE 'nuke\_vehicle\_grade\_%' LOOP
    ASSERT has_function_privilege('anon', f, 'EXECUTE') = (f = 'public.nuke_vehicle_grade_read(uuid)'::regprocedure), f::text || ' anon execute';
  END LOOP;
END $$;

-- 3. Active: no lot is ungraded; a closed lot grades the same car; a missing price files a request that later closes.
UPDATE public.nuke_grade_formulas SET status = 'active';
DO $$
DECLARE v uuid := '10000000-0000-0000-0000-000000000001'; r jsonb; g numeric;
BEGIN
  PERFORM public.nuke_vehicle_grade_refresh(v);
  r := public.nuke_vehicle_grade_read(v);
  ASSERT r ->> 'status' = 'ungraded' AND r ->> 'ungraded_reason' = 'no_lot' AND r -> 'grade' = 'null'::jsonb, 'no lot: ungraded, no number';

  INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, auction_end_date)
    VALUES (v, 'fixture', 'https://www.example.com/lot/1/', 'sold', now() - interval '1 day');
  INSERT INTO public.vehicle_observations (vehicle_id, source_id, source_url, source_vin, is_superseded)
    VALUES (v, '20000000-0000-0000-0000-000000000001', 'https://example.com/lot/1', 'FIXTURE00001', false);
  PERFORM public.nuke_vehicle_grade_refresh(v);
  r := public.nuke_vehicle_grade_read(v); g := (r ->> 'grade')::numeric;
  ASSERT r ->> 'status' = 'graded' AND g BETWEEN 1 AND 10, 'the first closed lot grades the car: ' || r::text;
  ASSERT (SELECT count(*) FROM public.nuke_grade_backfill_requests WHERE gap_kind = 'lot_closed_unpriced' AND status = 'open') = 1,
    'a missing price files one request';

  UPDATE public.auction_events SET hammer_price = 1000 WHERE vehicle_id = v;
  PERFORM public.nuke_vehicle_grade_refresh(v);
  ASSERT (SELECT status FROM public.nuke_grade_backfill_requests WHERE gap_kind = 'lot_closed_unpriced') = 'filled', 'the request closes once filled';
  ASSERT (public.nuke_vehicle_grade_read(v) ->> 'grade')::numeric = g, 'the price is not part of the score';
END $$;

-- 4. Public reader: a merged id resolves to the live car; private and deleted cars show nothing.
SET ROLE anon;
DO $$ BEGIN
  ASSERT public.nuke_vehicle_grade_read('10000000-0000-0000-0000-000000000004') ->> 'status' = 'graded', 'merged id reads the live car';
  ASSERT public.nuke_vehicle_grade_read('10000000-0000-0000-0000-000000000002') ->> 'ungraded_reason' = 'not_public', 'private car is hidden';
  ASSERT public.nuke_vehicle_grade_read('10000000-0000-0000-0000-000000000003') ->> 'ungraded_reason' = 'not_public', 'deleted car is hidden';
END $$;
DO $$ DECLARE r jsonb := public.nuke_vehicle_grade_read('10000000-0000-0000-0000-000000000001'); BEGIN
  ASSERT NOT (r #> '{components,documents}') ?| ARRAY['private_count', 'held', 'origins'], 'document counts stay private';
  ASSERT r #> '{components,documents,cites}' = '["vehicle_documents:30000000-0000-0000-0000-000000000003"]', 'only the public document is cited';
  ASSERT r #> '{components,photos,origins}' = '1' AND r::text NOT LIKE '%40000000-0000%', 'photo origins are a count, with no uploader id';
END $$;
RESET ROLE;

-- 5. A backfill request follows its subject when a merge moves it to another vehicle.
INSERT INTO public.vehicles VALUES ('10000000-0000-0000-0000-000000000005', 1970, true, NULL, NULL);
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date)
  VALUES ('50000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'fixture', 'https://example.com/lot/2', 'sold', now());
SELECT public.nuke_vehicle_grade_refresh('10000000-0000-0000-0000-000000000002');
UPDATE public.auction_events SET vehicle_id = '10000000-0000-0000-0000-000000000005' WHERE id = '50000000-0000-0000-0000-000000000001';
SELECT public.nuke_vehicle_grade_refresh('10000000-0000-0000-0000-000000000005');
DO $$ BEGIN
  ASSERT (SELECT bool_and(vehicle_id = '10000000-0000-0000-0000-000000000005') AND count(*) > 0 FROM public.nuke_grade_backfill_requests
           WHERE subject_id = '50000000-0000-0000-0000-000000000001'), 'the request moved with its lot';
END $$;
\echo nuke_grade_v1 contract passed
