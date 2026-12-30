-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_private_notes -f this-file.sql
-- Proves 20261230215500: a note belongs to the signed-in person who wrote it, whatever its words. They alone read and change it; what
-- they type into a note column of a car, public or private, on insert or update, never stands on the car; an unchanged or emptied form
-- stores nothing and no earlier note is overwritten; service writes keep the words-only rule; the notes already here go to one account
-- or to none. Every name and number here is invented.
\set ON_ERROR_STOP on
-- The car table, the words-only rule and its own proof; that file ends by undoing 20261230014500.
\ir test_shop_notes_off_public_cars.sql
\ir ../migrations/20261230014500_shop_notes_off_public_cars.sql
SET statement_timeout = '30s';

-- The notes table as it is live: no key to vehicles (a note is written before its car is), row security on, both API roles granted.
-- guardrail-allow(center-key-fk): vehicle_notes.vehicle_id: this fixture copies the live table, which has no key here
DROP TABLE public.vehicle_notes;
CREATE TABLE public.vehicle_notes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, note text NOT NULL, source text DEFAULT 'manual',
  created_by text, created_at timestamptz DEFAULT now());
ALTER TABLE public.vehicle_notes ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vehicle_notes TO anon, authenticated;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''),
  (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'))::uuid $$;
CREATE TABLE auth.users (id uuid PRIMARY KEY, last_sign_in_at timestamptz);
CREATE TABLE public.admin_users (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, is_active boolean);

-- a and b are people; 1 to 5 are the accounts the fill chooses from; f has no account any more.
INSERT INTO auth.users VALUES ('aaaaaaaa-0000-0000-0000-000000000000', '2026-12-30 01:00+00'), ('bbbbbbbb-0000-0000-0000-000000000000', '2026-12-30 23:00+00'),
  ('11111111-0000-0000-0000-000000000000', '2026-12-27 12:00+00'), ('22222222-0000-0000-0000-000000000000', '2026-12-27 12:00+00'),
  ('33333333-0000-0000-0000-000000000000', '2026-12-29 12:00+00'), ('44444444-0000-0000-0000-000000000000', NULL);

-- One statement as a signed-in person, or as a visitor when no person is given: the value it returns, how many rows it wrote, or its error.
CREATE FUNCTION public.t_as(p_user text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_user IS NULL THEN '' ELSE jsonb_build_object('role', 'authenticated', 'sub', rpad(p_user, 8, p_user) || '-0000-0000-0000-000000000000')::text END, true);
  PERFORM set_config('role', CASE WHEN p_user IS NULL THEN 'anon' ELSE 'authenticated' END, true);
  BEGIN
    IF p_sql ~* '^SELECT|RETURNING' THEN EXECUTE p_sql INTO v; ELSE EXECUTE p_sql; GET DIAGNOSTICS n = ROW_COUNT; v := n || ' written'; END IF;
  EXCEPTION WHEN OTHERS THEN v := 'error: ' || SQLERRM; END;
  PERFORM set_config('role', 'none', true);
  PERFORM set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
CREATE FUNCTION public.t_id(p text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (rpad(p, 8, p) || '-0000-0000-0000-00000000000c')::uuid $$;  -- a car by its letter
CREATE FUNCTION public.t_eq(p_got text, p_want text, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_got IS DISTINCT FROM p_want THEN RAISE EXCEPTION 'FAIL: %, got "%", want "%"', p_what, p_got, p_want; END IF; END $$;
-- Every note on a car, oldest first, as writer:column:text; and what the edit page's box shows a person.
SET check_function_bodies = off;  -- the column they read comes with the migration
CREATE FUNCTION public.t_notes(p_car text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(left(user_id::text, 1), '-') || ':' || replace(source, 'vehicles.', '') || ':' || note, ' | ' ORDER BY created_at, source)
    FROM public.vehicle_notes WHERE vehicle_id = public.t_id(p_car) $$;
CREATE FUNCTION public.t_box(p_user text, p_car text) RETURNS text LANGUAGE sql AS $$
  SELECT public.t_as(p_user, format($q$SELECT note FROM public.vehicle_notes WHERE vehicle_id = %L AND source = 'vehicles.notes' ORDER BY created_at DESC LIMIT 1$q$,
                                    public.t_id(p_car))) $$;
CREATE FUNCTION public.t_car(p_car text) RETURNS text LANGUAGE sql AS $$
  SELECT format('%s/%s/%s', coalesce(notes, '-'), coalesce(relationship_notes, '-'), coalesce(maintenance_notes, '-'))
    FROM public.vehicles WHERE id = public.t_id(p_car) $$;

-- 1. The notes already here: a note moved before the rule, one sent in earlier, and one a service writer moved after it.
INSERT INTO public.vehicle_notes (vehicle_id, note, source, created_by, created_at) VALUES
  ('10000000-0000-0000-0000-000000000001', 'moved before', 'vehicles.notes', 'trg_00_shop_note', '2026-12-30 03:20+00'),
  ('10000000-0000-0000-0000-000000000002', 'sent in', 'telegram', 'x', '2026-02-05 16:00+00'),
  ('10000000-0000-0000-0000-000000000003', 'moved after', 'vehicles.notes', 'trg_00_shop_note', '2026-12-30 05:00+00');
CREATE FUNCTION public.t_fill() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(note || '=' || coalesce(left(user_id::text, 1), '-'), ', ' ORDER BY created_at) FROM public.vehicle_notes $$;
SELECT md5(string_agg(v::text, '|' ORDER BY v.id)) AS cars_before FROM public.vehicles v \gset
SELECT pg_get_functiondef('public.trg_shop_note()'::regprocedure) AS words_only_function, pg_get_triggerdef(oid) AS words_only_trigger
  FROM pg_trigger WHERE tgname = 'trg_00_shop_note' \gset

\ir ../migrations/20261230215500_private_notes_by_writer.sql
SET statement_timeout = '30s';
SELECT public.t_eq(public.t_fill(), 'sent in=-, moved before=-, moved after=-', 'no admin account: no note is given away');
INSERT INTO public.admin_users (user_id, is_active) VALUES ('11111111-0000-0000-0000-000000000000', true), ('22222222-0000-0000-0000-000000000000', true),
  ('33333333-0000-0000-0000-000000000000', false), ('44444444-0000-0000-0000-000000000000', true);
\ir ../migrations/20261230215500_private_notes_by_writer.sql
SELECT public.t_eq(public.t_fill(), 'sent in=-, moved before=-, moved after=-', 'two admins signed in last: no note is given away');
UPDATE auth.users SET last_sign_in_at = '2026-12-26 12:00+00' WHERE id = '22222222-0000-0000-0000-000000000000';
\ir ../migrations/20261230215500_private_notes_by_writer.sql
SELECT public.t_eq(public.t_fill(), 'sent in=1, moved before=1, moved after=-', 'the active admin who signed in last gets the notes from before, and only those');
UPDATE auth.users SET last_sign_in_at = '2026-12-31 12:00+00' WHERE id = '22222222-0000-0000-0000-000000000000';
\ir ../migrations/20261230215500_private_notes_by_writer.sql
SET statement_timeout = '30s';
SELECT public.t_eq(public.t_fill(), 'sent in=1, moved before=1, moved after=-', 'a later run moves no note to another account');
SELECT public.t_eq((SELECT md5(string_agg(v::text, '|' ORDER BY v.id)) FROM public.vehicles v), :'cars_before', 'the migration changes no car');

-- 2. Who may read and change a note.
SELECT public.t_eq(public.t_as('a', $q$INSERT INTO public.vehicle_notes (vehicle_id, user_id, note) VALUES ('10000000-0000-0000-0000-000000000009', auth.uid(), 'mine') RETURNING note$q$), 'mine', 'a person adds their own note');
SELECT public.t_eq(public.t_as(u, 'SELECT coalesce(string_agg(note, '', '' ORDER BY note), ''nothing'') FROM public.vehicle_notes'), want, 'reads the notes: ' || u)
  FROM (VALUES ('a', 'mine'), ('b', 'nothing'), ('1', 'moved before, sent in'), ('2', 'nothing')) x(u, want);
-- No RETURNING and no WHERE here: with them the read policy refuses too, and a missing write check would not show.
SELECT public.t_assert(public.t_as(u, q) ~ why, what) FROM (VALUES
  ('b', $q$INSERT INTO public.vehicle_notes (vehicle_id, user_id, note) VALUES (NULL, 'aaaaaaaa-0000-0000-0000-000000000000', 'planted')$q$, 'row-level security', 'no note in another name'),
  ('b', $q$INSERT INTO public.vehicle_notes (vehicle_id, note) VALUES (NULL, 'unsigned')$q$, 'row-level security', 'no note without a name'),
  ('a', $q$UPDATE public.vehicle_notes SET user_id = 'bbbbbbbb-0000-0000-0000-000000000000'$q$, 'row-level security', 'no own note handed to another'),
  ('a', $q$DELETE FROM public.vehicle_notes$q$, 'permission denied', 'no delete'),
  (NULL, $q$SELECT count(*)::text FROM public.vehicle_notes$q$, 'permission denied', 'a visitor may not ask'),
  (NULL, $q$INSERT INTO public.vehicle_notes (note) VALUES ('x')$q$, 'permission denied', 'nor write')) x(u, q, why, what);
SELECT public.t_eq(public.t_as('b', $q$UPDATE public.vehicle_notes SET note = 'changed'$q$), '0 written', 'another person''s note is not there to change');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicle_notes SET note = 'mine, later', vehicle_id = '10000000-0000-0000-0000-000000000008' WHERE note = 'mine' RETURNING note$q$), 'mine, later', 'their own is, and moves to another car');

-- 3. A signed-in person types into the note columns of a car. Cars: c and d public, e private, all from a service writer.
INSERT INTO public.vehicles (id, is_public, notes, relationship_notes, maintenance_notes) VALUES
  ('cccccccc-0000-0000-0000-00000000000c', true, 'Runs well', NULL, 'oil at 12,000'), ('dddddddd-0000-0000-0000-00000000000c', true, NULL, NULL, NULL),
  ('eeeeeeee-0000-0000-0000-00000000000c', false, 'Owner: Ann Example', NULL, 'belts at 30,000');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET notes = 'ask less than 9' WHERE id = public.t_id('c') RETURNING notes$q$), 'Runs well', 'typed on a public car: the car keeps its text');
