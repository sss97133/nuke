-- Disposable PG17 only. Contract for 20261225014500_asset_lot_next_department_window.sql and its undo.
-- "old" is the body production had (14 hour window, md5 checked); every case runs old and new on the same rows.
-- asset_lot_coverage() is a stand-in that reads a table and counts its calls, so a case can say which path ran.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.asset_lot_coverage_cache') IS NOT NULL THEN
    RAISE EXCEPTION 'Empty disposable database required';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE SCHEMA cron;
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$ SELECT 1::bigint $$;

CREATE TABLE public.observation_sources(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL);
CREATE TABLE public.source_census(source_id uuid, census_method text);
CREATE TABLE public.live_counts(source_slug text, department_code text, house_lots integer, landed_lots bigint);
CREATE SEQUENCE public.recomputes;
CREATE FUNCTION public.asset_lot_coverage(p_source_slug text)
RETURNS TABLE(department_code text, department_name text, house_lots integer, house_priced_lots integer, landed_lots bigint,
  landed_priced_lots bigint, first_sale_year integer, last_sale_year integer, census_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  PERFORM nextval('public.recomputes');
  RETURN QUERY SELECT l.department_code, NULL::text, l.house_lots, NULL::integer, l.landed_lots, 0::bigint, NULL::integer,
    NULL::integer, NULL::timestamptz FROM public.live_counts l WHERE l.source_slug = p_source_slug;
END $$;

\ir ../migrations/20261201045544_asset_lot_coverage_cache.sql

-- Production's body, by its md5, kept under another name.
DO $$ DECLARE d text; BEGIN
  d := replace(pg_get_functiondef('public.asset_lot_next_department(text,text[])'::regprocedure), '2 hours', '14 hours');
  EXECUTE replace(d, 'public.asset_lot_next_department(', 'public.old_next_department(');
END $$;
DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.old_next_department(text,text[])'::regprocedure)
     <> '02d116109ef5a2145ca5ac8a5f973e09' THEN RAISE EXCEPTION 'the old body is not the one production had'; END IF;
END $$;

-- From main's 2 hour body; run twice; undo gives production's body; from there again.
\ir ../migrations/20261225014500_asset_lot_next_department_window.sql
\ir ../migrations/20261225014500_asset_lot_next_department_window.sql
\ir revert_20261225014500_asset_lot_next_department_window.sql
DO $$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.asset_lot_next_department(text,text[])'::regprocedure)
     <> '02d116109ef5a2145ca5ac8a5f973e09' THEN RAISE EXCEPTION 'the undo must give the body production had'; END IF;
END $$;
\ir ../migrations/20261225014500_asset_lot_next_department_window.sql
DO $$ DECLARE p record; BEGIN
  SELECT provolatile, prosecdef, proconfig, proacl INTO p FROM pg_proc
  WHERE oid = 'public.asset_lot_next_department(text,text[])'::regprocedure;
  IF p.provolatile <> 's' OR NOT p.prosecdef OR p.proconfig <> ARRAY['search_path=pg_catalog, public'] THEN
    RAISE EXCEPTION 'the function kept neither its settings nor its volatility: %', p; END IF;
END $$;

-- Picks. The live table holds the cached rows, so old and new must agree at every cache age.
INSERT INTO public.live_counts VALUES
  ('h','LOW',100,10), ('h','HIGH',100,90), ('h','NOLAND',50,0),
  ('h','TIE_S',10,5), ('h','TIE_L',20,10), ('h','TIE_B',20,10),   -- same share: larger house first, then the code
  ('h','NULLHOUSE',NULL,3), ('h','ZERO',0,0), ('h','OVER',10,12),
  ('other','LOW',100,99);

-- Which path ran: the cache leaves the counter alone.
CREATE FUNCTION public.pick(p_fn text, p_slug text, p_depts text[], OUT dept text, OUT recomputed boolean)
LANGUAGE plpgsql AS $$
DECLARE a bigint; b bigint; BEGIN
  SELECT CASE WHEN is_called THEN last_value ELSE 0 END INTO a FROM public.recomputes;
  EXECUTE format('SELECT public.%I($1, $2)', p_fn) INTO dept USING p_slug, p_depts;
  SELECT CASE WHEN is_called THEN last_value ELSE 0 END INTO b FROM public.recomputes;
  recomputed := b > a;
END $$;
CREATE FUNCTION public.fill(p_age interval) RETURNS void LANGUAGE sql AS $$
  DELETE FROM public.asset_lot_coverage_cache;
  INSERT INTO public.asset_lot_coverage_cache (source_slug, department_code, house_lots, landed_lots, refreshed_at)
  SELECT source_slug, department_code, house_lots, landed_lots, now() - p_age FROM public.live_counts WHERE p_age IS NOT NULL;
$$;

SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);
DO $$
DECLARE c record; g record; o record; n record;
BEGIN
  FOR g IN SELECT * FROM (VALUES
    ('just refreshed',            interval '1 minute',            false, false),
    ('inside the old window',     interval '13 hours 59 minutes', false, false),
    ('past the old window',       interval '14 hours 1 minute',   true,  false),
    ('just before a refresh',     interval '23 hours 59 minutes', true,  false),
    ('one refresh missed',        interval '48 hours',            true,  false),
    ('past the new window',       interval '50 hours 1 minute',   true,  true),
    ('no cache rows',             NULL::interval,                 true,  true)
  ) a(name, age, old_recomputes, new_recomputes) LOOP
    PERFORM public.fill(g.age);
    FOR c IN SELECT * FROM (VALUES
      ('the furthest behind',       'h', ARRAY['HIGH','LOW'], 'LOW'),
      ('nothing landed yet',        'h', ARRAY['HIGH','LOW','NOLAND'], 'NOLAND'),
      ('a tie, by house size',      'h', ARRAY['TIE_S','TIE_L'], 'TIE_L'),
      ('a tie, by code',            'h', ARRAY['TIE_S','TIE_L','TIE_B'], 'TIE_B'),
      ('no house count',            'h', ARRAY['NULLHOUSE','ZERO','HIGH'], 'HIGH'),
      ('only no house count',       'h', ARRAY['NULLHOUSE','ZERO'], NULL),
      ('more landed than the house','h', ARRAY['OVER','HIGH'], 'HIGH'),
      ('no departments',            'h', ARRAY[]::text[], NULL),
      ('null departments',          'h', NULL::text[], NULL),
      ('a null among them',         'h', ARRAY[NULL,'LOW']::text[], 'LOW'),
      ('an unknown department',     'h', ARRAY['NOPE'], NULL),
      ('another house',             'other', ARRAY['LOW','HIGH'], 'LOW'),
      ('an unknown house',          'none', ARRAY['LOW'], NULL),
      ('a null house',              NULL, ARRAY['LOW'], NULL)
    ) x(name, slug, depts, want) LOOP
      SELECT * INTO o FROM public.pick('old_next_department', c.slug, c.depts);
      SELECT * INTO n FROM public.pick('asset_lot_next_department', c.slug, c.depts);
      IF o.dept IS DISTINCT FROM c.want OR n.dept IS DISTINCT FROM c.want THEN
        RAISE EXCEPTION '%, %: want %, old %, new %', g.name, c.name, c.want, o.dept, n.dept; END IF;
      -- A house with no cache rows recomputes at every age.
      IF o.recomputed IS DISTINCT FROM (g.old_recomputes OR c.slug IS NULL OR c.slug = 'none')
         OR n.recomputed IS DISTINCT FROM (g.new_recomputes OR c.slug IS NULL OR c.slug = 'none') THEN
        RAISE EXCEPTION '%, %: wrong path, old recomputed %, new recomputed %', g.name, c.name, o.recomputed, n.recomputed; END IF;
    END LOOP;
  END LOOP;
