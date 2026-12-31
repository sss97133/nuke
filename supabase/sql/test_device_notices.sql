-- Disposable PG17 only: scripts/ci/run-db-contracts.sh test_device_notices.sql
-- Proves 20261230121500_device_notices.sql on the real request chain (test_house_requests_in_nuke_inbox.sql runs first).
--   1 who may do what            5 quiet hours and push switched off      9 a phone told once, whichever layer
--   2 registering a phone        6 a failed notice costs nothing         10 what Apple answers
--   3 the guest is told once     7 a phone is not flooded                11 calling the sender
--   4 the house and accounts     8 a day old is too old                  12 the job's own check, and the sweep
\ir test_house_requests_in_nuke_inbox.sql
\set ON_ERROR_STOP on
RESET ROLE;
SELECT hr_as(NULL);
-- Production's own defaults: a new table or function is open until its migration closes it.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;

CREATE TABLE public.notification_preferences (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, push_enabled boolean DEFAULT true,
  quiet_hours_enabled boolean DEFAULT false, quiet_hours_start time DEFAULT '22:00', quiet_hours_end time DEFAULT '08:00',
  quiet_hours_timezone text DEFAULT 'UTC', updated_at timestamptz DEFAULT now());
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz,
  attempt_error text, refresh_every interval NOT NULL, fresh_for interval NOT NULL, run_started_at timestamptz,
  CHECK (refresh_every > interval '0' AND fresh_for > refresh_every), CHECK ((assayed_at IS NULL) = (elapsed_ms IS NULL) AND elapsed_ms >= 0));
CREATE SCHEMA net;
CREATE TABLE net.sent (n bigserial, url text, body jsonb, headers jsonb);
CREATE FUNCTION net.http_post(url text, body jsonb DEFAULT '{}', params jsonb DEFAULT '{}', headers jsonb DEFAULT '{}', timeout_milliseconds integer DEFAULT 5000)
  RETURNS bigint LANGUAGE sql AS $$ INSERT INTO net.sent (url, body, headers) VALUES ($1, $2, $4) RETURNING n $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job VALUES ($1, $2, $3); SELECT 1::bigint $$;
CREATE TABLE public.registered (jobname text, runtime integer, runs integer);
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
  RETURNS void LANGUAGE sql AS $$ INSERT INTO public.registered VALUES ($1, $4, $5) $$;
CREATE FUNCTION public.get_service_url() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'https://project'::text $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.service_key', true), '') $$;
SELECT set_config('test.service_key', 'service-key', false);

\ir ../migrations/20261230121500_device_notices.sql
RESET lock_timeout; RESET statement_timeout;

-- The names used below. Phones p1.., guests g1.., accounts a1 (answers for the house) and a2.
CREATE FUNCTION public.p(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('da000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.g(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('db000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.r(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('dc000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.a(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('ad000000-0000-0000-0000-0000000000a' || n)::uuid $$;
CREATE FUNCTION public.tok(n integer) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT encode(sha256(convert_to('token ' || n, 'UTF8')), 'hex') $$;
CREATE FUNCTION public.from_network(address text) RETURNS void LANGUAGE sql AS
$$ SELECT set_config('request.headers', jsonb_build_object('cf-connecting-ip', address)::text, false) $$;
-- What waits, or went, for one phone: 'title | body | outcome', oldest first.
CREATE FUNCTION public.told(n integer) RETURNS text[] LANGUAGE sql SECURITY DEFINER AS $$
  SELECT coalesce(array_agg(concat_ws(' | ', d.title, d.body, d.outcome) ORDER BY d.created_at, d.id), '{}') FROM public.device_notices d
   WHERE d.phone_id = public.p(n) AND d.outcome IS DISTINCT FROM 'replaced' $$;
CREATE FUNCTION public.health() RETURNS text LANGUAGE sql SECURITY DEFINER AS $$
  SELECT concat_ws(': ', r.reading ->> 'status', r.reading ->> 'says') FROM public.job_assay_readings r WHERE r.jobname = 'device-notices' $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO postgres;
UPDATE organization_verified_claimants SET revoked_at = NULL WHERE organization_id = 'eeff72cc-f871-414d-923b-13bb053267e4';
SELECT from_network('203.0.113.9');

-- 1. Who may do what: three doors for everyone, three functions for the sender, no table for anybody.
SELECT t_assert((SELECT bool_and(c.relrowsecurity) AND count(*) = 2 FROM pg_class c WHERE c.oid IN ('device_notice_phones'::regclass, 'device_notices'::regclass))
  AND NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid IN ('device_notice_phones'::regclass, 'device_notices'::regclass))
  AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) who, unnest(ARRAY['device_notice_phones', 'device_notices']) t,
                    unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) priv WHERE has_table_privilege(who, 'public.' || t, priv)),
  'nobody reads or writes the phones or the queue directly, the server key included');
