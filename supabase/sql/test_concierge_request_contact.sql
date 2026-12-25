-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_concierge_request_contact.sql
-- Proves 20261225073100_concierge_request_contact_and_limits.sql: a guest can leave a contact; builds that send the six
-- old arguments still work; a retry writes nothing new; a caller who invents a device id per call, or types its own
-- x-forwarded-for, is still stopped at 120 an hour for its network and 600 for everyone; no address is stored; and the
-- function is the only public way in. Starts from the live table, policy and grants as read on 2026-12-24. The two
-- functions and the limiter come from the migrations that made them.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.concierge_inquiries') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE TABLE public.concierge_inquiries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz DEFAULT now(), subject_kind text NOT NULL,
  subject text NOT NULL, context jsonb DEFAULT '{}', message text, contact text, intent_level text DEFAULT 'inquiry',
  status text DEFAULT 'new', client_id uuid, updated_at timestamptz NOT NULL DEFAULT now(), attribution jsonb,
  CONSTRAINT concierge_inquiries_status_chk CHECK (status IN ('requested', 'connecting', 'connected', 'claimed',
    'confirming', 'order_confirmed', 'delivery_in_process', 'delivered', 'closed_no_stock', 'closed')));
CREATE TABLE public.concierge_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), inquiry_id uuid NOT NULL REFERENCES public.concierge_inquiries ON DELETE CASCADE,
  sender text NOT NULL, body text NOT NULL, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.concierge_quotes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), guest_name text);
ALTER TABLE public.concierge_inquiries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_quotes ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.concierge_inquiries, public.concierge_messages, public.concierge_quotes
  TO anon, authenticated, service_role;
CREATE POLICY inquiries_insert_anon ON public.concierge_inquiries FOR INSERT TO anon WITH CHECK (true);
\ir ../migrations/20260226250000_rate_limits_table.sql
\ir ../migrations/20261210190500_concierge_request_rpcs.sql
REVOKE ALL ON FUNCTION public.rate_limit_increment(text, timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.rate_limits TO anon, authenticated;
ALTER TABLE public.rate_limits ENABLE ROW LEVEL SECURITY;
RESET lock_timeout; RESET statement_timeout;

CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
-- 'ok', or the SQLSTATE, message and detail of the refusal.
CREATE FUNCTION public.t_try(q text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE d text;
BEGIN EXECUTE q; RETURN 'ok';
EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS d = PG_EXCEPTION_DETAIL; RETURN concat_ws(' ', SQLSTATE, SQLERRM, d); END $$;
-- Send n requests, each from a device id never seen before, with the headers given. Returns how many were accepted.
CREATE FUNCTION public.t_flood(n int, headers text) RETURNS int LANGUAGE plpgsql AS $$
DECLARE i int; done int := 0;
BEGIN
  FOR i IN 1..n LOOP
    PERFORM set_config('request.headers', replace(headers, '#', (i % 250 + 1)::text), true);
    BEGIN
      PERFORM * FROM public.concierge_request(p_id => gen_random_uuid(), p_client_id => gen_random_uuid(),
        p_subject_kind => 'island_consult', p_subject => 'Island advice');
      done := done + 1;
    EXCEPTION WHEN SQLSTATE 'PT429' THEN NULL;
    END;
  END LOOP;
  RETURN done;
END $$;
GRANT EXECUTE ON FUNCTION public.t_assert(boolean, text), public.t_try(text), public.t_flood(int, text) TO anon, authenticated;

-- Before: the insert policy lets a visitor write the table, and a new device id per call is never limited.
BEGIN;
SET LOCAL ROLE anon;
SELECT t_assert(t_try($q$INSERT INTO public.concierge_inquiries (subject_kind, subject, status) VALUES ('x', 'x', 'closed')$q$) = 'ok',
  'before: a visitor inserts straight into the table');
SELECT t_assert(t_flood(130, '{"cf-connecting-ip":"203.0.113.9"}') = 130, 'before: 130 invented devices from one address all pass');
ROLLBACK;

\ir ../migrations/20261225073100_concierge_request_contact_and_limits.sql
-- A deploy that is run again changes nothing.
\ir ../migrations/20261225073100_concierge_request_contact_and_limits.sql

SET ROLE anon;
SELECT set_config('request.headers', '{"cf-connecting-ip":"203.0.113.9","x-forwarded-for":"198.51.100.1, 203.0.113.9"}', false);
-- An installed build: six arguments, by name.
SELECT t_assert((SELECT r.status = 'requested' AND r.id = 'c0000000-0000-0000-0000-000000000001' AND r.created_at IS NOT NULL
    FROM public.concierge_request(p_id => 'c0000000-0000-0000-0000-000000000001', p_client_id => 'd0000000-0000-0000-0000-000000000001',
      p_subject_kind => 'island_event', p_subject => 'Gala', p_context => '{"party":"2"}', p_message => 'Gala
2 guests') r), 'the six old arguments still make a request');
-- A build that asks how to answer.
SELECT t_assert((SELECT r.status = 'requested' FROM public.concierge_request(p_id => 'c0000000-0000-0000-0000-000000000002',
      p_client_id => 'd0000000-0000-0000-0000-000000000001', p_subject_kind => 'island_consult', p_subject => 'Island advice',
      p_context => '{}', p_message => 'Dinner for four', p_contact => '  guest@example.invalid ') r), 'a request can carry a contact');
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request('c0000000-0000-0000-0000-000000000003', 'd0000000-0000-0000-0000-000000000001',
  'villa', 'Villa', '{}', NULL, '   ')$q$) = 'ok', 'a blank contact is no contact');
-- Retries.
SELECT t_assert((SELECT count(*) = 1 FROM public.concierge_request('c0000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000001',
  'island_consult', 'Island advice', '{}', 'Changed', 'other@example.invalid')), 'a retry returns its receipt');
SELECT t_assert((SELECT count(*) = 0 FROM public.concierge_request('c0000000-0000-0000-0000-000000000002', 'd0000000-0000-0000-0000-000000000009',
  'island_consult', 'Island advice')), 'another device gets no receipt for it');
-- Refusals.
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request(gen_random_uuid(), gen_random_uuid(), 'x', '  ')$q$) LIKE '22023 %',
  'an empty subject is refused');
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request(gen_random_uuid(), gen_random_uuid(), 'x', 'x',
  jsonb_build_object('a', repeat('x', 9000)))$q$) LIKE '22023 %', 'a context over 8 KB is refused');
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request(gen_random_uuid(), gen_random_uuid(), 'x', 'x', '[1]')$q$) LIKE '22023 %',
  'a context that is not an object is refused');
