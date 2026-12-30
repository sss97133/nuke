-- device_notices: a guest's phone is told when the house answers, and a Nuke user's phone when something lands in the Inbox.
--
-- Read on production 2026-12-30: a guest asks in the St Barth app with one request and no contact details, and learns the answer only by
-- opening the app again; the house learns of a request from an e-mail or by opening Nuke. Neither app can receive a notice.
--
-- Rows
--   device_notice_phones  one per phone whose owner said yes: the app, the account (Nuke) or the guest's own id (St Barth), and Apple's
--                         push token once the phone has one. Nobody reads it: row security on, no policy, no grant.
--   device_notices        one per event and phone. Its id names the notice in both layers: it is the collapse id of the push and the
--                         identifier of the notice the phone posts itself. outcome says which layer took it, so it is shown once.
-- Edges
--   concierge_messages (from the house), concierge_inquiries.status   -> the guest's phones
--   user_notifications (new, or unread again with other words)        -> that account's phones
--   device_notices                                                    -> edge function device-notices, which sends through Apple
-- Doors, signed out or in: device_notice_register, device_notice_withdraw, device_notice_fetch.
-- For the sender alone: device_notice_claim, device_notice_answer, device_notice_ran. Job: device-notices, every five minutes.
--
-- Two layers. With Apple's key the sender pushes. Without it, and for what Apple would not take, the phone collects its own notices in
-- iOS background refresh. The rules, each with a test in supabase/sql/test_device_notices.sql:
--   * a notice that cannot be queued or sent never costs the message, the status or the notification behind it;
--   * what Apple accepted is never handed to the phone, and what the phone took never goes to Apple;
--   * nothing older than 24 hours leaves either way, so a key switched on later replays no old news;
--   * a lock screen shows who and about what, never what was written.
--
-- Touches concierge_messages, concierge_inquiries and user_notifications: triggers on all three, a foreign key to the last two, no row.
-- Undo: SELECT cron.unschedule('device-notices'); drop triggers device_notice_* on those three tables, both tables, then the functions.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE public.device_notice_phones (
  id uuid PRIMARY KEY,
  app text NOT NULL CHECK (app IN ('ag.nuke.capture', 'ag.nuke.lofficiel')),
  user_id uuid REFERENCES auth.users (id) ON DELETE CASCADE,
  client_id uuid,
  apple_token text CHECK (apple_token ~ '^([0-9a-f]{2}){8,200}$'),
  apple_environment text CHECK (apple_environment IN ('production', 'sandbox')),
  token_at timestamptz,
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now(),
  gone_at timestamptz,
  gone_reason text,
  CONSTRAINT device_notice_phones_owner_check CHECK (CASE app WHEN 'ag.nuke.capture' THEN user_id IS NOT NULL AND client_id IS NULL
                                                              ELSE client_id IS NOT NULL AND user_id IS NULL END),
  CONSTRAINT device_notice_phones_token_check CHECK (num_nonnulls(apple_token, apple_environment, token_at) IN (0, 3)),
  CONSTRAINT device_notice_phones_gone_check CHECK (num_nonnulls(gone_at, gone_reason) = 0
                                                 OR (num_nonnulls(gone_at, gone_reason) = 2 AND apple_token IS NOT NULL)),
  CONSTRAINT device_notice_phones_token_key UNIQUE (app, apple_environment, apple_token)
);
CREATE INDEX device_notice_phones_user_idx ON public.device_notice_phones (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX device_notice_phones_client_idx ON public.device_notice_phones (client_id) WHERE client_id IS NOT NULL;
ALTER TABLE public.device_notice_phones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.device_notice_phones FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE public.device_notice_phones IS
  'One row per phone whose owner asked to be told. Written by device_notice_register, removed by device_notice_withdraw; a push token leaves only through device_notice_claim. A phone without a token collects its own notices.';
COMMENT ON COLUMN public.device_notice_phones.id IS 'Made by the phone and known to nobody else: whoever presents it is that phone.';
COMMENT ON COLUMN public.device_notice_phones.app IS 'The app''s bundle id, which is also the topic Apple is given.';
COMMENT ON COLUMN public.device_notice_phones.user_id IS 'Nuke: the account signed in on the phone.';
COMMENT ON COLUMN public.device_notice_phones.client_id IS 'St Barth: the guest, as in concierge_inquiries.client_id. A guest has no account.';
COMMENT ON COLUMN public.device_notice_phones.apple_token IS 'Apple''s push token in hex. Its length is Apple''s to change. NULL until the phone has one.';
COMMENT ON COLUMN public.device_notice_phones.apple_environment IS 'production for TestFlight and App Store builds, sandbox for a build run from Xcode.';
COMMENT ON COLUMN public.device_notice_phones.token_at IS 'When the phone last presented this token.';
COMMENT ON COLUMN public.device_notice_phones.gone_at IS 'When Apple said this token is gone. Cleared when the phone presents a token again.';

CREATE TABLE public.device_notices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone_id uuid NOT NULL REFERENCES public.device_notice_phones (id) ON DELETE CASCADE,
  inquiry_id uuid REFERENCES public.concierge_inquiries (id) ON DELETE CASCADE,
  notification_id uuid REFERENCES public.user_notifications (id) ON DELETE CASCADE,
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  body text NOT NULL CHECK (length(body) <= 200),
  created_at timestamptz NOT NULL DEFAULT now(),
  not_before timestamptz NOT NULL DEFAULT now(),
  tries integer NOT NULL DEFAULT 0 CHECK (tries >= 0),
  claimed_at timestamptz,
  answered_at timestamptz,
  answer text,
  outcome text CHECK (outcome IN ('sent', 'fetched', 'refused', 'replaced')),
  outcome_at timestamptz,
  CONSTRAINT device_notices_subject_check CHECK (num_nonnulls(inquiry_id, notification_id) = 1),
  CONSTRAINT device_notices_outcome_dated_check CHECK (num_nonnulls(outcome, outcome_at) IN (0, 2))
);
CREATE INDEX device_notices_phone_idx ON public.device_notices (phone_id, created_at);
CREATE INDEX device_notices_waiting_idx ON public.device_notices (created_at) WHERE outcome IS NULL;
CREATE INDEX device_notices_inquiry_idx ON public.device_notices (inquiry_id) WHERE inquiry_id IS NOT NULL;
CREATE INDEX device_notices_notification_idx ON public.device_notices (notification_id) WHERE notification_id IS NOT NULL;
ALTER TABLE public.device_notices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.device_notices FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE public.device_notices IS
  'The queue of notices for phones: one row per event and phone, written by triggers. It points at the request or the notification it is about and copies only what a lock screen may show. Kept 30 days.';
