-- One ledger decision for the calendar and for iPhone delivery receipts.
-- Keep the existing day API. Narrow the *seeds*, never the evidence consulted
-- for a duplicate root (which can fall outside both the batch and the dates).
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $extend$
DECLARE
  frames regprocedure := 'public.capture_ledger_frames(uuid,text,date,date)'::regprocedure;
  body text;
BEGIN
  SELECT prosrc INTO STRICT body FROM pg_proc WHERE oid=frames AND prosecdef AND provolatile='s';
  IF md5(body) = 'ad4084f0e8173e123eec2dd638f45b5b'
     AND (SELECT md5(prosrc) FROM pg_proc WHERE oid =
          to_regprocedure('public.capture_ledger_scoped_frames(uuid,text,date,date,uuid[])')) = '4f785ccd7a9006e334418fb10e2fea23'
  THEN RETURN; END IF;
  IF md5(body) <> 'a557fbd352643dee67fa1e6611afab6b'
     OR to_regprocedure('public.capture_ledger_scoped_frames(uuid,text,date,date,uuid[])') IS NOT NULL
     OR to_regprocedure('public.get_capture_ledger_deliveries(uuid[])') IS NOT NULL THEN
    RAISE EXCEPTION 'Capture ledger changed. Review the current frame decision first.';
  END IF;
  body := replace(body, 'x.image_id, r.reason, r.set_key', 'x.image_id, r.reason, r.set_key, r.id AS review_id');
  body := replace(body, 'ORDER BY x.image_id, r.created_at DESC', 'ORDER BY x.image_id, r.created_at DESC, r.id DESC');
  body := replace(body, E'\n         h.set_key\n', E'\n         h.set_key, h.review_id\n');
  -- A user_id index scan with id=ANY as a late filter timed out on 200
  -- mixed-year receipts. Probe each requested seed once per use through
  -- its PK. With NULL keys the unbounded branch is the original day scan.
  body := replace(body, E'FROM public.vehicle_images c\n', E'FROM input_frames c\n');
  body := replace(body, E'FROM public.vehicle_images vi\n', E'FROM input_frames vi\n');
  body := replace(body, $old$u.stage = 'failed'$old$,
                         $new$u.stage = 'failed' AND (p_image_ids IS NULL OR u.image_id=ANY(p_image_ids))$new$);
  body := replace(body, 'WITH held AS MATERIALIZED (', $input$WITH input_frames AS NOT MATERIALIZED (
    SELECT id,user_id,vehicle_id,duplicate_of,is_duplicate,taken_at,created_at,vision_gate_status,source,file_name,thumbnail_url,image_url,exif_data
    FROM public.vehicle_images WHERE p_image_ids IS NULL
    UNION ALL
    SELECT selected.* FROM unnest(p_image_ids) key_list(k)
    CROSS JOIN LATERAL (
      SELECT id,user_id,vehicle_id,duplicate_of,is_duplicate,taken_at,created_at,vision_gate_status,source,file_name,thumbnail_url,image_url,exif_data
      FROM public.vehicle_images candidate WHERE candidate.id=key_list.k OFFSET 0
    ) selected
  ), held AS MATERIALIZED ($input$);
  IF md5(body) <> '4f785ccd7a9006e334418fb10e2fea23' THEN RAISE EXCEPTION 'Unexpected scoped frame body'; END IF;
  EXECUTE format('CREATE FUNCTION public.capture_ledger_scoped_frames(
      p_uid uuid, p_tz text, p_from date, p_to date, p_image_ids uuid[])
    RETURNS TABLE(image_id uuid, day date, taken_at timestamptz, state text, reason text,
                  vehicle_id uuid, source text, file_name text, thumb text, asset_id text, set_key text, review_id uuid)
    LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public, pg_temp
    SET plan_cache_mode = force_custom_plan AS %L', body);
  REVOKE ALL ON FUNCTION public.capture_ledger_scoped_frames(uuid,text,date,date,uuid[])
    FROM PUBLIC, anon, authenticated, service_role;
END
$extend$;

CREATE OR REPLACE FUNCTION public.capture_ledger_frames(p_uid uuid, p_tz text, p_from date, p_to date)
RETURNS TABLE(image_id uuid, day date, taken_at timestamptz, state text, reason text, vehicle_id uuid,
              source text, file_name text, thumb text, asset_id text, set_key text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
SET plan_cache_mode = force_custom_plan
AS $calendar$
  SELECT f.image_id, f.day, f.taken_at, f.state, f.reason, f.vehicle_id, f.source,
         f.file_name, f.thumb, f.asset_id, f.set_key
  FROM public.capture_ledger_scoped_frames(p_uid, p_tz, p_from, p_to, NULL) f
$calendar$;

-- Same user boundary as capture_upload_status_select_own and the ledger day API.
-- Do not return destinations proposed by classifiers, other set members,
-- private storage paths, free-form reasons or candidate/duplicate parent IDs.
CREATE OR REPLACE FUNCTION public.get_capture_ledger_deliveries(p_image_ids uuid[])
RETURNS TABLE(image_id uuid, user_id uuid, state text, reason text, review_id uuid, vehicle_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $read$
DECLARE
  account uuid := auth.uid();
  ids uuid[];
BEGIN
  IF account IS NULL THEN RAISE EXCEPTION 'Sign in required' USING ERRCODE='42501'; END IF;
  IF p_image_ids IS NULL OR cardinality(p_image_ids) = 0 THEN RETURN; END IF;
  IF array_ndims(p_image_ids) <> 1 OR cardinality(p_image_ids) > 200 THEN
    RAISE EXCEPTION 'Expected at most 200 delivery IDs' USING ERRCODE='22023';
  END IF;
  SELECT array_agg(u.image_id) INTO ids
  FROM public.capture_upload_status u
  WHERE u.image_id = ANY(p_image_ids) AND u.user_id = account
    AND u.created_at BETWEEN now() - interval '7 days' AND now();
  IF ids IS NULL THEN RETURN; END IF;

  RETURN QUERY
  SELECT f.image_id, account,
         CASE WHEN i.is_sensitive IS DISTINCT FROM false THEN 'private'
              WHEN f.state = 'on_vehicle' AND (u.attached IS NOT TRUE OR u.vehicle_id IS DISTINCT FROM f.vehicle_id)
                THEN 'unverified'
              ELSE f.state END,
         CASE WHEN f.state = 'held' AND i.is_sensitive IS FALSE AND f.reason IN
              ('no_clear_lead','score_below_threshold','score_below_2.5') THEN f.reason END,
         CASE WHEN f.state = 'held' AND i.is_sensitive IS FALSE THEN f.review_id END,
         CASE WHEN f.state = 'on_vehicle' AND i.is_sensitive IS FALSE
              AND u.attached IS TRUE AND u.vehicle_id = f.vehicle_id THEN f.vehicle_id END
  FROM public.capture_ledger_scoped_frames(account, 'UTC', NULL, NULL, ids) f
  JOIN public.capture_upload_status u ON u.image_id=f.image_id AND u.user_id=account
  CROSS JOIN LATERAL (
    SELECT vi.is_sensitive, vi.is_superseded, vi.superseded_by
    FROM public.vehicle_images vi WHERE vi.id=f.image_id AND vi.user_id=account OFFSET 0
  ) i
  WHERE f.image_id=ANY(ids) AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL
    AND public.vehicle_image_holds_wrong_bytes(f.image_id) IS FALSE;
END
$read$;
REVOKE ALL ON FUNCTION public.get_capture_ledger_deliveries(uuid[]) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_capture_ledger_deliveries(uuid[]) TO authenticated;
COMMENT ON FUNCTION public.get_capture_ledger_deliveries(uuid[]) IS
  'Owner-only recent delivery lookup. Up to 200 own receipts from seven days of arrivals. Uses the calendar frame fold including withdrawals and live review precedence. Returns no URLs, proposals or other members. Omits unavailable frames.';
COMMIT;
