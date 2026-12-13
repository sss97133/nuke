-- treemap-refresh (07:10 UTC daily) hit its 20 min statement timeout on 2026-12-13; runs took 765 s (12-11),
-- 1,115 s (12-12), and a manual treemap_refresh_all() at 07:31Z on 12-13 took 1,419 s. The homepage map stayed a day
-- stale. Stopgap: 40 minutes. The refresh cost itself is tracked separately.
DO $$
BEGIN
  PERFORM cron.alter_job((SELECT jobid FROM cron.job WHERE jobname = 'treemap-refresh'),
    command := $cmd$SET client_min_messages = error; SET statement_timeout = '40min'; SELECT public.treemap_refresh_all();$cmd$);
END $$;
