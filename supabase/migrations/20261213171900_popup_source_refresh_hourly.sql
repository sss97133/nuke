-- popup-source-intel-refresh: one source an hour instead of two.
-- Measured 2026-12-13: the 16:29Z run (bringatrailer) took 94.7 s and the 16:59Z run (ebay-motors) 90.9 s, each one
-- cold read of a whole source; during the first, 10+ sessions waited on DataFileRead for about 90 s. The function is
-- unchanged (one source per call, oldest stored first, none younger than 6 hours); only the cadence halves.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
SELECT cron.schedule('popup-source-intel-refresh', '29 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '280s'; SET lock_timeout = '5s'; SELECT public.popup_source_intel_refresh(1000, interval '6 hours') WHERE NOT public.auction_close_yield('popup-source-intel-refresh');$cmd$);