SELECT t_assert((SELECT array_agg(who || ' ' || proname ORDER BY who, proname) FROM pg_proc, unnest(ARRAY['anon', 'authenticated', 'service_role']) who
    WHERE pronamespace = 'public'::regnamespace AND proname LIKE 'device\_notice%' AND has_function_privilege(who, oid, 'EXECUTE'))
  = ARRAY['anon device_notice_fetch', 'anon device_notice_register', 'anon device_notice_withdraw',
          'authenticated device_notice_fetch', 'authenticated device_notice_register', 'authenticated device_notice_withdraw',
          'service_role device_notice_answer', 'service_role device_notice_claim', 'service_role device_notice_fetch',
          'service_role device_notice_ran', 'service_role device_notice_register', 'service_role device_notice_withdraw'],
  'each function answers exactly the callers it is for');
SET ROLE anon;
SELECT t_assert(hr_try('SELECT apple_token FROM device_notice_phones') = '42501' AND hr_try('SELECT * FROM device_notices') = '42501'
  AND hr_try('SELECT * FROM device_notice_claim(1)') = '42501' AND hr_try('SELECT device_notice_ran()') = '42501'
  AND hr_try('SELECT device_notice_call(true)') = '42501' AND hr_try('SELECT device_notice_sweep()') = '42501', 'a signed-out caller cannot read a token or run the sender');
RESET ROLE;
SET ROLE authenticated;
SELECT hr_as(a(1));
SELECT t_assert(my_contact_requests() ->> 'delivery' = 'in_app, and a notice on each phone that asked for one; no e-mail or SMS', 'the Inbox says how an answer travels');
RESET ROLE;
SELECT hr_as(NULL);
SELECT t_assert(NOT has_function_privilege('anon', 'my_contact_requests()', 'EXECUTE'), 'and still answers only an account');
SELECT t_assert((SELECT schedule = '3-59/5 * * * *' AND command = 'SELECT public.device_notice_sweep();' FROM cron.job WHERE jobname = 'device-notices')
  AND (SELECT count(*) = 1 AND bool_and(runs >= 12) FROM registered WHERE jobname = 'device-notices'), 'one job, every five minutes, registered with a budget it can keep');

-- 2. Registering a phone.
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.capture')$q$) = '42501', 'Nuke needs an account');
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel')$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(NULL, 'ag.nuke.lofficiel', g(1))$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'com.example.other', g(1))$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), NULL, g(1))$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(1))$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), NULL, 'production')$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), 'not hex at all, no', 'production')$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), 'abc' || tok(1), 'production')$q$) = '22023'
  AND hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(1), 'staging')$q$) = '22023',
  'no guest, no phone, another app, half a token, a malformed token and an unknown environment are refused');
SELECT t_assert((SELECT phone = p(1) AND NOT pushes FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1))), 'a guest''s phone registers without a push token');
SELECT t_assert((SELECT pushes FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), upper(tok(1)), 'production')), 'and again once Apple gave it one');
SELECT t_assert((SELECT pushes FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1))), 'a call without a token keeps the token on file');
RESET ROLE;
SELECT t_assert((SELECT apple_token = tok(1) AND client_id = g(1) AND user_id IS NULL FROM device_notice_phones WHERE id = p(1)), 'kept in lower case, under the guest');

-- The token goes to whoever presents it, and only within one app and environment.
SET ROLE anon;
SELECT * FROM device_notice_register(p(2), 'ag.nuke.lofficiel', g(2), tok(1), 'sandbox');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM device_notice_phones WHERE apple_token = tok(1)) = 2, 'the same digits in the other environment are another token');
SET ROLE anon;
SELECT * FROM device_notice_register(p(2), 'ag.nuke.lofficiel', g(2), tok(1), 'production');
RESET ROLE;
SELECT t_assert((SELECT apple_token IS NULL AND token_at IS NULL FROM device_notice_phones WHERE id = p(1))
  AND (SELECT apple_token = tok(1) AND apple_environment = 'production' FROM device_notice_phones WHERE id = p(2)), 'a token moves to the phone that presents it');
SET ROLE anon;
SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(2), 'production');
RESET ROLE;

-- An account signs in on a phone, another one after it: the phone is the second one's, with nothing left of the first.
SET ROLE authenticated;
SELECT hr_as(a(2));
SELECT * FROM device_notice_register(p(20), 'ag.nuke.capture', g(1), tok(20), 'production');
RESET ROLE;
SELECT t_assert((SELECT user_id = a(2) AND client_id IS NULL FROM device_notice_phones WHERE id = p(20)), 'a Nuke phone is known by its account, whatever else is sent');
INSERT INTO user_notifications (user_id, type, title, message) VALUES (a(2), 'welcome', 'For the first account', 'x');
SELECT t_assert(told(20) = ARRAY['For the first account | Welcome'], 'the first account''s notice waits');
SET ROLE authenticated;
SELECT hr_as(a(1));
SELECT * FROM device_notice_register(p(20), 'ag.nuke.capture', NULL, tok(20), 'production');
RESET ROLE;
SELECT hr_as(NULL);
SELECT t_assert(told(20) = '{}' AND (SELECT user_id = a(1) FROM device_notice_phones WHERE id = p(20)), 'the next account gets the phone and none of the notices');

