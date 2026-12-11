-- hero-make-heat-refresh (job 791) took 16-30 s and hit its 30 s statement_timeout on ~15% of runs under load,
-- which also failed its downstream check. Raise to 90 s. Applied live 2026-12-09; logged in ops_cron_change_log.
-- Revert: SELECT cron.alter_job(791, command := 'SET client_min_messages = error; SET statement_timeout = ''30s''; SET lock_timeout = ''5s''; SELECT public.hero_make_heat_refresh();');
SELECT cron.alter_job(jobid,
  command := 'SET client_min_messages = error; SET statement_timeout = ''90s''; SET lock_timeout = ''5s''; SELECT public.hero_make_heat_refresh();')
FROM cron.job WHERE jobname = 'hero-make-heat-refresh';