-- The table itself.
SELECT t_assert(t_try($q$INSERT INTO public.concierge_inquiries (subject_kind, subject, status) VALUES ('x', 'x', 'closed')$q$) LIKE '42501 %'
  AND t_try($q$INSERT INTO public.concierge_messages (inquiry_id, sender, body) VALUES ('c0000000-0000-0000-0000-000000000001', 'concierge', 'x')$q$) LIKE '42501 %'
  AND t_try($q$INSERT INTO public.concierge_quotes (guest_name) VALUES ('x')$q$) LIKE '42501 %', 'a visitor cannot insert into the tables');
SELECT t_assert(t_try($q$UPDATE public.concierge_inquiries SET status = 'closed'$q$) LIKE '42501 %'
  AND t_try($q$DELETE FROM public.concierge_inquiries$q$) LIKE '42501 %', 'a visitor cannot change or delete a request');
SELECT t_assert((SELECT count(*) = 0 FROM public.concierge_inquiries) AND (SELECT count(*) = 0 FROM public.rate_limits),
  'a visitor reads neither requests nor limits');
SELECT t_assert(t_try($q$SELECT public.rate_limit_increment('x', now(), now())$q$) LIKE '42501 %', 'a visitor cannot run the limiter');
RESET ROLE;
SET ROLE authenticated;
SELECT t_assert(t_try($q$INSERT INTO public.concierge_inquiries (subject_kind, subject, status) VALUES ('x', 'x', 'closed')$q$) LIKE '42501 %',
  'nor can a signed-in user insert');
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request(gen_random_uuid(), gen_random_uuid(), 'villa', 'Villa')$q$) = 'ok',
  'a signed-in user makes a request the same way');
RESET ROLE;
SET ROLE service_role;
SELECT t_assert(t_try($q$INSERT INTO public.concierge_messages (inquiry_id, sender, body) VALUES ('c0000000-0000-0000-0000-000000000001', 'concierge', 'Yes')$q$) = 'ok'
  AND t_try($q$UPDATE public.concierge_inquiries SET status = 'connected' WHERE id = 'c0000000-0000-0000-0000-000000000001'$q$) = 'ok',
  'the house still answers with the service key');
