-- Run: scripts/ci/run-db-contracts.sh test_account_paths.sql
-- Contract for 20261231001700_account_paths.sql.
-- A new account is asked one question at a time. What it then has, never what it says about itself, turns a way on; "not me"
-- only stops the question; an answer brings the next one. Another account sees none of it, a closed way is never asked.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
\ir fixtures/account_names_base.sql
\ir ../migrations/20261231001600_account_auction_names.sql

-- The columns and tables the reader needs beside those, with production's types (information_schema, 2026-12-30).
RESET ROLE;
ALTER TABLE auth.users ADD deleted_at timestamptz, ADD last_sign_in_at timestamptz;
UPDATE auth.users SET last_sign_in_at = now();
SET ROLE dm_contract_deployer;
ALTER TABLE public.vehicles ADD profile_origin text, ADD created_at timestamptz DEFAULT now();
ALTER TABLE public.vehicle_images ADD created_at timestamptz DEFAULT now();
CREATE TABLE public.user_image_counts (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, user_id uuid NOT NULL, created_day date, n_all integer NOT NULL DEFAULT 0);
CREATE TABLE public.ownership_verifications (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid, status text NOT NULL,
  created_at timestamp DEFAULT now(), approved_at timestamp);

INSERT INTO public.vehicles (id, year, make, model, user_id, profile_origin, deleted_at) VALUES
  (pg_temp.u(701), 1967, 'Ford', 'Mustang', NULL, NULL, NULL), (pg_temp.u(702), 1995, 'Land Rover', 'Defender', NULL, NULL, NULL),
  (pg_temp.u(703), 1970, 'Fiat', '500', NULL, NULL, now()), (pg_temp.u(704), 1972, 'BMW', '2002', pg_temp.u(3), 'owner_typed', NULL),
  (pg_temp.u(705), 1980, 'Imported', 'Record', pg_temp.u(2), 'bat_import', NULL);
INSERT INTO public.external_identities (id, platform, handle, claimed_by_user_id) VALUES
  (pg_temp.u(601), 'bat', 'RoadsterRon', NULL), (pg_temp.u(602), 'bat', 'roadsterron', NULL), (pg_temp.u(603), 'x', 'RoadsterRon', pg_temp.u(2));
INSERT INTO public.auction_events VALUES
  ('https://bringatrailer.com/listing/one/', 'sold', pg_temp.u(601), NULL, false), ('https://bringatrailer.com/listing/two/', 'reserve_not_met', pg_temp.u(602), NULL, false),
  ('https://bringatrailer.com/listing/four/', 'sold', NULL, pg_temp.u(602), false);
INSERT INTO public.organizations (id, business_name) VALUES (pg_temp.u(801), 'Corner Garage'), (pg_temp.u(802), 'Old Shop');

\ir ../migrations/20261231001700_account_paths.sql
\ir ../migrations/20261231001700_account_paths.sql

CREATE FUNCTION pg_temp.list() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg((w ->> 'path') || ' ' || (w ->> 'state') || coalesce(' ' || (w ->> 'count'), ''), ', ' ORDER BY o) || ' > ' || coalesce(r ->> 'next', 'nothing')
    FROM (SELECT public.my_account_paths() AS r) x, jsonb_array_elements(r -> 'paths') WITH ORDINALITY t(w, o) GROUP BY r $$;
