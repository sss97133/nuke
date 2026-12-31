-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_private_paper_moves -f this-file.sql
-- Proves 20261231160500_private_paper_moves.sql and the path it runs with (20261231183100_private_paper_move_path.sql): the new address is worked out from the paper's own row; no row follows before the same file is at the new place; then every
-- row that names the paper follows in one step and its timeline row loses the copy; a duplicate reading stays one and a live one stays live; a public paper, one without an
-- owner, one another person's row names too and one that has no file are refused; a paper in a private bucket or outside the store stays; a file that left before it was planned is
-- found again by its receipts' key; the way back restores every row; only the service role may call it or read the record; the file runs twice; the undo refuses while a paper is moved. A trigger of the timeline table names its table without a schema, as in production.
-- Every name, address and id here is invented. The two receipt triggers are the production ones (20261124206000).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_private_paper_moves%' OR to_regclass('public.receipts') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_private_paper_moves* database';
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

CREATE SCHEMA storage;
CREATE TABLE storage.buckets (id text PRIMARY KEY, public boolean);
CREATE TABLE storage.objects (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), bucket_id text, name text, metadata jsonb, archived_at timestamptz);
INSERT INTO storage.buckets VALUES ('open-files', true), ('user-documents', false), ('deal-documents', false);

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_documents (id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), uploaded_by uuid, document_type text NOT NULL DEFAULT 'receipt', title text, file_url text,
  privacy_level text DEFAULT 'private', created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE TABLE public.documents (id uuid PRIMARY KEY, file_url text NOT NULL, uploaded_by uuid, updated_at timestamptz DEFAULT now());
CREATE TABLE public.organization_ownership_verifications (id uuid PRIMARY KEY, organization_id uuid NOT NULL, user_id uuid NOT NULL, status text NOT NULL, document_url text NOT NULL,
  updated_at timestamptz DEFAULT now());
CREATE TABLE public.timeline_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), title text NOT NULL, metadata jsonb DEFAULT '{}');
-- as in production (detect_timeline_conflicts): a trigger of this table names its table without a schema and has no path of its own
CREATE TABLE public.timeline_event_conflicts (primary_event_id uuid, conflicting_event_id uuid);
CREATE FUNCTION public.detect_timeline_conflicts() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO timeline_event_conflicts SELECT NEW.id, te.id FROM timeline_events te WHERE te.vehicle_id = NEW.vehicle_id AND te.id <> NEW.id AND false;
  RETURN NEW;
END $$;
CREATE TRIGGER detect_timeline_conflicts_trigger AFTER INSERT OR UPDATE ON public.timeline_events FOR EACH ROW EXECUTE FUNCTION public.detect_timeline_conflicts();
CREATE TABLE public.receipts (id uuid PRIMARY KEY, user_id uuid, vendor_name text, file_name text, file_url text, total numeric, total_amount numeric, is_superseded boolean DEFAULT false,
  superseded_at timestamptz, superseded_reason text, duplicate_of uuid, duplicate_reason text, duplicate_run_id text, content_key text, created_at timestamptz DEFAULT now());
