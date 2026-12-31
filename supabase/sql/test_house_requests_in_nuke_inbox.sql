-- Disposable PG17 only. Proves 20261230014000_house_requests_in_nuke_inbox.sql on the real inbox chain (contact broker,
-- organization claims, verified claimants): a guest's request reaches the people who answer for the house and nobody else;
-- an answer in the Nuke inbox reaches the guest by the phone's id alone; the house reads open only while somebody can
-- answer; a retry writes nothing twice; the older contact requests behave as before; and a notice that fails never costs
-- a guest the request.
\set ON_ERROR_STOP on
\ir test_verified_claimant_offers.sql
RESET ROLE;
SELECT set_config('request.jwt.claims', '', false);
SELECT as_user(NULL);

-- The guest tables, their request functions and the limiter, as live on 2026-12-30.
CREATE TABLE public.concierge_inquiries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz DEFAULT now(), subject_kind text NOT NULL,
  subject text NOT NULL, context jsonb DEFAULT '{}', message text, contact text, intent_level text DEFAULT 'inquiry',
  status text DEFAULT 'requested', notes text, client_id uuid, updated_at timestamptz NOT NULL DEFAULT now(), attribution jsonb,
  org_id uuid, user_id uuid,
  CONSTRAINT concierge_inquiries_status_chk CHECK (status IN ('requested', 'connecting', 'connected', 'claimed',
    'confirming', 'order_confirmed', 'delivery_in_process', 'delivered', 'closed_no_stock', 'closed')));
CREATE TABLE public.concierge_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), inquiry_id uuid NOT NULL REFERENCES public.concierge_inquiries ON DELETE CASCADE,
  sender text NOT NULL CHECK (sender IN ('client', 'agent', 'concierge', 'system')), body text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.concierge_quotes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), guest_name text);
CREATE TABLE IF NOT EXISTS public.user_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, type text NOT NULL, title text NOT NULL, message text NOT NULL,
  metadata jsonb DEFAULT '{}', is_read boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now(),
  organization_id uuid, notification_type text, from_user_id uuid, action_url text, read_at timestamptz);
ALTER TABLE public.concierge_inquiries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_quotes ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.concierge_inquiries, public.concierge_messages TO anon, authenticated;
\ir ../migrations/20260226250000_rate_limits_table.sql
\ir ../migrations/20261210190500_concierge_request_rpcs.sql
\ir ../migrations/20261225073100_concierge_request_account_and_limits.sql
RESET lock_timeout; RESET statement_timeout;

-- The house, Nuke and its owner; the two probe rows and one old conversation the migration finds.
INSERT INTO auth.users(id) VALUES ('ad000000-0000-0000-0000-0000000000a1'), ('ad000000-0000-0000-0000-0000000000a2') ON CONFLICT DO NOTHING;
INSERT INTO public.organizations(id, business_name) VALUES
  ('eeff72cc-f871-414d-923b-13bb053267e4', 'Fixture House'), ('f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb', 'Nuke');
INSERT INTO public.organization_contributors(organization_id, user_id, role, status)
  VALUES ('f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb', 'ad000000-0000-0000-0000-0000000000a1', 'owner', 'active');
INSERT INTO public.concierge_inquiries(id, subject_kind, subject, status, client_id, created_at, updated_at) VALUES
  ('00000000-0000-0000-0000-000000000000', 'x', 'x', 'requested', NULL, '2026-12-10', '2026-12-10'),
  ('00000000-0000-0000-0000-000000000001', 'x', 'x', 'requested', NULL, '2026-12-10', '2026-12-10'),
  ('ad100000-0000-0000-0000-000000000009', 'island_consult', 'An old request', 'connected', NULL, now() - interval '150 days', now() - interval '150 days');

\ir ../migrations/20261230014000_house_requests_in_nuke_inbox.sql
RESET lock_timeout; RESET statement_timeout;

CREATE FUNCTION public.hr_as(p uuid) RETURNS void LANGUAGE sql AS
$$ SELECT set_config('request.jwt.claims', CASE WHEN p IS NULL THEN '' ELSE jsonb_build_object('sub', p, 'role', 'authenticated')::text END, false),
          set_config('test.auth_uid', COALESCE(p::text, ''), false) $$;