SELECT public.t_eq(public.t_notes('c'), 'a:notes:ask less than 9', 'and the typed text is the person''s own note');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET notes = 'ask less than 9' WHERE id = public.t_id('c') RETURNING notes$q$), 'Runs well', 'the same form saved again');
SELECT public.t_eq(public.t_notes('c'), 'a:notes:ask less than 9', 'adds no second row');
SELECT public.t_eq(public.t_as('a', format('UPDATE public.vehicles SET notes = %L, trim = ''GT'' WHERE id = public.t_id(''c'') RETURNING coalesce(notes, ''-'')', v)), 'Runs well', 'an unchanged or emptied box leaves the car')
  FROM unnest(ARRAY['Runs well', '', '  ', NULL]) v;
SELECT public.t_eq(public.t_notes('c'), 'a:notes:ask less than 9', 'and stores nothing');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET notes = 'ask less than 8' WHERE id = public.t_id('c') RETURNING notes$q$), 'Runs well', 'another text');
SELECT public.t_eq(public.t_box('a', 'c'), 'ask less than 8', 'the box shows the later text');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET notes = 'ask less than 9' WHERE id = public.t_id('c') RETURNING notes$q$), 'Runs well', 'and the first one again');
SELECT public.t_eq(public.t_box('a', 'c'), 'ask less than 9', 'and an earlier text typed again');
SELECT public.t_eq(public.t_notes('c'), 'a:notes:ask less than 9 | a:notes:ask less than 8 | a:notes:ask less than 9', 'no earlier note is overwritten');
SELECT public.t_eq(public.t_as('b', $q$UPDATE public.vehicles SET notes = 'ask less than 9', relationship_notes = 'knows the seller', maintenance_notes = 'chain is due' WHERE id = public.t_id('c') RETURNING notes$q$), 'Runs well', 'another person types in all three columns');
SELECT public.t_eq(public.t_car('c'), 'Runs well/-/oil at 12,000', 'all three columns keep what they held');
SELECT public.t_eq((SELECT string_agg(source || ':' || note, ' | ' ORDER BY source) FROM public.vehicle_notes WHERE user_id::text ~ '^b'),
  'vehicles.maintenance_notes:chain is due | vehicles.notes:ask less than 9 | vehicles.relationship_notes:knows the seller', 'each text is kept under its column, also when another person wrote the same');
