-- vehicle-sale-carry takes 300 cars a run instead of 60.
-- Measured 2026-12-25: 60 queued cars took 0.9 to 1.3 s (cron.job_run_details, runs 05:03Z to 05:18Z) while the
-- queue stood at 3,243 rows, about 4.5 hours of work at 60 a run. 300 is about 6 s, inside the 45 s budget.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

DO $$
DECLARE
  v_job bigint;
BEGIN
  SELECT jobid INTO v_job FROM cron.job WHERE jobname = 'vehicle-sale-carry';
  IF v_job IS NULL THEN
    RAISE NOTICE 'vehicle-sale-carry is not scheduled here; nothing to change';
    RETURN;
  END IF;
  PERFORM cron.alter_job(v_job, command := $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '3s'; SELECT public.vehicle_sale_carry_tick(300, 1000) WHERE NOT public.auction_close_yield('vehicle-sale-carry');$cmd$);
END $$;
