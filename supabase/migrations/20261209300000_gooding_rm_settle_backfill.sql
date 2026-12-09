-- Gooding & RM Sotheby's: re-read lots after their sale, and backfill the 2026 sales the feeds missed.
--
-- Why (read 2026-12-09):
--  * Gooding: lots are read once, before the sale (sitemap discover_and_enqueue -> import_queue, ignoreDuplicates), and
--    nothing re-reads them afterwards. Geneva (8 Nov, 33 rows) and Retromobile New York (20-21 Nov, 171 rows) sat
--    'pending' with no price. extract-gooding {action:'backfill', urls:[...]} re-reads a lot through the normal
--    writer; this job feeds it lots whose sale has passed, 10 at a time.
--  * RM Sotheby's: Zurich (ZU26), Hershey (HF26), Sealed September (S0926) and the Willy Michiels Collection (WM26)
--    were in neither knownAuctions.ts nor the job 450 rotation, so none of their lots was ever read. Munich (MU26) and
--    London (LF26) lots carry no vehicles.sale_date. rm_backfill_plan walks those codes once, one call per run.
-- Reversible: SELECT cron.unschedule(j) FROM unnest(ARRAY['gooding-settle-enqueue','gooding-settle-sold-lots',
-- 'rmsothebys-backfill-2026']) j; then drop gooding_settle_queue, rm_backfill_plan and the four functions below. Nothing here deletes or rewrites rows; the extractors upsert.

-- The selection reads every Gooding episode (about 7,700) and their vehicles: about 25 s on 2026-12-09 under load,
-- so it runs once a day into gooding_settle_queue and the 10-minute drain reads only that small table.
CREATE TABLE IF NOT EXISTS public.gooding_settle_queue (
  source_url   text PRIMARY KEY,
  reason       text NOT NULL,
  added_at     timestamptz NOT NULL DEFAULT now(),
  attempts     integer NOT NULL DEFAULT 0,
  attempted_at timestamptz,
  request_id   bigint
);
ALTER TABLE public.gooding_settle_queue ENABLE ROW LEVEL SECURITY;

-- Gooding lots to re-read: an episode still open whose last auction session day is past (results post within a day),
-- a sold episode with no sold_at, or a 2026 sold episode whose vehicle has no sale_date. A lot already queued keeps
-- its attempt count; at most 3 tries per lot.
CREATE OR REPLACE FUNCTION public.gooding_settle_enqueue()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_rows integer;
BEGIN
  INSERT INTO public.gooding_settle_queue (source_url, reason)
  SELECT DISTINCT ON (e.source_url) e.source_url,
         CASE WHEN e.event_status NOT IN ('sold', 'unsold', 'ended') THEN 'open_after_sale'
              WHEN e.sold_at IS NULL THEN 'sold_without_day'
              ELSE 'vehicle_without_sale_date' END
  FROM public.vehicle_events e
  LEFT JOIN public.vehicles v ON v.id = e.vehicle_id
  WHERE e.source_platform = 'gooding'
    AND e.source_url LIKE 'https://www.goodingco.com/lot/%'
    AND (
      (e.event_status NOT IN ('sold', 'unsold', 'ended')
        AND jsonb_typeof(e.metadata -> 'auction_session_days') = 'array'
        AND jsonb_array_length(e.metadata -> 'auction_session_days') > 0
        AND (e.metadata -> 'auction_session_days' ->> (jsonb_array_length(e.metadata -> 'auction_session_days') - 1))::date
            < current_date - 1)
      OR (e.event_status = 'sold' AND e.sold_at IS NULL
        AND e.metadata ->> 'sold_at_basis' IN ('multiple_auction_sessions_no_lot_day', 'single_auction_session'))
      OR (e.event_status = 'sold' AND e.sold_at >= '2026-01-01' AND v.id IS NOT NULL AND v.sale_date IS NULL)
    )
  ORDER BY e.source_url
  ON CONFLICT (source_url) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END;
$fn$;
REVOKE ALL ON FUNCTION public.gooding_settle_enqueue() FROM PUBLIC, anon, authenticated;