CREATE TABLE public.receipt_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), receipt_id uuid REFERENCES public.receipts(id));
CREATE TABLE public.receipt_vehicle_links (receipt_id uuid REFERENCES public.receipts(id), vehicle_id uuid REFERENCES public.vehicles(id), status text, retired_at timestamptz);
-- Production definition, 2026-11-24.
CREATE FUNCTION public.receipt_content_key(p_user uuid, p_vendor text, p_amount numeric, p_file text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  select case when coalesce(regexp_replace(coalesce(p_file,''),'^[0-9]{10,}_',''),'') = '' then null
    else md5(coalesce(p_user::text,'') || '|' || lower(regexp_replace(coalesce(p_vendor,''),'[^a-zA-Z0-9]','','g'))
             || '|' || coalesce(p_amount::text,'') || '|' || regexp_replace(p_file,'^[0-9]{10,}_','')) end $$;
\ir ../migrations/20261124206000_receipt_file_content_key.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'no error'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION public.t_id(p_name text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(p_name)::uuid $$;
CREATE FUNCTION public.t_open(p_name text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'https://store.example/storage/v1/object/public/open-files/' || p_name $$;
CREATE FUNCTION public.t_own(p_owner text, p_paper text, p_name text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'https://store.example/storage/v1/object/authenticated/user-documents/' || public.t_id(p_owner) || '/papers/' || public.t_id(p_paper) || '/' || p_name $$;
CREATE FUNCTION public.t_file(p_bucket text, p_name text, p_etag text, p_archived timestamptz DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO storage.objects (bucket_id, name, metadata, archived_at) VALUES (p_bucket, p_name, jsonb_build_object('eTag', '"' || p_etag || '"', 'size', 100), p_archived) $$;
-- what the store's own move does: the same file, another bucket and name
CREATE FUNCTION public.t_moves(p_step jsonb, p_back boolean DEFAULT false) RETURNS void LANGUAGE plpgsql AS $$
DECLARE f jsonb := CASE WHEN p_back THEN p_step->'to' ELSE p_step->'from' END; t jsonb := CASE WHEN p_back THEN p_step->'from' ELSE p_step->'to' END;
BEGIN
  UPDATE storage.objects SET bucket_id = t->>'bucket', name = t->>'name' WHERE bucket_id = f->>'bucket' AND name = f->>'name' AND archived_at IS NULL;
  PERFORM public.t_assert(FOUND, 'fixture: there is a file to move');
END $$;
-- every address and every standing, without the clocks
CREATE FUNCTION public.t_rows() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(k, v) FROM (
    SELECT 'document ' || id AS k, to_jsonb(d) - 'updated_at' AS v FROM public.vehicle_documents d UNION ALL SELECT 'general ' || id, to_jsonb(d) - 'updated_at' FROM public.documents d
    UNION ALL SELECT 'proof ' || id, to_jsonb(o) - 'updated_at' FROM public.organization_ownership_verifications o UNION ALL SELECT 'line ' || id, to_jsonb(e) FROM public.timeline_events e
    UNION ALL SELECT 'receipt ' || id, to_jsonb(r) FROM public.receipts r) x $$;

-- One person's papers on one car: the invoice was read twice, stands on the timeline and in the general table; the bill has nothing beside it.
INSERT INTO public.vehicles VALUES (public.t_id('car'));
INSERT INTO public.vehicle_documents (id, vehicle_id, uploaded_by, title, file_url, privacy_level) VALUES
  (public.t_id('invoice'), public.t_id('car'), public.t_id('ann'), 'invoice', public.t_open('cars/1/documents/invoice.jpg'), 'private'),
  (public.t_id('bill'), public.t_id('car'), public.t_id('ann'), 'bill', public.t_open('cars/1/documents/bill.jpg'), NULL),
  (public.t_id('left early'), public.t_id('car'), public.t_id('ann'), 'left early', public.t_open('cars/1/documents/early.pdf'), 'private'),
  (public.t_id('gone'), public.t_id('car'), public.t_id('ann'), 'gone', public.t_open('cars/1/documents/gone.pdf'), 'private'),
  (public.t_id('brochure'), public.t_id('car'), public.t_id('ann'), 'brochure', public.t_open('cars/1/documents/brochure.pdf'), 'public'),
  (public.t_id('nobodys'), public.t_id('car'), NULL, 'nobodys', public.t_open('cars/1/documents/nobodys.pdf'), 'private'),
  (public.t_id('shared'), public.t_id('car'), public.t_id('ann'), 'shared', public.t_open('cars/1/documents/shared.pdf'), 'private'),
  (public.t_id('shared too'), public.t_id('car'), public.t_id('bob'), 'shared too', public.t_open('cars/1/documents/shared.pdf'), 'private'),
  (public.t_id('read by bob'), public.t_id('car'), public.t_id('ann'), 'read by bob', public.t_open('cars/1/documents/read.pdf'), 'private'),
  (public.t_id('closed'), public.t_id('car'), public.t_id('ann'), 'closed', 'https://store.example/storage/v1/object/public/deal-documents/closed.pdf', 'private'),
  (public.t_id('elsewhere'), public.t_id('car'), public.t_id('ann'), 'elsewhere', 'https://shop.example/invoice/7', 'private'),
  (public.t_id('unseen'), public.t_id('car'), public.t_id('ann'), 'unseen', public.t_open('cars/1/documents/unseen.jpg'), 'private');
SELECT public.t_file('open-files', 'cars/1/documents/' || f || '.' || x, e) FROM (VALUES ('invoice', 'jpg', 'e-invoice'), ('bill', 'jpg', 'e-bill'), ('early', 'pdf', 'e-early'), ('brochure', 'pdf', 'e-brochure'),
  ('nobodys', 'pdf', 'e-nobodys'), ('shared', 'pdf', 'e-shared'), ('read', 'pdf', 'e-read'), ('unseen', 'jpg', 'e-unseen')) v (f, x, e);
SELECT public.t_file('deal-documents', 'closed.pdf', 'e-closed');
SELECT public.t_file('open-files', 'proofs/tax.pdf', 'e-tax');
INSERT INTO public.receipts (id, user_id, vendor_name, file_name, file_url, total_amount, created_at) VALUES
  (public.t_id('r1'), public.t_id('ann'), 'Shop', 'invoice.jpg', public.t_open('cars/1/documents/invoice.jpg'), 10, '2025-10-01'),
  (public.t_id('r2'), public.t_id('ann'), 'Shop, read again', 'invoice.jpg', public.t_open('cars/1/documents/invoice.jpg'), 11, '2025-10-02'),
  (public.t_id('r3'), public.t_id('ann'), 'Mill', 'early.pdf', public.t_open('cars/1/documents/early.pdf'), 12, '2025-10-03'),
  (public.t_id('r4'), public.t_id('bob'), 'Mill', 'read.pdf', public.t_open('cars/1/documents/read.pdf'), 13, '2025-10-04');
SELECT public.t_assert((SELECT duplicate_of = public.t_id('r1') AND is_superseded AND file_content_key = '"e-invoice":100' FROM public.receipts WHERE id = public.t_id('r2')),
  'fixture: the second reading of the invoice is a duplicate, and both have the file''s key');
INSERT INTO public.documents (id, file_url, uploaded_by) VALUES (public.t_id('general'), public.t_open('cars/1/documents/invoice.jpg'), public.t_id('ann'));
INSERT INTO public.timeline_events (id, vehicle_id, title, metadata) VALUES
  (public.t_id('line'), public.t_id('car'), 'work', jsonb_build_object('receipt_url', public.t_open('cars/1/documents/invoice.jpg'), 'document_id', public.t_id('invoice'), 'vendor', 'Shop')),
  (public.t_id('other line'), public.t_id('car'), 'other work', jsonb_build_object('receipt_url', public.t_open('cars/1/documents/bill.jpg'))),
  (public.t_id('plain line'), public.t_id('car'), 'no paper', '{"vendor": "Mill"}');
INSERT INTO public.organization_ownership_verifications (id, organization_id, user_id, status, document_url) VALUES
  (public.t_id('proof'), public.t_id('company'), public.t_id('ann'), 'pending', public.t_open('proofs/tax.pdf'));

\ir ../migrations/20261231160500_private_paper_moves.sql
\ir ../migrations/20261231160500_private_paper_moves.sql
\ir ../migrations/20261231183100_private_paper_move_path.sql
\ir ../migrations/20261231183100_private_paper_move_path.sql

CREATE TABLE public.t_seen (what text PRIMARY KEY, j jsonb);
CREATE FUNCTION public.t_move(p_paper text, p_step text) RETURNS jsonb LANGUAGE sql AS $$ SELECT public.private_paper_move(public.t_id(p_paper), p_step) $$;
INSERT INTO public.t_seen VALUES ('before', public.t_rows());

-- Plan: the address comes from the row and its owner, and no paper changes.
INSERT INTO public.t_seen VALUES ('plan', public.t_move('invoice', 'plan'));
SELECT public.t_assert(j = jsonb_build_object('paper', public.t_id('invoice'), 'state', 'planned', 'file_key', '"e-invoice":100', 'from', '{"bucket": "open-files", "name": "cars/1/documents/invoice.jpg"}'::jsonb,
         'to', jsonb_build_object('bucket', 'user-documents', 'name', public.t_id('ann') || '/papers/' || public.t_id('invoice') || '/invoice.jpg')), 'the plan names the owner''s own folder: ' || j::text) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_assert(public.t_rows() = j, 'a plan changes no paper') FROM public.t_seen WHERE what = 'before';

-- Follow: not before the file is there, and not after another file.
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('invoice', 'follow')$q$) LIKE '%not at the address the rows would get%', 'no row follows a file that has not moved');
SELECT public.t_file('user-documents', public.t_id('ann') || '/papers/' || public.t_id('invoice') || '/invoice.jpg', 'e-another');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('invoice', 'follow')$q$) LIKE '%is another file%', 'nor one to a place where another file lies');
UPDATE storage.objects SET metadata = metadata || '{"eTag": "\"e-invoice\""}', archived_at = now() WHERE metadata->>'eTag' = '"e-another"';
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('invoice', 'follow')$q$) LIKE '%not at the address the rows would get%', 'an earlier version of a file is not the file');
DELETE FROM storage.objects WHERE archived_at IS NOT NULL;
SELECT public.t_assert(public.t_rows() = j, 'a refused step changes nothing') FROM public.t_seen WHERE what = 'before';

