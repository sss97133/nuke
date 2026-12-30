-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_account_auction_names.sql
-- Contract for 20261231001600_account_auction_names.sql.
-- A person finds their name at an auction house, says it is theirs, sees it among their connections as unproven and can take
-- it back. Saying it twice, or in another spelling, is one claim on the name that is there. A claim links nothing, writes
-- nothing on the name and is seen by nobody else.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
\ir fixtures/agent_usage_base.sql
\ir ../migrations/20261215131500_agent_usage.sql
RESET ROLE;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('role', current_user) $$;
SET ROLE dm_contract_deployer;

-- The names, with production's keys and its public read policy (pg_policy, 2026-12-30), and the claims as production built
-- them, from their own three migrations.
CREATE TABLE public.external_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL, profile_url text,
  claimed_by_user_id uuid, claimed_at timestamptz, last_seen_at timestamptz, created_at timestamptz DEFAULT now(), UNIQUE (platform, handle));
CREATE INDEX ON public.external_identities (platform, lower(handle));
ALTER TABLE public.external_identities ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public read external identities" ON public.external_identities FOR SELECT USING (true);
CREATE TABLE public.actors (id uuid PRIMARY KEY);
CREATE TABLE public.pipeline_registry (table_name text, column_name text, owned_by text, description text, do_not_write_directly boolean, write_via text);
\ir ../migrations/20260611210000_account_link_claims.sql
\ir ../migrations/20261019091500_account_link_claims_actor_bridge.sql
\ir ../migrations/20261019100000_account_link_claims_pending_inserts_only.sql
-- The signature the website and the phone call, which signed-out callers may not run.
CREATE FUNCTION public.request_external_identity_claim(p_platform text, p_handle text, p_profile_url text DEFAULT NULL, p_proof_type text DEFAULT 'profile_link',
  p_proof_url text DEFAULT NULL, p_notes text DEFAULT NULL) RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
REVOKE ALL ON FUNCTION public.request_external_identity_claim(text, text, text, text, text, text) FROM PUBLIC, anon;

-- What stands under a name.
CREATE TABLE public.auction_source_identity_platforms (source text PRIMARY KEY, platform text NOT NULL);
INSERT INTO public.auction_source_identity_platforms VALUES ('bat', 'bat'), ('bringatrailer', 'bat'), ('cars_and_bids', 'cars_and_bids'), ('pcarmarket', 'pcarmarket');
ALTER TABLE public.auction_source_identity_platforms ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.observation_sources (slug text PRIMARY KEY, display_name text);
INSERT INTO public.observation_sources VALUES ('bat', 'Bring a Trailer');
CREATE TABLE public.auction_events (source_url text, outcome text, seller_external_identity_id uuid, winning_bidder_external_identity_id uuid, duplicate boolean DEFAULT false);
CREATE VIEW public.auction_events_canonical WITH (security_invoker = true) AS SELECT * FROM public.auction_events WHERE NOT duplicate;
CREATE TABLE public.auction_comments (external_identity_id uuid);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL);

INSERT INTO public.external_identities (id, platform, handle, claimed_by_user_id, created_at) VALUES
  (pg_temp.u(601), 'bat', 'RoadsterRon', NULL, '2025-01-01'), (pg_temp.u(602), 'bat', 'roadsterron', NULL, '2026-01-01'),
  (pg_temp.u(603), 'cars_and_bids', 'RoadsterRon', NULL, '2025-06-01'), (pg_temp.u(604), 'bat', 'roadsterron_66', NULL, '2025-06-01'),
  (pg_temp.u(605), 'x', 'RoadsterRon', NULL, '2025-06-01'), (pg_temp.u(606), 'bat', 'TakenName', pg_temp.u(2), '2025-06-01'),
  (pg_temp.u(607), 'pcarmarket', 'roadster%', NULL, '2025-06-01');
-- Lot one is stored twice, once under each spelling; lot three is a duplicate row.
INSERT INTO public.auction_events VALUES
  ('https://bringatrailer.com/listing/one/', 'sold', pg_temp.u(601), NULL, false), ('https://bringatrailer.com/listing/ONE?x=1', 'sold', pg_temp.u(602), NULL, false),
  ('https://bringatrailer.com/listing/two/', 'reserve_not_met', pg_temp.u(601), NULL, false), ('https://bringatrailer.com/listing/three/', 'sold', pg_temp.u(601), NULL, true),
  ('https://bringatrailer.com/listing/four/', 'sold', NULL, pg_temp.u(602), false), ('https://bringatrailer.com/listing/five/', 'reserve_not_met', NULL, pg_temp.u(601), false);