-- Three phones a guest, ten an account: the longest unseen goes, never the caller.
SET ROLE anon;
SELECT count(*) FROM generate_series(31, 33) n, LATERAL device_notice_register(p(n), 'ag.nuke.lofficiel', g(3));
RESET ROLE;
UPDATE device_notice_phones SET last_seen = now() - interval '1 day' WHERE id = p(32);
SET ROLE anon;
SELECT * FROM device_notice_register(p(34), 'ag.nuke.lofficiel', g(3));
RESET ROLE;
SELECT t_assert((SELECT array_agg(id ORDER BY id) = ARRAY[p(31), p(33), p(34)] FROM device_notice_phones WHERE client_id = g(3)), 'a guest''s fourth phone replaces the one longest unseen');
SET ROLE authenticated;
SELECT hr_as(a(2));
SELECT count(*) FROM generate_series(101, 111) n, LATERAL device_notice_register(p(n), 'ag.nuke.capture');
RESET ROLE;
SELECT hr_as(NULL);
SELECT t_assert((SELECT count(*) = 10 AND bool_or(id = p(111)) FROM device_notice_phones WHERE user_id = a(2)), 'an account keeps ten, the newest among them');
DELETE FROM device_notice_phones WHERE id IN (p(31), p(33), p(34)) OR user_id = a(2);

-- Limits: 120 an hour from one network and 600 in all, and only a hash of the address is kept.
UPDATE rate_limits SET count = 120 WHERE key LIKE 'device-notice:register:%' AND key NOT LIKE '%:all:%';
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1))$q$) = 'PT429', 'the 121st registration from one network waits');
SELECT from_network('2001:db8:1:2::9');
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1))$q$) = 'ok', 'another network does not');
RESET ROLE;
UPDATE rate_limits SET count = 600 WHERE key LIKE 'device-notice:register:all:%';
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1))$q$) = 'PT429'
  AND hr_try($q$SELECT * FROM device_notice_withdraw(p(999))$q$) = 'ok' AND hr_try($q$SELECT * FROM device_notice_fetch(p(1))$q$) = 'ok',
  'and 600 in all, for that door alone');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM rate_limits WHERE key LIKE 'device-notice:%') > 3 AND NOT EXISTS (SELECT 1 FROM rate_limits WHERE key LIKE 'device-notice:%' AND key ~ '203\.0|2001'),
  'no address is kept in clear');
DELETE FROM rate_limits;
SELECT from_network('203.0.113.9');

-- 3. The guest is told once for each act of the house, and never of their own words. p1 is the guest's phone, p20 the house's.
SET ROLE anon;
SELECT * FROM concierge_request(r(1), g(1), 'island_event', 'A table on 31 December', '{}', 'Two people, by the water.');
RESET ROLE;
SELECT t_assert(told(1) = '{}', 'asking tells the guest nothing');
SELECT t_assert(told(20) = ARRAY['Fixture House: A table on 31 December | Guest request'], 'and tells the phone of the account that answers: who and about what, not the words');
SET ROLE authenticated;
SELECT hr_as(a(1));
SELECT post_contact_message(r(1), 'Yes. 21:00, by the water.');
RESET ROLE;
SELECT hr_as(NULL);
SELECT t_assert((SELECT status FROM concierge_inquiries WHERE id = r(1)) = 'connected' AND told(1) = ARRAY['The house answered | A table on 31 December'],
  'an answer that also moves the status is one notice, without the words of the answer');
SELECT t_assert((SELECT bool_and(inquiry_id = r(1) AND notification_id IS NULL) FROM device_notices WHERE phone_id = p(1)), 'and it points at the conversation');

-- Two calls, as the older web desk makes them: the answer, then the status.
UPDATE device_notices SET created_at = created_at - interval '1 hour';
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(1), 'agent', 'One moment.');
UPDATE concierge_inquiries SET status = 'confirming' WHERE id = r(1);
SELECT t_assert(told(1) = ARRAY['The house answered | A table on 31 December'] AND (SELECT count(*) FROM device_notices WHERE phone_id = p(1) AND outcome = 'replaced') = 1,
  'a status that follows its answer adds nothing, and a newer notice takes the place of one nobody got');
UPDATE device_notices SET created_at = created_at - interval '1 hour';
UPDATE concierge_inquiries SET status = 'confirming', updated_at = now() WHERE id = r(1);
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(1)) = 2, 'the same status again is not a change');
UPDATE concierge_inquiries SET status = 'order_confirmed' WHERE id = r(1);
SELECT t_assert(told(1) = ARRAY['The house updated your request | A table on 31 December'], 'a status alone is told as an update');
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(1), 'system', 'internal');
SET ROLE anon;
SELECT concierge_request_message(g(1), r(1), gen_random_uuid(), 'Perfect.');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(1)) = 3, 'a system line, which the guest never sees, and the guest''s own message tell the guest nothing');
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(2)) = 0, 'another guest hears nothing of it');

-- 4. The house and accounts: a notification that is new, or unread again with other words. (The guest wrote again just above.)
SELECT t_assert(told(20) = ARRAY['Fixture House: A table on 31 December | Guest request'] AND (SELECT count(*) FROM device_notices WHERE phone_id = p(20)) = 2,
  'the guest''s reply tells the house again, in the same line of the Inbox');