SELECT public.t_moves(j) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_assert(public.t_move('invoice', 'follow') = jsonb_build_object('paper', public.t_id('invoice'), 'state', 'moved',
  'rows', '{"vehicle_documents": 1, "receipts": 2, "documents": 1, "organization_ownership_verifications": 0, "timeline_events": 1}'::jsonb), 'the step says how many rows followed');
SELECT public.t_assert(
  (SELECT jsonb_object_agg(k, v) FROM jsonb_each(public.t_rows()) e (k, v) WHERE v IS DISTINCT FROM s.j->k) = jsonb_build_object(
    'document ' || public.t_id('invoice'), s.j->('document ' || public.t_id('invoice')) || jsonb_build_object('file_url', n.a), 'general ' || public.t_id('general'), s.j->('general ' || public.t_id('general')) || jsonb_build_object('file_url', n.a),
    'receipt ' || public.t_id('r1'), s.j->('receipt ' || public.t_id('r1')) || jsonb_build_object('file_url', n.a), 'receipt ' || public.t_id('r2'), s.j->('receipt ' || public.t_id('r2')) || jsonb_build_object('file_url', n.a),
    'line ' || public.t_id('line'), jsonb_set(s.j->('line ' || public.t_id('line')), '{metadata}', jsonb_build_object('document_id', public.t_id('invoice'), 'vendor', 'Shop'))),
  'exactly the invoice''s rows follow: the address in four of them, and the line keeps the paper''s id without its address')
  FROM public.t_seen s, (SELECT public.t_own('ann', 'invoice', 'invoice.jpg') AS a) n WHERE s.what = 'before';
