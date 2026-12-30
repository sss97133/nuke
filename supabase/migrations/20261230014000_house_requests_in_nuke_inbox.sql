-- A guest's request from the St Barth app or site lands in the Nuke inbox of the people who answer for that house, and
-- their answer goes back to the guest.
--
-- Before (read live 2026-12-30 01:30 UTC): only the site's server key could read or answer concierge_inquiries, and that
-- key has been refused since the keys changed in October. The site therefore reported the house as closed, both apps kept
-- every request on the phone, and no guest's request has reached the table since 27 July (the two December rows are probes).
--
-- One inbox, not a second one: my_contact_requests(), contact_thread_read(), respond_contact_request() and
-- post_contact_message() also carry guest requests, in the shape the installed Nuke app already draws. Who answers for a
-- house is contact_recipient_users(NULL, NULL, house_id), the rule every other organization uses.
--
-- Tables touched: concierge_inquiries (new column house_id, an index, a trigger; the two probe rows close),
-- concierge_messages (a trigger), organization_verified_claimants (one row, through its writer).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- The one place this house is named. A second house is a second organization and a value passed for house_id.
CREATE FUNCTION public.concierge_house() RETURNS uuid
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO ''
AS $$ SELECT 'eeff72cc-f871-414d-923b-13bb053267e4'::uuid $$;
COMMENT ON FUNCTION public.concierge_house() IS 'The organization guests write to: L''Officiel St Barth. Default of concierge_inquiries.house_id.';

ALTER TABLE public.concierge_inquiries
  ADD COLUMN house_id uuid NOT NULL DEFAULT public.concierge_house() REFERENCES public.organizations(id) ON DELETE RESTRICT;
COMMENT ON COLUMN public.concierge_inquiries.house_id IS
  'The house the guest asked. org_id is the place or shop the request is about.';
CREATE INDEX concierge_inquiries_house_updated ON public.concierge_inquiries (house_id, updated_at DESC);

UPDATE public.concierge_inquiries SET status = 'closed', notes = 'probe of the request door, not a guest'
 WHERE id IN ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000001') AND subject = 'x' AND status = 'requested';

-- Open means that somebody can read a request and answer it.
CREATE FUNCTION public.concierge_house_open(p_house uuid DEFAULT public.concierge_house()) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$ SELECT cardinality(public.contact_recipient_users(NULL, NULL, p_house)) > 0 $$;
COMMENT ON FUNCTION public.concierge_house_open(uuid) IS
  'True when at least one account can read and answer requests for this house in Nuke. Read by the St Barth site and app before they send.';

-- A guest request in the shape of contact_request_item(). The guest stays anonymous: the counterpart is the house's own door.
CREATE FUNCTION public.concierge_request_item(i public.concierge_inquiries) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public'
AS $$
  SELECT jsonb_build_object('request_id', i.id, 'direction', 'incoming',
    'counterpart', public.platform_organization_label(i.house_id) || jsonb_build_object('label', 'Guest'),
    'recipient_kind', 'organization',
    'context', jsonb_build_object('kind', 'guest_request', 'id', i.id, 'label', i.subject, 'subject_kind', i.subject_kind),
    'message', i.message,
    'status', CASE WHEN i.status = 'requested' THEN 'pending' WHEN i.status IN ('closed', 'closed_no_stock') THEN 'declined' ELSE 'accepted' END,
    'house_status', i.status, 'created_at', i.created_at,
    'responded_at', (SELECT min(m.created_at) FROM public.concierge_messages m WHERE m.inquiry_id = i.id AND m.sender = 'concierge'),
    'withdrawn_at', NULL,
    'thread', (SELECT jsonb_build_object('messages', count(*), 'last_message_at', max(m.created_at))
                 FROM public.concierge_messages m WHERE m.inquiry_id = i.id AND m.sender <> 'system'),
    'actions', to_jsonb(array_remove(ARRAY[
      CASE WHEN i.status = 'requested' THEN 'respond_contact_request' END,
      CASE WHEN i.status NOT IN ('closed', 'closed_no_stock', 'delivered') THEN 'post_contact_message' END], NULL)))
