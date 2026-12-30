-- Each partner shop that refuses is a failed check of its own, and one that keeps asking for a signature is asked once a week.
--
-- concierge_partner_feeds_check fails the job while any feed is late. One shop that stays late keeps that check open, so a second one
-- opens nothing new, and "late" means two days unread. Now every shop has its own episode in job_health_failures, 'item:<shop>', open
-- from the first run that failed until the shop is read whole or no longer asked. The '*' rule reports it after a day (nothing to add).
--
-- concierge_partner_miss asks a shop again after 3, 6, 12, then 24 hours. A shop that answers 429 and wants a crawler signature is told
-- the same thing every time until its owner makes one. The answer can pass: MC2 gave it to this reader on a Mac and was read to its end by
-- the deployed function 94 minutes later (20261230105341). So the first two are tried again as before, and from the third since the shop
-- was last read whole it is asked once a week. A signature that is added is used at once: register sets next_sync_at.
-- No table is changed. Contract: supabase/sql/test_concierge_partner_feed.sql
SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.concierge_partner_miss(
  p_run uuid, p_error text, p_reading jsonb DEFAULT '{}', p_seen integer DEFAULT 0, p_landed integer DEFAULT 0, p_superseded integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE
  v_connection uuid;
  v_misses integer; v_unsigned integer;
  v_whole timestamptz;
  v_next timestamptz;
  v_said text := coalesce(nullif(btrim(p_error), ''), 'the shop was not read') || to_char(now() AT TIME ZONE 'UTC', ' [YYYY-MM-DD HH24:MI "UTC"]');
BEGIN
  UPDATE public.concierge_partner_sync_runs
     SET finished_at = now(), ok = false, error = v_said, reading = p_reading,
         items_seen = p_seen, items_landed = p_landed, items_superseded = p_superseded
   WHERE id = p_run AND finished_at IS NULL
  RETURNING connection_id INTO v_connection;
  IF v_connection IS NULL THEN RAISE EXCEPTION 'concierge_partner_miss: run % is not open', p_run; END IF;

  -- This miss and the ones just before it, back to the last whole reading. A run that never finished counts.
  SELECT coalesce(max(w.started_at), '-infinity') INTO v_whole FROM public.concierge_partner_sync_runs w WHERE w.connection_id = v_connection AND w.ok;
  SELECT count(*) FILTER (WHERE r.ok IS NOT TRUE AND r.started_at > now() - interval '3 days'),
         count(*) FILTER (WHERE r.reading #>> '{refused,wants}' = 'signature')
    INTO v_misses, v_unsigned
    FROM public.concierge_partner_sync_runs r WHERE r.connection_id = v_connection AND r.started_at > v_whole;
  v_next := now() + greatest(least(interval '3 hours' * power(2, least(greatest(v_misses, 1), 10) - 1), interval '24 hours'),
                             make_interval(secs => coalesce((p_reading #>> '{refused,retry_after_s}')::double precision, 0)),
                             CASE WHEN v_unsigned >= 3 AND p_reading #>> '{refused,wants}' = 'signature' THEN interval '7 days' END);
  UPDATE public.concierge_partner_connections
     SET status = 'error', last_error = v_said, last_sync_at = now(), last_sync_count = p_landed, next_sync_at = v_next, updated_at = now()
   WHERE id = v_connection AND status <> 'revoked';
  RETURN jsonb_build_object('ok', false, 'error', v_said, 'read', p_seen, 'landed', p_landed, 'superseded', p_superseded, 'next_sync_at', v_next);
END
$fn$;

CREATE OR REPLACE FUNCTION public.concierge_partner_feeds_check() RETURNS jsonb
LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE v_reading jsonb;
BEGIN
  SELECT jsonb_build_object('status', CASE WHEN bool_or(late) THEN 'failed' ELSE 'passed' END,
           'feeds', count(*), 'read_whole', count(*) FILTER (WHERE NOT late),
           'late', coalesce(jsonb_agg(jsonb_build_object('shop', endpoint, 'read_whole_at', read_whole_at, 'last_error', last_error) ORDER BY endpoint)
                            FILTER (WHERE late), '[]'))
    INTO v_reading
    FROM (SELECT c.endpoint, c.read_whole_at, c.last_error,
                 coalesce(c.read_whole_at < now() - 2 * c.sync_interval_minutes * interval '1 minute', true) AS late
            FROM public.concierge_partner_connections c
           WHERE c.channel = 'shopify' AND c.status IN ('connected', 'error') AND coalesce(c.endpoint, '') <> '') feed;
  INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
  VALUES ('concierge-partner-sync', v_reading, now(), 0, now(), NULL, interval '30 minutes', interval '2 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;

  -- One episode per shop, from the first run that failed until the shop is read whole. One that is no longer asked is closed.
  PERFORM public.job_health_failure_step('concierge-partner-sync', coalesce(f.check_key, h.check_key), f.check_key IS NOT NULL, now(), f.reading)
     FROM (SELECT 'item:' || btrim(regexp_replace(lower(c.endpoint), '[^a-z0-9]+', '-', 'g'), '-') AS check_key,
                  jsonb_build_object('status', 'failed', 'reason', CASE c.status WHEN 'error' THEN 'last_run_failed' ELSE 'not_read_whole' END,
                                     'checked_at', now(), 'shop', c.endpoint, 'last_error', c.last_error, 'read_whole_at', c.read_whole_at,
                                     'next_sync_at', c.next_sync_at) AS reading
             FROM public.concierge_partner_connections c
            WHERE c.channel = 'shopify' AND coalesce(c.endpoint, '') <> '' AND (c.status = 'error' OR c.status = 'connected'
                  AND coalesce(c.read_whole_at < now() - 2 * c.sync_interval_minutes * interval '1 minute', true))) f
     FULL JOIN (SELECT o.check_key FROM public.job_health_failures o
                 WHERE o.jobname = 'concierge-partner-sync' AND o.check_key LIKE 'item:%' AND o.cleared_at IS NULL) h ON h.check_key = f.check_key;
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.concierge_partner_feeds_check() IS
  'The output check of concierge-partner-sync, stored in job_assay_readings: failed while a partner shop''s feed has not been read whole for two of its intervals, with what the shop last answered. Each shop whose last run failed, or that is late, also has its own episode in job_health_failures, item:<shop>, until it is read whole or no longer asked. A revoked connection is not asked and not counted.';
