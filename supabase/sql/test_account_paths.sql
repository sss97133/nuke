-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_account_paths.sql
-- Contract for 20261231042707_account_paths.sql.
-- A new account is asked one question at a time. What it then has, never what it says about itself, turns a way on; "not me"
-- only stops the question; an answer brings the next one. Another account sees none of it, a closed way is never asked and is
-- shown only where there is something.
-- The car is typed in through start_my_vehicle, the photos are counted by their own triggers, the name is claimed through its
-- writer, and the number of cars is held equal to the Garage's (get_user_garage), each as production runs it.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
\ir fixtures/account_names_base.sql
\ir ../migrations/20261231041907_account_auction_names.sql

-- The columns and tables those four read beside the fixture's, with production's types (information_schema, 2026-12-30).
RESET ROLE;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'authenticated' $$;
ALTER TABLE auth.users ADD deleted_at timestamptz, ADD last_sign_in_at timestamptz;
UPDATE auth.users SET last_sign_in_at = now();
SET ROLE dm_contract_deployer;
ALTER TABLE public.vehicles ALTER id SET DEFAULT gen_random_uuid(), DROP COLUMN user_id, ADD uploaded_by uuid, ADD created_at timestamptz DEFAULT now(),
  ADD owner_id uuid, ADD created_by_user_id uuid, ADD vin text, ADD trim text, ADD status text, ADD is_public boolean, ADD is_draft boolean, ADD entry_type text,
  ADD verification_status text, ADD source text, ADD profile_origin text, ADD import_method text, ADD content_source_type text, ADD year_source text,
  ADD make_source text, ADD model_source text, ADD origin_metadata jsonb, ADD primary_image_url text, ADD purchase_price numeric, ADD image_count integer;
ALTER TABLE public.vehicles ADD user_id uuid GENERATED ALWAYS AS (uploaded_by) STORED;  -- as on production
ALTER TABLE public.vehicle_images ALTER id SET DEFAULT gen_random_uuid(), ADD created_at timestamptz DEFAULT now(), ADD updated_at timestamptz DEFAULT now(),
  ADD taken_at timestamptz, ADD source text, ADD ai_processing_status text, ADD is_superseded boolean, ADD image_url text, ADD medium_url text, ADD thumbnail_url text,
  ADD image_vehicle_match_status text, ADD is_duplicate boolean, ADD phash text, ADD work_session_id uuid;
CREATE TABLE public.profiles (id uuid PRIMARY KEY);
INSERT INTO public.profiles SELECT id FROM auth.users;
CREATE TABLE public.canonical_makes (canonical_name text, display_name text, aliases text[]);
INSERT INTO public.canonical_makes VALUES ('BMW', 'BMW', '{bmw}');
CREATE TABLE public.photo_reading_switches (user_id uuid PRIMARY KEY, is_on boolean NOT NULL);
CREATE TABLE public.ownership_verifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles, status text NOT NULL,
  created_at timestamp DEFAULT now(), approved_at timestamp);
CREATE TABLE public.vehicle_ownerships (vehicle_id uuid REFERENCES public.vehicles, owner_profile_id uuid, is_current boolean, created_at timestamptz DEFAULT now());
CREATE TABLE public.discovered_vehicles (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, is_active boolean, relationship_type text);
CREATE TABLE public.work_sessions (id uuid, vehicle_id uuid REFERENCES public.vehicles, user_id uuid, session_date date, image_count integer);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, status text);
CREATE TABLE public.vehicle_class_price (vehicle_id uuid REFERENCES public.vehicles, status text, value numeric);
CREATE TABLE public.vehicle_activity (vehicle_id uuid REFERENCES public.vehicles, last_activity_at timestamptz);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
\ir helpers/garage_photo_branch_live_20261224.sql
\ir ../migrations/20261224234000_garage_photo_branch.sql
\ir ../migrations/20261225090300_garage_owner_reported.sql
SELECT pg_temp.ok('the Garage is the one production runs: ' || md5(pg_get_functiondef('public.get_user_garage(uuid)'::regprocedure)),
  md5(pg_get_functiondef('public.get_user_garage(uuid)'::regprocedure)) = '2002ce305d99a302a537e081bbedadab');
