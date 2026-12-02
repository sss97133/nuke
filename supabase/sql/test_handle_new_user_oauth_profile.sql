-- Empty disposable PG17 only; auto-run by scripts/ci/run-db-contracts.sh in the db-contracts job.
-- Actual migration + live relevant profile keys/defaults and the existing auth INSERT trigger.
-- Synthetic signups prove display-field seeding, preservation on login/replay, case-insensitive
-- collisions (including two real sessions), optional metadata, and atomic unrelated-error handling.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('auth.users') IS NOT NULL OR to_regclass('public.profiles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;

CREATE SCHEMA auth;
CREATE ROLE profile_auth_writer NOLOGIN;
CREATE TABLE auth.users (
  id uuid PRIMARY KEY, email text, phone text, raw_user_meta_data jsonb
);
CREATE TYPE public.user_type AS ENUM ('user', 'moderator', 'admin', 'professional');
CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text, full_name text, username text, avatar_url text, bio text,
  username_lower text GENERATED ALWAYS AS (lower(username)) STORED,
  user_type public.user_type DEFAULT 'user', role text DEFAULT 'user',
  created_at timestamptz, updated_at timestamptz
);
CREATE UNIQUE INDEX profiles_username_lower_uidx ON public.profiles (username_lower)
  WHERE username IS NOT NULL AND char_length(username) > 0;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA auth TO profile_auth_writer;
GRANT SELECT, INSERT, UPDATE ON auth.users TO profile_auth_writer;

-- The function/trigger are already installed in production. Replacing the function must preserve
-- their identity and grants, and must not add another trigger or a second profile writer.
CREATE FUNCTION public.handle_new_user() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$ BEGIN RETURN NEW; END $$;
GRANT EXECUTE ON FUNCTION public.handle_new_user() TO profile_auth_writer;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
CREATE TEMP TABLE function_before AS
  SELECT oid, proacl, proowner FROM pg_proc WHERE oid = 'public.handle_new_user()'::regprocedure;

\ir ../migrations/20261128222447_handle_new_user_oauth_profile.sql
\ir ../migrations/20261128222447_handle_new_user_oauth_profile.sql

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', label; END IF;
  RAISE NOTICE 'PASS: %', label;
END $$;
SELECT pg_temp.ok('function owner/grants/identity retained; secure definer search path',
  (SELECT p.oid = b.oid AND p.proowner = b.proowner AND p.proacl IS NOT DISTINCT FROM b.proacl
     AND p.prosecdef AND p.proconfig = ARRAY['search_path=""']
   FROM pg_proc p CROSS JOIN function_before b WHERE p.oid = 'public.handle_new_user()'::regprocedure));
SELECT pg_temp.ok('one existing INSERT-only profile trigger',
  (SELECT count(*) = 1 AND bool_and(tgtype = 5 AND tgenabled = 'O') FROM pg_trigger
   WHERE tgrelid = 'auth.users'::regclass AND tgfoid = 'public.handle_new_user()'::regprocedure
     AND NOT tgisinternal));
SELECT pg_temp.ok('Auth writer cannot bypass the provisioner to insert profiles',
  NOT has_table_privilege('profile_auth_writer', 'public.profiles', 'INSERT'));

SET ROLE profile_auth_writer;
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-000000000001', 'driver@first.example',
   '{"full_name":"  Example Driver  ","name":"Fallback Name","avatar_url":"https://images.example/driver.jpg","role":"admin","user_type":"admin"}'),
  ('00000000-0000-4000-8000-000000000002', 'driver@second.example',
   '{"name":"Example Driver","picture":"https://images.example/second.jpg"}'),
  ('00000000-0000-4000-8000-000000000003', 'DRIVER@third.example', '{}'),
  ('00000000-0000-4000-8000-000000000004', NULL, NULL),
  ('00000000-0000-4000-8000-000000000005', 'blank@example.test',
   '{"full_name":" ","name":" ","avatar_url":"javascript:alert(1)","preferred_username":" "}');
