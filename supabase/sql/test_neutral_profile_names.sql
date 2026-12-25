-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_neutral_profile_names.sql
-- Proves 20261225090100_neutral_profile_names: the email and the phone number never become a public name or handle, a
-- name the sign-in provider gave stays, sign-up is never blocked, the note about a sale never prints an email, and only
-- untouched profiles of people without a car are corrected.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('auth.users') IS NOT NULL OR to_regclass('public.profiles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;

CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, phone text, raw_user_meta_data jsonb);
CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text, full_name text, username text, avatar_url text, is_public boolean DEFAULT true,
  username_lower text GENERATED ALWAYS AS (lower(username)) STORED,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now()
);
CREATE UNIQUE INDEX profiles_username_lower_uidx ON public.profiles (username_lower)
  WHERE username IS NOT NULL AND char_length(username) > 0;
CREATE FUNCTION public.update_updated_at_column() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.updated_at = clock_timestamp(); RETURN NEW; END $$;
CREATE TRIGGER update_profiles_updated_at BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public profiles are viewable by everyone" ON public.profiles FOR SELECT USING (is_public = true);
GRANT SELECT (id, full_name, username, username_lower, avatar_url, is_public) ON public.profiles TO anon;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, owner_id uuid, uploaded_by uuid, created_by_user_id uuid);
CREATE TABLE public.vehicle_ownerships (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_profile_id uuid);
CREATE TABLE public.vehicle_user_permissions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid);
CREATE TABLE public.ownership_verifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid);
CREATE TABLE public.vehicle_listings (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), seller_id uuid, buyer_id uuid, status text, final_price_cents bigint);
CREATE TABLE public.user_notifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, type text, title text, message text, metadata jsonb);

CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
CREATE FUNCTION public.t_id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT (lpad(n::text, 8, '0') || '-0000-4000-8000-000000000000')::uuid $$;
CREATE FUNCTION public.t_sign_up(n int, p_email text, p_phone text DEFAULT NULL, p_meta jsonb DEFAULT '{}') RETURNS public.profiles LANGUAGE plpgsql AS $$
DECLARE r public.profiles;
BEGIN
  INSERT INTO auth.users VALUES (public.t_id(n), p_email, p_phone, p_meta);
  SELECT * INTO STRICT r FROM public.profiles WHERE id = public.t_id(n);
  RETURN r;
END $$;

-- The two functions as they run today, with their triggers.
\ir ../migrations/20261128222447_handle_new_user_oauth_profile.sql
RESET lock_timeout; RESET statement_timeout;
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
CREATE OR REPLACE FUNCTION public.notify_sale_completed()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  buyer_name_var TEXT;
  vehicle_name_var TEXT;
  vehicle_id_var UUID;
  amount_cents BIGINT;
BEGIN
  -- Only create notification when status changes to 'sold'
  IF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM 'sold' AND NEW.status = 'sold' THEN
    -- Get buyer name
    SELECT COALESCE(full_name, email, 'Anonymous')
    INTO buyer_name_var
    FROM public.profiles
    WHERE id = NEW.buyer_id;

    -- Get vehicle name and ID
    SELECT CONCAT(v.year, ' ', v.make, ' ', v.model), v.id
    INTO vehicle_name_var, vehicle_id_var
    FROM public.vehicles v
    WHERE v.id = NEW.vehicle_id;

    -- vehicle_listings previously used sold_price_cents; canonical is now final_price_cents.
    -- Use to_jsonb(NEW) to avoid hard references to legacy columns.
    amount_cents := COALESCE(
      NULLIF((to_jsonb(NEW)->>'final_price_cents')::bigint, 0),
      NULLIF((to_jsonb(NEW)->>'sold_price_cents')::bigint, 0),
      NULLIF((to_jsonb(NEW)->>'current_high_bid_cents')::bigint, 0),
      0
    );

    -- Create notification
    INSERT INTO public.user_notifications (
      user_id,
      type,
      title,
      message,
      metadata
    ) VALUES (
      NEW.seller_id,
      'sale_completed',
      'SOLD: ' || COALESCE(vehicle_name_var, 'Vehicle'),
      'Your ' || COALESCE(vehicle_name_var, 'vehicle') || ' sold for $' || (amount_cents / 100)::text || ' to ' || COALESCE(buyer_name_var, 'Anonymous'),
      jsonb_build_object(
        'amount_cents', amount_cents,
        'vehicle_id', vehicle_id_var,
        'vehicle_name', vehicle_name_var,
        'buyer_id', NEW.buyer_id,
        'listing_id', NEW.id,
        'link_url', '/vehicle/' || vehicle_id_var::text
      )
    );
  END IF;

  RETURN NEW;