UPDATE user_notifications SET is_read = true, read_at = now() WHERE user_id = a(1);
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(20)) = 2, 'reading tells nobody');
SELECT set_config('test.auth_uid', a(1)::text, false);
UPDATE user_notifications SET is_read = false WHERE metadata ->> 'contact_request_id' = r(1)::text;
SELECT set_config('test.auth_uid', '', false);
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(20)) = 2, 'marking a line unread on one''s own screen does not ring one''s own phone');
UPDATE user_notifications SET is_read = true WHERE user_id = a(1);
UPDATE user_notifications SET metadata = metadata || '{"seen_by":"job"}' WHERE user_id = a(1);
INSERT INTO user_notifications (user_id, type, title, message, is_read) VALUES (a(1), 'welcome', 'Already read', 'x', true);
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(20)) = 2, 'a line that lands read, or changes while read, tells nobody');
INSERT INTO user_notifications (user_id, type, title, message) VALUES (a(1), 'vehicle_update', '  ', 'x');
SELECT t_assert((told(20))[2] = 'New in your Inbox | Vehicle update', 'a line without a title still says where to look');
INSERT INTO user_notifications (user_id, type, title, message) VALUES (a(2), 'welcome', 'No phone', 'x');
SELECT t_assert((SELECT count(*) FROM device_notices n JOIN user_notifications u ON u.id = n.notification_id WHERE u.user_id = a(2)) = 0, 'an account without a phone queues nothing');

-- 5. Quiet hours, by the account's own clock, and push switched off.
INSERT INTO notification_preferences (user_id, quiet_hours_enabled, quiet_hours_timezone) VALUES (a(1), true, 'America/St_Barthelemy');
SELECT t_assert(device_notice_from(a(1), '2026-12-31 03:30+00') = '2026-12-31 12:00+00', '23:30 on the island waits for 08:00 the next morning');
SELECT t_assert(device_notice_from(a(1), '2026-12-31 11:59+00') = '2026-12-31 12:00+00', '07:59 waits a minute');
SELECT t_assert(device_notice_from(a(1), '2026-12-31 12:00+00') = '2026-12-31 12:00+00' AND device_notice_from(a(1), '2026-12-31 16:00+00') = '2026-12-31 16:00+00', '08:00 and noon do not wait');
UPDATE notification_preferences SET quiet_hours_start = '13:00', quiet_hours_end = '15:00';
SELECT t_assert(device_notice_from(a(1), '2026-12-31 18:00+00') = '2026-12-31 19:00+00' AND device_notice_from(a(1), '2026-12-31 19:00+00') = '2026-12-31 19:00+00', 'quiet hours within one day');
UPDATE notification_preferences SET quiet_hours_timezone = 'Not/A_Zone';
SELECT t_assert(device_notice_from(a(1), '2026-12-31 14:00+00') = '2026-12-31 15:00+00', 'an unknown zone is read as UTC');
UPDATE notification_preferences SET quiet_hours_end = '13:00';
SELECT t_assert(device_notice_from(a(1), '2026-12-31 13:00+00') = '2026-12-31 13:00+00', 'hours that end when they start are no hours');
UPDATE notification_preferences SET quiet_hours_enabled = false, push_enabled = false;
SELECT t_assert(device_notice_from(a(1), now()) IS NULL AND device_notice_from(a(2), '2026-12-31 13:00+00') = '2026-12-31 13:00+00', 'push off is never; no preferences is always');
DELETE FROM device_notices;
INSERT INTO user_notifications (user_id, type, title, message) VALUES (a(1), 'welcome', 'Switched off', 'x');
SELECT t_assert(told(20) = '{}', 'nothing is queued for an account that switched push off');
-- Quiet all day but the minute just gone: queued now, held by both layers.
UPDATE notification_preferences SET push_enabled = true, quiet_hours_enabled = true, quiet_hours_timezone = 'UTC',
  quiet_hours_start = ((now() AT TIME ZONE 'UTC') - interval '1 hour')::time, quiet_hours_end = ((now() AT TIME ZONE 'UTC') + interval '1 hour')::time;
INSERT INTO user_notifications (user_id, type, title, message) VALUES (a(1), 'welcome', 'In quiet hours', 'x');
SELECT t_assert(told(20) = ARRAY['In quiet hours | Welcome'] AND (SELECT not_before > now() + interval '50 minutes' FROM device_notices WHERE phone_id = p(20))
  AND NOT EXISTS (SELECT 1 FROM device_notice_claim(50)), 'in quiet hours a notice is kept and not sent');
SET ROLE authenticated;
SELECT hr_as(a(1));
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_fetch(p(20))), 'nor handed to the phone');
RESET ROLE;
SELECT hr_as(NULL);
UPDATE device_notices SET not_before = now() - interval '1 minute' WHERE phone_id = p(20);
SELECT t_assert((SELECT array_agg(title) = ARRAY['In quiet hours'] FROM device_notice_claim(50)), 'and it goes when they end');
DELETE FROM notification_preferences;
DELETE FROM device_notices;

