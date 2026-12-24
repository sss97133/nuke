-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_broadcast_vis -f this-file.sql
-- The broadcast reader lists a bound vehicle only while it is public and not deleted. Synthetic rows only.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, trim text, vin text,
  sale_price numeric, is_public boolean, deleted_at timestamptz);
CREATE TABLE public.publications (id uuid PRIMARY KEY, organization_id uuid, platform text, platform_id text, title text,
  platform_url text, publication_date date);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles(id), source_id uuid, source_identifier text, source_url text,
  observed_at timestamptz, ingested_at timestamptz, context_bound_at timestamptz, subject_type text,
  subject_organization_id uuid, confidence text, confidence_score numeric, content_text text, structured_data jsonb,
  is_superseded boolean, property_id uuid, auction_event_id uuid, citation_publication_id uuid);
CREATE FUNCTION public.text_for_viewer(o public.vehicle_observations) RETURNS text LANGUAGE sql STABLE
  AS $$ SELECT o.content_text $$;
CREATE FUNCTION public.read_broadcast_entity_profile(uuid, integer) RETURNS jsonb LANGUAGE sql STABLE
  AS $$ SELECT '{}'::jsonb $$;
\ir helpers/broadcast_reader_live_20261224.sql

INSERT INTO public.vehicles (id, make, vin, is_public, deleted_at) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Public', 'V1', true, NULL),
  ('00000000-0000-0000-0000-0000000000a2', 'Private', 'V2', false, NULL),
  ('00000000-0000-0000-0000-0000000000a3', 'Unset', 'V3', NULL, NULL),
  ('00000000-0000-0000-0000-0000000000a4', 'Deleted', 'V4', true, now());
INSERT INTO public.publications (id, organization_id, platform) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', 'youtube');
INSERT INTO public.vehicle_observations (vehicle_id, source_id, subject_type, citation_publication_id)
SELECT id, 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4', 'vehicle', '00000000-0000-0000-0000-0000000000b1' FROM public.vehicles;

CREATE FUNCTION pg_temp.makes() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(x ->> 'make', ',' ORDER BY x ->> 'make') FROM jsonb_array_elements(
    public.get_organization_broadcast_intelligence('00000000-0000-0000-0000-0000000000c1') -> 'bound_vehicles') x
$$;
DO $$ BEGIN
  IF pg_temp.makes() IS DISTINCT FROM 'Deleted,Private,Public,Unset' THEN
    RAISE EXCEPTION 'control: the old body should list all four, got %', pg_temp.makes(); END IF;
END $$;
\ir ../migrations/20261224130000_broadcast_reader_public_vehicles_only.sql
\ir ../migrations/20261224130000_broadcast_reader_public_vehicles_only.sql
DO $$ BEGIN
  IF pg_temp.makes() IS DISTINCT FROM 'Public' THEN
    RAISE EXCEPTION 'expected only the public vehicle, got %', pg_temp.makes(); END IF;
  RAISE NOTICE 'PASS broadcast_reader_public_vehicles_only';
END $$;