SELECT public.t_eq(public.t_box('b', 'c') || ', ' || public.t_box('a', 'c'), 'ask less than 9, ask less than 9', 'each person''s box is their own');

-- 4. New cars, private cars, and a car made public.
SELECT public.t_eq(public.t_as('a', format($q$INSERT INTO public.vehicles (id, is_public, notes, relationship_notes, maintenance_notes)
  VALUES (%L, %L, 'cash only', 'a friend', 'new clutch') RETURNING concat(notes, relationship_notes, maintenance_notes)$q$, id, pub)), '', 'a new car carries nothing typed')
  FROM (VALUES ('77777777-0000-0000-0000-00000000000c', true), ('88888888-0000-0000-0000-00000000000c', false)) x(id, pub);
SELECT public.t_eq((SELECT string_agg(left(user_id::text, 1) || ':' || source || ':' || note, ' | ' ORDER BY source) FROM public.vehicle_notes WHERE vehicle_id = public.t_id(c)),
  'a:vehicles.maintenance_notes:new clutch | a:vehicles.notes:cash only | a:vehicles.relationship_notes:a friend', 'the notes of new car ' || c) FROM unnest(ARRAY['7', '8']) c;
SELECT public.t_eq(public.t_as('b', $q$UPDATE public.vehicles SET notes = 'looks tired' WHERE id = public.t_id('e') RETURNING notes$q$), 'Owner: Ann Example', 'typed on a private car: the car keeps its text');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET is_public = true WHERE id = public.t_id('e') RETURNING coalesce(notes, 'nothing')$q$), 'nothing', 'made public by a person who types nothing: the words-only rule still holds');
SELECT public.t_eq(public.t_car('e') || ' ' || public.t_notes('e'), '-/-/belts at 30,000 b:notes:looks tired | a:notes:Owner: Ann Example', 'the shop''s note goes to the person who published it and the rest stays');
UPDATE public.vehicles SET is_public = true WHERE id = public.t_id('8');
SELECT public.t_eq(public.t_car('8'), '-/-/-', 'a private car made public later shows nothing that was typed');
INSERT INTO public.vehicles (id, is_public, notes) VALUES ('99999999-0000-0000-0000-00000000000c', false, 'Customer-owned. Ann');
SELECT public.t_eq(public.t_as('a', $q$UPDATE public.vehicles SET is_public = true, notes = 'Customer-owned. Ann paid' WHERE id = public.t_id('9') RETURNING coalesce(notes, 'nothing')$q$), 'nothing', 'typed and published in one save');
SELECT public.t_eq(public.t_car('9') || ' ' || (SELECT count(*) FROM public.vehicle_notes WHERE vehicle_id = public.t_id('9')) || ' ' || public.t_box('a', '9'), '-/-/- 2 Customer-owned. Ann paid', 'both texts are kept and the typed one is shown');