-- 6. A notice that cannot be queued or sent costs nothing behind it: not the answer, not the status, not the line in the house's Inbox.
SET ROLE anon;
SELECT * FROM concierge_request(r(2), g(1), 'island_consult', 'A villa in March');
RESET ROLE;
ALTER TABLE device_notices RENAME TO device_notices_away;
SET ROLE authenticated;
SELECT hr_as(a(1));
SELECT post_contact_message(r(2), 'We are on it.');
RESET ROLE;
SELECT hr_as(NULL);
SET ROLE anon;
SELECT concierge_request_message(g(1), r(2), gen_random_uuid(), 'Thank you.');
SELECT * FROM concierge_request(r(3), g(1), 'island_consult', 'While the queue is broken');
RESET ROLE;
ALTER TABLE device_notices_away RENAME TO device_notices;
SELECT t_assert((SELECT status = 'connected' FROM concierge_inquiries WHERE id = r(2)) AND (SELECT count(*) = 2 FROM concierge_messages WHERE inquiry_id = r(2))
  AND (SELECT count(*) = 1 AND bool_and(message = 'Thank you.' AND NOT is_read) FROM user_notifications WHERE metadata ->> 'contact_request_id' = r(2)::text)
  AND (SELECT count(*) = 1 FROM user_notifications WHERE metadata ->> 'contact_request_id' = r(3)::text),
  'with the queue broken the answer, the status and both Inbox lines are all there');
ALTER FUNCTION net.http_post(text, jsonb, jsonb, jsonb, integer) RENAME TO http_post_away;
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'Found one.');
ALTER FUNCTION net.http_post_away(text, jsonb, jsonb, jsonb, integer) RENAME TO http_post;
SELECT t_assert(told(1) = ARRAY['The house answered | A villa in March'], 'with the call to the sender broken the notice still waits for the phone');
DELETE FROM device_notices;

-- 7. A phone is not flooded: a job that writes forty lines at once rings thirty times, and all forty are in the Inbox.
INSERT INTO user_notifications (user_id, type, title, message) SELECT a(1), 'vehicle_merged', 'Line ' || n, 'x' FROM generate_series(1, 40) n;
SELECT t_assert((SELECT count(*) FROM device_notices WHERE phone_id = p(20)) = 30 AND (SELECT count(*) FROM user_notifications WHERE title LIKE 'Line %') = 40, 'thirty an hour a phone');
DELETE FROM device_notices;

-- 8. A day old is too old, for both layers, whatever is switched on later. 9. And a phone is told once, whichever layer gets there first.
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(1), 'concierge', 'Old.'), (r(2), 'concierge', 'New.');
UPDATE device_notices SET created_at = now() - interval '24 hours 1 minute', not_before = now() - interval '24 hours 1 minute' WHERE inquiry_id = r(1);
SET ROLE service_role;
SELECT t_assert((SELECT array_agg(request_id) = ARRAY[r(2)] AND bool_and(token = tok(2) AND environment = 'production' AND app = 'ag.nuke.lofficiel'
    AND title = 'The house answered' AND body = 'A villa in March' AND notification_id IS NULL AND expires_at BETWEEN now() + interval '23 hours' AND now() + interval '25 hours')
  FROM device_notice_claim(50)), 'only what is under a day old is handed to the sender, with where it goes and when it expires');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)), 'and once');
SET ROLE anon;
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_fetch(p(1))), 'on its way to Apple it is not handed to the phone, and the old one never is');
RESET ROLE;
SELECT t_assert((SELECT device_notice_answer(id, 200) = 'sent' FROM device_notices WHERE inquiry_id = r(2)), 'Apple takes it');
UPDATE device_notices SET claimed_at = now() - interval '3 hours', answered_at = now() - interval '3 hours' WHERE inquiry_id = r(2);
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)) AND NOT EXISTS (SELECT 1 FROM device_notice_fetch(p(1))), 'what Apple took is never sent again nor handed to the phone');
DELETE FROM device_notices;

INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'Another.');
CREATE TEMP TABLE first_fetch AS SELECT * FROM device_notice_fetch(p(1));
SELECT t_assert((SELECT count(*) = 1 AND bool_and(request_id = r(2) AND notification_id IS NULL AND title = 'The house answered' AND body = 'A villa in March') FROM first_fetch),
  'without a key the phone collects it');
SELECT t_assert((SELECT array_agg(f.id) = (SELECT array_agg(id) FROM first_fetch) FROM device_notice_fetch(p(1)) f), 'an answer lost on the way is handed out again, under the same id');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)), 'and what the phone took never goes to Apple, whenever a key arrives');
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_fetch(p(404))$q$) = 'PT404' AND hr_try($q$SELECT * FROM device_notice_fetch(p(20))$q$) = 'PT404',
  'an unknown phone, and a Nuke phone nobody is signed in on, are told to register');
SET ROLE authenticated;
SELECT hr_as(a(2));
SELECT t_assert(hr_try($q$SELECT * FROM device_notice_fetch(p(20))$q$) = 'PT404', 'another account does not read this phone''s notices');
RESET ROLE;
SELECT hr_as(NULL);
DELETE FROM device_notices;

