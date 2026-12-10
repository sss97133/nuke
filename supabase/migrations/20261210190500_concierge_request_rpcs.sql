-- concierge_request + concierge_request_status: the app's instant-commit path.
--
-- The iOS concierge app writes one concierge_inquiries row per "Request" tap
-- and reads its status back. Anon can INSERT into concierge_inquiries but has no
-- SELECT policy, and the web route that used to read status back answers
-- "not found" (it runs on the anon key). These two functions are the narrow
-- door: the write takes a client-made id (idempotent retries), and the read
-- returns only rows whose client_id matches the caller's device id.
--
-- Nothing here reaches a supplier. concierge-notify (cron 3-59/5) already sweeps
-- new concierge_inquiries rows and emails the house.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.concierge_request(
  p_id uuid,
  p_client_id uuid,
  p_subject_kind text,
  p_subject text,
  p_context jsonb DEFAULT '{}'::jsonb,
  p_message text DEFAULT NULL
)
RETURNS TABLE (id uuid, status text, created_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_recent int;
BEGIN
  IF p_id IS NULL OR p_client_id IS NULL OR coalesce(btrim(p_subject), '') = ''
     OR coalesce(btrim(p_subject_kind), '') = '' THEN
    RAISE EXCEPTION 'concierge_request: id, client_id, subject_kind and subject are required'
      USING ERRCODE = '22023';
  END IF;

  -- A retry of the same tap returns the row it already wrote.
  IF EXISTS (SELECT 1 FROM concierge_inquiries i WHERE i.id = p_id) THEN
    RETURN QUERY SELECT i.id, i.status, i.created_at FROM concierge_inquiries i
      WHERE i.id = p_id AND i.client_id = p_client_id;
    RETURN;
  END IF;

  SELECT count(*) INTO v_recent FROM concierge_inquiries i
   WHERE i.client_id = p_client_id AND i.created_at > now() - interval '1 hour';
  IF v_recent >= 30 THEN
    RAISE EXCEPTION 'concierge_request: too many requests from this device in the last hour'
      USING ERRCODE = '54000';
  END IF;

  RETURN QUERY
  INSERT INTO concierge_inquiries AS i (id, client_id, subject_kind, subject, context, message, status, attribution)
  VALUES (
    p_id, p_client_id,
    left(btrim(p_subject_kind), 40),
    left(btrim(p_subject), 300),
    coalesce(p_context, '{}'::jsonb),
    coalesce(left(nullif(btrim(p_message), ''), 2000), 'Request: ' || left(btrim(p_subject), 300)),
    'requested',
    jsonb_build_object('surface', 'ios_concierge', 'path', 'instant_commit')
  )
  RETURNING i.id, i.status, i.created_at;
END;
$$;

REVOKE ALL ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text) TO anon, authenticated;

COMMENT ON FUNCTION public.concierge_request(uuid, uuid, text, text, jsonb, text) IS
  'iOS concierge instant commit: writes one concierge_inquiries row (status requested) with a client-made id; '
  'idempotent on id; 30 per device per hour. Sends nothing to suppliers; concierge-notify sweeps new rows to the house.';

CREATE OR REPLACE FUNCTION public.concierge_request_status(p_client_id uuid, p_ids uuid[])
RETURNS TABLE (
  id uuid, subject_kind text, subject text, context jsonb, status text,
  created_at timestamptz, updated_at timestamptz,
  house_reply text, house_reply_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT i.id, i.subject_kind, i.subject, i.context, i.status, i.created_at, i.updated_at,
         r.body, r.created_at
    FROM concierge_inquiries i
    LEFT JOIN LATERAL (
      SELECT m.body, m.created_at FROM concierge_messages m
       WHERE m.inquiry_id = i.id AND m.sender <> 'client'
       ORDER BY m.created_at DESC LIMIT 1
    ) r ON true
   WHERE p_client_id IS NOT NULL
     AND i.client_id = p_client_id
     AND i.id = ANY (coalesce(p_ids, '{}'::uuid[]))
   ORDER BY i.created_at DESC
   LIMIT 200;
$$;

REVOKE ALL ON FUNCTION public.concierge_request_status(uuid, uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.concierge_request_status(uuid, uuid[]) TO anon, authenticated;

COMMENT ON FUNCTION public.concierge_request_status(uuid, uuid[]) IS
  'iOS concierge request ladder: status and latest house reply for the caller''s own requests '
  '(client_id must match). Reads concierge_inquiries + concierge_messages only.';
