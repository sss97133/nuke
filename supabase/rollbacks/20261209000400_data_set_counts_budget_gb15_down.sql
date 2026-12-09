-- Rollback for 20261209000400_data_set_counts_budget_gb15.sql: back to the 20261209000300 state (35 s budget, 55 s limit). Deletes nothing.
SELECT cron.alter_job(j.jobid, schedule := '27 * * * *',
  command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.data_set_public_counts_refresh_v2(35000, 40) WHERE NOT public.auction_close_yield('data-set-public-counts');$c$)
  FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