-- 5. An account that is gone, and the service writers.
SELECT public.t_eq(public.t_as('f', $q$UPDATE public.vehicles SET notes = 'typed too late' WHERE id = public.t_id('d') RETURNING coalesce(notes, 'nothing')$q$), 'nothing', 'a session without an account is not refused, and shows nothing');
SELECT public.t_eq(public.t_notes('d'), '-:notes:typed too late', 'its text waits for the service role');
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', false);
UPDATE public.vehicles SET notes = 'Sold for $9,000', maintenance_notes = 'Customer-owned. Ann' WHERE id = public.t_id('d');
SELECT public.t_eq(public.t_car('d') || ' ' || public.t_notes('d'), 'Sold for $9,000/-/- -:notes:typed too late | -:maintenance_notes:Customer-owned. Ann', 'a service writer keeps the words-only rule');
INSERT INTO public.vehicles (id, is_public, notes) VALUES ('66666666-0000-0000-0000-00000000000c', false, 'Customer-owned. Ann');
SELECT public.t_eq(public.t_car('6'), 'Customer-owned. Ann/-/-', 'and may keep a shop note on a private car');
SELECT set_config('request.jwt.claims', '', false);
SELECT public.t_assert(NOT has_function_privilege(r, 'public.trg_shop_note()', 'EXECUTE'), r || ' may not run the trigger''s function') FROM unnest(ARRAY['anon', 'authenticated']) r;
DELETE FROM auth.users WHERE id::text ~ '^b';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.vehicle_notes WHERE user_id::text ~ '^b') AND EXISTS (SELECT 1 FROM public.vehicle_notes WHERE user_id::text ~ '^a'), 'a deleted account takes its notes along, and no others');

-- 6. The undo puts the words-only rule back and keeps who wrote what; the migration then runs again.
SELECT public.t_fill() AS written \gset
\ir ../rollbacks/20261230215500_private_notes_by_writer_down.sql
SET statement_timeout = '30s';
SELECT public.t_eq(public.t_fill(), :'written', 'the undo keeps every note and its writer');
SELECT public.t_assert(pg_get_functiondef('public.trg_shop_note()'::regprocedure) = :'words_only_function'
  AND (SELECT pg_get_triggerdef(oid) FROM pg_trigger WHERE tgname = 'trg_00_shop_note') = :'words_only_trigger', 'the rule is as 20261230014500 left it');
SELECT public.t_assert(public.t_as('a', 'SELECT count(*)::text FROM public.vehicle_notes') ~ 'permission denied', 'and nobody but the service role reads the notes');
\ir ../migrations/20261230215500_private_notes_by_writer.sql
SELECT public.t_eq(public.t_box('a', 'c'), 'ask less than 9', 'after the migration runs again, the person reads their note');
