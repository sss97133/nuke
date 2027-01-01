-- marketplace-revisit-queue runs again. The governor paused it at 2027-01-01 01:00Z for failure_rate.
--
-- Its runs of 23:23Z and 00:23Z failed because marketplace_listings_from_events() had an empty search_path. The corrected
-- 20270101031500 reached production at 00:58Z and wrote 1,986 listings. The limits stay as they were; their basis now covers the
-- job's second step. Does nothing when the job is no longer paused by the governor. Safe to replay.
-- Undo: supabase/rollbacks/20270101070713_marketplace_revisit_queue_resume_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $job$
DECLARE
  c_job constant text := 'marketplace-revisit-queue';
  c_actor constant text := 'migration 20270101070713_marketplace_revisit_queue_resume';
BEGIN
  IF NOT EXISTS (SELECT FROM public.job_registry WHERE jobname = c_job AND status = 'paused_by_governor') THEN RETURN; END IF;
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid = 'public.marketplace_listings_from_events(interval, integer)'::regprocedure
                   AND 'search_path=public, pg_temp' = ANY (proconfig)) THEN
    RAISE EXCEPTION 'marketplace_listings_from_events() does not see public yet; resuming would fail again';
  END IF;
  PERFORM public.job_registry_set_budget(c_job, 30000, 2, 0.34, interval '6 hours', 0.01,
    'One run an hour. Production, 2026-12-31: the queue refresh took 5 s a run; the read for ads without a listing, over 12 hours, 2.6 s on 2027-01-01 01:47Z.',
    c_actor);
  PERFORM public.job_governor_resume(c_job, c_actor, 'the empty search_path that failed its runs of 23:23Z and 00:23Z is corrected');
END $job$;
