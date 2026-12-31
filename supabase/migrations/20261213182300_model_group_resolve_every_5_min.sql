-- model-group-resolve: every 5 minutes instead of four times an hour.
-- Measured 2026-12-13: the job yields while auctions close (auction_close_yield: a live lot ending from 30 minutes
-- ahead to 15 minutes behind, or in soft close), and its first three runs (17:37, 17:51, 18:07Z) all yielded, so no
-- record was read. Projected from monitored_auctions for the next 24 hours: at four runs an hour about 58 runs work;
-- on 5-minute slots 178 of 289 do (111 yield). A narrower window for this job gains little (5-minute slots, next 6
-- hours: 26 of 73 yield on the 30/15 window, 24 on 5/2), so the window stays and the worked runs add up instead.
-- The call is unchanged: one batch of about 300 records at least, then a 3 s budget, 30 s statement limit.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
SELECT cron.schedule('model-group-resolve', '3-58/5 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.model_group_resolve(300, 3000, 24) WHERE NOT public.auction_close_yield('model-group-resolve');$cmd$);