INSERT INTO public.auction_comments SELECT pg_temp.u(601) FROM generate_series(1, 3);
INSERT INTO public.auction_comments SELECT pg_temp.u(602);
INSERT INTO public.auction_comments SELECT pg_temp.u(604) FROM generate_series(1, 5001);

SELECT pg_temp.ok('the fixture builds the view production runs: ' || md5(pg_get_viewdef('public.v_user_connections'::regclass)),
  md5(pg_get_viewdef('public.v_user_connections'::regclass)) = '3912021c81ac0636bfff4e73d5826889');
\ir ../migrations/20261231001600_account_auction_names.sql
\ir ../migrations/20261231001600_account_auction_names.sql

CREATE FUNCTION pg_temp.found(p text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg((n ->> 'house') || ' ' || (n ->> 'handle') || CASE WHEN (n ->> 'taken')::boolean THEN ' taken' ELSE '' END || coalesce(' ' || (n ->> 'yours'), ''), ', ' ORDER BY o), 'nothing')
    FROM jsonb_array_elements(public.auction_names_matching(p) -> 'names') WITH ORDINALITY t(n, o) $$;
CREATE FUNCTION pg_temp.accounts() RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(counterparty_name || ' ' || status || ' ' || health, ', ' ORDER BY counterparty_name COLLATE "C"), 'none') FROM public.v_user_connections WHERE kind = 'external_account' $$;

-- 1. Signed out: anyone can look a name up; nobody can claim one.
SET ROLE anon;
SELECT set_config('test.auth_uid', '', false);
SELECT pg_temp.ok('the exact name at both houses, then the one that begins the same, and no social network: ' || pg_temp.found('RoadsterRon'),
  pg_temp.found('RoadsterRon') = 'bat RoadsterRon, cars_and_bids RoadsterRon, bat roadsterron_66');
SELECT pg_temp.ok('a member page''s address, an @name and any case are the same name',
  (SELECT count(DISTINCT public.auction_names_matching(t) -> 'names') FROM unnest(ARRAY['RoadsterRon', '@roadsterron ', 'https://bringatrailer.com/member/RoadsterRon/', 'https://carsandbids.com/user/ROADSTERRON?tab=1']) t) = 1);
SELECT pg_temp.ok('one row for both spellings, lots by their page, duplicates out: ' || (public.auction_names_matching('roadsterron') -> 'names' -> 0)::text,
  (public.auction_names_matching('roadsterron') -> 'names' -> 0) = jsonb_build_object('id', pg_temp.u(601), 'house', 'bat', 'house_name', 'Bring a Trailer', 'handle', 'RoadsterRon',
    'exact', true, 'listed', 2, 'sold', 1, 'won', 1, 'posts', 4, 'more', false, 'yours', NULL, 'taken', false));
SELECT pg_temp.ok('a count that stopped says so', (public.auction_names_matching('roadsterron_66') -> 'names' -> 0) @> '{"posts": 5000, "more": true, "exact": true}');
SELECT pg_temp.ok('signs in a name are letters, not wildcards', pg_temp.found('roadster_on') = 'nothing' AND pg_temp.found('roadster%') = 'pcarmarket roadster%');
SELECT pg_temp.ok('two letters find only a name of two letters; less or an essay finds nothing',
  pg_temp.found('ro') = 'nothing' AND pg_temp.found('r') = 'nothing' AND pg_temp.found('') = 'nothing' AND pg_temp.found(NULL) = 'nothing' AND pg_temp.found(repeat('ro', 60)) = 'nothing');
SELECT pg_temp.ok('a proven name is taken, and the answer does not say by whom',
  pg_temp.found('takenname') = 'bat TakenName taken' AND position(pg_temp.u(2)::text IN public.auction_names_matching('takenname')::text) = 0);
SELECT pg_temp.ok('signed out nobody claims, takes back or lists', pg_temp.fails($q$SELECT public.request_external_identity_claim('bat', 'RoadsterRon')$q$, '42501')
  AND pg_temp.fails('SELECT public.withdraw_external_identity_claim(pg_temp.u(601))', '42501') AND pg_temp.fails('SELECT * FROM public.v_user_connections', '42501'));

