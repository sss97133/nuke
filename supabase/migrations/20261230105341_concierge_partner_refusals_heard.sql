-- concierge_partner_feeds_check: a partner shop's feed that is late fails the job, whatever the shop answered.
--
-- 20261230093700 left out a shop that had refused and asked for a crawler signature, as something only the shop's owner could mend. Its
-- evidence was this reader run on a Mac, which five shops refused at 05:49Z on 2026-12-30. At 07:23Z the deployed function read one of the
-- five to its end, unsigned (7,675 pieces, concierge_partner_sync_runs). So that refusal can pass, and one that lasts has to be heard:
-- left out, it would go unnoticed, as every refusal from 27 September to 30 December did. To stop asking a shop, revoke its connection.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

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
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.concierge_partner_feeds_check() IS
  'The output check of concierge-partner-sync, stored in job_assay_readings: failed while a partner shop''s feed has not been read whole for two of its intervals, with what the shop last answered. A revoked connection is not asked and not counted.';
COMMENT ON COLUMN public.concierge_partner_sync_runs.reading IS
  'How the shop answered: published (its own count), country and currency (its own), witness (the piece whose page named the price and currency), pages, ended, read, closed, and stopped or refused when the run did not finish. refused.wants = signature: the shop asked for a crawler signature, which its owner can make.';
