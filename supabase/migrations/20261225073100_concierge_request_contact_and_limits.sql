-- concierge_request: carry a contact, cap floods per network and overall, and make it the only public way in.
--
-- Read on production 2026-12-24:
--   * concierge_inquiries holds 10 rows and contact is null on all ten. The guest forms never ask for one, so the house
--     hears of a request (concierge-notify emails it within five minutes) and has nobody to answer.
--   * The hourly limit counts rows per p_client_id, an id the caller makes up: a new id per call is never limited.
--   * Policy inquiries_insert_anon (INSERT to anon, WITH CHECK true) lets anyone write the table without the function.
--     The gateway log shows no accepted direct insert (12-22 17:00 to 12-23 17:00 and the 24 h to 12-24 23:07 AST), and
--     neither client repo has one: the app and the site both call this function.
--
-- After: p_contact lands in concierge_inquiries.contact and, because the notifier's email shows the first 120 characters
-- of the message, at the front of the message. Limits per hour: 30 a device (unchanged), 120 a network, 600 in all.
-- A refusal answers 429. Installed builds send the six old arguments by name and keep working.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if the function is neither the version this one was written from nor this one.
DO $$
DECLARE
  v_old text := (SELECT md5(p.prosrc) FROM pg_proc p
                  WHERE p.oid = to_regprocedure('public.concierge_request(uuid,uuid,text,text,jsonb,text)'));
BEGIN
  IF to_regprocedure('public.concierge_request(uuid,uuid,text,text,jsonb,text,text)') IS NULL
     AND v_old IS DISTINCT FROM '69715863729ec847c8566ce51390c95e' THEN
    RAISE EXCEPTION 'concierge_request changed since 2026-12-24 (md5 %): rebuild this migration on its live body', v_old;
  END IF;
  IF to_regprocedure('public.rate_limit_increment(text,timestamptz,timestamptz)') IS NULL THEN
    RAISE EXCEPTION 'rate_limit_increment(text, timestamptz, timestamptz) is missing';
  END IF;
END $$;

-- One signature only: with two, a call that names the six old arguments would match both.
DROP FUNCTION IF EXISTS public.concierge_request(uuid, uuid, text, text, jsonb, text);