-- 2. Signed in: the name in another spelling of house and handle is the name that is there.
RESET ROLE; SET ROLE authenticated;
SELECT set_config('test.auth_uid', pg_temp.u(1)::text, false);
CREATE TEMP TABLE names_before AS SELECT to_jsonb(e) AS j FROM public.external_identities e;
CREATE TEMP TABLE first_claim AS SELECT public.request_external_identity_claim('BringATrailer', ' roadsterRON ', 'https://example.com/not-his-page') AS id;
SELECT pg_temp.ok('asked again it is the same claim', public.request_external_identity_claim('bat', 'RoadsterRon') = (SELECT id FROM first_claim));
SELECT pg_temp.ok('one open claim, on the name that is there', (SELECT count(*) = 1 AND bool_and(platform = 'bat' AND handle = 'RoadsterRon' AND external_identity_id = pg_temp.u(601) AND status = 'pending')
  FROM public.account_link_claims));
SELECT pg_temp.ok('no name was added, changed or linked', (SELECT count(*) FROM public.external_identities) = (SELECT count(*) FROM names_before)
  AND NOT EXISTS (SELECT 1 FROM public.external_identities e WHERE to_jsonb(e) NOT IN (SELECT j FROM names_before)));
SELECT pg_temp.ok('it is among their connections, unproven: ' || pg_temp.accounts(), pg_temp.accounts() = 'bat:RoadsterRon unverified unverified');
SELECT pg_temp.ok('the connection carries the name''s id', (SELECT counterparty_id FROM public.v_user_connections WHERE kind = 'external_account') = pg_temp.u(601)::text);
SELECT pg_temp.ok('the lookup says it is claimed: ' || pg_temp.found('roadsterron'), pg_temp.found('roadsterron') = 'bat RoadsterRon claimed, cars_and_bids RoadsterRon, bat roadsterron_66');
SELECT pg_temp.ok('a claim cannot be filed for someone else or as proven', pg_temp.fails($q$INSERT INTO public.account_link_claims (user_id, platform, handle) VALUES (pg_temp.u(2), 'bat', 'x')$q$, '42501')
  AND pg_temp.fails($q$INSERT INTO public.account_link_claims (user_id, platform, handle, status) VALUES (pg_temp.u(1), 'bat', 'x', 'approved')$q$, '42501'));
SELECT pg_temp.ok('a name and its site are needed', pg_temp.fails($q$SELECT public.request_external_identity_claim('bat', ' ')$q$, '22023') AND pg_temp.fails($q$SELECT public.request_external_identity_claim(NULL, 'x')$q$, '22023'));

-- 3. The neighbour, who has proven a name of their own, sees nothing of it and cannot take it back.
SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('the neighbour sees their own proven name and no claim of anyone: ' || pg_temp.accounts(), pg_temp.accounts() = 'bat:TakenName verified ok'
  AND pg_temp.found('roadsterron') = 'bat RoadsterRon, cars_and_bids RoadsterRon, bat roadsterron_66' AND pg_temp.found('takenname') = 'bat TakenName proven');
SELECT pg_temp.ok('and cannot take it back', public.withdraw_external_identity_claim(pg_temp.u(601)) IS FALSE);
SELECT set_config('test.auth_uid', pg_temp.u(1)::text, false);
SELECT pg_temp.ok('it is still open', (SELECT status FROM public.account_link_claims) = 'pending');

-- 4. Taken back and claimed again: the same row.
SELECT pg_temp.ok('taken back once', public.withdraw_external_identity_claim(pg_temp.u(601)) AND NOT public.withdraw_external_identity_claim(pg_temp.u(601)));
SELECT pg_temp.ok('the row stays, says so and is no connection', pg_temp.accounts() = 'none' AND pg_temp.found('roadsterron') NOT LIKE '%claimed%'
  AND (SELECT status = 'expired' AND notes LIKE 'taken back by the account on 20%' FROM public.account_link_claims));
SELECT pg_temp.ok('claimed again it is the same claim', public.request_external_identity_claim('bat', 'RoadsterRon') = (SELECT id FROM first_claim));
SELECT pg_temp.ok('and open', (SELECT status FROM public.account_link_claims) = 'pending');