END $$;

-- The intended difference: lots landed after the refresh move the live pick, not the cached one, until the cache is rebuilt.
DO $$ DECLARE o text; n text; BEGIN
  PERFORM public.fill(interval '20 hours');
  UPDATE public.live_counts SET landed_lots = 95 WHERE source_slug = 'h' AND department_code = 'LOW';
  o := public.old_next_department('h', ARRAY['LOW','HIGH']);
  n := public.asset_lot_next_department('h', ARRAY['LOW','HIGH']);
  IF o <> 'HIGH' OR n <> 'LOW' THEN RAISE EXCEPTION 'after landing: old recomputes (HIGH), new reads the cache (LOW): %, %', o, n; END IF;
  PERFORM public.fill(interval '0');
  IF public.asset_lot_next_department('h', ARRAY['LOW','HIGH']) <> 'HIGH' THEN RAISE EXCEPTION 'a refresh must move the pick'; END IF;
END $$;

-- Only the service role steers the walk.
DO $$ BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  IF public.asset_lot_next_department('h', ARRAY['LOW']) IS NOT NULL THEN RAISE EXCEPTION 'anon must not steer the walk'; END IF;
END $$;

-- A body the file does not know is refused.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.asset_lot_next_department(text,text[])'::regprocedure), '50 hours', '51 hours');
END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225014500_asset_lot_next_department_window.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF pg_get_functiondef('public.asset_lot_next_department(text,text[])'::regprocedure) NOT LIKE '%51 hours%' THEN
    RAISE EXCEPTION 'an unknown body must be left alone'; END IF;
END $$;
SELECT 'asset_lot_next_department window contract passed' AS result;