CREATE TABLE public.reattribution_audit (observation_type text, old_observation_id uuid REFERENCES public.vehicle_images, new_observation_id uuid REFERENCES public.vehicle_images,
  new_vehicle_id uuid REFERENCES public.vehicles, reason text, actor_user_id uuid);
-- Who may file onto a car is what this contract asks; the writer behind file_my_photos says no to every photo here.
CREATE FUNCTION public.attribute_testimony(text, uuid, uuid, text, uuid, numeric, text) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"success": false}'::jsonb $$;
\ir ../migrations/20261217160000_guest_owner_photo_intake.sql
\ir ../migrations/20261218120000_start_my_vehicle_generated_user_id.sql
SELECT pg_temp.ok('the photo filer it changes is the one production runs: ' || md5(pg_get_functiondef('public.file_my_photos(uuid,uuid[])'::regprocedure)),
  md5(pg_get_functiondef('public.file_my_photos(uuid,uuid[])'::regprocedure)) = 'edebadb9c64eb3b5eb20cd1af16ad246');
\ir ../migrations/20261016201000_user_image_counts.sql

INSERT INTO public.vehicles (id, year, make, model, uploaded_by, profile_origin, deleted_at, merged_into_vehicle_id) VALUES
  (pg_temp.u(701), 1967, 'Ford', 'Mustang', NULL, NULL, NULL, NULL), (pg_temp.u(702), 1995, 'Land Rover', 'Defender', NULL, NULL, NULL, NULL),
  (pg_temp.u(703), 1970, 'Fiat', '500', NULL, NULL, now(), NULL), (pg_temp.u(704), 1972, 'Alfa', 'GTV', NULL, NULL, NULL, NULL),
  (pg_temp.u(705), 1980, 'Imported', 'Record', pg_temp.u(2), 'bat_import', NULL, NULL), (pg_temp.u(706), 1932, 'Ford', 'Roadster', NULL, NULL, NULL, NULL),
  (pg_temp.u(707), 1967, 'Ford', 'Mustang', NULL, NULL, NULL, pg_temp.u(701)), (pg_temp.u(708), 1990, 'Saab', '900', pg_temp.u(2), 'owner_typed', NULL, NULL);
INSERT INTO public.external_identities (id, platform, handle, claimed_by_user_id) VALUES
  (pg_temp.u(601), 'bat', 'RoadsterRon', NULL), (pg_temp.u(602), 'bat', 'roadsterron', NULL), (pg_temp.u(603), 'x', 'RoadsterRon', pg_temp.u(2));
INSERT INTO public.auction_events VALUES
  ('https://bringatrailer.com/listing/one/', 'sold', pg_temp.u(601), NULL, false), ('https://bringatrailer.com/listing/two/', 'reserve_not_met', pg_temp.u(602), NULL, false),
  ('https://bringatrailer.com/listing/four/', 'sold', NULL, pg_temp.u(602), false);
INSERT INTO public.organizations (id, business_name) VALUES (pg_temp.u(801), 'Corner Garage'), (pg_temp.u(802), 'Old Shop');

\ir ../migrations/20261231042707_account_paths.sql
\ir ../migrations/20261231042707_account_paths.sql

CREATE FUNCTION pg_temp.list() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg((w ->> 'path') || ' ' || (w ->> 'state') || coalesce(' ' || (w ->> 'count'), ''), ', ' ORDER BY o) || ' > ' || coalesce(r ->> 'next', 'nothing')
    FROM (SELECT public.my_account_paths() AS r) x, jsonb_array_elements(r -> 'paths') WITH ORDINALITY t(w, o) GROUP BY r $$;