-- The sender dies after taking it: the phone gets it two minutes later. A line read on another screen is told by neither.
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'Taken and lost.');
SELECT t_assert((SELECT count(*) = 1 FROM device_notice_claim(50)) AND NOT EXISTS (SELECT 1 FROM device_notice_fetch(p(1))), 'taken');
UPDATE device_notices SET claimed_at = now() - interval '121 seconds';
SELECT t_assert((SELECT count(*) = 1 FROM device_notice_fetch(p(1))), 'and two minutes later the phone collects it');
DELETE FROM device_notices;
INSERT INTO user_notifications (id, user_id, type, title, message) VALUES (r(900), a(1), 'welcome', 'Read elsewhere', 'x');
UPDATE user_notifications SET is_read = true WHERE id = r(900);
SELECT set_config('test.auth_uid', a(1)::text, false);
SELECT t_assert(told(20) = ARRAY['Read elsewhere | Welcome'] AND NOT EXISTS (SELECT 1 FROM device_notice_claim(50)) AND NOT EXISTS (SELECT 1 FROM device_notice_fetch(p(20))),
  'a line already read is told by neither');
SELECT set_config('test.auth_uid', '', false);
DELETE FROM device_notices;

-- Two senders at the same moment share the queue, they do not repeat it.
CREATE EXTENSION dblink;
INSERT INTO user_notifications (user_id, type, title, message) SELECT a(1), 'vehicle_merged', 'Pair ' || n, 'x' FROM generate_series(1, 4) n;
SELECT dblink_connect('other', format('dbname=%s host=%s port=%s user=%s', current_database(), split_part(current_setting('unix_socket_directories'), ',', 1), current_setting('port'), current_user));
SELECT dblink_exec('other', 'BEGIN');
CREATE TEMP TABLE one AS SELECT * FROM dblink('other', 'SELECT id FROM public.device_notice_claim(2)') AS t(id uuid);
CREATE TEMP TABLE two AS SELECT id FROM device_notice_claim(50);
SELECT dblink_exec('other', 'COMMIT');
SELECT dblink_disconnect('other');
SELECT t_assert((SELECT count(*) FROM one) = 2 AND (SELECT count(*) FROM two) = 2 AND (SELECT count(DISTINCT id) FROM (TABLE one UNION ALL TABLE two) x) = 4, 'each notice goes to one sender');
DELETE FROM device_notices;

-- 10. What Apple answers.
CREATE FUNCTION public.answered(n integer, status integer, reason text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_id uuid; v text;
BEGIN
  DELETE FROM public.device_notices;
  INSERT INTO public.concierge_messages (inquiry_id, sender, body) VALUES (public.r(2), 'concierge', 'x');
  SELECT id INTO STRICT v_id FROM public.device_notice_claim(50);
  v := public.device_notice_answer(v_id, status, reason);
  RETURN v || ' / ' || (SELECT concat_ws(' ', coalesce(outcome, 'waits'), '[' || answer || ']') FROM public.device_notices WHERE id = v_id);
END $$;
SELECT t_assert(answered(1, 503, 'ServiceUnavailable') = 'later / waits [503 ServiceUnavailable]' AND answered(1, 429, 'TooManyRequests') = 'later / waits [429 TooManyRequests]'
  AND answered(1, 0, 'no answer') = 'later / waits [no answer]' AND answered(1, 403, 'InvalidProviderToken') = 'later / waits [403 InvalidProviderToken]'
  AND answered(1, 400, 'TopicDisallowed') = 'later / waits [400 TopicDisallowed]', 'a busy Apple, silence and a wrong key leave the notice waiting');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)), 'not to be tried again at once');
UPDATE device_notices SET claimed_at = now() - interval '16 minutes';
SELECT t_assert((SELECT count(*) = 1 FROM device_notice_claim(50)), 'but after a quarter of an hour');
UPDATE device_notices SET claimed_at = now() - interval '16 minutes';
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)), 'then after half an hour');
UPDATE device_notices SET claimed_at = now() - interval '31 minutes';
SELECT t_assert((SELECT count(*) = 1 FROM device_notice_claim(50)), 'and so on');
SELECT t_assert((SELECT device_notice_answer(id, 503, 'ServiceUnavailable') = 'later' FROM device_notices) AND (SELECT count(*) = 1 FROM device_notice_fetch(p(1))), 'meanwhile the phone may collect it');
SELECT t_assert(answered(1, 400, 'BadEnvironmentKeyIdInToken') LIKE 'refused%', 'our own bad requests are not repeated');
UPDATE device_notice_phones SET apple_environment = 'sandbox' WHERE id = p(1);
SELECT t_assert(answered(1, 403, 'BadEnvironmentKeyIdInToken') = 'refused / refused [403 BadEnvironmentKeyIdInToken]' AND (SELECT count(*) = 1 FROM device_notice_fetch(p(1)))
  AND (SELECT gone_at IS NULL FROM device_notice_phones WHERE id = p(1)), 'a phone the key does not serve collects its own');
UPDATE device_notice_phones SET apple_environment = 'production' WHERE id = p(1);
SELECT t_assert(answered(1, 403, 'BadEnvironmentKeyIdInToken') LIKE 'later%', 'a key that does not serve the real app is a fault, and the notice waits');