-- 'ok', or the SQLSTATE of the refusal.
CREATE FUNCTION public.hr_try(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE q; RETURN 'ok'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
GRANT EXECUTE ON FUNCTION public.hr_as(uuid), public.hr_try(text) TO anon, authenticated;

-- 1. What the migration left: every request has a house, the probes are closed, one private claim, no public membership.
SELECT t_assert((SELECT bool_and(house_id = 'eeff72cc-f871-414d-923b-13bb053267e4') FROM concierge_inquiries)
  AND (SELECT count(*) FROM concierge_inquiries WHERE subject = 'x' AND status = 'closed') = 2, 'requests name their house; the probes are closed');
SELECT t_assert((SELECT count(*) FROM organization_verified_claimants WHERE organization_id = 'eeff72cc-f871-414d-923b-13bb053267e4'
    AND user_id = 'ad000000-0000-0000-0000-0000000000a1' AND revoked_at IS NULL) = 1
  AND NOT EXISTS (SELECT 1 FROM organization_contributors WHERE organization_id = 'eeff72cc-f871-414d-923b-13bb053267e4'),
  'the answering account is a private claim, not a public member of the house');

-- 2. A signed-out guest sees an open house and asks twice for the same thing.
SET ROLE anon;
SELECT t_assert(concierge_house_open(), 'a signed-out guest reads that the house is open');
SELECT * FROM concierge_request('ad200000-0000-0000-0000-000000000001', 'ad300000-0000-0000-0000-000000000001', 'island_event', 'A table on 31 December',
  '{"guide_version":"1"}', 'Two people, by the water.');
SELECT * FROM concierge_request('ad200000-0000-0000-0000-000000000001', 'ad300000-0000-0000-0000-000000000001', 'island_event', 'A table on 31 December',
  '{"guide_version":"1"}', 'Two people, by the water.');
SELECT t_assert(hr_try($q$SELECT my_contact_requests()$q$) = '42501' AND hr_try($q$SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001')$q$) = '42501'
  AND hr_try($q$SELECT post_contact_message('ad200000-0000-0000-0000-000000000001','x')$q$) = '42501'
  AND hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-000000000001',true)$q$) = '42501'
  AND hr_try($q$SELECT * FROM concierge_request_for_house('ad200000-0000-0000-0000-000000000001','ad000000-0000-0000-0000-0000000000a1')$q$) = '42501'
  AND hr_try($q$SELECT concierge_house_notice_read('ad200000-0000-0000-0000-000000000001')$q$) = '42501',
  'a signed-out caller cannot open the inbox or its helpers');
SELECT t_assert((SELECT count(*) FROM concierge_inquiries) = 0, 'a signed-out caller reads no request from the table');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM concierge_inquiries WHERE id = 'ad200000-0000-0000-0000-000000000001') = 1
  AND (SELECT count(*) = 1 AND bool_and(user_id = 'ad000000-0000-0000-0000-0000000000a1' AND NOT is_read AND notification_type = 'guest_request'
         AND title = 'Fixture House: A table on 31 December' AND message = 'Two people, by the water.')
       FROM user_notifications WHERE metadata ->> 'contact_request_id' = 'ad200000-0000-0000-0000-000000000001'),
  'a retried request is one row and one notice, to the person who answers');

-- 2b. A collection arrives like any other request: forty pieces fit, the house is told of it, and it opens as one row per piece.
BEGIN;
\set request_piece `sed -n '/^CREATE VIEW public.v_concierge_request_piece/,/^ WHERE i.subject_kind/p' supabase/migrations/20261231221500_concierge_pieces_across_shops.sql`
:request_piece
SET ROLE anon;
SELECT * FROM concierge_request('ad200000-0000-0000-0000-0000000000c0', 'ad300000-0000-0000-0000-0000000000c0', 'collection', '40 pieces · About €34,210',
  jsonb_build_object('unit', 'collection', 'count', '40', 'pieces', (SELECT jsonb_agg(jsonb_build_object('id', md5(n::text)::uuid, 'price', '57500.0', 'currency', 'EUR', 'read', '2026-12-31'))
    FROM generate_series(1, 40) n)::text), E'40 pieces · About €34,210\n1. A ring, €57,500');
RESET ROLE;
SELECT t_assert((SELECT count(*) = 40 AND count(product_id) = 40 AND sum(price_shown) = 2300000 AND min(status) = 'requested' FROM v_concierge_request_piece
  WHERE inquiry_id = 'ad200000-0000-0000-0000-0000000000c0'), 'a collection of forty opens as its pieces');
SELECT t_assert((SELECT house_id = (SELECT house_id FROM concierge_inquiries WHERE id = 'ad200000-0000-0000-0000-000000000001')
  FROM concierge_inquiries WHERE id = 'ad200000-0000-0000-0000-0000000000c0'), 'and belongs to the house');
SELECT t_assert((SELECT count(*) >= 1 AND bool_and(message LIKE '40 pieces · About €34,210%') FROM user_notifications
  WHERE type = 'contact_request' AND metadata ->> 'contact_request_id' = 'ad200000-0000-0000-0000-0000000000c0'), 'and the house''s inbox is told, count and cost first');