CREATE OR REPLACE FUNCTION public.concierge_request(
  p_id uuid,
  p_client_id uuid,
  p_subject_kind text,
  p_subject text,
  p_context jsonb DEFAULT '{}'::jsonb,
  p_message text DEFAULT NULL,
  p_contact text DEFAULT NULL
) RETURNS TABLE (id uuid, status text, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_context jsonb := coalesce(p_context, '{}'::jsonb);
  v_contact text := left(nullif(btrim(p_contact), ''), 300);
  v_message text := left(nullif(btrim(p_message), ''), 2000);
  v_headers jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_hour timestamptz := date_trunc('hour', now(), 'UTC');
  v_window text := ':' || extract(epoch FROM date_trunc('hour', now(), 'UTC'))::bigint;
  v_header text;
  v_address text;
  v_network text;
  v_over text;
BEGIN
  IF p_id IS NULL OR p_client_id IS NULL OR coalesce(btrim(p_subject), '') = ''
     OR coalesce(btrim(p_subject_kind), '') = '' THEN
    RAISE EXCEPTION 'concierge_request: id, client_id, subject_kind and subject are required' USING ERRCODE = '22023';
  END IF;
  IF jsonb_typeof(v_context) <> 'object' OR octet_length(v_context::text) > 8192 THEN
    RAISE EXCEPTION 'concierge_request: context must be an object of at most 8 KB' USING ERRCODE = '22023';
  END IF;

  -- A retry of the same tap returns the row it already wrote.
  IF EXISTS (SELECT 1 FROM public.concierge_inquiries i WHERE i.id = p_id) THEN
    RETURN QUERY SELECT i.id, i.status, i.created_at FROM public.concierge_inquiries i
                  WHERE i.id = p_id AND i.client_id = p_client_id;
    RETURN;
  END IF;

  -- cf-connecting-ip is set by the edge. The first x-forwarded-for entry can be typed by the caller, so it is a fallback;
  -- the row records which header was used, and the overall limit holds when there is none.
  SELECT h.name, btrim(split_part(v_headers->>h.name, ',', 1)) INTO v_header, v_address
    FROM unnest(ARRAY['cf-connecting-ip', 'x-forwarded-for', 'x-real-ip']) WITH ORDINALITY AS h(name, n)
   WHERE pg_input_is_valid(btrim(split_part(v_headers->>h.name, ',', 1)), 'inet')
   ORDER BY h.n LIMIT 1;
  -- An IPv6 subscriber holds a whole /64, so the /64 is the caller.
  v_network := CASE WHEN family(v_address::inet) = 6 THEN network(set_masklen(v_address::inet, 64))::text
                    ELSE host(v_address::inet) END;

  DELETE FROM public.rate_limits r WHERE r.key LIKE 'concierge-request:%' AND r.expires_at < now();
  IF (SELECT count(*) FROM public.concierge_inquiries i
       WHERE i.client_id = p_client_id AND i.created_at > now() - interval '1 hour') >= 30 THEN
    v_over := 'device';
  ELSIF v_network IS NOT NULL AND public.rate_limit_increment(
      'concierge-request:' || left(encode(sha256(convert_to(v_network, 'UTF8')), 'hex'), 32) || v_window,
      v_hour, v_hour + interval '1 hour') > 120 THEN
    v_over := 'network';
  ELSIF public.rate_limit_increment('concierge-request:all' || v_window, v_hour, v_hour + interval '1 hour') > 600 THEN
    v_over := 'all';
  END IF;
  IF v_over IS NOT NULL THEN
    -- PostgREST answers a PTxyz code with HTTP xyz. 54000, used before, came back as a 500.
    RAISE SQLSTATE 'PT429' USING MESSAGE = 'Too many requests in the last hour. Try again later.', DETAIL = 'limit: ' || v_over;
  END IF;

  RETURN QUERY
  INSERT INTO public.concierge_inquiries AS i
    (id, client_id, subject_kind, subject, context, message, contact, status, attribution)
  VALUES (p_id, p_client_id, left(btrim(p_subject_kind), 40), left(btrim(p_subject), 300), v_context,
    concat_ws(E'\n', 'Reply to: ' || v_contact, coalesce(v_message, 'Request: ' || left(btrim(p_subject), 300))),
    v_contact, 'requested',
    jsonb_build_object('surface', 'ios_concierge', 'path', 'instant_commit', 'address_header', coalesce(v_header, 'none')))
  RETURNING i.id, i.status, i.created_at;
END;
$function$;

REVOKE ALL ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text, text)
  TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text, text) IS
  'The one public way to write concierge_inquiries: a guest''s request, with an optional contact the house can answer. '
  'Idempotent on p_id. Limits per hour: 30 a device, 120 a network, 600 in all; over a limit it answers 429.';

-- The function is the only public writer. Reads stay as they are: row security on, no read policy.
DROP POLICY IF EXISTS inquiries_insert_anon ON public.concierge_inquiries;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.concierge_inquiries, public.concierge_messages, public.concierge_quotes
  FROM anon, authenticated;

DO $$
DECLARE v_open text;
BEGIN
  SELECT string_agg(r.role || ' ' || p.priv || ' ' || t.tbl, ', ') INTO v_open
    FROM unnest(ARRAY['anon', 'authenticated']) r(role), unnest(ARRAY['INSERT', 'UPDATE', 'DELETE']) p(priv),
         unnest(ARRAY['concierge_inquiries', 'concierge_messages', 'concierge_quotes']) t(tbl)
   WHERE has_table_privilege(r.role, 'public.' || t.tbl, p.priv);
  IF v_open IS NOT NULL THEN
    RAISE EXCEPTION 'still writable without concierge_request: %', v_open;
  END IF;
  IF (SELECT count(*) FROM pg_proc WHERE proname = 'concierge_request' AND pronamespace = 'public'::regnamespace) <> 1 THEN
    RAISE EXCEPTION 'concierge_request must have exactly one signature';
  END IF;
  IF NOT has_function_privilege('anon', 'public.concierge_request(uuid,uuid,text,text,jsonb,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'a guest cannot call concierge_request';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
COMMIT;
