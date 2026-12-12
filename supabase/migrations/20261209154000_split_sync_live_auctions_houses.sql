-- Job 628 (sync-live-auctions-houses) read five houses in one invocation under a 25 s per-house deadline
-- (platforms.length > 1), so the Collecting Cars results step was skipped every run with
-- "results deferred: reserved live capture time". Each house now gets its own invocation (45 s single-house
-- deadline, its own 30-call internal dispatch allowance), staggered onto lightly loaded minutes.
-- 628 is disabled, not deleted. Revert:
--   SELECT cron.alter_job(628, active := true);
--   SELECT cron.unschedule(j) FROM unnest(array['sync-live-cc','sync-live-pcarmarket','sync-live-bonhams',
--     'sync-live-broad-arrow','sync-live-gooding']) j;
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('sync-live-cc',          'collecting-cars', '8-59/10 * * * *'),
      ('sync-live-pcarmarket',  'pcarmarket',      '2-59/5 * * * *'),
      ('sync-live-bonhams',     'bonhams',         '6-59/15 * * * *'),
      ('sync-live-broad-arrow', 'broad-arrow',     '11-59/15 * * * *'),
      ('sync-live-gooding',     'gooding',         '14-59/15 * * * *')) v(name, platform, sched)
  LOOP
    PERFORM cron.schedule(r.name, r.sched, format($cmd$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/sync-live-auctions',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "sync", "platform": "%1$s", "platforms": ["%1$s"]}'::jsonb,
    timeout_milliseconds := 60000
  );$cmd$, r.platform));
    INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
    SELECT jobid, jobname, 'created: ' || schedule, 'split of job 628, one house per invocation',
           format('SELECT cron.unschedule(%L);', r.name)
      FROM cron.job WHERE jobname = r.name;
  END LOOP;
  PERFORM cron.alter_job(628, active := false);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  VALUES (628, 'sync-live-auctions-houses', 'disabled', 'replaced by per-house sync-live-* jobs; results step was skipped every run',
          'SELECT cron.alter_job(628, active := true);');
END $$;