END;
$function$;
CREATE TRIGGER trigger_notify_sale_completed AFTER UPDATE ON public.vehicle_listings
  FOR EACH ROW EXECUTE FUNCTION public.notify_sale_completed();
SELECT public.t_assert((SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.handle_new_user()'::regprocedure) = '65394a2e6b1b646645ad75e26ed04c2c'
  AND (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.notify_sale_completed()'::regprocedure) = 'dc6ebb23bb840c847af67a01170ababd',
  'the starting functions are the ones production runs (2026-12-25)');

-- People who are already there, as today's sign-up made them.
SELECT count(*) AS people FROM (VALUES
  (1, 'first.guest@fixture.invalid', NULL, '{}'),                              -- untouched, no car: corrected
  (2, 'Second.Guest@fixture.invalid', NULL, '{"full_name":"Fixture Person"}'),  -- untouched, own name: handle only
  (3, 'owner@fixture.invalid', NULL, '{}'),                                     -- owns a car: stays
  (4, 'adder@fixture.invalid', NULL, '{}'),                                     -- added a car: stays
  (5, 'maker@fixture.invalid', NULL, '{}'),                                     -- made a car's record: stays
  (6, 'papers@fixture.invalid', NULL, '{}'),                                    -- named on a car's papers: stays
  (7, 'shared@fixture.invalid', NULL, '{}'),                                    -- was given access to a car: stays
  (8, 'claimant@fixture.invalid', NULL, '{}'),                                  -- asked to be verified: stays
  (9, 'editor@fixture.invalid', NULL, '{}'),                                    -- edited the profile: stays
  (10, 'chosen@fixture.invalid', NULL, '{}'),                                   -- name and handle are not the email: stays
  (11, NULL, '15550100011', '{}'),                                              -- untouched phone sign-up: name corrected
  (12, 'buyer@fixture.invalid', NULL, '{}')
) AS p(n, email, phone, meta), LATERAL public.t_sign_up(p.n, p.email, p.phone, p.meta::jsonb) r;
INSERT INTO public.vehicles VALUES (public.t_id(901), 1985, 'Fixture', 'Truck', public.t_id(3), NULL, NULL),
  (public.t_id(902), 1986, 'Fixture', 'Truck', NULL, public.t_id(4), NULL), (public.t_id(903), 1987, 'Fixture', 'Truck', NULL, NULL, public.t_id(5));
INSERT INTO public.vehicle_ownerships (owner_profile_id) VALUES (public.t_id(6));
INSERT INTO public.vehicle_user_permissions (user_id) VALUES (public.t_id(7));
INSERT INTO public.ownership_verifications (user_id) VALUES (public.t_id(8));

-- What is wrong today.
SET ROLE anon;
SELECT public.t_assert((SELECT full_name = 'first.guest' AND username = 'first.guest' FROM public.profiles WHERE id = public.t_id(1)),
  'before: a signed-out caller reads the front of a guest''s email as name and handle');
SELECT public.t_assert((SELECT full_name = '15550100011' FROM public.profiles WHERE id = public.t_id(11)),
  'before: a signed-out caller reads a guest''s phone number as the name');
RESET ROLE;
UPDATE public.profiles SET full_name = NULL, username = NULL WHERE id = public.t_id(12);
INSERT INTO public.vehicle_listings VALUES (public.t_id(801), public.t_id(901), public.t_id(3), public.t_id(12), 'active', 1250000);
UPDATE public.vehicle_listings SET status = 'sold' WHERE id = public.t_id(801);
SELECT public.t_assert((SELECT message LIKE '% to buyer@fixture.invalid' FROM public.user_notifications),
  'before: the seller is told the email of a buyer without a name');
TRUNCATE public.user_notifications;
UPDATE public.profiles SET username = 'fixture_buyer' WHERE id = public.t_id(12);
UPDATE public.profiles SET username = 'chosen_handle', full_name = 'Chosen Name' WHERE id = public.t_id(10);

ALTER TABLE public.profiles DISABLE TRIGGER update_profiles_updated_at;
UPDATE public.profiles SET created_at = now() - interval '30 days', updated_at = now() - interval '30 days' + interval '300 milliseconds';
UPDATE public.profiles SET updated_at = created_at + interval '1 day' WHERE id = public.t_id(9);
ALTER TABLE public.profiles ENABLE TRIGGER update_profiles_updated_at;
CREATE TABLE public.t_before AS SELECT id, full_name, username, updated_at FROM public.profiles;

\ir ../migrations/20261225090100_neutral_profile_names.sql
RESET lock_timeout; RESET statement_timeout;

-- The people who are already there.
SELECT public.t_assert((SELECT full_name IS NULL AND username = 'member-00000001' FROM public.profiles WHERE id = public.t_id(1)),
  'an untouched profile without a car loses the email name and gets the neutral handle');
SELECT public.t_assert((SELECT full_name = 'Fixture Person' AND username = 'member-00000002' FROM public.profiles WHERE id = public.t_id(2)),
  'the name the provider gave stays, the email handle goes, whatever its case');
SELECT public.t_assert((SELECT p.full_name IS NULL AND p.username = b.username FROM public.profiles p JOIN public.t_before b USING (id) WHERE id = public.t_id(11)),
  'an untouched profile loses the phone number as its name and keeps a handle that shows nothing');
SELECT public.t_assert((SELECT count(*) = 3 AND bool_and(p.id IN (public.t_id(1), public.t_id(2), public.t_id(11)))
    FROM public.t_before b JOIN public.profiles p USING (id)
    WHERE (b.full_name, b.username, b.updated_at) IS DISTINCT FROM (p.full_name, p.username, p.updated_at)),
  'nobody else is written: any car, access, papers or claim, an edited profile and a chosen name stay as they were');

-- Running it again changes nothing.
CREATE TABLE public.t_once AS SELECT * FROM public.profiles;
\ir ../migrations/20261225090100_neutral_profile_names.sql
RESET lock_timeout; RESET statement_timeout;
SELECT public.t_assert(NOT EXISTS (SELECT * FROM public.profiles EXCEPT SELECT * FROM public.t_once), 'a second run writes nothing');

-- New accounts.
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000021' AND r.email = 'new.guest@fixture.invalid',
  'email sign-up: no name, the neutral handle, the email kept only in its own private column')
  FROM public.t_sign_up(21, 'new.guest@fixture.invalid') r;
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000022', 'phone sign-up: neither shows the number')
  FROM public.t_sign_up(22, NULL, '15550100022') r;
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000023', 'a hidden email address shows no random string')
  FROM public.t_sign_up(23, 'x7k2m9q4zz@relay.fixture.invalid', NULL, '{"email_verified":true}') r;
SELECT public.t_assert(r.full_name = 'Fixture Guest' AND r.username = 'member-00000024' AND r.avatar_url = 'https://images.fixture.invalid/a.png',
  'the name and picture the provider gave stay, the handle is neutral')
  FROM public.t_sign_up(24, 'fguest@fixture.invalid', NULL, '{"full_name":" Fixture Guest ","name":"Other","picture":"https://images.fixture.invalid/a.png"}') r;
SELECT public.t_assert(r.full_name = 'Second Field' AND r.username = 'fixture_dev', 'name and handle come from the provider''s other fields too')
  FROM public.t_sign_up(25, 'dev.box@fixture.invalid', NULL, '{"full_name":"  ","name":"Second Field","user_name":"fixture_dev"}') r;
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000026', 'a provider that repeats the email, or its front in any case, is not used')
  FROM public.t_sign_up(26, 'repeat.me@fixture.invalid', NULL,
    '{"full_name":"repeat.me@fixture.invalid","name":"Repeat.Me","preferred_username":"other@fixture.invalid","user_name":"REPEAT.ME"}') r;
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000027', 'a provider that repeats the phone number, however it is written, is not used')
  FROM public.t_sign_up(27, NULL, '15550100027', '{"name":"+1 (555) 010-0027","preferred_username":"15550100027"}') r;
SELECT public.t_assert(r.full_name = 'Kept Name' AND r.username = 'member-00000028', 'after a refused field the next one is used')
  FROM public.t_sign_up(28, 'kept@fixture.invalid', NULL, '{"full_name":"kept","name":"Kept Name"}') r;
SELECT public.t_assert(r.full_name IS NULL AND r.username = 'member-00000029' AND r.avatar_url IS NULL, 'no email, phone or metadata at all is fine')
  FROM public.t_sign_up(29, NULL, NULL, NULL) r;
SELECT public.t_assert(r.avatar_url IS NULL AND r.username = 'member-00000030', 'a bad picture address is dropped and does not block sign-up')
  FROM public.t_sign_up(30, 'pic@fixture.invalid', NULL, '{"avatar_url":"javascript:alert(1)"}') r;
SELECT public.t_assert(char_length(r.username) = 64, 'a very long provider handle is cut to 64 characters')
  FROM public.t_sign_up(31, 'long@fixture.invalid', NULL, jsonb_build_object('user_name', repeat('h', 5000))) r;

-- Handles stay unique without blocking anybody.
SELECT public.t_assert(r.username = 'member-00000032', 'a taken provider handle falls to the neutral one')
  FROM public.t_sign_up(32, 'late@fixture.invalid', NULL, '{"user_name":"Fixture_Dev"}') r;
UPDATE public.profiles SET username = 'Member-00000033' WHERE id = public.t_id(29);
SELECT public.t_assert(r.id IS NOT NULL AND r.username IS NULL, 'sign-up still works when somebody chose the neutral handle first')
  FROM public.t_sign_up(33, 'unlucky@fixture.invalid') r;
ALTER TABLE public.profiles ADD CONSTRAINT t_other UNIQUE (email);
DO $$ BEGIN
  PERFORM public.t_sign_up(34, 'new.guest@fixture.invalid');
  RAISE EXCEPTION 'FAILED: an unrelated conflict was hidden';
EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'ok: an unrelated conflict is not hidden'; END $$;
ALTER TABLE public.profiles DROP CONSTRAINT t_other;

-- Nothing a signed-out caller reads is the email or the phone number of a new account.
CREATE TABLE public.t_seen (id uuid, full_name text, username text);
GRANT INSERT ON public.t_seen TO anon;
SET ROLE anon;
INSERT INTO public.t_seen SELECT id, full_name, username FROM public.profiles;
RESET ROLE;
SELECT public.t_assert((SELECT count(*) = 13 FROM public.t_seen WHERE id >= public.t_id(21)), 'a signed-out caller reads the 13 new profiles');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_seen s JOIN auth.users u USING (id) CROSS JOIN LATERAL (VALUES (s.full_name), (s.username)) shown(v)
    WHERE s.id >= public.t_id(21) AND (lower(v) = lower(split_part(u.email, '@', 1)) OR v LIKE '%@%' OR regexp_replace(v, '\D', '', 'g') = u.phone)),
  'none of them shows its email or phone number');

