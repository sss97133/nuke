-- bonhams-car-census: once a day, Bonhams' own count of its car department (department.code MOT-CAR) from its search
-- index, written by extract-bonhams-typesense mode car_census as a source_census row (census_method search_index).
-- It runs at 10:30 UTC, before market-source-days (10:47) folds the Sources board's population. Two Typesense reads.
-- Off with:
--   select cron.alter_job(job_id := (select jobid from cron.job where jobname = 'bonhams-car-census'), active := false);
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';

DO $job$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'bonhams-car-census') THEN
    PERFORM cron.schedule('bonhams-car-census', '30 10 * * *', $c$
      SELECT net.http_post(
        url := get_service_url() || '/functions/v1/extract-bonhams-typesense',
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
        body := '{"mode": "car_census"}'::jsonb,
        timeout_milliseconds := 60000
      );
    $c$);
  END IF;
END $job$;

DO $check$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'bonhams-car-census' AND active) THEN
    RAISE EXCEPTION 'bonhams-car-census is not scheduled and active';
  END IF;
END $check$;
COMMIT;