-- One extract-gooding backfill call for up to p_limit queued lots not tried in the last 12 hours; lots still open after
-- their sale first, then sold lots with no day, then vehicles missing sale_date.
CREATE OR REPLACE FUNCTION public.gooding_settle_batch(p_limit integer DEFAULT 10)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_urls text[];
  v_req bigint;
BEGIN
  SELECT coalesce(array_agg(source_url), ARRAY[]::text[]) INTO v_urls FROM (
    SELECT source_url FROM public.gooding_settle_queue
    WHERE attempts < 3 AND (attempted_at IS NULL OR attempted_at < now() - interval '12 hours')
    ORDER BY attempts, (reason = 'open_after_sale') DESC, (reason = 'sold_without_day') DESC, added_at, source_url
    LIMIT p_limit
  ) x;

  IF array_length(v_urls, 1) IS NULL THEN
    RETURN jsonb_build_object('queued', 0);
  END IF;

  SELECT net.http_post(
    url := public.get_service_url() || '/functions/v1/extract-gooding',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'Authorization', 'Bearer ' || public.get_service_role_key_for_cron()),
    body := jsonb_build_object('action', 'backfill', 'urls', to_jsonb(v_urls), 'limit', array_length(v_urls, 1)),
    timeout_milliseconds := 150000
  ) INTO v_req;

  UPDATE public.gooding_settle_queue
     SET attempts = attempts + 1, attempted_at = now(), request_id = v_req
   WHERE source_url = ANY (v_urls);

  RETURN jsonb_build_object('queued', array_length(v_urls, 1), 'request_id', v_req);
END;
$fn$;
REVOKE ALL ON FUNCTION public.gooding_settle_batch(integer) FROM PUBLIC, anon, authenticated;

-- RM Sotheby's one-time walk: one {action:'process'} call per run, oldest first; the job stays as a no-op once done.
CREATE TABLE IF NOT EXISTS public.rm_backfill_plan (
  auction_code text NOT NULL,
  write_offset integer NOT NULL DEFAULT 0,
  ord          integer NOT NULL,
  request_id   bigint,
  sent_at      timestamptz,
  PRIMARY KEY (auction_code, write_offset)
);
ALTER TABLE public.rm_backfill_plan ENABLE ROW LEVEL SECURITY;

INSERT INTO public.rm_backfill_plan (auction_code, write_offset, ord) VALUES
  ('WM26', 0, 1), ('ZU26', 0, 2), ('S0926', 0, 3), ('HF26', 0, 4), ('HF26', 150, 5),
  ('S1026', 0, 6), ('P226', 0, 7), ('LF26', 0, 8), ('MU26', 0, 9), ('S1226', 0, 10)
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.rm_backfill_step()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r public.rm_backfill_plan%ROWTYPE;
  v_req bigint;
BEGIN
  SELECT * INTO r FROM public.rm_backfill_plan WHERE sent_at IS NULL ORDER BY ord LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('done', true);
  END IF;
  SELECT net.http_post(
    url := public.get_service_url() || '/functions/v1/extract-rmsothebys',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'Authorization', 'Bearer ' || public.get_service_role_key_for_cron()),
    body := jsonb_build_object('action', 'process', 'auction', r.auction_code, 'save_to_db', true,
                               'limit', 150, 'offset', r.write_offset),
    timeout_milliseconds := 150000
  ) INTO v_req;
  UPDATE public.rm_backfill_plan SET request_id = v_req, sent_at = now()
   WHERE auction_code = r.auction_code AND write_offset = r.write_offset;
  RETURN jsonb_build_object('auction', r.auction_code, 'offset', r.write_offset, 'request_id', v_req);
END;
$fn$;
REVOKE ALL ON FUNCTION public.rm_backfill_step() FROM PUBLIC, anon, authenticated;

SELECT cron.schedule('gooding-settle-enqueue', '40 7 * * *',
  $$SET statement_timeout = '90s'; SELECT public.gooding_settle_enqueue()$$);
SELECT cron.schedule('gooding-settle-sold-lots', '6-59/10 * * * *',
  $$SET statement_timeout = '15s'; SELECT public.gooding_settle_batch(10)$$);
SELECT cron.schedule('rmsothebys-backfill-2026', '13-59/20 * * * *',
  $$SET statement_timeout = '15s'; SELECT public.rm_backfill_step()$$);
