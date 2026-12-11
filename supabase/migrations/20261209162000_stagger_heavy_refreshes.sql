-- Stagger heavy refreshes off each other and off the daytime extractor load (times UTC; AST = UTC-4).
-- Measured 2026-12-08/09 durations in brackets. Every change is logged with its revert in ops_cron_change_log.
--   812 market-stats-cache-refresh  23 4  -> 5 6     [100-290 s] overlapped snapshot-stack-dominoes 04:25 [415-1460 s]
--   552 refresh-family-year-prices  40 18 -> 0 8     [110-577 s] ran at 14:40 AST, the busiest extractor hour
--   147 refresh-clean-vehicle-prices 13 1-23/6 -> 45 1-23/6  [57-307 s, statement timeouts] 07:13 collided with
--       treemap-refresh 07:10 [480-566 s] and the :10-:15 cluster
-- Night order after this: 03:13 market views, 03:20 map facts, 03:50 name dictionary, 04:25 stack dominoes,
-- 05:20 source holdings, 06:05 market stats, 06:38 one-shot index build, 07:10 treemap, 07:45 clean prices,
-- 08:00 family year prices, 09:50 family market, 10:10 family sales, 10:30 day snapshot, 10:47 source days.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      (812, '5 6 * * *',       'moved off snapshot-stack-dominoes 04:25'),
      (552, '0 8 * * *',       'moved from 14:40 AST peak to 04:00 AST'),
      (147, '45 1-23/6 * * *', 'moved off treemap-refresh 07:10 and the :13 cluster')) v(id, sched, why)
  LOOP
    INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
    SELECT jobid, jobname, schedule || ' -> ' || r.sched, r.why,
           format('SELECT cron.alter_job(%s, schedule := %L);', jobid, schedule)
      FROM cron.job WHERE jobid = r.id;
    PERFORM cron.alter_job(r.id, schedule := r.sched);
  END LOOP;
END $$;
