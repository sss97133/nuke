-- Disposable PG17 only. Synthetic fixtures; the walk's place and pick (20261225015500) over the actual lot writer.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.assets') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable database required';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Live shapes (subset of columns), as of 2026-11-08.
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text,
  base_trust_score numeric);
CREATE TABLE public.assets(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_type text NOT NULL, title text, description text,
  creator_id uuid, owner_id uuid, organization_id uuid, status text DEFAULT 'active', visibility text DEFAULT 'private', vehicle_id uuid,
  attributes jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  CONSTRAINT assets_asset_type_check CHECK (asset_type = ANY (ARRAY['image','vehicle','garment','publication','issue','article','shoot',
    'equipment','tool','part','material','goods'])));
CREATE TABLE public.asset_observations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), asset_id uuid REFERENCES public.assets(id) ON DELETE CASCADE,
  source_id uuid, kind text NOT NULL, observed_at timestamptz NOT NULL, content_text text, structured_data jsonb DEFAULT '{}'::jsonb, content_hash text NOT NULL,
  confidence numeric DEFAULT 0.5, source_url text, source_identifier text, extraction_method text, agent_model text, superseded_by uuid,
  supersedes uuid, created_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX asset_observations_photo_sighting_uidx ON public.asset_observations (asset_id, source_identifier, extraction_method)
  WHERE kind = 'photo_sighting';
CREATE TABLE public.source_census(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid REFERENCES public.observation_sources(id),
  universe_total integer, universe_active integer, census_method text NOT NULL, census_confidence numeric, census_url text, census_notes text,
  census_at timestamptz NOT NULL DEFAULT now(), by_year jsonb DEFAULT '{}', by_make jsonb DEFAULT '{}', by_category jsonb DEFAULT '{}',
  raw_response jsonb, created_at timestamptz DEFAULT now());
CREATE TABLE public.external_identities(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL, profile_url text,
  display_name text, claimed_by_user_id uuid, claimed_at timestamptz, claim_confidence integer DEFAULT 0, first_seen_at timestamptz DEFAULT now(),
  last_seen_at timestamptz DEFAULT now(), metadata jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(), user_id uuid,
  CONSTRAINT external_identities_platform_handle_key UNIQUE (platform, handle));
ALTER TABLE public.assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_observations ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.profiles(id uuid PRIMARY KEY, username text, full_name text, is_public boolean DEFAULT true);
INSERT INTO public.profiles (id, username, full_name) VALUES ('0b9f107a-0000-4000-8000-000000000001', 'holder', 'A Working Photographer');
INSERT INTO public.observation_sources (id, slug, display_name, base_trust_score)
VALUES ('ad7104a3-48aa-486e-afff-f9f8af614883', 'bonhams', 'Bonhams', 0.90), ('ad7104a3-48aa-486e-afff-f9f8af614800', 'owner-input', 'Owner input', 0.95);

\ir ../migrations/20261108170000_asset_lots.sql
\ir ../migrations/20261108200000_asset_lot_walk.sql
\ir ../migrations/20261113210000_asset_lots_house_statements.sql
\ir ../migrations/20261225015500_asset_lot_walk_state.sql
\ir ../migrations/20261225015500_asset_lot_walk_state.sql

-- One lot on a page of a pass; the same lot on another page is the same statement.
CREATE FUNCTION pg_temp.land(p_dept text, p_sid text, p_pass int, p_page int) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.record_asset_lots('bonhams', jsonb_build_array(jsonb_build_object('identity_key', 'bonhams:' || p_sid, 'asset_type', 'artwork',
    'title', 'Lot ' || p_sid, 'source_identifier', p_sid, 'observed_at', '2025-03-20T14:01:00Z', 'extraction_method', 'm1',
    'department_code', p_dept, 'result', 'sold', 'hammer_price', 100, 'currency', 'GBP', 'ts_page', p_page, 'ts_pass', p_pass)))