SELECT t_assert(answered(1, 410, 'Unregistered') = 'refused / refused [410 Unregistered]', 'a token that is gone is refused for good');
SELECT t_assert((SELECT gone_at IS NOT NULL AND gone_reason = '410 Unregistered' AND apple_token IS NOT NULL FROM device_notice_phones WHERE id = p(1)), 'and its phone says when Apple said so');
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_claim(50)) AND (SELECT count(*) = 2 FROM device_notice_fetch(p(1))), 'nothing more goes to it, and a phone that is still there collects both');
SET ROLE anon;
SELECT t_assert((SELECT pushes FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(2), 'production')), 'a phone that presents a token again can be reached again');
RESET ROLE;
SELECT t_assert((SELECT gone_at IS NULL AND gone_reason IS NULL FROM device_notice_phones WHERE id = p(1)) AND answered(1, 400, 'BadDeviceToken') LIKE 'refused%', 'a token Apple does not know');
SELECT t_assert((SELECT gone_reason = '400 BadDeviceToken' FROM device_notice_phones WHERE id = p(1)), 'is gone too');
SET ROLE anon;
SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(3), 'production');
RESET ROLE;
-- The phone presents a new token while the old one is on its way.
DELETE FROM device_notices;
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
CREATE TEMP TABLE claimed AS SELECT * FROM device_notice_claim(50);
SELECT pg_sleep(0.01);
SET ROLE anon;
SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(4), 'production');
RESET ROLE;
SELECT t_assert((SELECT device_notice_answer(id, 410, 'Unregistered') = 'later' FROM claimed) AND (SELECT gone_at IS NULL AND apple_token = tok(4) FROM device_notice_phones WHERE id = p(1)),
  'an answer about the old token does not cost the new one');
SELECT t_assert(device_notice_answer(gen_random_uuid(), 200) = 'withdrawn', 'an answer about a notice that was withdrawn is nothing');

-- 11. Calling the sender: at once, with the service key, only for a phone Apple can reach, and not while it says it has no key.
DELETE FROM device_notices; DELETE FROM net.sent; DELETE FROM job_assay_readings;
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
SELECT t_assert((SELECT count(*) = 1 AND bool_and(url = 'https://project/functions/v1/device-notices' AND body = '{"check":false}' AND headers ->> 'Authorization' = 'Bearer service-key') FROM net.sent),
  'the sender is called as soon as a notice waits');
UPDATE device_notice_phones SET gone_at = now(), gone_reason = 'x' WHERE id = p(1);
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
UPDATE device_notice_phones SET gone_at = NULL, gone_reason = NULL, apple_token = NULL, apple_environment = NULL, token_at = NULL WHERE id = p(1);
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
SELECT t_assert((SELECT count(*) = 1 FROM net.sent), 'not for a phone Apple cannot reach');
SET ROLE anon;
SELECT * FROM device_notice_register(p(1), 'ag.nuke.lofficiel', g(1), tok(4), 'production');
RESET ROLE;
SELECT set_config('test.service_key', '', false);
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
SELECT t_assert((SELECT count(*) = 1 FROM net.sent) AND NOT device_notice_call(true) AND told(1) = ARRAY['The house answered | A villa in March'], 'without the service key nobody is called and the notice waits');
SELECT set_config('test.service_key', 'service-key', false);

-- 12. The job's own check, and the sweep.
DELETE FROM device_notices; DELETE FROM net.sent;
SELECT device_notice_sweep();
SELECT t_assert(health() = 'passed: Waiting for the sender''s first answer.' AND (SELECT count(*) = 1 AND bool_and(body = '{"check":true}') FROM net.sent), 'the first sweep asks the sender how it is');
SET ROLE service_role;
SELECT device_notice_ran('none', true, '403 MissingProviderToken');
RESET ROLE;
SELECT t_assert(health() = 'passed: No Apple key is set: each phone collects its own notices.', 'no key is no failure, and is said');
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x');
SELECT device_notice_sweep();
SELECT t_assert((SELECT count(*) = 1 FROM net.sent), 'and while there is none, nobody is called for nothing');
UPDATE job_assay_readings SET reading = reading || jsonb_build_object('sender_at', now() - interval '51 minutes');
SELECT device_notice_sweep();
SELECT t_assert((SELECT count(*) = 2 FROM net.sent) AND health() LIKE 'passed: No Apple key%', 'but once an hour, so a key that arrives is found');
UPDATE job_assay_readings SET reading = reading || jsonb_build_object('sender_at', now() - interval '121 minutes');
SELECT device_notice_sweep();
SELECT t_assert(health() = 'failed: The sender has not answered for two hours.', 'a sender that died fails the job, key or no key');
SELECT device_notice_ran('refused', true, '403 InvalidProviderToken');
SELECT t_assert(health() = 'failed: The key does not work: 403 InvalidProviderToken', 'a refused key fails it, in Apple''s words');
SELECT device_notice_ran('accepted', true);
SELECT t_assert(health() = 'passed: Apple takes the notices.' AND (SELECT reading ->> 'said' = '' FROM job_assay_readings WHERE jobname = 'device-notices'), 'a key that works passes, and the old complaint is gone');
SELECT device_notice_sweep();
SELECT t_assert((SELECT count(*) = 4 AND bool_and(body = '{"check":false}') FILTER (WHERE n = (SELECT max(n) FROM net.sent)) FROM net.sent), 'and then what is due is swept every time');
UPDATE device_notices SET not_before = now() - interval '121 minutes', created_at = now() - interval '121 minutes';
SELECT device_notice_reading();
SELECT t_assert(health() = 'failed: Notices have waited for Apple for more than two hours.', 'notices that wait with a working key fail it');
UPDATE device_notice_phones SET apple_environment = 'sandbox' WHERE id = p(1);
SELECT device_notice_reading();
SELECT t_assert(health() = 'passed: Apple takes the notices.', 'a phone run from Xcode does not');
UPDATE device_notice_phones SET apple_environment = 'production' WHERE id = p(1);
SELECT answered(1, 413, 'PayloadTooLarge');
SELECT device_notice_reading();
SELECT t_assert(health() = 'failed: Apple refused notices as badly made.', 'a notice we made badly fails it');
SELECT answered(1, 410, 'Unregistered');
SELECT device_notice_ran(NULL, true);
SELECT t_assert(health() = 'passed: Apple takes the notices.' AND (SELECT reading -> 'last_day' @> '{"queued":1,"refused":1,"sent":0,"waiting":0}' AND reading -> 'phones' ->> 'with_token' = '2'
    FROM job_assay_readings WHERE jobname = 'device-notices'), 'an app removed from a phone does not, and the reading counts it');
