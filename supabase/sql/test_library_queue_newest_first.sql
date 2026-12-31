-- Contract: library_inventory_next_batch hands out the newest waiting photo first and never a row the old order did not
-- hand out. Fewest attempts first, undated last, the attempt and batch limits, one person at a time, no reader for anon.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_library_queue%' OR to_regclass('public.library_inventory') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_library_queue* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated, service_role, anon;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated, service_role, anon;
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, user_id uuid, exif_data jsonb);

CREATE FUNCTION pg_temp.assert_true(ok boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(ok, false) THEN RAISE EXCEPTION 'contract failed: %', msg; END IF; END $$;

\i supabase/migrations/20261112000000_library_inventory.sql

INSERT INTO auth.users VALUES ('00000000-0000-4000-8000-0000000000aa'), ('00000000-0000-4000-8000-0000000000bb');
INSERT INTO public.library_inventory(user_id, asset_local_id, creation_date, gate_verdict, drain_state, drain_attempts) VALUES
 ('00000000-0000-4000-8000-0000000000aa', 'old',         '2001-05-01 10:00+00', 'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'middle',      '2002-05-01 10:00+00', 'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'new',         '2003-05-01 10:00+00', 'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'same-time-a', '2003-04-01 10:00+00', 'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'same-time-b', '2003-04-01 10:00+00', 'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'undated',     NULL,                  'at_site',     'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'tried-new',   '2003-06-01 10:00+00', 'at_site',     'pending',  1),
 ('00000000-0000-4000-8000-0000000000aa', 'tried-old',   '2001-06-01 10:00+00', 'at_site',     'pending',  2),
 ('00000000-0000-4000-8000-0000000000aa', 'tried-out',   '2003-07-01 10:00+00', 'at_site',     'pending',  3),
 -- newer than all of them, and never handed out: the phone's gate and the settled states stand
 ('00000000-0000-4000-8000-0000000000aa', 'elsewhere',   '2004-01-01 10:00+00', 'off_site',    'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'no-place',    '2004-01-02 10:00+00', 'no_location', 'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'screen',      '2004-01-03 10:00+00', 'screenshot',  'pending',  0),
 ('00000000-0000-4000-8000-0000000000aa', 'private',     '2004-01-04 10:00+00', 'at_site',     'held_private', 0),
 ('00000000-0000-4000-8000-0000000000aa', 'sent',        '2004-01-05 10:00+00', 'at_site',     'uploaded', 0),
 ('00000000-0000-4000-8000-0000000000bb', 'someone-else','2004-01-06 10:00+00', 'at_site',     'pending',  0);

GRANT CREATE, USAGE ON SCHEMA public TO authenticated;
SET ROLE authenticated;
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000aa';
CREATE TEMP TABLE before_ AS SELECT asset_local_id FROM public.library_inventory_next_batch(500, 3);
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(1, 3)) = ARRAY['old'], 'the old order began with the oldest');
RESET ROLE;

\i supabase/migrations/20261231094100_library_queue_newest_first.sql
-- twice: a second run changes nothing and is not refused
\i supabase/migrations/20261231094100_library_queue_newest_first.sql

SET ROLE authenticated;
SELECT pg_temp.assert_true(
  (SELECT array_agg(q.asset_local_id ORDER BY q.at) FROM public.library_inventory_next_batch(500, 3) WITH ORDINALITY AS q(asset_local_id, at))
    = ARRAY['new', 'same-time-b', 'same-time-a', 'middle', 'old', 'undated', 'tried-new', 'tried-old'],
  'newest first, undated after dated, fewest attempts first');
SELECT pg_temp.assert_true(
  NOT EXISTS ((TABLE before_ EXCEPT SELECT * FROM public.library_inventory_next_batch(500, 3))
              UNION ALL (SELECT * FROM public.library_inventory_next_batch(500, 3) EXCEPT TABLE before_)),
  'the same photos as before, in another order');
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(2, 3)) = ARRAY['new', 'same-time-b'], 'batch limit');
SELECT pg_temp.assert_true((SELECT count(*) FROM public.library_inventory_next_batch(0, 3)) = 1, 'a batch is at least one');
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(500, 1) WHERE asset_local_id LIKE 'tried%') IS NULL, 'attempt limit');
-- a photo that was handed out and settled makes room for the next newest
SELECT public.library_inventory_record_outcomes('[{"asset_local_id":"new","state":"uploaded"},{"asset_local_id":"same-time-b","state":"retry"}]');
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(2, 3)) = ARRAY['same-time-a', 'middle'], 'the next newest follow');
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000bb';
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(500, 3)) = ARRAY['someone-else'], 'one person at a time');
RESET ROLE;
SELECT pg_temp.assert_true(NOT has_function_privilege('anon', 'public.library_inventory_next_batch(integer,integer)', 'EXECUTE'), 'no reader for anon');
SELECT pg_temp.assert_true(has_function_privilege('authenticated', 'public.library_inventory_next_batch(integer,integer)', 'EXECUTE'), 'the app still reads it');

-- the undo gives the old order back
\i supabase/rollbacks/20261231094100_library_queue_newest_first_down.sql
SET ROLE authenticated;
SET request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000aa';
SELECT pg_temp.assert_true((SELECT array_agg(asset_local_id) FROM public.library_inventory_next_batch(1, 3)) = ARRAY['old'], 'undo');
RESET ROLE;
SELECT 'library queue newest first: ok' AS result;
