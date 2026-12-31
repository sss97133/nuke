-- card-cabinet-board runs again.
--
-- 20261230060000 lowered its budget from 12 runs an hour to 4 at 03:42 UTC on 2026-12-30, together with its schedule. The clock
-- hour already held nine runs of the old five-minute schedule, so at 03:45 job_governor_tick read a peak of nine against four
-- and paused it: "budget breach: runs_per_hour". The new schedule, minutes 2, 17, 32 and 47, is four runs a clock hour.
--
-- The budget is restated because the governor asks for one set after its pause. The resume leaves out every run before the next
-- clock hour (evaluate_from), so the old runs no longer count. A job somebody paused by hand stays paused.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $resume$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'card-cabinet-board' AND status = 'paused_by_governor') THEN
    RETURN;
  END IF;
  PERFORM public.job_registry_set_budget('card-cabinet-board', 45000, 4, 0.2, interval '1 day', 0.02,
    'Four runs a clock hour. Its last four runs took 10.4, 6.8, 7.9 and 9.2 s (cron.job_run_details, 2026-12-30 03:27 to 03:42 UTC), so an hour costs about 34 s, 1% of the day. A run that fails leaves the last board, and after 50 minutes the reader counts for itself.',
    'migration 20261230061500_card_cabinet_board_resume');
  PERFORM public.job_governor_resume('card-cabinet-board', 'migration 20261230061500_card_cabinet_board_resume',
    'paused for runs of its former five-minute schedule, counted against the budget of the 15-minute one');
END
$resume$;
