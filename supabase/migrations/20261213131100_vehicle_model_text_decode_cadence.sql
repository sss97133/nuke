-- vehicle-model-text-decode moves from every 2 minutes to every 10, on an odd minute.
--
-- Its backlog ended 2026-12-13 10:16Z (78,378 of 78,486 rows on the current rules version, 0 decoded in the following
-- hour), but each idle run still reads every 5-year sale of the curated families to look for work, and the curated set
-- grew from 14 to 42 families on 12-13 (model_text_token batches 1 and 2): 60 runs in two hours averaged 12.4 s, max
-- 50.2 s (one statement timeout). It started on the same even minute as model-fold-tick, whose whole CALL has a 10 s
-- limit: over the last 10 hours a tick beside a decode run of 15 s or more failed 39 of 182 times, beside a shorter
-- one 6 of 115.
-- New sales in curated families arrive at hundreds a day; 1,200 rows every 10 minutes is 172,800 a day.

BEGIN;

-- cron.schedule replaces the job of the same name.
SELECT cron.schedule('vehicle-model-text-decode', '7-59/10 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.vehicle_model_text_decode_tick_v1(1200);$cmd$);

COMMIT;