COMMENT ON COLUMN public.device_notices.id IS 'The notice''s one name: the collapse id of the push and the identifier of the notice the phone posts itself.';
COMMENT ON COLUMN public.device_notices.not_before IS 'The end of the account''s quiet hours when it was queued inside them.';
COMMENT ON COLUMN public.device_notices.claimed_at IS 'When the sender last took it. For two minutes, or until answered_at, it is on its way to Apple and the phone does not get it.';
COMMENT ON COLUMN public.device_notices.answer IS 'What Apple last said about it: the status and Apple''s own reason.';
COMMENT ON COLUMN public.device_notices.outcome IS
  'NULL while it waits. sent: Apple accepted it. fetched: the phone took it to show it. refused: Apple will never take it, and the phone still may. replaced: a newer notice about the same thing took its place before either did.';

-- At most p_network calls an hour from one network and p_all in all, for one door. The network is read as concierge_request reads it.
CREATE FUNCTION public.device_notice_limit(p_door text, p_network integer, p_all integer) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE
  v_headers jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_hour timestamptz := date_trunc('hour', now(), 'UTC');
  v_key text := 'device-notice:' || p_door || ':';
  v_window text := ':' || extract(epoch FROM date_trunc('hour', now(), 'UTC'))::bigint;
  v_address text;
  v_over text;
BEGIN
  SELECT btrim(split_part(v_headers ->> h.name, ',', 1)) INTO v_address
    FROM unnest(ARRAY['cf-connecting-ip', 'x-forwarded-for', 'x-real-ip']) WITH ORDINALITY AS h(name, n)
   WHERE pg_input_is_valid(btrim(split_part(v_headers ->> h.name, ',', 1)), 'inet')
   ORDER BY h.n LIMIT 1;
  -- An IPv6 subscriber holds a whole /64, so the /64 is the caller.
  v_address := CASE WHEN family(v_address::inet) = 6 THEN network(set_masklen(v_address::inet, 64))::text ELSE host(v_address::inet) END;
  IF v_address IS NOT NULL AND public.rate_limit_increment(
       v_key || left(encode(sha256(convert_to(v_address, 'UTF8')), 'hex'), 32) || v_window, v_hour, v_hour + interval '1 hour') > p_network THEN
    v_over := 'network';
  ELSIF public.rate_limit_increment(v_key || 'all' || v_window, v_hour, v_hour + interval '1 hour') > p_all THEN
    v_over := 'all';
  END IF;
  IF v_over IS NOT NULL THEN
    RAISE SQLSTATE 'PT429' USING MESSAGE = 'Too many calls in the last hour. Try again later.', DETAIL = 'limit: ' || v_over;
  END IF;
END $$;
COMMENT ON FUNCTION public.device_notice_limit(text, integer, integer) IS
  'Hourly limit for one device notice door, per network (hashed, never kept in clear) and in all. Over it: HTTP 429.';