RESET ROLE;

SELECT t_assert((SELECT contact IS NULL AND message = E'Gala\n2 guests' AND context = '{"party":"2"}'
    AND attribution->>'address_header' = 'cf-connecting-ip' FROM public.concierge_inquiries WHERE id = 'c0000000-0000-0000-0000-000000000001'),
  'without a contact the message is stored as sent');
SELECT t_assert((SELECT contact = 'guest@example.invalid' AND message = E'Reply to: guest@example.invalid\nDinner for four'
    FROM public.concierge_inquiries WHERE id = 'c0000000-0000-0000-0000-000000000002'),
  'the contact is stored trimmed, leads the message, and a retry does not rewrite it');
SELECT t_assert((SELECT contact IS NULL AND message = 'Request: Villa' FROM public.concierge_inquiries
    WHERE id = 'c0000000-0000-0000-0000-000000000003'), 'no message and no contact reads as before');
SELECT t_assert((SELECT count(*) = 1 AND bool_and(house_reply = 'Yes') FROM public.concierge_request_status(
    'd0000000-0000-0000-0000-000000000001', '{c0000000-0000-0000-0000-000000000001}')), 'a guest still reads the answer');
SELECT t_assert((SELECT count(*) = 0 FROM public.rate_limits WHERE key LIKE '%203.0.113%'), 'no address is stored');
SELECT t_assert((SELECT count(*) = 1 FROM pg_proc WHERE proname = 'concierge_request'), 'one signature');

-- Limits. Each block starts from no counters and rolls back.
BEGIN;
DELETE FROM public.rate_limits;
SELECT t_assert((SELECT count(*) = 30 FROM (SELECT t_try(format($q$SELECT * FROM public.concierge_request(gen_random_uuid(),
    'd0000000-0000-0000-0000-0000000000aa', 'x', 'request %s')$q$, g)) AS r FROM generate_series(1, 33) g) s WHERE r = 'ok'),
  'a device makes 30 requests an hour');
ROLLBACK;
BEGIN;
DELETE FROM public.rate_limits;
SELECT t_assert(t_flood(130, '{"cf-connecting-ip":"203.0.113.9"}') = 120, 'one address, a new device each time: 120 pass');
SELECT t_assert(t_flood(5, '{"cf-connecting-ip":"203.0.113.9","x-forwarded-for":"198.51.100.#"}') = 0, 'a typed x-forwarded-for does not reset it');
SELECT t_assert(t_flood(5, '{"cf-connecting-ip":"203.0.113.10"}') = 5, 'the next address is unaffected');
ROLLBACK;
BEGIN;
DELETE FROM public.rate_limits;
SELECT t_assert(t_flood(130, '{"cf-connecting-ip":"2001:db8:1:2::#"}') = 120, 'one IPv6 /64 is one caller');
SELECT t_assert(t_flood(5, '{"cf-connecting-ip":"2001:db8:1:3::#"}') = 5, 'the next /64 is another');
ROLLBACK;
BEGIN;
DELETE FROM public.rate_limits;
SELECT t_assert(t_flood(610, '{"x-forwarded-for":"not an address"}') = 600, 'with no usable address the 600 in all still holds');
SELECT t_assert((SELECT bool_and(attribution->>'address_header' = 'none') FROM public.concierge_inquiries WHERE subject = 'Island advice'
    AND contact IS NULL), 'and the rows say no address was seen');
SELECT set_config('request.headers', '{"cf-connecting-ip":"203.0.113.77"}', true);
SELECT t_assert(t_try($q$SELECT * FROM public.concierge_request(gen_random_uuid(), gen_random_uuid(), 'x', 'x')$q$) LIKE 'PT429 %limit: all',
  'the refusal is a 429 that names its limit');
ROLLBACK;
BEGIN;
UPDATE public.rate_limits SET count = 1000, window_start = window_start - interval '1 hour', expires_at = now() - interval '1 second';
SELECT t_assert(t_flood(1, '{"cf-connecting-ip":"203.0.113.9"}') = 1, 'the next hour lets the same address in again');
SELECT t_assert((SELECT count(*) = 2 AND max(count) = 1 FROM public.rate_limits), 'and the expired counters are gone');
ROLLBACK;