ROLLBACK;

-- 3. It is in that person's Nuke inbox, in the shape the app already draws, with no contact fields.
SET ROLE authenticated;
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert((SELECT jsonb_array_length(j -> 'incoming') = 1 AND j -> 'incoming' -> 0 @> '{"request_id":"ad200000-0000-0000-0000-000000000001",
    "direction":"incoming","recipient_kind":"organization","counterpart":{"kind":"organization","name":"Fixture House","label":"Guest"},
    "context":{"kind":"guest_request","label":"A table on 31 December"},"message":"Two people, by the water.","status":"pending",
    "thread":{"messages":0},"actions":["respond_contact_request","post_contact_message"]}'
    AND j::text !~ 'ad300000' AND j -> 'outgoing' = '[]' FROM (SELECT my_contact_requests() j) x),
  'the request is in the inbox as pending; the old conversation and the probes are not; the phone id is not shown');
SELECT t_assert((SELECT j @> '{"can_post":true,"messages":[],"request":{"status":"pending"}}' FROM (SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001') j) x),
  'a new request can be answered without accepting it first');

-- 4. Nobody else: a signed-in stranger sees and does nothing.
SELECT hr_as('ad000000-0000-0000-0000-0000000000a2');
SELECT t_assert((SELECT j -> 'incoming' = '[]' FROM (SELECT my_contact_requests() j) x)
  AND hr_try($q$SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001')$q$) = 'P0001'
  AND hr_try($q$SELECT post_contact_message('ad200000-0000-0000-0000-000000000001','x')$q$) = 'P0001'
  AND hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-000000000001',true)$q$) = 'P0001'
  AND hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-0000000000ff',true)$q$) = 'P0001',
  'a stranger cannot see, read, answer or accept it');

-- 5. The answer reaches the guest by the phone's id, through the reader the installed app already polls and the thread.
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert(hr_try($q$SELECT post_contact_message('ad200000-0000-0000-0000-000000000001','   ')$q$) = '22023', 'an empty answer is refused');
SELECT post_contact_message('ad200000-0000-0000-0000-000000000001', 'Yes. 21:00, by the water.');
SELECT t_assert((SELECT j @> '{"can_post":true,"request":{"status":"accepted","house_status":"connected","thread":{"messages":1}},
    "messages":[{"author":{"kind":"you"},"body":"Yes. 21:00, by the water."}]}' FROM (SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001') j) x),
  'the answer opens the conversation');
RESET ROLE;
SELECT hr_as(NULL);
SELECT t_assert((SELECT bool_and(is_read) FROM user_notifications WHERE metadata ->> 'contact_request_id' = 'ad200000-0000-0000-0000-000000000001'),
  'answering reads the notice');
SET ROLE anon;
SELECT t_assert((SELECT status = 'connected' AND house_reply = 'Yes. 21:00, by the water.' FROM concierge_request_status(
    'ad300000-0000-0000-0000-000000000001', ARRAY['ad200000-0000-0000-0000-000000000001']::uuid[])), 'the guest''s phone reads the answer');
SELECT t_assert((SELECT j @> '{"status":"connected","messages":[{"sender":"concierge","body":"Yes. 21:00, by the water."}]}' AND j::text !~ 'ad000000'
    FROM (SELECT concierge_request_thread('ad300000-0000-0000-0000-000000000001', 'ad200000-0000-0000-0000-000000000001') j) x),
  'the guest''s thread shows the house, not the person');
SELECT t_assert(concierge_request_thread('ad300000-0000-0000-0000-000000000002', 'ad200000-0000-0000-0000-000000000001') IS NULL
  AND concierge_request_thread(NULL, '00000000-0000-0000-0000-000000000001') IS NULL
  AND hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000002','ad200000-0000-0000-0000-000000000001',gen_random_uuid(),'x')$q$) = 'PT404'
  AND hr_try($q$SELECT concierge_request_message(NULL,'00000000-0000-0000-0000-000000000001',gen_random_uuid(),'x')$q$) = 'PT404',
  'another phone, or no phone id, reads and writes nothing');

-- 6. The guest writes back; a lost receipt is retried without a second message; the notice is unread again.
SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001', 'ad200000-0000-0000-0000-000000000001', 'ad400000-0000-0000-0000-000000000001', ' Perfect, we take it. ');
SELECT t_assert(concierge_request_message('ad300000-0000-0000-0000-000000000001', 'ad200000-0000-0000-0000-000000000001', 'ad400000-0000-0000-0000-000000000001', 'Perfect, we take it.')
    = '{"id":"ad400000-0000-0000-0000-000000000001","request":"ad200000-0000-0000-0000-000000000001"}', 'a retry returns the same receipt');
