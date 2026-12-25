-- concierge_request: record the signed-in guest, cap floods per network and overall, and make it the only public way in.
--
-- Read on production 2026-12-24:
--   * concierge_inquiries has no account column and the function never reads auth.uid(), so a guest who signed in and then
--     changes phone loses the request, and nothing bought through it can be shown as theirs.
--   * The hourly limit counts rows per p_client_id, an id the caller makes up: a new id per call is never limited.
--   * Policy inquiries_insert_anon (INSERT to anon, WITH CHECK true) lets anyone write the table without the function.
--     The gateway log shows no accepted direct insert (12-22 17:00 to 12-23 17:00 and the 24 h to 12-24 23:07 AST), and
--     neither client repo has one: the app and the site both call this function.
--
-- After: concierge_inquiries.user_id holds the account when there is one. The request form stays one ask with no contact
-- field (CRITIQUE_LEDGER L18): the device is the identity, and an account is what makes it portable. Limits per hour:
-- 30 a device (unchanged), 120 a network, 600 in all. A refusal answers 429. The arguments do not change.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if the function is neither the version this one was written from nor this one.
DO $$
DECLARE
  v_old text := (SELECT md5(p.prosrc) FROM pg_proc p
                  WHERE p.oid = to_regprocedure('public.concierge_request(uuid,uuid,text,text,jsonb,text)'));
BEGIN
  IF v_old IS DISTINCT FROM '69715863729ec847c8566ce51390c95e' AND NOT EXISTS (
       SELECT 1 FROM pg_attribute a WHERE a.attrelid = 'public.concierge_inquiries'::regclass
          AND a.attname = 'user_id' AND NOT a.attisdropped) THEN
    RAISE EXCEPTION 'concierge_request changed since 2026-12-24 (md5 %): rebuild this migration on its live body', v_old;
  END IF;
  IF to_regprocedure('public.rate_limit_increment(text,timestamptz,timestamptz)') IS NULL THEN
    RAISE EXCEPTION 'rate_limit_increment(text, timestamptz, timestamptz) is missing';
  END IF;
END $$;

ALTER TABLE public.concierge_inquiries
  ADD COLUMN IF NOT EXISTS user_id uuid REFERENCES auth.users (id) ON DELETE SET NULL;
COMMENT ON COLUMN public.concierge_inquiries.user_id IS
  'The account the guest was signed in to when they asked. Null for a guest, who is known by client_id (the device).';

CREATE OR REPLACE FUNCTION public.concierge_request(
  p_id uuid,
  p_client_id uuid,
  p_subject_kind text,
  p_subject text,
  p_context jsonb DEFAULT '{}'::jsonb,
  p_message text DEFAULT NULL
) RETURNS TABLE (id uuid, status text, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_context jsonb := coalesce(p_context, '{}'::jsonb);
  -- Looked up, not trusted: a token can outlive its account, and that guest may still ask.
  v_user uuid := (SELECT u.id FROM auth.users u WHERE u.id = auth.uid());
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
    (id, client_id, user_id, subject_kind, subject, context, message, status, attribution)
  VALUES (p_id, p_client_id, v_user, left(btrim(p_subject_kind), 40), left(btrim(p_subject), 300), v_context,
    coalesce(left(nullif(btrim(p_message), ''), 2000), 'Request: ' || left(btrim(p_subject), 300)), 'requested',
    jsonb_build_object('surface', 'ios_concierge', 'path', 'instant_commit', 'address_header', coalesce(v_header, 'none')))
  RETURNING i.id, i.status, i.created_at;
END;
$function$;

REVOKE ALL ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text)
  TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text) IS
  'The one public way to write concierge_inquiries: a guest''s request, with their account when they are signed in. '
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
  IF NOT has_function_privilege('anon', 'public.concierge_request(uuid,uuid,text,text,jsonb,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'a guest cannot call concierge_request';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
COMMIT;