-- The note about a sale.
CREATE FUNCTION public.t_sell_to(n int) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  TRUNCATE public.user_notifications;
  UPDATE public.vehicle_listings SET status = 'active', buyer_id = public.t_id(n) WHERE id = public.t_id(801);
  UPDATE public.vehicle_listings SET status = 'sold' WHERE id = public.t_id(801);
  RETURN (SELECT message FROM public.user_notifications);
END $$;
SELECT public.t_assert(public.t_sell_to(24) = 'Your 1985 Fixture Truck sold for $12500 to Fixture Guest', 'the seller reads the buyer''s name');
SELECT public.t_assert(public.t_sell_to(12) = 'Your 1985 Fixture Truck sold for $12500 to fixture_buyer', 'without a name, the handle');
SELECT public.t_assert(public.t_sell_to(33) = 'Your 1985 Fixture Truck sold for $12500 to Anonymous', 'without either, Anonymous and never the email');

-- A function that changed in between is not overwritten.
CREATE OR REPLACE FUNCTION public.handle_new_user() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225090100_neutral_profile_names.sql
ROLLBACK;
\set ON_ERROR_STOP on
RESET lock_timeout; RESET statement_timeout;
SELECT public.t_assert((SELECT prosrc = ' BEGIN RETURN NEW; END ' FROM pg_proc WHERE oid = 'public.handle_new_user()'::regprocedure),
  'the migration refuses to overwrite a function that changed in between');

SELECT 'neutral profile names: ok' AS result;