-- 5. A name nobody has seen yet is added once. Twelve can be open at a time, and asking for one of them again is free.
SELECT public.request_external_identity_claim('cars_and_bids', 'FreshName');
SELECT public.request_external_identity_claim('cars_and_bids', 'freshname');
SELECT pg_temp.ok('one new name', (SELECT count(*) FROM public.external_identities) = (SELECT count(*) + 1 FROM names_before));
SELECT public.request_external_identity_claim('bat', 'n' || g) FROM generate_series(1, 10) g;
SELECT pg_temp.ok('the thirteenth is refused and one of the twelve is not', pg_temp.fails($q$SELECT public.request_external_identity_claim('bat', 'n11')$q$, '54000')
  AND public.request_external_identity_claim('bat', 'N3') IS NOT NULL AND (SELECT count(*) FROM public.account_link_claims WHERE status = 'pending') = 12);

-- 6. Proven by a reviewer, refused, and a claim on a work actor.
RESET ROLE; SET ROLE dm_contract_deployer;
SET ROLE service_role;
UPDATE public.account_link_claims SET status = 'approved' WHERE id = (SELECT external_identity_claims.id FROM public.external_identity_claims WHERE external_identity_id = pg_temp.u(601));
UPDATE public.external_identities SET claimed_by_user_id = pg_temp.u(1), claimed_at = now() WHERE id = pg_temp.u(601);
UPDATE public.account_link_claims SET status = 'rejected' WHERE handle = 'FreshName';
UPDATE public.account_link_claims SET status = 'approved' WHERE handle = 'n1';
DELETE FROM public.account_link_claims WHERE handle ~ '^n([2-9]|10)$';
INSERT INTO public.actors VALUES (pg_temp.u(900));
INSERT INTO public.account_link_claims (user_id, platform, handle, actor_id, verification_method) VALUES (pg_temp.u(1), 'nuke_actor', pg_temp.u(900)::text, pg_temp.u(900), 'self_claim');
RESET ROLE; SET ROLE authenticated;
SELECT pg_temp.ok('proven only where the name itself is linked to them; a work actor is not an outside account: ' || pg_temp.accounts(),
  pg_temp.accounts() = 'bat:RoadsterRon verified ok, bat:n1 unverified unverified, cars_and_bids:FreshName rejected dead');
SELECT pg_temp.ok('the lookup says the same', pg_temp.found('roadsterron') LIKE 'bat RoadsterRon proven,%' AND pg_temp.found('freshname') = 'cars_and_bids FreshName refused');
SELECT pg_temp.ok('a proven name is not undone here', NOT public.withdraw_external_identity_claim(pg_temp.u(601)) AND pg_temp.accounts() LIKE 'bat:RoadsterRon verified ok,%');
SELECT set_config('test.auth_uid', pg_temp.u(2)::text, false);
SELECT pg_temp.ok('to the neighbour it is now taken', pg_temp.found('roadsterron') LIKE 'bat RoadsterRon taken,%');

-- 7. The two standing checks count what they say.
RESET ROLE; SET ROLE dm_contract_deployer;
CREATE FUNCTION pg_temp.left_of(p_key text) RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE n bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = p_key) INTO n; RETURN n; END $$;
SELECT pg_temp.ok('nothing is left', pg_temp.left_of('auction-name-claims-get-an-answer') = 0 AND pg_temp.left_of('comment-counts-use-the-live-key') = 0);
CREATE TABLE public.old_key (author_external_identity_id uuid);
CREATE VIEW public.counts_by_old_key WITH (security_invoker = true) AS SELECT count(author_external_identity_id) AS n FROM public.old_key;
RESET ROLE; SET ROLE service_role;
INSERT INTO public.account_link_claims (user_id, platform, handle, created_at) VALUES (pg_temp.u(3), 'bat', 'waiting', now() - interval '15 days'), (pg_temp.u(3), 'bat', 'recent', now() - interval '13 days');
RESET ROLE; SET ROLE dm_contract_deployer;
SELECT pg_temp.ok('a claim left for 15 days and a view on the stopped key ring', pg_temp.left_of('auction-name-claims-get-an-answer') = 1 AND pg_temp.left_of('comment-counts-use-the-live-key') = 1);
SELECT 'account auction names contract: PASS' AS result;