$$;

-- 1. Nobody but the service.
SELECT set_config('request.jwt.claims', '{"role":"authenticated"}', false);
DO $$ DECLARE q text; r text; BEGIN
  FOREACH q IN ARRAY ARRAY['SELECT public.asset_lot_walk_place(''bonhams'',''EUR'',''m1'')',
      'SELECT public.asset_lot_walk_mark(''bonhams'',''EUR'',''m1'',0,1,1,1)', 'SELECT public.asset_lot_walk_take(''bonhams'',ARRAY[''EUR''],''m1'')'] LOOP
    BEGIN EXECUTE q; RAISE EXCEPTION 'not refused: %', q; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF has_table_privilege(r, 'public.asset_lot_walk_state', 'SELECT') OR has_table_privilege(r, 'public.asset_lot_walk_state', 'INSERT')
       OR has_function_privilege(r, 'public.asset_lot_walk_place(text,text,text)', 'EXECUTE')
       OR has_function_privilege(r, 'public.asset_lot_walk_mark(text,text,text,integer,integer,integer,integer)', 'EXECUTE')
       OR has_function_privilege(r, 'public.asset_lot_walk_take(text,text[],text)', 'EXECUTE') THEN RAISE EXCEPTION '% can reach the walk', r; END IF;
  END LOOP;
  IF has_table_privilege('service_role', 'public.asset_lot_walk_state', 'UPDATE') THEN RAISE EXCEPTION 'the row moves only through its functions'; END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.asset_lot_walk_state'::regclass) THEN RAISE EXCEPTION 'RLS is off'; END IF;
END $$;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);

-- 2. The fault and its fix: an unchanged page leaves no observation, so the derived place stays; the row moves.
DO $$ DECLARE r jsonb; c jsonb; n int; BEGIN
  PERFORM pg_temp.land('EUR', '1', 1, 38);
  c := public.asset_lot_walk_place('bonhams', 'EUR', 'm1');
  IF c->>'basis' <> 'landed' OR (c->>'pass')::int <> 1 OR (c->>'last_page')::int <> 38 THEN RAISE EXCEPTION 'first place is the landed one: %', c; END IF;
  SELECT count(*) INTO n FROM public.asset_observations;
  r := pg_temp.land('EUR', '1', 1, 39);
  IF (r->>'observations_new')::int <> 0 OR (r->>'observations_same')::int <> 1 THEN RAISE EXCEPTION 'fixture: the lot is unchanged: %', r; END IF;
  IF (public.asset_lot_walk_cursor('bonhams', 'EUR', 'm1')->>'last_page')::int <> 38 THEN RAISE EXCEPTION 'fixture: the derived place should be stuck'; END IF;
  IF NOT public.asset_lot_walk_mark('bonhams', 'EUR', 'm1', 1, 39, 18611, 75) THEN RAISE EXCEPTION 'the mark did not move'; END IF;
  c := public.asset_lot_walk_place('bonhams', 'EUR', 'm1');
  IF c->>'basis' <> 'read' OR (c->>'pass')::int <> 1 OR (c->>'last_page')::int <> 39 THEN RAISE EXCEPTION 'place after an unchanged page: %', c; END IF;
  IF (SELECT count(*) FROM public.asset_observations) <> n THEN RAISE EXCEPTION 'no repeat observation may be written'; END IF;
END $$;

