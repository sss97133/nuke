-- Undo of 20270101031500_facebook_finds_get_a_record: the job fills the queue only, the function goes, the count is closed.
-- The records it wrote stay: each is an ad we saw, with its looks filed on it.
SET lock_timeout = '5s';
DO $job$
DECLARE j record; v_at int;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'marketplace-revisit-queue';
  v_at := strpos(j.command, ' COMMIT; SELECT public.marketplace_listings_from_events()');
  IF v_at > 0 THEN PERFORM cron.alter_job(job_id := j.jobid, command := left(j.command, v_at - 1)); END IF;
END $job$;
UPDATE public.job_registry SET purpose = replace(purpose, ' Then writes the listing record of every ad that came in as an event only (marketplace_listings_from_events), so that it can be looked at again.', '')
 WHERE jobname = 'marketplace-revisit-queue';
DROP FUNCTION IF EXISTS public.marketplace_listings_from_events(interval, int);
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone: 20270101031500_facebook_finds_get_a_record_down.sql'
 WHERE key = 'facebook-finds-have-a-record' AND closed_at IS NULL;