CREATE FUNCTION pg_temp.way(p text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT w FROM jsonb_array_elements(public.my_account_paths() -> 'paths') w WHERE w ->> 'path' = p $$;
CREATE FUNCTION pg_temp.be(p_role text, p_user int) RETURNS text LANGUAGE sql AS $$ SELECT set_config('test.auth_uid', coalesce(pg_temp.u(p_user)::text, ''), false) $$;

-- 1. Signed out there is no account, and nobody reaches the tables behind it.
SET ROLE anon; SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('signed out: no list, no answer', pg_temp.fails('SELECT public.my_account_paths()', '42501') AND pg_temp.fails($q$SELECT public.pass_account_path('photos')$q$, '42501'));
RESET ROLE; SET ROLE authenticated; SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('no account reads or writes the tables directly', pg_temp.fails('SELECT * FROM public.account_path_passes', '42501') AND pg_temp.fails('SELECT * FROM public.account_paths', '42501')
  AND pg_temp.fails($q$INSERT INTO public.account_path_passes VALUES (pg_temp.u(3), 'photos', true)$q$, '42501'));

-- 2. A new account: every open way off, the first one asked. A name on a social network and an imported record are no way in.
SELECT pg_temp.ok('a new account is asked for its car: ' || pg_temp.list(), pg_temp.list() = 'car off, auction_name off, photos off, assistant off, shop off > car');
SELECT pg_temp.ok('the words come with it', pg_temp.way('auction_name') @> '{"name": "Auction name", "asks": "Which auction name is yours?", "counts": "lots", "has": [], "since": null}'
  AND pg_temp.way('car') ->> 'asks' = 'Which car is yours?');
SELECT pg_temp.ok('a closed way is not shown and cannot be answered', pg_temp.way('mail') IS NULL AND pg_temp.fails($q$SELECT public.pass_account_path('mail')$q$, '22023')
  AND pg_temp.fails($q$SELECT public.pass_account_path('nothing_like_it')$q$, '22023') AND pg_temp.fails($q$SELECT public.pass_account_path('photos', NULL)$q$, '22023'));

-- 3. "Not me" brings the next question; taking it back brings the question back.
SELECT pg_temp.ok('no car: the next question comes with the answer', public.pass_account_path('car') ->> 'next' = 'auction_name');
SELECT pg_temp.ok('and it is on the list as said: ' || pg_temp.list(), pg_temp.list() = 'car passed, auction_name off, photos off, assistant off, shop off > auction_name');
SELECT pg_temp.ok('taken back', public.pass_account_path('car', false) ->> 'next' = 'car' AND pg_temp.way('car') ->> 'state' = 'off');
SELECT public.pass_account_path('car');

-- 4. A name it claims waits, with the lots under it in every spelling; the next question moves on.
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');
SELECT pg_temp.ok('the name waits with its three lots: ' || pg_temp.list(), pg_temp.list() = 'car passed, auction_name waiting 3, photos off, assistant off, shop off > photos');
SELECT pg_temp.ok('and says where it is: ' || (pg_temp.way('auction_name') -> 'has')::text, (pg_temp.way('auction_name') -> 'has' -> 0) - 'since'
  = jsonb_build_object('id', pg_temp.u(601), 'name', 'RoadsterRon', 'detail', 'Bring a Trailer', 'state', 'waiting'));
SELECT pg_temp.ok('taken back, it is a question again', public.withdraw_external_identity_claim(pg_temp.u(601)) AND pg_temp.way('auction_name') @> '{"state": "off", "count": null, "has": []}');
SELECT public.request_external_identity_claim('bat', 'RoadsterRon');

-- 5. What arrives beats "not me": a car by permission or title, photos, an assistant, a shop.
SELECT public.pass_account_path('photos'), public.pass_account_path('assistant'), public.pass_account_path('shop');
SELECT pg_temp.ok('nothing left to ask: ' || pg_temp.list(), pg_temp.list() = 'car passed, auction_name waiting 3, photos passed, assistant passed, shop passed > nothing');
RESET ROLE; SET ROLE dm_contract_deployer;
INSERT INTO public.vehicle_user_permissions (vehicle_id, user_id, role, is_active, created_at, granted_at, revoked_at) VALUES
  (pg_temp.u(701), pg_temp.u(2), 'owner', true, '2026-05-01', '2026-05-01', NULL), (pg_temp.u(702), pg_temp.u(2), 'contributor', true, '2026-05-01', NULL, NULL),
  (pg_temp.u(703), pg_temp.u(2), 'owner', true, '2026-05-01', NULL, NULL), (pg_temp.u(704), pg_temp.u(2), 'owner', true, '2026-05-01', NULL, now());
INSERT INTO public.ownership_verifications (user_id, vehicle_id, status, created_at, approved_at) VALUES (pg_temp.u(2), pg_temp.u(701), 'approved', '2026-06-01', '2026-06-02');
INSERT INTO public.user_image_counts (user_id, created_day, n_all) VALUES (pg_temp.u(2), '2026-12-01', 40), (pg_temp.u(2), '2026-12-02', 5), (pg_temp.u(2), '2026-12-02', -5);
INSERT INTO public.vehicle_images (id, user_id, created_at) VALUES (pg_temp.u(901), pg_temp.u(2), '2026-12-01 10:00+00'), (pg_temp.u(902), pg_temp.u(2), '2026-12-01 21:30+00');
INSERT INTO public.organization_contributors VALUES (pg_temp.u(802), pg_temp.u(2), 'employee', 'inactive', '2020-01-01'), (pg_temp.u(801), pg_temp.u(2), 'owner', 'pending', '2026-01-01');
INSERT INTO public.oauth_clients VALUES ('c1', 'Claude');
INSERT INTO public.api_keys (id, user_id, name, key_prefix, is_active, last_used_at) VALUES (pg_temp.u(911), pg_temp.u(2), 'oauth', 'oauth', true, '2026-12-29 08:00+00');
INSERT INTO public.oauth_login_sessions (session_id, client_id, redirect_uri, completed_at, user_id, access_key_id, refresh_expires_at)
  VALUES ('s1', 'c1', 'https://claude.ai/api/mcp/auth_callback', '2026-12-01', pg_temp.u(2), pg_temp.u(911), now() + interval '30 days');
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('one car of its own: not the one it only worked on, the deleted one or the one taken away; a shop waits: ' || pg_temp.list(),
  pg_temp.list() = 'car on 1, auction_name waiting 3, photos on 40, assistant on, shop waiting > nothing');
SELECT pg_temp.ok('the clocks are those of the rows', (pg_temp.way('car') ->> 'since')::timestamptz = '2026-05-01' AND (pg_temp.way('photos') ->> 'since')::timestamptz = '2026-12-01 10:00+00'
  AND (pg_temp.way('photos') ->> 'last_at')::timestamptz = '2026-12-01 21:30+00' AND (pg_temp.way('assistant') ->> 'last_at')::timestamptz = '2026-12-29 08:00+00');
SELECT pg_temp.ok('the shop it works for first, with its part, then the one it left', (SELECT string_agg((h ->> 'name') || ' ' || (h ->> 'detail') || ' ' || (h ->> 'state'), ', ' ORDER BY o)
  FROM jsonb_array_elements(pg_temp.way('shop') -> 'has') WITH ORDINALITY t(h, o)) = 'Corner Garage owner waiting, Old Shop employee left');

-- 6. An assistant whose access ended is asked about first, whatever was said before.
RESET ROLE; UPDATE public.oauth_login_sessions SET refresh_expires_at = now() - interval '1 day'; SET ROLE authenticated;
SELECT pg_temp.ok('it stopped: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name waiting 3, photos on 40, assistant stopped, shop waiting > assistant');

-- 7. A proven name is on; a refused one is a question again and still says it was refused.
RESET ROLE; UPDATE public.external_identities SET claimed_by_user_id = pg_temp.u(2) WHERE id = pg_temp.u(601); SET ROLE authenticated;
SELECT pg_temp.ok('proven', pg_temp.way('auction_name') @> '{"state": "on", "count": 3}');
RESET ROLE; UPDATE public.external_identities SET claimed_by_user_id = NULL WHERE id = pg_temp.u(601); UPDATE public.account_link_claims SET status = 'rejected'; SET ROLE authenticated;
SELECT pg_temp.ok('refused', pg_temp.way('auction_name') @> '{"state": "off", "count": null, "has": [{"state": "refused", "name": "RoadsterRon"}]}');

-- 8. The neighbour has a car it typed in, and sees nothing of the other account.
SELECT set_config('test.auth_uid', pg_temp.u(3)::text, false);
SELECT pg_temp.ok('the neighbour: ' || pg_temp.list(), pg_temp.list() = 'car on 1, auction_name off, photos off, assistant off, shop off > auction_name'
  AND position('Ron' IN public.my_account_paths()::text) = 0);

-- 9. The nightly count: one of the three accounts has nothing connected.
RESET ROLE;
CREATE FUNCTION pg_temp.waiting() RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE n bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'active-accounts-have-something-connected') INTO n; RETURN n; END $$;
SELECT pg_temp.ok('accounts with nothing connected: ' || pg_temp.waiting(), pg_temp.waiting() = 1);
UPDATE auth.users SET last_sign_in_at = now() - interval '61 days' WHERE id = pg_temp.u(1);
SELECT pg_temp.ok('an account that has not signed in for 60 days is not counted', pg_temp.waiting() = 0);
\echo 'account paths contract: pass'