SELECT public.t_assert(public.t_rows()::text NOT LIKE '%documents/invoice.jpg%', 'no row names the old address any more');
INSERT INTO public.t_seen VALUES ('followed', public.t_rows());
SELECT public.t_assert(public.t_move('invoice', 'follow') = jsonb_build_object('paper', public.t_id('invoice'), 'state', 'moved') AND public.t_move('invoice', 'plan')->>'state' = 'moved' AND public.t_rows() = j,
  'a step asked for twice is done once') FROM public.t_seen WHERE what = 'followed';

-- A file that left before anybody planned it: its receipts kept the key.
SELECT public.t_file('user-documents', public.t_id('ann') || '/papers/' || public.t_id('left early') || '/early.pdf', 'e-early');
DELETE FROM storage.objects WHERE bucket_id = 'open-files' AND name = 'cars/1/documents/early.pdf';
SELECT public.t_assert(public.t_move('left early', 'plan')->>'file_key' = '"e-early":100', 'the key comes from the receipt');
SELECT public.t_assert(public.t_move('left early', 'follow')->'rows' = '{"vehicle_documents": 1, "receipts": 1, "documents": 0, "organization_ownership_verifications": 0, "timeline_events": 0}'::jsonb, 'its rows follow');
SELECT public.t_assert((SELECT file_url = public.t_own('ann', 'left early', 'early.pdf') AND file_content_key = '"e-early":100' AND NOT is_superseded FROM public.receipts WHERE id = public.t_id('r3')), 'and its receipt stands as before');