$$;

-- The request behind an id, only for someone who answers for its house.
CREATE FUNCTION public.concierge_request_for_house(p_id uuid, p_user uuid) RETURNS SETOF public.concierge_inquiries
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public'
AS $$
  SELECT i.* FROM public.concierge_inquiries i
   WHERE i.id = p_id AND p_user = ANY (public.contact_recipient_users(NULL, NULL, i.house_id))
$$;

CREATE OR REPLACE FUNCTION public.my_contact_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE uid uuid := auth.uid(); incoming jsonb; outgoing jsonb; sent_today integer;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  SELECT COALESCE(jsonb_agg(x.item ORDER BY x.created_at DESC, x.id), '[]'::jsonb) INTO incoming FROM (
    SELECT r.id, r.created_at, public.contact_request_item(r, uid) AS item
      FROM public.contact_requests r
     WHERE r.requester_user_id <> uid AND uid = ANY (public.contact_recipient_users(r.recipient_user_id, r.recipient_actor_id, r.recipient_organization_id))
    UNION ALL
    -- A guest request leaves the inbox 7 days after it closes, or after 60 days of silence. It stays in the table.
    SELECT g.id, g.created_at, public.concierge_request_item(g)
      FROM (SELECT i.* FROM public.concierge_inquiries i
             WHERE i.updated_at > now() - CASE WHEN i.status IN ('closed', 'closed_no_stock') THEN interval '7 days' ELSE interval '60 days' END
               AND uid = ANY (public.contact_recipient_users(NULL, NULL, i.house_id))
             ORDER BY i.updated_at DESC LIMIT 200) g) x;
  SELECT COALESCE(jsonb_agg(public.contact_request_item(r, uid) ORDER BY r.created_at DESC, r.id), '[]'::jsonb) INTO outgoing
    FROM public.contact_requests r WHERE r.requester_user_id = uid;
  SELECT count(*) INTO sent_today FROM public.contact_requests WHERE requester_user_id = uid AND created_at > clock_timestamp() - interval '1 day';
  RETURN jsonb_build_object('viewer', public.job_reader_viewer('self', '{}', public.viewer_identity_bridge(uid), false),
    'as_of', statement_timestamp(), 'incoming', incoming, 'outgoing', outgoing,
    'limits', jsonb_build_object('requests_per_day', 10, 'requests_sent_last_day', sent_today, 'messages_per_thread_per_day', 200),
    'delivery', 'in_app only; no e-mail, SMS or push', 'contact_fields', 'never exposed');
END $function$;