-- 3. The wrap is forward; a late mark of the old pass, or the same page again, changes nothing.
DO $$ DECLARE w record; BEGIN
  PERFORM public.asset_lot_walk_mark('bonhams', 'EUR', 'm1', 1, 75, 18611, 75);
  IF NOT public.asset_lot_walk_mark('bonhams', 'EUR', 'm1', 2, 1, 18612, 75) THEN RAISE EXCEPTION 'the wrap did not move'; END IF;
  IF public.asset_lot_walk_mark('bonhams', 'EUR', 'm1', 1, 76, 1, 1) OR public.asset_lot_walk_mark('bonhams', 'EUR', 'm1', 2, 1, 1, 1) THEN
    RAISE EXCEPTION 'a late or repeated mark moved the place'; END IF;
  SELECT * INTO w FROM public.asset_lot_walk_state WHERE department_code = 'EUR';
  IF (w.pass, w.last_page, w.found, w.total_pages) IS DISTINCT FROM (2, 1, 18612, 75) OR w.read_at IS NULL THEN RAISE EXCEPTION 'row after the wrap: %', w; END IF;
END $$;

-- 4. Two departments, and two methods, keep their own places.
DO $$ BEGIN
  PERFORM public.asset_lot_walk_mark('bonhams', 'PHO', 'm1', 0, 4, 900, 4);
  IF (public.asset_lot_walk_place('bonhams', 'EUR', 'm1')->>'last_page')::int <> 1 OR (public.asset_lot_walk_place('bonhams', 'PHO', 'm1')->>'last_page')::int <> 4
     OR (public.asset_lot_walk_place('bonhams', 'PHO', 'm2')->>'last_page')::int <> 0 THEN RAISE EXCEPTION 'places are mixed'; END IF;
END $$;

-- 5. The pick goes round. EUR is taken and its page fails (no mark): its place stays, the others still get their turns.
DO $$ DECLARE d text[] := ARRAY['WOA', 'EUR', 'PHO']; got text[] := '{}'; before jsonb; BEGIN
  before := public.asset_lot_walk_place('bonhams', 'EUR', 'm1');
  FOR i IN 1..6 LOOP got := got || public.asset_lot_walk_take('bonhams', d, 'm1'); END LOOP;
  IF got <> ARRAY['WOA', 'EUR', 'PHO', 'WOA', 'EUR', 'PHO'] THEN RAISE EXCEPTION 'pick order: %', got; END IF;
  IF public.asset_lot_walk_place('bonhams', 'EUR', 'm1') <> before THEN RAISE EXCEPTION 'a pick moved the place'; END IF;
  IF (public.asset_lot_walk_place('bonhams', 'WOA', 'm1')->>'basis') <> 'landed' THEN RAISE EXCEPTION 'a department taken but never read has no read place'; END IF;
  -- A new department goes first; one left out of the caller's list is not taken.
  IF public.asset_lot_walk_take('bonhams', d || 'NEW'::text, 'm1') <> 'NEW' THEN RAISE EXCEPTION 'a new department goes first'; END IF;
  IF public.asset_lot_walk_take('bonhams', ARRAY['PHO'], 'm1') <> 'PHO' THEN RAISE EXCEPTION 'only the caller''s departments'; END IF;
  -- Marking a taken row keeps its try stamp.
  PERFORM public.asset_lot_walk_mark('bonhams', 'WOA', 'm1', 0, 1, 10, 1);
  IF (SELECT tried_at IS NULL OR last_page <> 1 FROM public.asset_lot_walk_state WHERE department_code = 'WOA') THEN RAISE EXCEPTION 'mark after take'; END IF;
END $$;

-- 6. Undo removes all of it and leaves the older functions.
\ir revert_20261225015500_asset_lot_walk_state.sql
DO $$ BEGIN
  IF to_regclass('public.asset_lot_walk_state') IS NOT NULL OR to_regproc('public.asset_lot_walk_take') IS NOT NULL
     OR to_regproc('public.asset_lot_walk_mark') IS NOT NULL OR to_regproc('public.asset_lot_walk_place') IS NOT NULL THEN RAISE EXCEPTION 'undo left something'; END IF;
  IF (public.asset_lot_walk_cursor('bonhams', 'EUR', 'm1')->>'last_page')::int <> 38 THEN RAISE EXCEPTION 'the old cursor must still answer'; END IF;
END $$;
SELECT 'asset lot walk state contract passed' AS result;