RESET ROLE;
SELECT pg_temp.ok('Facebook display fields are seeded, but metadata cannot grant privileges',
  (SELECT full_name = 'Example Driver' AND username = 'driver'
     AND avatar_url = 'https://images.example/driver.jpg' AND user_type = 'user' AND role = 'user'
   FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000001'));
SELECT pg_temp.ok('name/picture aliases work and matching names never merge auth UUIDs',
  (SELECT full_name = 'Example Driver' AND avatar_url = 'https://images.example/second.jpg'
   FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000002')
  AND (SELECT count(*) = 2 FROM public.profiles WHERE full_name = 'Example Driver'));
SELECT pg_temp.ok('same local part and case variants receive distinct generated usernames',
  (SELECT count(*) = 3 AND count(DISTINCT username_lower) = 3 FROM public.profiles
   WHERE id IN ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002',
                '00000000-0000-4000-8000-000000000003')));
SELECT pg_temp.ok('missing optional metadata/email produces a profile without an avatar',
  (SELECT full_name = 'User' AND email IS NULL AND avatar_url IS NULL
     AND username = 'u00000000000040008000000000000004'
   FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000004'));
SELECT pg_temp.ok('blank names fall back; non-HTTPS avatar is ignored without blocking signup',
  (SELECT full_name = 'blank' AND username = 'blank' AND avatar_url IS NULL
   FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000005'));

-- Ordinary OAuth sign-in refreshes the existing Auth user; it must not re-import over edited fields.
UPDATE public.profiles SET full_name = 'Edited name', username = 'edited-handle',
  avatar_url = 'https://images.example/edited.jpg', bio = 'Owner-edited biography',
  updated_at = '2026-01-02T03:04:05Z' WHERE id = '00000000-0000-4000-8000-000000000001';
CREATE TEMP TABLE edited_profile AS SELECT to_jsonb(p) AS value FROM public.profiles p
  WHERE id = '00000000-0000-4000-8000-000000000001';
SET ROLE profile_auth_writer;
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-000000000001', 'new-address@example.test',
   '{"full_name":"Changed provider name","avatar_url":"https://images.example/new.jpg"}')
ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email, raw_user_meta_data = EXCLUDED.raw_user_meta_data;
RESET ROLE;
SELECT pg_temp.ok('repeat login preserves every edited profile field and timestamps',
  (SELECT to_jsonb(p) = e.value FROM public.profiles p CROSS JOIN edited_profile e
   WHERE p.id = '00000000-0000-4000-8000-000000000001'));

-- Invoke the real trigger again for an already provisioned UUID; normal auth.users has a PK, so this
-- disposable replay source is solely a way to exercise the writer's ON CONFLICT(id) preservation.
CREATE TABLE auth.profile_replay (LIKE auth.users);
CREATE TRIGGER profile_replay AFTER INSERT ON auth.profile_replay
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
INSERT INTO auth.profile_replay SELECT * FROM auth.users WHERE id = '00000000-0000-4000-8000-000000000001';
SELECT pg_temp.ok('provisioner replay preserves the existing profile and creates no duplicate',
  (SELECT to_jsonb(p) = e.value FROM public.profiles p CROSS JOIN edited_profile e
   WHERE p.id = '00000000-0000-4000-8000-000000000001')
  AND (SELECT count(*) = 1 FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000001'));

-- Even a pre-existing user-chosen handle matching the entire UUID fallback cannot prevent signup.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-000000000006', 'reserved@example.test',
   '{"preferred_username":"u00000000000040008000000000000007"}'),
  ('00000000-0000-4000-8000-000000000007', 'blank@another.example', '{}');
SELECT pg_temp.ok('occupied base and full UUID fallback leave an optional username, not a failed signup',
  (SELECT username IS NULL FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000007'));
INSERT INTO auth.users (id, phone, raw_user_meta_data) VALUES
  ('00000000-0000-4000-8000-000000000008', '+15550000008', jsonb_build_object('preferred_username', repeat('é', 2000)));
SELECT pg_temp.ok('phone-only signup and oversized multibyte display hint stay within the index limit',
  (SELECT full_name = '+15550000008' AND length(username) = 64
   FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000008'));

-- The retry must not swallow a different unique error raised by a downstream profile trigger.
CREATE FUNCTION public.fixture_profile_rejection() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  IF NEW.email = 'reject@example.test' THEN
    RAISE EXCEPTION 'fixture downstream unique failure' USING ERRCODE = '23505',
      CONSTRAINT = 'fixture_other_unique_key', SCHEMA = 'public', TABLE = 'profiles';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER fixture_profile_rejection AFTER INSERT ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.fixture_profile_rejection();
DO $$ DECLARE v_constraint text; BEGIN
  BEGIN
    INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-000000000009', 'reject@example.test');
    RAISE EXCEPTION 'Expected downstream constraint failure';
  EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
    IF v_constraint IS DISTINCT FROM 'fixture_other_unique_key' THEN RAISE; END IF;
  END;
END $$;
SELECT pg_temp.ok('unrelated constraint errors propagate and roll back Auth/profile atomically',
  NOT EXISTS (SELECT FROM auth.users WHERE id = '00000000-0000-4000-8000-000000000009')
  AND NOT EXISTS (SELECT FROM public.profiles WHERE id = '00000000-0000-4000-8000-000000000009'));

-- Hold the first username uncommitted while a second real session inserts its case variant.
-- The wait proves actual contention, rather than relying on two async calls happening to overlap.
CREATE EXTENSION dblink;
SELECT dblink_connect('signup_a', format('dbname=%s host=%s port=%s user=%s', current_database(),
  COALESCE(NULLIF(split_part(current_setting('unix_socket_directories'), ',', 1), ''), host(inet_server_addr())),
  current_setting('port'), current_user));
SELECT dblink_connect('signup_b', format('dbname=%s host=%s port=%s user=%s', current_database(),
  COALESCE(NULLIF(split_part(current_setting('unix_socket_directories'), ',', 1), ''), host(inet_server_addr())),
  current_setting('port'), current_user));
CREATE TEMP TABLE signup_b_pid AS SELECT pid FROM dblink('signup_b', 'SELECT pg_backend_pid()') AS t(pid integer);
SELECT dblink_exec('signup_a', 'BEGIN');
SELECT dblink_exec('signup_a', $$INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-4000-8000-00000000000a', 'race@first.example')$$);
SELECT dblink_send_query('signup_b', $$INSERT INTO auth.users (id, email) VALUES
  ('00000000-0000-4000-8000-00000000000b', 'RACE@second.example') RETURNING id$$);
DO $$ BEGIN
  FOR attempt IN 1..500 LOOP
    PERFORM pg_stat_clear_snapshot();
    EXIT WHEN EXISTS (SELECT FROM pg_stat_activity WHERE pid = (SELECT pid FROM signup_b_pid)
                       AND wait_event_type = 'Lock');
    PERFORM pg_sleep(0.01);
  END LOOP;
  PERFORM pg_temp.ok('concurrent signup waits on the first uncommitted username',
    dblink_is_busy('signup_b') = 1 AND EXISTS
      (SELECT FROM pg_stat_activity WHERE pid = (SELECT pid FROM signup_b_pid) AND wait_event_type = 'Lock'));
END $$;
SELECT dblink_exec('signup_a', 'COMMIT');
SELECT id FROM dblink_get_result('signup_b') AS t(id uuid);
SELECT dblink_disconnect('signup_a'), dblink_disconnect('signup_b');
SELECT pg_temp.ok('both concurrent signups commit one distinct profile each',
  (SELECT count(*) = 2 AND count(DISTINCT username_lower) = 2 FROM public.profiles
   WHERE id IN ('00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b')));
SELECT pg_temp.ok('every successfully created Auth user has exactly one profile',
  NOT EXISTS (SELECT FROM auth.users u LEFT JOIN public.profiles p USING (id) WHERE p.id IS NULL)
  AND (SELECT count(*) FROM auth.users) = (SELECT count(*) FROM public.profiles));

SELECT 'OAuth profile signup: identity, display fields, retention, atomicity and concurrent collisions passed' AS result;