CREATE FUNCTION pg_temp.way(p text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT w FROM jsonb_array_elements(public.my_account_paths() -> 'paths') w WHERE w ->> 'path' = p $$;
-- the cars the Garage shows as the reader's own
CREATE FUNCTION pg_temp.garage() RETURNS bigint LANGUAGE sql AS $$
  SELECT count(*) FROM public.get_user_garage(auth.uid()) WHERE relationship IN ('owner', 'owner_reported') $$;
-- the photo filer lets the reader's account file onto this car
CREATE FUNCTION pg_temp.files(car uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT NOT pg_temp.fails(format('SELECT public.file_my_photos(%L, ARRAY[%L]::uuid[])', car, pg_temp.u(999)), '42501') $$;
CREATE FUNCTION pg_temp.agrees() RETURNS boolean LANGUAGE sql AS $$ SELECT coalesce((pg_temp.way('car') ->> 'count')::bigint, 0) = pg_temp.garage() $$;

-- 1. Signed out there is no account, and nobody reaches the tables behind it.
SET ROLE anon; SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out: no list, no answer', pg_temp.fails('SELECT public.my_account_paths()', '42501') AND pg_temp.fails($q$SELECT public.pass_account_path('photos')$q$, '42501'));
RESET ROLE; SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT pg_temp.ok('no account reads or writes the tables directly', pg_temp.fails('SELECT * FROM public.account_path_passes', '42501') AND pg_temp.fails('SELECT * FROM public.account_paths', '42501')
  AND pg_temp.fails($q$INSERT INTO public.account_path_passes VALUES (pg_temp.u(2), 'photos', true)$q$, '42501'));

-- 2. A new account answers one question after the other. Each answer brings the next; the photo question waits for a car.
SELECT pg_temp.ok('a new account is asked for its car: ' || pg_temp.list(), pg_temp.list() = 'car off, auction_name off, photos off, assistant off > car');
SELECT pg_temp.ok('the words come with it', pg_temp.way('auction_name') @> '{"name": "Auction name", "asks": "Which auction name is yours?", "counts": "lots", "has": [], "since": null}'
  AND pg_temp.way('car') ->> 'asks' = 'Which car is yours?' AND pg_temp.way('auction_name') ->> 'gives' = 'The lots you listed and won, your bids and your comments at Bring a Trailer, cars_and_bids and pcarmarket');
SELECT pg_temp.ok('a closed way is not shown and cannot be answered', pg_temp.way('mail') IS NULL AND pg_temp.way('shop') IS NULL AND pg_temp.fails($q$SELECT public.pass_account_path('shop')$q$, '22023')
  AND pg_temp.fails($q$SELECT public.pass_account_path('nothing_like_it')$q$, '22023') AND pg_temp.fails($q$SELECT public.pass_account_path('photos', NULL)$q$, '22023'));
SELECT pg_temp.ok('no car: the next question comes with the answer', public.pass_account_path('car') ->> 'next' = 'auction_name');
SELECT pg_temp.ok('no auction name either: photos have no car to go on, so they are not asked', public.pass_account_path('auction_name') ->> 'next' = 'assistant');
SELECT pg_temp.ok('and it is on the list as said: ' || pg_temp.list(), pg_temp.list() = 'car passed, auction_name passed, photos off, assistant off > assistant');
SELECT pg_temp.ok('taken back, the question is back', public.pass_account_path('auction_name', false) ->> 'next' = 'auction_name');
SELECT pg_temp.ok('the car, typed in as the app does it', public.start_my_vehicle('1972 BMW 2002') ->> 'status' = 'started');
SELECT pg_temp.ok('it beats "not me", and the Garage has the same one: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name off, photos off, assistant off > auction_name' AND pg_temp.agrees());
SELECT pg_temp.ok('with its name and who can see its page: ' || (pg_temp.way('car') -> 'has')::text, jsonb_array_length(pg_temp.way('car') -> 'has') = 1
  AND pg_temp.way('car') -> 'has' -> 0 @> '{"name": "1972 BMW 2002", "detail": "Private page", "state": "on"}');
SELECT pg_temp.ok('its photos go onto it, and not onto another account''s', pg_temp.files((pg_temp.way('car') -> 'has' -> 0 ->> 'id')::uuid) AND NOT pg_temp.files(pg_temp.u(708)));

-- 3. A name it claims waits, with the lots under it in every spelling; now there is a car, the photos are asked for.
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');
SELECT pg_temp.ok('the name waits with its three lots: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name waiting 3, photos off, assistant off > photos');
SELECT pg_temp.ok('and says where it is: ' || (pg_temp.way('auction_name') -> 'has')::text, (pg_temp.way('auction_name') -> 'has' -> 0) - 'since'
  = jsonb_build_object('id', pg_temp.u(601), 'name', 'RoadsterRon', 'detail', 'Bring a Trailer', 'state', 'waiting'));
SELECT pg_temp.ok('taken back, it is a question again', public.withdraw_external_identity_claim(pg_temp.u(601)) AND pg_temp.way('auction_name') @> '{"state": "off", "count": null, "has": []}');
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');
SELECT public.pass_account_path('photos'), public.pass_account_path('assistant');
SELECT pg_temp.ok('nothing left to ask: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name waiting 3, photos passed, assistant passed > nothing');

-- 4. What arrives beats "not me": photos through their own counter, an assistant, a shop.
RESET ROLE; SET ROLE dm_contract_deployer;
INSERT INTO public.vehicle_images (id, user_id, created_at, source) VALUES (pg_temp.u(901), pg_temp.u(3), '2026-12-01 10:00+00', 'user_upload'), (pg_temp.u(902), pg_temp.u(3), '2026-12-01 21:30+00', 'user_upload'),
  (pg_temp.u(903), pg_temp.u(3), '2026-12-02 08:00+00', 'user_upload'), (pg_temp.u(904), NULL, now(), 'scraper');
DELETE FROM public.vehicle_images WHERE id = pg_temp.u(903);
INSERT INTO public.organization_contributors VALUES (pg_temp.u(802), pg_temp.u(3), 'employee', 'inactive', '2020-01-01'), (pg_temp.u(801), pg_temp.u(3), 'owner', 'pending', '2026-01-01');
INSERT INTO public.oauth_clients VALUES ('c1', 'Claude');
INSERT INTO public.api_keys (id, user_id, name, key_prefix, is_active, last_used_at) VALUES (pg_temp.u(911), pg_temp.u(3), 'oauth', 'oauth', true, '2026-12-29 08:00+00');
INSERT INTO public.oauth_login_sessions (session_id, client_id, redirect_uri, completed_at, user_id, access_key_id, refresh_expires_at)
  VALUES ('s1', 'c1', 'https://claude.ai/api/mcp/auth_callback', '2026-12-01', pg_temp.u(3), pg_temp.u(911), now() + interval '30 days');
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('two photos, an assistant, a shop that has not answered (shown, though the way is closed): ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name waiting 3, photos on 2, assistant on, shop waiting > nothing');
SELECT pg_temp.ok('the clocks are those of the rows', (pg_temp.way('photos') ->> 'since')::timestamptz = '2026-12-01 10:00+00'
  AND (pg_temp.way('photos') ->> 'last_at')::timestamptz = '2026-12-01 21:30+00' AND (pg_temp.way('assistant') ->> 'last_at')::timestamptz = '2026-12-29 08:00+00');
SELECT pg_temp.ok('the shop it works for first, with its part, then the one it left', (SELECT string_agg((h ->> 'name') || ' ' || (h ->> 'detail') || ' ' || (h ->> 'state'), ', ' ORDER BY o)
  FROM jsonb_array_elements(pg_temp.way('shop') -> 'has') WITH ORDINALITY t(h, o)) = 'Corner Garage owner waiting, Old Shop employee left');

-- 5. Access that ran out is asked about first, also after an old "not me"; a new "not me" ends it, and ends it again the next
-- time. An assistant the person disconnects is simply gone.
RESET ROLE; UPDATE public.oauth_login_sessions SET refresh_expires_at = clock_timestamp(); SET ROLE authenticated;
SELECT pg_temp.ok('it ran out: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name waiting 3, photos on 2, assistant stopped, shop waiting > assistant'
  AND pg_temp.way('assistant') ->> 'asks' = 'Your assistant''s access ran out. Connect it again?');
SELECT pg_temp.ok('"not me" now moves on', public.pass_account_path('assistant') ->> 'next' IS NULL AND pg_temp.way('assistant') ->> 'state' = 'passed');
RESET ROLE; UPDATE public.oauth_login_sessions SET refresh_expires_at = clock_timestamp(); SET ROLE authenticated;
SELECT pg_temp.ok('connected again and run out again: asked again, once', pg_temp.way('assistant') ->> 'state' = 'stopped' AND public.pass_account_path('assistant') ->> 'next' IS NULL);
RESET ROLE; UPDATE public.oauth_login_sessions SET refresh_expires_at = now() + interval '30 days'; SET ROLE authenticated;
SELECT pg_temp.ok('disconnected by the person: no connection left, and "not me" still stands', public.disconnect_assistant(pg_temp.way('assistant') -> 'has' -> 0 ->> 'id')
  AND pg_temp.way('assistant') @> '{"state": "passed", "has": []}');

-- 6. A proven name is on; a refused one is a question again and still says it was refused.
RESET ROLE; UPDATE public.external_identities SET claimed_by_user_id = pg_temp.u(3) WHERE id = pg_temp.u(601); SET ROLE authenticated;
SELECT pg_temp.ok('proven', pg_temp.way('auction_name') @> '{"state": "on", "count": 3}');
RESET ROLE; UPDATE public.external_identities SET claimed_by_user_id = NULL WHERE id = pg_temp.u(601); UPDATE public.account_link_claims SET status = 'rejected'; SET ROLE authenticated;
SELECT pg_temp.ok('refused', pg_temp.way('auction_name') @> '{"state": "off", "count": null, "has": [{"state": "refused", "name": "RoadsterRon"}]}');

-- 7. The other account sees nothing of this one, and its own cars are the Garage's: by permission, title and ownership, a merged
-- record as the car it became; not one it worked on, one deleted, one taken away, an imported record or one it says it sold.
SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('a typed car is its own until a role says it was sold', pg_temp.way('car') ->> 'count' = '1' AND pg_temp.agrees());
RESET ROLE; SET ROLE dm_contract_deployer;
INSERT INTO public.vehicle_user_permissions (vehicle_id, user_id, role, is_active, created_at, granted_at, revoked_at) VALUES
  (pg_temp.u(708), pg_temp.u(2), 'previously_owned', true, '2026-05-01', NULL, NULL), (pg_temp.u(707), pg_temp.u(2), 'owner', true, '2026-05-01', '2026-05-01', NULL),
  (pg_temp.u(702), pg_temp.u(2), 'contributor', true, '2026-05-01', NULL, NULL), (pg_temp.u(703), pg_temp.u(2), 'owner', true, '2026-05-01', NULL, NULL),
  (pg_temp.u(704), pg_temp.u(2), 'owner', true, '2026-05-01', NULL, now());
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('one by permission, on the record it was merged into: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name off, photos off, assistant off > auction_name' AND pg_temp.agrees());
RESET ROLE; SET ROLE dm_contract_deployer;
INSERT INTO public.ownership_verifications (user_id, vehicle_id, status, created_at, approved_at) VALUES (pg_temp.u(2), pg_temp.u(701), 'approved', '2026-06-01', '2026-06-02');
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_profile_id, is_current) VALUES (pg_temp.u(706), pg_temp.u(2), true), (pg_temp.u(702), pg_temp.u(2), false);
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('its title is the same car, and the one it owns today is the second', pg_temp.way('car') ->> 'count' = '2' AND pg_temp.agrees()
  AND (pg_temp.way('car') ->> 'since')::timestamptz = '2026-05-01');
SELECT pg_temp.ok('each car on the list takes its photos: by title and by ownership; one it worked on, one it once owned and one taken away do not',
  (SELECT count(*) = 2 AND bool_and(pg_temp.files((h ->> 'id')::uuid)) FROM jsonb_array_elements(pg_temp.way('car') -> 'has') h)
  AND NOT pg_temp.files(pg_temp.u(702)) AND NOT pg_temp.files(pg_temp.u(704)) AND NOT pg_temp.files(pg_temp.u(703)));
SELECT pg_temp.ok('nothing of the other account', position('Ron' IN public.my_account_paths()::text) = 0 AND position('Corner' IN public.my_account_paths()::text) = 0);

-- 8. The nightly count: one of the three accounts has nothing connected.
RESET ROLE;
CREATE FUNCTION pg_temp.waiting() RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE n bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'active-accounts-have-something-connected') INTO n; RETURN n; END $$;
SELECT pg_temp.ok('accounts with nothing connected: ' || pg_temp.waiting(), pg_temp.waiting() = 1);
UPDATE auth.users SET last_sign_in_at = now() - interval '61 days' WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('an account that has not signed in for 60 days is not counted', pg_temp.waiting() = 0);
\echo 'account paths contract: pass'