-- The phone says yes, or says it again at each start: Apple hands out a token at every launch and it can change.
CREATE FUNCTION public.device_notice_register(
  p_phone uuid, p_app text, p_client_id uuid DEFAULT NULL, p_token text DEFAULT NULL, p_environment text DEFAULT NULL
) RETURNS TABLE (phone uuid, pushes boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE
  -- Looked up, not trusted: a session can outlive its account.
  v_user uuid := CASE p_app WHEN 'ag.nuke.capture' THEN (SELECT u.id FROM auth.users u WHERE u.id = auth.uid()) END;
  v_client uuid := CASE p_app WHEN 'ag.nuke.lofficiel' THEN p_client_id END;
  v_token text := lower(nullif(btrim(p_token), ''));
BEGIN
  IF p_phone IS NULL OR p_app IS NULL OR p_app NOT IN ('ag.nuke.capture', 'ag.nuke.lofficiel') THEN
    RAISE EXCEPTION 'A phone id and a known app are required' USING ERRCODE = '22023';
  ELSIF p_app = 'ag.nuke.capture' AND v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in to be told on this phone' USING ERRCODE = '42501';
  ELSIF p_app = 'ag.nuke.lofficiel' AND v_client IS NULL THEN
    RAISE EXCEPTION 'The guest''s own id is required' USING ERRCODE = '22023';
  ELSIF num_nonnulls(v_token, p_environment) = 1 OR v_token !~ '^([0-9a-f]{2}){8,200}$' OR p_environment NOT IN ('production', 'sandbox') THEN
    RAISE EXCEPTION 'A push token is hex and comes with its Apple environment' USING ERRCODE = '22023';
  END IF;
  PERFORM public.device_notice_limit('register', 120, 600);

  -- A phone that changed hands starts again: what was waiting on it was for somebody else.
  DELETE FROM public.device_notice_phones d WHERE d.id = p_phone AND (d.app, d.user_id, d.client_id) IS DISTINCT FROM (p_app, v_user, v_client);
  -- Apple gives a token to one app on one phone, so it belongs to the phone that presents it.
  UPDATE public.device_notice_phones d SET apple_token = NULL, apple_environment = NULL, token_at = NULL, gone_at = NULL, gone_reason = NULL
   WHERE d.app = p_app AND d.apple_environment = p_environment AND d.apple_token = v_token AND d.id <> p_phone;
  -- No token in the call says nothing about the one on file.
  INSERT INTO public.device_notice_phones AS d (id, app, user_id, client_id, apple_token, apple_environment, token_at)
  VALUES (p_phone, p_app, v_user, v_client, v_token, p_environment, CASE WHEN v_token IS NOT NULL THEN now() END)
  ON CONFLICT (id) DO UPDATE SET last_seen = now(),
    apple_token = coalesce(EXCLUDED.apple_token, d.apple_token),
    apple_environment = coalesce(EXCLUDED.apple_environment, d.apple_environment),
    token_at = coalesce(EXCLUDED.token_at, d.token_at),
    gone_at = CASE WHEN EXCLUDED.apple_token IS NULL THEN d.gone_at END,
    gone_reason = CASE WHEN EXCLUDED.apple_token IS NULL THEN d.gone_reason END;
  -- Ten phones an account, three a guest: the ones longest unseen make room, never the one that is calling.
  DELETE FROM public.device_notice_phones d WHERE d.id IN (
    SELECT o.id FROM public.device_notice_phones o
     WHERE o.app = p_app AND (o.user_id = v_user OR o.client_id = v_client)
     ORDER BY o.id = p_phone DESC, o.last_seen DESC, o.id OFFSET CASE WHEN v_user IS NULL THEN 3 ELSE 10 END);
  RETURN QUERY SELECT d.id, d.apple_token IS NOT NULL AND d.gone_at IS NULL FROM public.device_notice_phones d WHERE d.id = p_phone;
END $$;
COMMENT ON FUNCTION public.device_notice_register(uuid, text, uuid, text, text) IS
  'A phone asks to be told. Nuke: the signed-in account; St Barth: the guest''s own id. The push token is optional and moves only to the phone that presents it. pushes says whether Apple can reach it. 120 calls an hour a network, 600 in all, then 429.';

CREATE FUNCTION public.device_notice_withdraw(p_phone uuid) RETURNS TABLE (withdrawn boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
BEGIN
  PERFORM public.device_notice_limit('withdraw', 120, 600);
  DELETE FROM public.device_notice_phones d WHERE d.id = p_phone;
  RETURN QUERY SELECT FOUND;
END $$;
COMMENT ON FUNCTION public.device_notice_withdraw(uuid) IS
  'A phone no longer wants notices: its row, its push token and its queue are removed. Works signed out, so signing out can call it.';

-- Layer B. The phone asks in iOS background refresh and posts what it gets under the same id. A row it took is handed out again until it
-- is a day old, because an answer can be lost on the way; the phone keeps the ids it has shown.
CREATE FUNCTION public.device_notice_fetch(p_phone uuid)
RETURNS TABLE (id uuid, request_id uuid, notification_id uuid, title text, body text, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
#variable_conflict use_column
BEGIN
  PERFORM public.device_notice_limit('fetch', 600, 6000);
  UPDATE public.device_notice_phones d SET last_seen = now() WHERE d.id = p_phone AND (d.user_id IS NULL OR d.user_id = auth.uid());
  IF NOT FOUND THEN RAISE SQLSTATE 'PT404' USING MESSAGE = 'This phone is not registered for notices.'; END IF;
  RETURN QUERY
  WITH ready AS (
    SELECT n.id FROM public.device_notices n
     WHERE n.phone_id = p_phone AND n.created_at > now() - interval '24 hours' AND n.not_before <= now()
       AND (n.outcome IS NULL OR n.outcome IN ('fetched', 'refused'))
       AND (n.outcome IS NOT NULL OR n.claimed_at IS NULL OR n.answered_at IS NOT NULL OR n.claimed_at < now() - interval '2 minutes')
       AND NOT EXISTS (SELECT 1 FROM public.user_notifications u WHERE u.id = n.notification_id AND u.is_read)
     FOR UPDATE OF n
  ), taken AS (
    UPDATE public.device_notices n SET outcome = 'fetched', outcome_at = CASE n.outcome WHEN 'fetched' THEN n.outcome_at ELSE now() END
      FROM ready WHERE n.id = ready.id RETURNING n.*
  )
  SELECT t.id, t.inquiry_id, t.notification_id, t.title, t.body, t.created_at FROM taken t ORDER BY t.created_at, t.id;
END $$;
COMMENT ON FUNCTION public.device_notice_fetch(uuid) IS
  'What this phone has not been told by Apple in the last 24 hours. A Nuke phone is answered only while its own account is signed in. An unknown phone gets 404 and should register again. 600 calls an hour a network, 6000 in all, then 429.';

-- When an account may be told: now, at the end of its quiet hours, or never (NULL).
CREATE FUNCTION public.device_notice_from(p_user uuid, p_at timestamptz) RETURNS timestamptz
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE p public.notification_preferences%ROWTYPE; v_zone text; v_local timestamp;
BEGIN
  SELECT * INTO p FROM public.notification_preferences n WHERE n.user_id = p_user ORDER BY n.updated_at DESC NULLS LAST LIMIT 1;
  IF p.push_enabled IS FALSE THEN RETURN NULL; END IF;
  IF p.quiet_hours_enabled IS NOT TRUE OR num_nonnulls(p.quiet_hours_start, p.quiet_hours_end) < 2 OR p.quiet_hours_start = p.quiet_hours_end THEN
    RETURN p_at;
  END IF;
  v_zone := coalesce(p.quiet_hours_timezone, 'UTC');
  BEGIN
    v_local := p_at AT TIME ZONE v_zone;
  EXCEPTION WHEN invalid_parameter_value THEN
    v_zone := 'UTC';
    v_local := p_at AT TIME ZONE v_zone;
  END;
  IF (CASE WHEN p.quiet_hours_start < p.quiet_hours_end THEN v_local::time >= p.quiet_hours_start AND v_local::time < p.quiet_hours_end
           ELSE v_local::time >= p.quiet_hours_start OR v_local::time < p.quiet_hours_end END) THEN
    RETURN (v_local::date + p.quiet_hours_end + CASE WHEN v_local::time < p.quiet_hours_end THEN interval '0' ELSE interval '1 day' END) AT TIME ZONE v_zone;
  END IF;
  RETURN p_at;
END $$;
COMMENT ON FUNCTION public.device_notice_from(uuid, timestamptz) IS
  'When an account may be told on its phones, from notification_preferences: p_at, the end of its quiet hours, or NULL when push_enabled is off.';

CREATE FUNCTION public.device_notice_queue() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE v_inquiry uuid; v_notification uuid; v_client uuid; v_user uuid; v_title text; v_body text; v_from timestamptz := now();
BEGIN
  IF TG_TABLE_NAME = 'user_notifications' THEN
    -- Marking a line unread is the person's own act, on the screen in front of them.
    IF TG_OP = 'UPDATE' AND auth.uid() = NEW.user_id THEN RETURN NULL; END IF;
    v_from := public.device_notice_from(NEW.user_id, now());
    IF v_from IS NULL THEN RETURN NULL; END IF;
    v_notification := NEW.id;
    v_user := NEW.user_id;
    v_title := NEW.title;
    v_body := replace(coalesce(NEW.notification_type, NEW.type), '_', ' ');
    v_body := upper(left(v_body, 1)) || substr(v_body, 2);
  ELSE
    IF TG_TABLE_NAME = 'concierge_messages' THEN
      v_inquiry := NEW.inquiry_id;
      v_title := 'The house answered';
    ELSE
      v_inquiry := NEW.id;
      v_title := 'The house updated your request';
    END IF;
    SELECT i.client_id, i.subject INTO v_client, v_body FROM public.concierge_inquiries i WHERE i.id = v_inquiry;
  END IF;

  WITH fresh AS (
    INSERT INTO public.device_notices (phone_id, inquiry_id, notification_id, title, body, not_before)
    SELECT p.id, v_inquiry, v_notification, left(coalesce(nullif(btrim(v_title), ''), 'New in your Inbox'), 200), left(btrim(v_body), 200), v_from
      FROM public.device_notice_phones p
     WHERE (p.user_id = v_user OR p.client_id = v_client)
       -- An answer often moves the status too, in the same call or the next: that is one act, and the answer names it.
       AND NOT (TG_TABLE_NAME = 'concierge_inquiries' AND EXISTS (SELECT 1 FROM public.device_notices d
             WHERE d.phone_id = p.id AND d.inquiry_id = v_inquiry AND d.created_at > now() - interval '1 minute'))
       -- A job that writes hundreds of notifications does not ring a phone hundreds of times. They are all in the Inbox.
       AND (SELECT count(*) FROM public.device_notices d WHERE d.phone_id = p.id AND d.created_at > now() - interval '1 hour') < 30
    RETURNING phone_id
  )
  -- What neither layer has taken says the same and opens the same place, so the new one takes its place.
  UPDATE public.device_notices d SET outcome = 'replaced', outcome_at = now() FROM fresh
   WHERE d.phone_id = fresh.phone_id AND (d.inquiry_id = v_inquiry OR d.notification_id = v_notification) AND d.outcome IS NULL
     AND (d.claimed_at IS NULL OR d.answered_at IS NOT NULL OR d.claimed_at < now() - interval '2 minutes');
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'device_notice_queue on %: % %', TG_TABLE_NAME, SQLSTATE, SQLERRM;
  RETURN NULL;
END $$;
COMMENT ON FUNCTION public.device_notice_queue() IS
  'Queues one device_notices row per phone for an answer from the house, a changed request or an Inbox line. A failure is a warning: the row behind it always stands.';

-- Calls the sender. Nothing is posted without the service key: a call that is refused every time would only raise an alarm.
CREATE FUNCTION public.device_notice_call(p_check boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE v_key text := public.get_service_role_key_for_cron();
BEGIN
  IF v_key IS NULL THEN RETURN false; END IF;
  PERFORM net.http_post(url := public.get_service_url() || '/functions/v1/device-notices', body := jsonb_build_object('check', p_check),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_key), timeout_milliseconds := 45000);
  RETURN true;
END $$;
COMMENT ON FUNCTION public.device_notice_call(boolean) IS
  'Posts to the edge function device-notices with the service key. p_check also asks it to try the road to Apple. False when there is no service key.';

CREATE FUNCTION public.device_notice_call_on_queue() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM fresh n JOIN public.device_notice_phones p ON p.id = n.phone_id
              WHERE p.apple_token IS NOT NULL AND p.gone_at IS NULL AND n.not_before <= now())
     AND NOT EXISTS (SELECT 1 FROM public.job_assay_readings r WHERE r.jobname = 'device-notices' AND r.reading ->> 'key' IN ('none', 'off')) THEN
    PERFORM public.device_notice_call(false);
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'device_notice_call_on_queue: % %', SQLSTATE, SQLERRM;
  RETURN NULL;
END $$;
COMMENT ON FUNCTION public.device_notice_call_on_queue() IS
  'Calls the sender as soon as a phone Apple can reach has something waiting, unless the sender last said it has no key or is switched off.';

CREATE TRIGGER device_notice_answered AFTER INSERT ON public.concierge_messages
  FOR EACH ROW WHEN (NEW.sender NOT IN ('client', 'system')) EXECUTE FUNCTION public.device_notice_queue();
CREATE TRIGGER device_notice_status AFTER UPDATE OF status ON public.concierge_inquiries
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION public.device_notice_queue();
CREATE TRIGGER device_notice_inbox_new AFTER INSERT ON public.user_notifications
  FOR EACH ROW WHEN (NOT NEW.is_read) EXECUTE FUNCTION public.device_notice_queue();
CREATE TRIGGER device_notice_inbox_again AFTER UPDATE ON public.user_notifications
  FOR EACH ROW WHEN (NOT NEW.is_read AND (OLD.is_read OR OLD.title IS DISTINCT FROM NEW.title OR OLD.message IS DISTINCT FROM NEW.message))
  EXECUTE FUNCTION public.device_notice_queue();
CREATE TRIGGER device_notice_call_sender AFTER INSERT ON public.device_notices
  REFERENCING NEW TABLE AS fresh FOR EACH STATEMENT EXECUTE FUNCTION public.device_notice_call_on_queue();

-- May this notice go to Apple now? Tried again after 15, 30 and then every 60 minutes, as Apple asks of a busy or broken server.
CREATE FUNCTION public.device_notice_due(n public.device_notices, p public.device_notice_phones) RETURNS boolean
LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public'
AS $$
  SELECT n.outcome IS NULL AND n.created_at > now() - interval '24 hours' AND n.not_before <= now()
     AND p.apple_token IS NOT NULL AND p.gone_at IS NULL
     AND (n.tries = 0 OR n.claimed_at < now() - CASE n.tries WHEN 1 THEN interval '15 minutes' WHEN 2 THEN interval '30 minutes' ELSE interval '1 hour' END)
     AND NOT EXISTS (SELECT 1 FROM public.user_notifications u WHERE u.id = n.notification_id AND u.is_read)
$$;
COMMENT ON FUNCTION public.device_notice_due(public.device_notices, public.device_notice_phones) IS
  'True when a notice may go to Apple now: waiting, under 24 hours old, past quiet hours, not read yet, on a phone with a live token, and not tried too recently.';

CREATE FUNCTION public.device_notice_claim(p_limit integer DEFAULT 50)
RETURNS TABLE (id uuid, app text, token text, environment text, title text, body text, request_id uuid, notification_id uuid, expires_at timestamptz)
LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
  WITH due AS (
    SELECT n.id FROM public.device_notices n JOIN public.device_notice_phones p ON p.id = n.phone_id
     WHERE n.outcome IS NULL AND public.device_notice_due(n, p)
     ORDER BY n.created_at, n.id LIMIT least(greatest(coalesce(p_limit, 50), 1), 100) FOR UPDATE OF n SKIP LOCKED
  ), taken AS (
    UPDATE public.device_notices n SET tries = n.tries + 1, claimed_at = clock_timestamp(), answered_at = NULL
      FROM due WHERE n.id = due.id RETURNING n.*
  )
  SELECT t.id, p.app, p.apple_token, p.apple_environment, t.title, t.body, t.inquiry_id, t.notification_id, t.created_at + interval '24 hours'
    FROM taken t JOIN public.device_notice_phones p ON p.id = t.phone_id ORDER BY t.created_at, t.id
$$;
COMMENT ON FUNCTION public.device_notice_claim(integer) IS
  'The sender takes what is due, each row once however many senders run. The only way a push token leaves the database; service role only.';

-- Apple's reasons: https://developer.apple.com/documentation/usernotifications/handling-notification-responses-from-apns
CREATE FUNCTION public.device_notice_answer(p_id uuid, p_status integer, p_reason text DEFAULT NULL) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE
  n public.device_notices%ROWTYPE;
  p public.device_notice_phones%ROWTYPE;
  v_said text := left(concat_ws(' ', nullif(p_status, 0), nullif(btrim(p_reason), '')), 200);
  v_gone boolean := p_status = 410 OR (p_status = 400 AND p_reason IN ('BadDeviceToken', 'DeviceTokenNotForTopic'));
  v_outcome text;
BEGIN
  SELECT * INTO n FROM public.device_notices d WHERE d.id = p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'withdrawn'; END IF;
  SELECT * INTO p FROM public.device_notice_phones d WHERE d.id = n.phone_id;
  IF p_status = 200 THEN
    v_outcome := 'sent';
  ELSIF v_gone AND p.token_at < n.claimed_at THEN
    UPDATE public.device_notice_phones d SET gone_at = now(), gone_reason = v_said WHERE d.id = p.id AND d.gone_at IS NULL;
    v_outcome := 'refused';
  ELSIF v_gone THEN
    NULL;  -- The phone presented a token after this one was taken: the next try uses that.
  ELSIF p_status = 403 AND p_reason = 'BadEnvironmentKeyIdInToken' AND p.apple_environment = 'sandbox' THEN
    v_outcome := 'refused';  -- The key serves TestFlight and the App Store; a phone run from Xcode collects its own.
  ELSIF p_status IN (404, 405, 413) OR (p_status = 400 AND coalesce(p_reason, '') NOT IN ('IdleTimeout', 'BadTopic', 'TopicDisallowed')) THEN
    v_outcome := 'refused';  -- Badly made, by us: it will not be better next time. device_notice_reading fails the job for it.
  END IF;
  UPDATE public.device_notices d SET answered_at = clock_timestamp(), answer = v_said, outcome = coalesce(d.outcome, v_outcome),
    outcome_at = coalesce(d.outcome_at, CASE WHEN v_outcome IS NOT NULL THEN now() END) WHERE d.id = p_id;
  RETURN coalesce(v_outcome, 'later');
END $$;
COMMENT ON FUNCTION public.device_notice_answer(uuid, integer, text) IS
  'Writes down what Apple said about one notice (0 when Apple did not answer) and returns sent, refused, later or withdrawn. A token Apple calls gone is marked on its phone, unless the phone has presented one since.';

-- The job's own check, in v_job_health. p_report is what the sender said about itself; the sweep passes nothing and counts again.
CREATE FUNCTION public.device_notice_reading(p_report jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE r jsonb; v_now timestamptz := clock_timestamp(); v_key text; v_bad integer; v_late integer; v_says text; v_failed boolean := true;
BEGIN
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES ('device-notices', jsonb_build_object('since', v_now), v_now, 0, v_now, interval '5 minutes', interval '20 minutes')
  ON CONFLICT (jobname) DO NOTHING;
  SELECT a.reading || jsonb_strip_nulls(p_report) INTO r FROM public.job_assay_readings a WHERE a.jobname = 'device-notices' FOR UPDATE;
  v_key := r ->> 'key';
  SELECT count(*) FILTER (WHERE n.outcome = 'refused' AND n.answer !~ '^(410|400 BadDeviceToken|400 DeviceTokenNotForTopic|403 BadEnvironmentKeyIdInToken)'),
         count(*) FILTER (WHERE public.device_notice_due(n, p) AND p.apple_environment = 'production' AND n.not_before < v_now - interval '2 hours')
    INTO v_bad, v_late
    FROM public.device_notices n JOIN public.device_notice_phones p ON p.id = n.phone_id WHERE n.created_at > v_now - interval '24 hours';
  IF coalesce(r ->> 'sender_at', r ->> 'since')::timestamptz < v_now - interval '2 hours' THEN
    v_says := 'The sender has not answered for two hours.';
  ELSIF v_key = 'refused' THEN
    v_says := 'The key does not work: ' || coalesce(nullif(r ->> 'said', ''), 'no reason given');
  ELSIF v_key IS DISTINCT FROM 'off' AND coalesce(r ->> 'apple_at', r ->> 'since')::timestamptz < v_now - interval '6 hours' THEN
    v_says := 'Apple has not answered for six hours: ' || coalesce(nullif(r ->> 'said', ''), 'no reason given');
  ELSIF v_bad > 0 THEN
    v_says := 'Apple refused notices as badly made.';
  ELSIF v_key = 'accepted' AND v_late > 0 THEN
    v_says := 'Notices have waited for Apple for more than two hours.';
  ELSE
    v_failed := false;
    v_says := CASE v_key WHEN 'accepted' THEN 'Apple takes the notices.'
      WHEN 'none' THEN 'No Apple key is set: each phone collects its own notices.'
      WHEN 'off' THEN 'OUTBOUND_MODE is off: nothing is sent, and each phone collects its own notices.'
      ELSE 'Waiting for the sender''s first answer.' END;
  END IF;
  SELECT r || jsonb_build_object('status', CASE WHEN v_failed THEN 'failed' ELSE 'passed' END, 'says', v_says, 'badly_made', v_bad, 'late', v_late,
           'phones', (SELECT jsonb_build_object('all', count(*), 'with_token', count(*) FILTER (WHERE d.apple_token IS NOT NULL AND d.gone_at IS NULL))
                        FROM public.device_notice_phones d),
           'last_day', jsonb_build_object('queued', count(*), 'sent', count(*) FILTER (WHERE n.outcome = 'sent'),
             'fetched', count(*) FILTER (WHERE n.outcome = 'fetched'), 'refused', count(*) FILTER (WHERE n.outcome = 'refused'),
             'replaced', count(*) FILTER (WHERE n.outcome = 'replaced'), 'waiting', count(*) FILTER (WHERE n.outcome IS NULL)))
    INTO r FROM public.device_notices n WHERE n.created_at > v_now - interval '24 hours';
  UPDATE public.job_assay_readings a SET reading = r, assayed_at = v_now, attempted_at = v_now, attempt_error = NULL,
      elapsed_ms = (extract(epoch FROM clock_timestamp() - v_now) * 1000)::integer, refresh_every = interval '5 minutes', fresh_for = interval '20 minutes'
   WHERE a.jobname = 'device-notices';
  RETURN r;
END $$;
COMMENT ON FUNCTION public.device_notice_reading(jsonb) IS
  'The output check of job device-notices, kept in job_assay_readings. No key is not a failure and is said in words. It fails when the sender or Apple goes silent, the key is refused, a notice was badly made, or notices wait two hours with a working key.';

CREATE FUNCTION public.device_notice_ran(p_key text DEFAULT NULL, p_apple_answered boolean DEFAULT false, p_said text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
BEGIN
  IF p_key NOT IN ('none', 'off', 'accepted', 'refused') THEN RAISE EXCEPTION 'unknown key state %', p_key USING ERRCODE = '22023'; END IF;
  RETURN public.device_notice_reading(jsonb_build_object('sender_at', clock_timestamp(), 'key', p_key, 'said', coalesce(left(p_said, 200), ''),
    'apple_at', CASE WHEN p_apple_answered THEN clock_timestamp() END));
END $$;
COMMENT ON FUNCTION public.device_notice_ran(text, boolean, text) IS
  'The sender reports at the end of each run: none (no key set), off (OUTBOUND_MODE), accepted or refused by Apple, or NULL when it could not tell; whether Apple answered at all; and Apple''s words.';

CREATE FUNCTION public.device_notice_sweep() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $$
DECLARE r jsonb := (SELECT a.reading FROM public.job_assay_readings a WHERE a.jobname = 'device-notices'); v_check boolean;
BEGIN
  DELETE FROM public.device_notices n WHERE n.created_at < now() - interval '30 days';
  DELETE FROM public.device_notice_phones p WHERE p.last_seen < now() - CASE WHEN p.gone_at IS NULL THEN interval '180 days' ELSE interval '30 days' END;
  DELETE FROM public.rate_limits l WHERE l.key LIKE 'device-notice:%' AND l.expires_at < now();
  -- The sender is asked once an hour whatever happens, so a sender that died does not look like a quiet day.
  v_check := coalesce((r ->> 'sender_at')::timestamptz < now() - interval '50 minutes', true);
  IF v_check OR (coalesce(r ->> 'key', '') NOT IN ('none', 'off') AND EXISTS (SELECT 1 FROM public.device_notices n
       JOIN public.device_notice_phones p ON p.id = n.phone_id WHERE n.outcome IS NULL AND public.device_notice_due(n, p))) THEN
    PERFORM public.device_notice_call(v_check);
  END IF;
  RETURN public.device_notice_reading();
END $$;
COMMENT ON FUNCTION public.device_notice_sweep() IS
  'Job device-notices: calls the sender for what is due and once an hour regardless, removes notices older than 30 days and phones unseen for 180 days (30 once Apple called them gone), and writes the job''s own check.';

REVOKE ALL ON FUNCTION public.device_notice_limit(text, integer, integer), public.device_notice_register(uuid, text, uuid, text, text),
  public.device_notice_withdraw(uuid), public.device_notice_fetch(uuid), public.device_notice_from(uuid, timestamptz), public.device_notice_queue(),
  public.device_notice_call(boolean), public.device_notice_call_on_queue(), public.device_notice_due(public.device_notices, public.device_notice_phones),
  public.device_notice_claim(integer), public.device_notice_answer(uuid, integer, text), public.device_notice_reading(jsonb),
  public.device_notice_ran(text, boolean, text), public.device_notice_sweep() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.device_notice_register(uuid, text, uuid, text, text), public.device_notice_withdraw(uuid),
  public.device_notice_fetch(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.device_notice_claim(integer), public.device_notice_answer(uuid, integer, text),
  public.device_notice_ran(text, boolean, text) TO service_role;

-- my_contact_requests() tells its caller how an answer travels. Its body stays as it is live; only that sentence was made untrue here.
DO $$
DECLARE v_old text := 'in_app only; no e-mail, SMS or push'; v_def text := pg_get_functiondef('public.my_contact_requests()'::regprocedure);
BEGIN
  IF strpos(v_def, v_old) > 0 THEN EXECUTE replace(v_def, v_old, 'in_app, and a notice on each phone that asked for one; no e-mail or SMS'); END IF;
END $$;

SELECT cron.schedule('device-notices', '3-59/5 * * * *', 'SELECT public.device_notice_sweep();');
SELECT public.job_registry_register('device-notices', 'ops',
  'Sends waiting device notices through Apple, notices when the sender or Apple goes silent, and clears old rows.',
  5000, 18, 0.34, interval '6 hours', 0.010,
  'Twelve runs an hour over two new tables that hold a few rows; at most one web call queued a run. The nearest jobs that do the same, '
  'lot-inbox-sync and bat-rep-lot-watch, averaged 359 and 283 ms over 288 runs each (cron.job_run_details, the day to 2026-12-30 08:50Z).',
  'migration 20261230121500_device_notices', false, 3, 'supabase/migrations/20261230121500_device_notices.sql');

NOTIFY pgrst, 'reload schema';
COMMIT;