CREATE OR REPLACE FUNCTION public.contact_thread_read(p_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE uid uuid := auth.uid(); r public.contact_requests%ROWTYPE; g public.concierge_inquiries%ROWTYPE; msgs jsonb;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO r FROM public.contact_requests WHERE id = p_request_id;
  IF NOT FOUND THEN
    SELECT * INTO g FROM public.concierge_request_for_house(p_request_id, uid);
    IF NOT FOUND THEN RAISE EXCEPTION 'Contact request unavailable'; END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('message_id', m.id,
        'author', CASE WHEN m.sender = 'client' THEN jsonb_build_object('kind', 'guest', 'label', 'Guest')
                       WHEN m.metadata ->> 'author_user_id' = uid::text THEN jsonb_build_object('kind', 'you')
                       ELSE public.platform_organization_label(g.house_id) END,
        'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at, m.id), '[]'::jsonb)
      INTO msgs FROM public.concierge_messages m WHERE m.inquiry_id = g.id AND m.sender <> 'system';
    RETURN jsonb_build_object('viewer', public.job_reader_viewer('self', '{}', public.viewer_identity_bridge(uid), false),
      'as_of', statement_timestamp(), 'request', public.concierge_request_item(g), 'messages', msgs,
      'can_post', g.status NOT IN ('closed', 'closed_no_stock', 'delivered'),
      'visibility', 'the guest and the people who answer for this house');
  END IF;
  IF NOT (uid = r.requester_user_id
      OR uid = ANY (public.contact_recipient_users(r.recipient_user_id, r.recipient_actor_id, r.recipient_organization_id))) THEN
    RAISE EXCEPTION 'Contact request unavailable';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object('message_id', m.id,
      'author', CASE WHEN m.author_user_id = uid THEN jsonb_build_object('kind', 'you') ELSE public.platform_person_label(m.author_user_id) END,
      'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at, m.id), '[]'::jsonb)
    INTO msgs FROM public.contact_messages m WHERE m.request_id = r.id;
  RETURN jsonb_build_object('viewer', public.job_reader_viewer('self', '{}', public.viewer_identity_bridge(uid), false),
    'as_of', statement_timestamp(), 'request', public.contact_request_item(r, uid), 'messages', msgs,
    'can_post', r.status = 'accepted', 'visibility', 'the two parties only (and the recipient organization''s owners and members)');
END $function$;

CREATE OR REPLACE FUNCTION public.respond_contact_request(p_id uuid, p_accept boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE uid uuid := auth.uid(); r public.contact_requests%ROWTYPE; g public.concierge_inquiries%ROWTYPE;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  IF p_accept IS NULL THEN RAISE EXCEPTION 'Accept or decline required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM public.contact_requests WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    SELECT * INTO g FROM public.concierge_request_for_house(p_id, uid);
    IF NOT FOUND THEN RAISE EXCEPTION 'Contact request unavailable'; END IF;
    -- The guest reads these as 'Being arranged' and 'Closed'.
    UPDATE public.concierge_inquiries SET status = CASE WHEN p_accept THEN 'connecting' ELSE 'closed' END, updated_at = clock_timestamp()
     WHERE id = p_id AND status = 'requested';
    IF NOT FOUND THEN RAISE EXCEPTION 'Contact request is %', g.status; END IF;
    PERFORM public.concierge_house_notice_read(p_id);
    RETURN jsonb_build_object('request_id', p_id, 'status', CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END);
  END IF;
  IF NOT (uid = ANY (public.contact_recipient_users(r.recipient_user_id, r.recipient_actor_id, r.recipient_organization_id))) THEN
    RAISE EXCEPTION 'Contact request unavailable';
  END IF;
  IF r.status <> 'pending' THEN RAISE EXCEPTION 'Contact request is %', r.status; END IF;
  UPDATE public.contact_requests SET status = CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END,
    responded_at = clock_timestamp(), responded_by_user_id = uid WHERE id = p_id;
  RETURN jsonb_build_object('request_id', p_id, 'status', CASE WHEN p_accept THEN 'accepted' ELSE 'declined' END);
END $function$;

CREATE OR REPLACE FUNCTION public.post_contact_message(p_request_id uuid, p_body text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE uid uuid := auth.uid(); r public.contact_requests%ROWTYPE; g public.concierge_inquiries%ROWTYPE; recent integer; new_id uuid;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO r FROM public.contact_requests WHERE id = p_request_id;
  IF NOT FOUND THEN
    SELECT * INTO g FROM public.concierge_request_for_house(p_request_id, uid);
    IF NOT FOUND THEN RAISE EXCEPTION 'Contact request unavailable'; END IF;
    IF g.status IN ('closed', 'closed_no_stock', 'delivered') THEN RAISE EXCEPTION 'This request is closed'; END IF;
  ELSIF NOT (uid = r.requester_user_id
      OR uid = ANY (public.contact_recipient_users(r.recipient_user_id, r.recipient_actor_id, r.recipient_organization_id))) THEN
    RAISE EXCEPTION 'Contact request unavailable';
  ELSIF r.status <> 'accepted' THEN
    RAISE EXCEPTION 'Messages open after the request is accepted';
  END IF;
  IF length(btrim(COALESCE(p_body, ''))) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Message must be 1 to 2000 characters' USING ERRCODE = '22023';
  END IF;
  IF g.id IS NOT NULL THEN
    SELECT count(*) INTO recent FROM public.concierge_messages
     WHERE inquiry_id = g.id AND sender = 'concierge' AND created_at > clock_timestamp() - interval '1 day';
  ELSE
    SELECT count(*) INTO recent FROM public.contact_messages WHERE request_id = p_request_id AND created_at > clock_timestamp() - interval '1 day';
  END IF;
  IF recent >= 200 THEN RAISE EXCEPTION 'Thread message limit reached (200 per day)' USING ERRCODE = '54000'; END IF;
  IF g.id IS NOT NULL THEN
    INSERT INTO public.concierge_messages (inquiry_id, sender, body, metadata, created_at)
    VALUES (g.id, 'concierge', btrim(p_body), jsonb_build_object('surface', 'nuke_inbox', 'author_user_id', uid), clock_timestamp())
    RETURNING id INTO new_id;
    -- An answer to a new request puts the house in touch; it never moves a booking that is already further along.
    UPDATE public.concierge_inquiries SET updated_at = clock_timestamp(),
      status = CASE WHEN status = 'requested' THEN 'connected' ELSE status END WHERE id = g.id;
    PERFORM public.concierge_house_notice_read(g.id);
  ELSE
    INSERT INTO public.contact_messages(request_id, author_user_id, body) VALUES (p_request_id, uid, btrim(p_body)) RETURNING id INTO new_id;
  END IF;
  RETURN jsonb_build_object('message_id', new_id, 'request_id', p_request_id, 'delivery', 'in_app');
END $function$;

-- The guest's side, by the phone's own id: what was said, and one more message. No server key.
CREATE FUNCTION public.concierge_request_thread(p_client_id uuid, p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
  SELECT jsonb_build_object('id', i.id, 'status', i.status, 'updated_at', i.updated_at, 'messages', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', m.id, 'sender', CASE m.sender WHEN 'client' THEN 'client' ELSE 'concierge' END,
                                          'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at, m.id)
        FROM (SELECT * FROM public.concierge_messages c WHERE c.inquiry_id = i.id AND c.sender <> 'system'
               ORDER BY c.created_at DESC LIMIT 100) m), '[]'::jsonb))
    FROM public.concierge_inquiries i WHERE i.id = p_id AND i.client_id = p_client_id AND p_client_id IS NOT NULL
$$;

CREATE FUNCTION public.concierge_request_message(p_client_id uuid, p_id uuid, p_message_id uuid, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE g public.concierge_inquiries%ROWTYPE; v_body text := btrim(COALESCE(p_body, ''));
BEGIN
  SELECT * INTO g FROM public.concierge_inquiries i WHERE i.id = p_id AND i.client_id = p_client_id FOR UPDATE;
  IF NOT FOUND THEN RAISE SQLSTATE 'PT404' USING MESSAGE = 'Conversation not found.'; END IF;
  IF p_message_id IS NULL OR length(v_body) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Message must be 1 to 2000 characters' USING ERRCODE = '22023';
  END IF;
  -- The phone keeps the message id until a receipt arrives, so a retry finds the message it already sent.
  IF EXISTS (SELECT 1 FROM public.concierge_messages m WHERE m.id = p_message_id) THEN
    IF NOT EXISTS (SELECT 1 FROM public.concierge_messages m WHERE m.id = p_message_id AND m.inquiry_id = g.id AND m.sender = 'client' AND m.body = v_body) THEN
      RAISE SQLSTATE 'PT409' USING MESSAGE = 'This message was already used for something else.';
    END IF;
    RETURN jsonb_build_object('id', p_message_id, 'request', g.id);
  END IF;
  IF g.status IN ('closed', 'closed_no_stock', 'delivered') THEN RAISE SQLSTATE 'PT409' USING MESSAGE = 'This conversation is closed.'; END IF;
  IF (SELECT count(*) FROM public.concierge_messages m WHERE m.inquiry_id = g.id AND m.sender = 'client'
        AND m.created_at > clock_timestamp() - interval '1 day') >= 50 THEN
    RAISE SQLSTATE 'PT429' USING MESSAGE = 'Too many messages today. Try again tomorrow.';
  END IF;
  INSERT INTO public.concierge_messages (id, inquiry_id, sender, body, metadata, created_at)
  VALUES (p_message_id, g.id, 'client', v_body, jsonb_build_object('surface', 'guest'), clock_timestamp());
  UPDATE public.concierge_inquiries SET updated_at = clock_timestamp() WHERE id = g.id;
  RETURN jsonb_build_object('id', p_message_id, 'request', g.id);
END $$;

-- One notice per request and person: unread again when the guest writes, read once somebody answers. The row the inbox
-- reads is the request itself, so a notice that fails is reported and never costs the guest their request.
CREATE FUNCTION public.concierge_house_notice() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE g public.concierge_inquiries%ROWTYPE; v_title text; v_text text;
BEGIN
  IF TG_TABLE_NAME = 'concierge_messages' THEN
    SELECT * INTO g FROM public.concierge_inquiries WHERE id = NEW.inquiry_id;
    v_text := NEW.body;
  ELSE
    g := NEW;
    v_text := g.message;
  END IF;
  v_title := (public.platform_organization_label(g.house_id) ->> 'name') || ': ' || g.subject;
  UPDATE public.user_notifications n SET title = left(v_title, 200), message = left(COALESCE(v_text, ''), 600), is_read = false, read_at = NULL
   WHERE n.type = 'contact_request' AND n.metadata ->> 'contact_request_id' = g.id::text;
  IF NOT FOUND THEN
    INSERT INTO public.user_notifications (user_id, type, notification_type, title, message, metadata, organization_id)
    SELECT u, 'contact_request', 'guest_request', left(v_title, 200), left(COALESCE(v_text, ''), 600),
           jsonb_build_object('contact_request_id', g.id), g.house_id
      FROM unnest(public.contact_recipient_users(NULL, NULL, g.house_id)) u;
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'concierge_house_notice: % %', SQLSTATE, SQLERRM;
  RETURN NULL;
END $$;
CREATE TRIGGER concierge_inquiries_house_notice AFTER INSERT ON public.concierge_inquiries
  FOR EACH ROW EXECUTE FUNCTION public.concierge_house_notice();
CREATE TRIGGER concierge_messages_house_notice AFTER INSERT ON public.concierge_messages
  FOR EACH ROW WHEN (NEW.sender = 'client') EXECUTE FUNCTION public.concierge_house_notice();

CREATE FUNCTION public.concierge_house_notice_read(p_id uuid) RETURNS void
LANGUAGE sql SET search_path TO 'pg_catalog', 'public'
AS $$
  UPDATE public.user_notifications n SET is_read = true, read_at = COALESCE(n.read_at, clock_timestamp())
   WHERE n.type = 'contact_request' AND n.metadata ->> 'contact_request_id' = p_id::text AND NOT n.is_read
$$;

REVOKE ALL ON FUNCTION public.concierge_house(), public.concierge_house_open(uuid), public.concierge_request_item(public.concierge_inquiries),
  public.concierge_request_for_house(uuid, uuid), public.concierge_request_thread(uuid, uuid),
  public.concierge_request_message(uuid, uuid, uuid, text), public.concierge_house_notice(), public.concierge_house_notice_read(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.concierge_house_open(uuid), public.concierge_house(), public.concierge_request_thread(uuid, uuid),
  public.concierge_request_message(uuid, uuid, uuid, text) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.concierge_request_item(public.concierge_inquiries), public.concierge_request_for_house(uuid, uuid)
  TO service_role;

-- Who answers for the house: the owner of Nuke, who publishes the title. The claim table is private (service role only).
DO $$
DECLARE v_user uuid;
BEGIN
  SELECT oc.user_id INTO STRICT v_user FROM public.organization_contributors oc
   WHERE oc.organization_id = 'f32ea08c-c2c5-4ca9-896d-cb99ce6c7bfb' AND oc.role = 'owner' AND oc.status = 'active';
  PERFORM public.organization_claim_grant(public.concierge_house(), v_user, 'document',
    jsonb_build_object('document', 'publishing licence for the title', 'stated_by_the_account_holder_on', '2026-12-24',
                       'recorded_by', '20261230014000_house_requests_in_nuke_inbox'));
  IF NOT public.concierge_house_open() THEN RAISE EXCEPTION 'nobody can answer for the house'; END IF;
END $$;
COMMIT;