UPDATE job_assay_readings SET reading = reading || jsonb_build_object('apple_at', now() - interval '361 minutes');
SELECT device_notice_ran(NULL, false, 'connection refused');
SELECT t_assert(health() = 'failed: Apple has not answered for six hours: connection refused', 'silence from Apple fails it');
SELECT device_notice_ran('off', false);
SELECT t_assert(health() LIKE 'passed: OUTBOUND_MODE is off%', 'unless sending is switched off, which is said');
SELECT t_assert(hr_try($q$SELECT device_notice_ran('maybe')$q$) = '22023', 'the sender cannot report a state nobody knows');
SELECT t_assert((SELECT refresh_every = interval '5 minutes' AND fresh_for = interval '20 minutes' AND assayed_at > now() - interval '1 minute' AND attempt_error IS NULL
  FROM job_assay_readings WHERE jobname = 'device-notices'), 'the reading goes stale after twenty minutes without a sweep');

DELETE FROM device_notices;
INSERT INTO concierge_messages (inquiry_id, sender, body) VALUES (r(2), 'concierge', 'x'), (r(1), 'concierge', 'x');
UPDATE device_notices SET created_at = now() - interval '31 days' WHERE inquiry_id = r(1);
INSERT INTO device_notice_phones (id, app, client_id, last_seen) VALUES (p(51), 'ag.nuke.lofficiel', g(51), now() - interval '181 days'), (p(52), 'ag.nuke.lofficiel', g(52), now() - interval '179 days');
INSERT INTO device_notice_phones (id, app, client_id, last_seen, apple_token, apple_environment, token_at, gone_at, gone_reason) VALUES
  (p(53), 'ag.nuke.lofficiel', g(53), now() - interval '31 days', tok(53), 'production', now() - interval '31 days', now(), 'x'),
  (p(54), 'ag.nuke.lofficiel', g(54), now() - interval '29 days', tok(54), 'production', now() - interval '29 days', now(), 'x');
INSERT INTO rate_limits (key, count, window_start, expires_at) VALUES ('device-notice:fetch:old', 1, now() - interval '2 hours', now() - interval '1 hour'),
  ('someone-else:old', 1, now() - interval '2 hours', now() - interval '1 hour');
SELECT device_notice_sweep();
SELECT t_assert((SELECT array_agg(inquiry_id) = ARRAY[r(2)] FROM device_notices) AND (SELECT array_agg(id ORDER BY id) = ARRAY[p(52), p(54)] FROM device_notice_phones WHERE id BETWEEN p(51) AND p(54))
  AND NOT EXISTS (SELECT 1 FROM rate_limits WHERE key = 'device-notice:fetch:old') AND EXISTS (SELECT 1 FROM rate_limits WHERE key = 'someone-else:old'),
  'the sweep clears old notices, phones nobody has seen and its own counters, and nothing else');

-- A phone that says no is forgotten: the row, the token and what waited, signed out or not.
SET ROLE anon;
SELECT t_assert((SELECT withdrawn FROM device_notice_withdraw(p(1))) AND (SELECT withdrawn FROM device_notice_withdraw(p(20))) AND NOT (SELECT withdrawn FROM device_notice_withdraw(p(1))), 'withdrawing works signed out, and twice');
RESET ROLE;
SELECT t_assert(NOT EXISTS (SELECT 1 FROM device_notice_phones WHERE id IN (p(1), p(20)) OR apple_token IN (tok(4), tok(20))) AND NOT EXISTS (SELECT 1 FROM device_notices), 'nothing of it is left');
SELECT t_assert((SELECT count(*) FROM concierge_messages WHERE inquiry_id = r(2)) > 5, 'and no message went with it');
