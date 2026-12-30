-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_search_text -f this-file.sql
-- Proves 20261230014800: a visitor, signed out or in, can no longer select, filter or order by vehicles.search_vector; the other
-- columns stay readable, a search that runs as its owner still answers, and the file refuses while a reader would break or a wider
-- grant is left. Every number here is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
CREATE TABLE public.vehicles (id integer PRIMARY KEY, make text, description text, search_vector tsvector);
INSERT INTO public.vehicles VALUES (1, 'Ford', 'Runs well, call 702-555-0134', to_tsvector('english', 'Ford. Runs well, call 702-555-0134'));
GRANT SELECT (id, make, search_vector) ON public.vehicles TO anon, authenticated;
CREATE FUNCTION public.search_as_owner(q text) RETURNS SETOF integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT v.id FROM public.vehicles v WHERE v.search_vector @@ plainto_tsquery('english', q) $$;
CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_as(p_role text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  BEGIN EXECUTE p_sql INTO v; EXCEPTION WHEN insufficient_privilege THEN v := 'refused'; END;
  RESET ROLE; RETURN v;
END $$;
\set grant_migration `cat supabase/migrations/20261230014800_vehicle_search_text_column_grant.sql`
SELECT public.t_assert(public.t_as('anon', 'SELECT search_vector::text FROM public.vehicles') ~ '0134', 'the defect: a visitor reads the words of a closed column');

-- A search a visitor runs with their own rights would break, so the file refuses.
\set ON_ERROR_STOP off
CREATE FUNCTION public.search_as_visitor(q text) RETURNS SETOF integer LANGUAGE sql STABLE AS $$
  SELECT v.id FROM public.vehicles v WHERE v.search_vector @@ plainto_tsquery('english', q) $$;
:grant_migration
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(has_column_privilege('anon', 'public.vehicles', 'search_vector', 'SELECT'), 'refused while a visitor-run search reads it');
DROP FUNCTION public.search_as_visitor(text);
-- A wider grant would leave it open.
\set ON_ERROR_STOP off
GRANT SELECT ON public.vehicles TO PUBLIC;
:grant_migration
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(has_column_privilege('anon', 'public.vehicles', 'search_vector', 'SELECT') AND (SELECT count(*) FROM pg_attribute WHERE attrelid = 'public.vehicles'::regclass AND attname = 'search_vector' AND attacl::text ~ 'anon=r') = 1, 'refused, and rolled back, under a wider grant');
REVOKE SELECT ON public.vehicles FROM PUBLIC;

\ir ../migrations/20261230014800_vehicle_search_text_column_grant.sql
\ir ../migrations/20261230014800_vehicle_search_text_column_grant.sql
SELECT public.t_assert(public.t_as(r, q) = 'refused', r || ' may not run: ' || q)
  FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['SELECT search_vector::text FROM public.vehicles', 'SELECT id::text FROM public.vehicles WHERE search_vector @@ to_tsquery(''ford'')',
    'SELECT id::text FROM public.vehicles ORDER BY search_vector']) q;
SELECT public.t_assert(public.t_as(r, 'SELECT make FROM public.vehicles') = 'Ford' AND public.t_as(r, 'SELECT public.search_as_owner(''ford'')::text') = '1', r || ' still reads the car and searches it')
  FROM unnest(ARRAY['anon', 'authenticated']) r;
