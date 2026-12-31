-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_private_papers_stay_closed -f this-file.sql
-- Proves 20261231172000_private_papers_stay_closed.sql: a private paper is refused in an open bucket, in a bucket nobody listed and in a picture address of an open bucket,
-- on insert and on a later change, for every writer role; private buckets, other schemes, links and no address pass; a public paper may be open; a receipt read from a photo
-- keeps the photo's address; the four checks are validated; the file runs twice; it refuses to finish while a private paper is still in an open bucket; the undo removes it all.
-- Every name, address and id here is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_private_papers_stay_closed%' OR to_regclass('public.receipts') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_private_papers_stay_closed* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

CREATE TABLE public.vehicle_documents (id int PRIMARY KEY, privacy_level text, file_url text, title text);
CREATE TABLE public.receipts (id int PRIMARY KEY, source_document_table text, file_url text, total numeric);
CREATE TABLE public.documents (id int PRIMARY KEY, is_public boolean, file_url text);
CREATE TABLE public.organization_ownership_verifications (id int PRIMARY KEY, document_url text);

-- One private paper is still in an open bucket: the file must not finish.
INSERT INTO public.vehicle_documents VALUES (1, 'private', 'https://store.example.test/storage/v1/object/public/vehicle-data/vehicles/a/documents/x.pdf', 'late');
\set ON_ERROR_STOP off
\i supabase/migrations/20261231172000_private_papers_stay_closed.sql
\set ON_ERROR_STOP on
RESET statement_timeout; RESET lock_timeout;
DO $$ BEGIN
  IF (SELECT convalidated FROM pg_constraint WHERE conname = 'vehicle_documents_private_paper_address') IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'the check counts as validated although a private paper is still open';
  END IF;
END $$;
UPDATE public.vehicle_documents SET file_url = 'https://store.example.test/storage/v1/object/authenticated/user-documents/u/papers/1/x.pdf' WHERE id = 1;
\i supabase/migrations/20261231172000_private_papers_stay_closed.sql
\i supabase/migrations/20261231172000_private_papers_stay_closed.sql

CREATE FUNCTION public.t_refused(p_sql text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN false; EXCEPTION WHEN check_violation THEN RETURN true; END $$;

DO $$
DECLARE s constant text := 'https://store.example.test/storage/v1/'; r text; bad text[] := '{}'; good text[] := '{}'; a text;
BEGIN
  IF (SELECT count(*) FROM pg_constraint WHERE conname LIKE '%\_private\_paper\_address' AND convalidated) <> 4 THEN RAISE EXCEPTION 'four validated checks expected'; END IF;

  bad := ARRAY[s || 'object/public/vehicle-data/vehicles/a/documents/x.pdf', s || 'object/public/tool-data/u/receipts/x.pdf', s || 'object/public/receipts/x.pdf',
    s || 'render/image/public/vehicle-photos/u/x.jpg?width=600', s || 'object/authenticated/vehicle-images/u/x.jpg', s || 'object/public/a-new-bucket/x.pdf',
    s || 'object/public/vehicle-data/user-documents/x.pdf', s || 's3/vehicle-data/x.pdf', s || 'object/info/public/vehicle-data/x.pdf'];
  good := ARRAY[s || 'object/authenticated/user-documents/u/papers/1/x.pdf', s || 'object/public/deal-documents/d/x.pdf', s || 'object/sign/ownership-documents/o/x.pdf?token=t',
    s || 'object/authenticated/capture-media/u/x.jpg', 'nuke-books://u/abc', 'https://mail.example.test/message/1', 'reference-docs/a/b', ''];
  FOREACH a IN ARRAY bad LOOP
    IF public.paper_address_is_closed(a) THEN RAISE EXCEPTION 'open address passes: %', a; END IF;
  END LOOP;
  FOREACH a IN ARRAY good LOOP
    IF NOT public.paper_address_is_closed(a) THEN RAISE EXCEPTION 'closed address refused: %', a; END IF;
  END LOOP;
  IF public.paper_address_is_closed(NULL) IS DISTINCT FROM true THEN RAISE EXCEPTION 'no address must pass'; END IF;

  FOREACH r IN ARRAY ARRAY['authenticated', 'service_role'] LOOP
    EXECUTE format('SET LOCAL ROLE %I', r);
    IF NOT public.t_refused(format('INSERT INTO public.vehicle_documents VALUES (10, ''private'', %L)', bad[1])) THEN RAISE EXCEPTION '%: private paper lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.vehicle_documents VALUES (10, NULL, %L)', bad[1])) THEN RAISE EXCEPTION '%: paper without a level lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.vehicle_documents VALUES (10, ''organization'', %L)', bad[1])) THEN RAISE EXCEPTION '%: organization paper lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.receipts VALUES (10, ''vehicle_documents'', %L)', bad[1])) THEN RAISE EXCEPTION '%: receipt lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.receipts VALUES (10, NULL, %L)', bad[2])) THEN RAISE EXCEPTION '%: receipt without a source lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.documents VALUES (10, false, %L)', bad[1])) THEN RAISE EXCEPTION '%: document lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.documents VALUES (10, NULL, %L)', bad[1])) THEN RAISE EXCEPTION '%: document of unknown kind lands open', r; END IF;
    IF NOT public.t_refused(format('INSERT INTO public.organization_ownership_verifications VALUES (10, %L)', bad[1])) THEN RAISE EXCEPTION '%: company proof lands open', r; END IF;
    RESET ROLE;
  END LOOP;

  INSERT INTO public.vehicle_documents VALUES (20, 'public', bad[1], 'a brochure'), (21, 'private', good[1], 'a paper'), (22, 'private', NULL, 'no file');
  INSERT INTO public.receipts VALUES (20, 'vehicle_images', bad[4], 1), (21, 'vehicle_documents', good[1], 1), (22, 'gmail', good[6], 1);
  INSERT INTO public.documents VALUES (20, true, bad[1]), (21, false, good[2]);
  INSERT INTO public.organization_ownership_verifications VALUES (20, good[3]);
  -- a later change is held to the same rule: an open paper cannot turn private, a private one cannot turn open
  IF NOT public.t_refused('UPDATE public.vehicle_documents SET privacy_level = ''private'' WHERE id = 20') THEN RAISE EXCEPTION 'an open paper turns private without moving'; END IF;
  IF NOT public.t_refused(format('UPDATE public.vehicle_documents SET file_url = %L WHERE id = 21', bad[1])) THEN RAISE EXCEPTION 'a private paper moves into the open'; END IF;
  IF NOT public.t_refused('UPDATE public.receipts SET source_document_table = ''vehicle_documents'' WHERE id = 20') THEN RAISE EXCEPTION 'a photo receipt turns into a paper in the open'; END IF;
  UPDATE public.receipts SET total = 2 WHERE id IN (20, 21, 22);
  IF has_function_privilege('anon', 'public.paper_address_is_closed(text)', 'EXECUTE') THEN RAISE EXCEPTION 'a visitor may call the rule'; END IF;
END $$;

\i supabase/rollbacks/20261231172000_private_papers_stay_closed_down.sql
DO $$ BEGIN
  IF EXISTS (SELECT FROM pg_constraint WHERE conname LIKE '%\_private\_paper\_address') OR to_regprocedure('public.paper_address_is_closed(text)') IS NOT NULL THEN
    RAISE EXCEPTION 'the undo leaves something behind';
  END IF;
END $$;
\echo 'private_papers_stay_closed: ok'