-- A privacy level nobody set counts as private; a company's proof goes the same way.
SELECT public.t_moves(public.t_move('bill', 'plan'));
SELECT public.t_assert((public.t_move('bill', 'follow')->'rows'->>'timeline_events') = '1', 'the bill follows');
SELECT public.t_assert((SELECT metadata = '{}' FROM public.timeline_events WHERE id = public.t_id('other line')), 'the bill''s line loses its copy');
SELECT public.t_moves(public.t_move('proof', 'plan'));
SELECT public.t_assert((public.t_move('proof', 'follow')->'rows'->>'organization_ownership_verifications') = '1', 'the proof follows');
SELECT public.t_assert((SELECT document_url = public.t_own('ann', 'proof', 'tax.pdf') FROM public.organization_ownership_verifications), 'a company''s proof lies with the person who gave it');

-- What is refused, and what stays.
SELECT public.t_assert(public.t_move('closed', 'plan') = jsonb_build_object('paper', public.t_id('closed'), 'state', 'stays') AND public.t_move('elsewhere', 'plan')->>'state' = 'stays', 'a paper in a private bucket and one outside the store stay');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('brochure', 'plan')$q$) LIKE '%no private paper with an owner%' AND public.t_error($q$SELECT public.t_move('nobodys', 'plan')$q$) LIKE '%no private paper with an owner%'
  AND public.t_error($q$SELECT public.t_move('no such paper', 'plan')$q$) LIKE '%no private paper with an owner%', 'a public paper, one without an owner and an unknown id are refused');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('shared', 'plan')$q$) LIKE '%somebody else''s names this file too' AND public.t_error($q$SELECT public.t_move('read by bob', 'plan')$q$) LIKE '%somebody else''s names this file too',
  'a file another person''s paper or receipt names is refused');
UPDATE public.vehicle_documents SET uploaded_by = public.t_id('ann'), privacy_level = 'public' WHERE id = public.t_id('shared too');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('shared', 'plan')$q$) LIKE '%a public paper or somebody else''s names this file too', 'and one a public paper names');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('gone', 'plan')$q$) LIKE '%no file at this paper''s address%', 'a paper without a file is refused');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('unseen', 'follow')$q$) LIKE '%plan this paper first%' AND public.t_error($q$SELECT public.t_move('unseen', 'back')$q$) LIKE '%plan this paper first%', 'nothing moves unplanned');
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('unseen', 'delete')$q$) LIKE '%the step is%' AND public.t_error($q$SELECT public.t_move('unseen', NULL)$q$) LIKE '%the step is%', 'there are three steps');

-- A receipt that would become another one's duplicate stops the move: r5 stands beside an older reading of the same bytes that was never marked.
SET session_replication_role = replica;
INSERT INTO public.receipts (id, user_id, vendor_name, file_url, total_amount, file_content_key, created_at) VALUES
  (public.t_id('older'), public.t_id('ann'), 'Lathe', public.t_open('cars/2/unseen.jpg'), 14, '"e-unseen":100', '2025-09-01'), (public.t_id('r5'), public.t_id('ann'), 'Lathe', public.t_open('cars/1/documents/unseen.jpg'), 15, '"e-unseen":100', '2025-10-05');
RESET session_replication_role;
SELECT public.t_moves(public.t_move('unseen', 'plan'));
DELETE FROM public.t_seen WHERE what = 'followed';
INSERT INTO public.t_seen VALUES ('followed', public.t_rows());
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('unseen', 'follow')$q$) LIKE '%would change its standing%', 'a receipt keeps its standing or nothing moves');
SELECT public.t_assert(public.t_rows() = j AND (SELECT state = 'planned' FROM public.private_paper_moves WHERE paper_id = public.t_id('unseen')), 'and nothing did') FROM public.t_seen WHERE what = 'followed';
DELETE FROM public.receipts WHERE id = public.t_id('older');
SELECT public.t_assert(public.t_move('unseen', 'back') = jsonb_build_object('paper', public.t_id('unseen'), 'state', 'planned'), 'a planned paper has nothing to take back');
SELECT public.t_assert(public.t_move('unseen', 'follow')->>'state' = 'moved', 'without the older one it follows');
DELETE FROM public.receipts WHERE id = public.t_id('r5');

