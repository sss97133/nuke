-- Contract for 20261225053000: the service role can count, skip and clear a page; nobody else can read it; the undo removes it.
\set ON_ERROR_STOP on
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
  ALTER ROLE service_role BYPASSRLS;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated; -- as on the live project

\ir ../migrations/20261225053000_source_walk_page_tries.sql
\ir ../migrations/20261225053000_source_walk_page_tries.sql

SET ROLE service_role;
INSERT INTO public.source_walk_page_tries (source_slug, walk, pass, page, tries, lot_ids) VALUES ('bonhams','typesense_land',32,61,1,'{1-1,1-2}');
INSERT INTO public.source_walk_page_tries (source_slug, walk, pass, page, tries, lot_ids) VALUES ('bonhams','typesense_land',32,61,2,'{1-1,1-2}')
  ON CONFLICT (source_slug, walk, pass, page) DO UPDATE SET tries = excluded.tries, lot_ids = excluded.lot_ids;
UPDATE public.source_walk_page_tries SET skipped_at = now(), last_error = 'HTTP 546' WHERE page = 61;
DO $$ BEGIN
  IF (SELECT count(*) FROM public.source_walk_page_tries WHERE tries = 2 AND skipped_at IS NOT NULL AND cardinality(lot_ids) = 2) <> 1 THEN
    RAISE EXCEPTION 'the skipped page is not one row with its tries and lots';
  END IF;
END $$;
DELETE FROM public.source_walk_page_tries WHERE page = 61;
RESET ROLE;

DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
    IF has_table_privilege(r, 'public.source_walk_page_tries', 'SELECT, INSERT, UPDATE, DELETE') THEN RAISE EXCEPTION '% can reach the table', r; END IF;
  END LOOP;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.source_walk_page_tries'::regclass) THEN RAISE EXCEPTION 'row level security is off'; END IF;
END $$;

\ir revert_20261225053000_source_walk_page_tries.sql
DO $$ BEGIN IF to_regclass('public.source_walk_page_tries') IS NOT NULL THEN RAISE EXCEPTION 'the undo left the table'; END IF; END $$;
