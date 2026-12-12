-- market-source-days (daily 10:47 UTC) hit its 120s statement timeout on 2026-12-11 and 2026-12-12.
-- Run time grew 38s (12-09) -> 72s (12-10) -> >120s as the source roster grew. Give it 5 minutes,
-- the same ceiling other daily folds use; never 0.
DO $$
BEGIN
  PERFORM cron.alter_job(
    (SELECT jobid FROM cron.job WHERE jobname = 'market-source-days'),
    command := $cmd$SET client_min_messages = error; SELECT set_config('app.writer', 'market-source-days', false); SET statement_timeout = '300s'; SELECT public.record_market_source_day()$cmd$);
END
$$;