-- Who may: the service role calls and reads, writes only through the function; nobody else does either.
SELECT public.t_assert(NOT has_function_privilege(r, 'public.private_paper_move(uuid, text)', 'EXECUTE') AND NOT has_table_privilege(r, 'public.private_paper_moves', 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'), r || ' reaches neither')
  FROM unnest(ARRAY['anon', 'authenticated']) r;
SELECT public.t_assert(has_function_privilege('service_role', 'public.private_paper_move(uuid, text)', 'EXECUTE') AND has_table_privilege('service_role', 'public.private_paper_moves', 'SELECT')
  AND NOT has_table_privilege('service_role', 'public.private_paper_moves', 'INSERT, UPDATE, DELETE, TRUNCATE') AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.private_paper_moves'::regclass), 'the service role calls it and reads the record');
SET ROLE service_role;
SELECT public.t_assert(public.private_paper_move(public.t_id('closed'), 'plan')->>'state' = 'stays' AND (SELECT new_address = public.t_own('ann', 'invoice', 'invoice.jpg') FROM public.private_paper_moves
  WHERE old_address = public.t_open('cars/1/documents/invoice.jpg')), 'the record says where a cited file lies now');
RESET ROLE;

-- Back: refused while the file is away, then every row is as it was.
SELECT public.t_assert(public.t_error($q$SELECT public.t_move('invoice', 'back')$q$) LIKE '%not at the address the rows would get%', 'no row goes back to a place without the file');
SELECT public.t_moves(jsonb_build_object('from', jsonb_build_object('bucket', 'open-files', 'name', substring(old_address FROM '/open-files/(.+)$')),
                                         'to', jsonb_build_object('bucket', 'user-documents', 'name', substring(new_address FROM '/user-documents/(.+)$'))), true) FROM public.private_paper_moves;
SELECT public.t_assert(count(*) = 5 AND bool_and(public.private_paper_move(paper_id, 'back')->>'state' = 'back'), 'all five go back') FROM public.private_paper_moves;
UPDATE public.vehicle_documents SET uploaded_by = public.t_id('bob'), privacy_level = 'private' WHERE id = public.t_id('shared too');
SELECT public.t_assert(public.t_rows() = j, 'every row is as it was') FROM public.t_seen WHERE what = 'before';
SELECT public.t_assert(public.t_move('invoice', 'back') = jsonb_build_object('paper', public.t_id('invoice'), 'state', 'back'), 'going back twice is going back once');
-- and forward again, without another plan and with one
SELECT public.t_moves(j) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_assert(public.t_move('invoice', 'follow')->'rows'->>'timeline_events' = '1', 'a paper that went back can follow again');
SELECT public.t_moves(j, true) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_move('invoice', 'back');
SELECT public.t_assert(public.t_move('invoice', 'plan') = j, 'and be planned again') FROM public.t_seen WHERE what = 'plan';
SELECT public.t_assert((SELECT state = 'planned' AND timeline_event_ids = '{}' AND settled_at IS NULL FROM public.private_paper_moves WHERE paper_id = public.t_id('invoice')), 'as if for the first time');

-- The undo: not while a paper is at the address the function gave it.
SELECT public.t_moves(j) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_move('invoice', 'follow');
CREATE FUNCTION public.t_undo_guard() RETURNS text LANGUAGE sql AS $$ SELECT count(*)::text FROM public.private_paper_moves WHERE state = 'moved' $$;
SELECT public.t_assert(public.t_undo_guard() = '1', 'fixture: one paper is moved');
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231160500_private_paper_moves_down.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(to_regclass('public.private_paper_moves') IS NOT NULL AND to_regprocedure('public.private_paper_move(uuid, text)') IS NOT NULL, 'the undo leaves the record while a paper is moved');
SELECT public.t_moves(j, true) FROM public.t_seen WHERE what = 'plan';
SELECT public.t_move('invoice', 'back');
\ir ../rollbacks/20261231160500_private_paper_moves_down.sql
SELECT public.t_assert(to_regclass('public.private_paper_moves') IS NULL AND to_regprocedure('public.private_paper_move(uuid, text)') IS NULL AND public.t_rows() = j, 'the undo leaves the papers as they were') FROM public.t_seen WHERE what = 'before';
\echo 'private_paper_moves: ok'
