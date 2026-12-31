-- Mecum's results are read while a sale runs, not days after it.
--
-- What was wrong (live, 2026-12-31): extract-mecum looked for lots past their run day among the first 1,000 of 7,035 completed queue rows, the most
-- the API answers, so a pass found 0 of the 197 that were due. What was left were mecum_requeue_ended_pending, three days after the last read, and
-- the daily re-read, which ends when the sale does. The lots of the 3 to 5 December sale got their result 92 to 163 hours after the close, though
-- Mecum's index carried them the same day (post_modified of its lots).
--
-- What changes: the function asks for the due rows by name and reads a lot again only once Mecum's index states its result (rosterState.ts in
-- supabase/functions/extract-mecum). This job asks every 15 minutes, looking three days back; mecum-targets-landing (every five minutes) reads the
-- lots it queued, ahead of everything else. With no lot of the last three days waiting, Mecum is asked nothing.
--
-- Touches: cron.job and job_registry (one row each), done_checks (one row). Undo: supabase/rollbacks/20261231120000_mecum_results_job_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $job$
BEGIN
  PERFORM cron.schedule('mecum-results', '1-59/15 * * * *',
    $cmd$SET client_min_messages = error; SELECT net.http_post(
      url := get_service_url() || '/functions/v1/extract-mecum',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{"action": "queue_results", "days": 3}'::jsonb,
      timeout_milliseconds := 60000)$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'mecum-results') THEN
    PERFORM public.job_registry_register('mecum-results', 'skylar',
      'Queues the Mecum lots of the last three days whose result Mecum''s index states, so mecum-targets-landing reads them within minutes. Asks Mecum nothing while no lot waits.',
      5000, 6, 0.34, interval '6 hours', 0.01,
      'Four runs an hour; the job itself only posts the call. The same kind of call from mecum-targets-landing took 110 ms on average and 2,965 ms at most over 285 runs on 2026-12-30. Inside the function: one read of import_queue by extractor_version, 98 ms from a cold cache.',
      'migration 20261231120000_mecum_results_job', false, 3, 'supabase/migrations/20261231120000_mecum_results_job.sql');
  END IF;
END $job$;

-- When Mecum corrects a lot's year or VIN its address changes, and the lot was landed again as a second car.
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('one-mecum-lot-is-one-car', 'A lot number of Mecum''s calendar stands for one car record. Two records of one make under one number are one car whose lot was corrected.',
   $q$SELECT count(*) FILTER (WHERE l.cars > 1) AS left_n, count(*) AS of_n FROM (SELECT count(DISTINCT v.id) AS cars FROM public.import_queue q JOIN public.vehicles v ON v.id = q.vehicle_id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL WHERE q.extractor_version = 'mecum-upcoming:1' GROUP BY substring(q.listing_url from '/lots/(?:[A-Za-z]{2}\d{2}-)?(\d+)'), lower(v.make)) l$q$,
   'supabase/migrations/20261231120000_mecum_results_job.sql', 14)
ON CONFLICT (key) DO NOTHING;
COMMIT;