SELECT t_assert(hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001','ad200000-0000-0000-0000-000000000001','ad400000-0000-0000-0000-000000000001','Other words')$q$) = 'PT409'
  AND hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001','ad200000-0000-0000-0000-000000000001',gen_random_uuid(),'  ')$q$) = '22023'
  AND hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001','ad200000-0000-0000-0000-000000000001',NULL,'x')$q$) = '22023'
  AND hr_try(format($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001','ad200000-0000-0000-0000-000000000001',gen_random_uuid(),%L)$q$, repeat('x', 2001))) = '22023',
  'a reused id with other words, an empty message, no id and an overlong message are refused');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM concierge_messages WHERE inquiry_id = 'ad200000-0000-0000-0000-000000000001' AND sender = 'client') = 1
  AND (SELECT count(*) = 1 AND bool_and(NOT is_read AND read_at IS NULL AND message = 'Perfect, we take it.') FROM user_notifications
        WHERE metadata ->> 'contact_request_id' = 'ad200000-0000-0000-0000-000000000001'), 'one message, and the same notice is unread again');
SET ROLE authenticated;
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert((SELECT j -> 'messages' -> 1 @> '{"author":{"kind":"guest","label":"Guest"},"body":"Perfect, we take it."}' FROM (SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001') j) x),
  'the reply is in the inbox thread, from the guest');

-- 7. An answer never moves a booking that is further along; a closed one takes no more words from either side.
RESET ROLE;
UPDATE concierge_inquiries SET status = 'order_confirmed' WHERE id = 'ad200000-0000-0000-0000-000000000001';
SET ROLE authenticated;
SELECT post_contact_message('ad200000-0000-0000-0000-000000000001', 'Confirmed for 21:00.');
SELECT t_assert(hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-000000000001',false)$q$) = 'P0001', 'a confirmed booking cannot be declined from the list');
RESET ROLE;
SELECT t_assert((SELECT status FROM concierge_inquiries WHERE id = 'ad200000-0000-0000-0000-000000000001') = 'order_confirmed', 'the booking stays confirmed');
UPDATE concierge_inquiries SET status = 'delivered' WHERE id = 'ad200000-0000-0000-0000-000000000001';
SET ROLE authenticated;
SELECT t_assert((SELECT NOT (j ->> 'can_post')::boolean FROM (SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001') j) x)
  AND hr_try($q$SELECT post_contact_message('ad200000-0000-0000-0000-000000000001','late')$q$) = 'P0001', 'the house cannot write in a finished request');
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000001','ad200000-0000-0000-0000-000000000001',gen_random_uuid(),'late')$q$) = 'PT409',
  'the guest cannot write in a finished request');
RESET ROLE;

-- 8. Accept and decline from the list; each once.
SET ROLE anon;
SELECT hr_as(NULL);
SELECT * FROM concierge_request('ad200000-0000-0000-0000-000000000002', 'ad300000-0000-0000-0000-000000000003', 'island_consult', 'A villa');
SELECT * FROM concierge_request('ad200000-0000-0000-0000-000000000003', 'ad300000-0000-0000-0000-000000000003', 'island_consult', 'A boat');
RESET ROLE;
SET ROLE authenticated;
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert(respond_contact_request('ad200000-0000-0000-0000-000000000002', true) ->> 'status' = 'accepted'
  AND respond_contact_request('ad200000-0000-0000-0000-000000000003', false) ->> 'status' = 'declined'
  AND hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-000000000003',true)$q$) = 'P0001'
  AND hr_try($q$SELECT respond_contact_request('ad200000-0000-0000-0000-000000000002',NULL)$q$) = '22023', 'accepted and declined, once each');
SELECT t_assert((SELECT j -> 'incoming' @> '[{"request_id":"ad200000-0000-0000-0000-000000000002","status":"accepted","actions":["post_contact_message"]},
    {"request_id":"ad200000-0000-0000-0000-000000000003","status":"declined","actions":[]}]' FROM (SELECT my_contact_requests() j) x), 'the list carries both answers');
RESET ROLE;
SET ROLE anon;
SELECT t_assert((SELECT array_agg(s.status ORDER BY s.id) FROM concierge_request_status('ad300000-0000-0000-0000-000000000003',
    ARRAY['ad200000-0000-0000-0000-000000000002','ad200000-0000-0000-0000-000000000003']::uuid[]) s) = ARRAY['connecting', 'closed'],
  'the guest''s phone reads being arranged and closed');
RESET ROLE;

-- 9. Limits: fifty messages a day from one guest in one request, two hundred from the house.
INSERT INTO concierge_messages(inquiry_id, sender, body) SELECT 'ad200000-0000-0000-0000-000000000002', 'client', 'm' || n FROM generate_series(1, 50) n;
INSERT INTO concierge_messages(inquiry_id, sender, body) SELECT 'ad200000-0000-0000-0000-000000000002', 'concierge', 'h' || n FROM generate_series(1, 200) n;
SET ROLE anon;
SELECT t_assert(hr_try($q$SELECT concierge_request_message('ad300000-0000-0000-0000-000000000003','ad200000-0000-0000-0000-000000000002',gen_random_uuid(),'51')$q$) = 'PT429', 'the guest''s fifty-first message waits');
SELECT t_assert((SELECT jsonb_array_length(j -> 'messages') = 100 FROM (SELECT concierge_request_thread('ad300000-0000-0000-0000-000000000003', 'ad200000-0000-0000-0000-000000000002') j) x),
  'the guest reads the newest hundred');
RESET ROLE;
SET ROLE authenticated;
SELECT t_assert(hr_try($q$SELECT post_contact_message('ad200000-0000-0000-0000-000000000002','201')$q$) = '54000', 'the house''s limit is the one every thread has');
RESET ROLE;

-- 10. A notice that cannot be written never costs the guest the request.
ALTER TABLE public.user_notifications RENAME TO user_notifications_away;
SET ROLE anon;
SELECT hr_as(NULL);
SELECT * FROM concierge_request('ad200000-0000-0000-0000-000000000004', 'ad300000-0000-0000-0000-000000000004', 'island_consult', 'Without a notice');
RESET ROLE;
ALTER TABLE public.user_notifications_away RENAME TO user_notifications;
SELECT t_assert(EXISTS (SELECT 1 FROM concierge_inquiries WHERE id = 'ad200000-0000-0000-0000-000000000004'), 'the request is kept when its notice fails');

-- 11. When nobody answers for the house any more, it reads closed and its inbox empties.
UPDATE organization_verified_claimants SET revoked_at = now() WHERE organization_id = 'eeff72cc-f871-414d-923b-13bb053267e4';
SET ROLE anon;
SELECT t_assert(NOT concierge_house_open(), 'a house without anybody to answer reads closed');
RESET ROLE;
SET ROLE authenticated;
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert((SELECT j -> 'incoming' = '[]' FROM (SELECT my_contact_requests() j) x)
  AND hr_try($q$SELECT contact_thread_read('ad200000-0000-0000-0000-000000000001')$q$) = 'P0001', 'the former account reads nothing');
RESET ROLE;
SELECT hr_as(NULL);

-- 12. The older contact requests are untouched: same grants, and a thread between two people still opens only once accepted.
SELECT t_assert((SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE'))
  FROM unnest(ARRAY['my_contact_requests()', 'contact_thread_read(uuid)', 'respond_contact_request(uuid,boolean)', 'post_contact_message(uuid,text)']) f),
  'the four inbox functions keep their grants');
INSERT INTO public.contact_requests(id, requester_user_id, recipient_user_id, context_kind, context_id, message)
  VALUES ('ad500000-0000-0000-0000-000000000001', 'ad000000-0000-0000-0000-0000000000a2', 'ad000000-0000-0000-0000-0000000000a1', 'profile', gen_random_uuid(), 'Between two people');
SET ROLE authenticated;
SELECT hr_as('ad000000-0000-0000-0000-0000000000a1');
SELECT t_assert(hr_try($q$SELECT post_contact_message('ad500000-0000-0000-0000-000000000001','early')$q$) = 'P0001'
  AND respond_contact_request('ad500000-0000-0000-0000-000000000001', true) ->> 'status' = 'accepted', 'a request between two people takes no message before acceptance');
SELECT post_contact_message('ad500000-0000-0000-0000-000000000001', 'Now it is open.');
SELECT t_assert((SELECT j @> '{"can_post":true,"messages":[{"author":{"kind":"you"},"body":"Now it is open."}]}' FROM (SELECT contact_thread_read('ad500000-0000-0000-0000-000000000001') j) x),
  'and opens on it, as before');
SELECT hr_as('ad000000-0000-0000-0000-0000000000a2');
SELECT t_assert((SELECT j -> 'outgoing' -> 0 @> '{"status":"accepted"}' FROM (SELECT my_contact_requests() j) x), 'and its sender still sees it');
RESET ROLE;
SELECT hr_as(NULL);
