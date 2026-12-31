-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_fold_quiet_minute -f this-file.sql
-- Contract for 20261231053500_ownership_fold_quiet_minute.sql, on top of the half pages' contract. Synthetic rows only.
--   * still one job with the same command, six runs an hour as its budget says, none of them in a minute that ends in 7;
--   * applying twice changes nothing; the undo gives back the schedule and the command word for word.
\ir test_ownership_fold_half_pages.sql
CREATE TEMP TABLE _minute_before AS SELECT schedule, command FROM cron.job WHERE jobname = 'fold-ownership-periods';
\ir ../migrations/20261231053500_ownership_fold_quiet_minute.sql
\ir ../migrations/20261231053500_ownership_fold_quiet_minute.sql
SELECT pg_temp.ok('one job, the same command, other minutes', (SELECT count(*) = 1 AND bool_and(j.command = b.command AND j.schedule <> b.schedule) FROM cron.job j, _minute_before b));
SELECT pg_temp.ok('six runs an hour, ten minutes apart, each in a minute that ends in 5', (SELECT array_agg(m::int ORDER BY m::int) = ARRAY[5, 15, 25, 35, 45, 55]
  FROM cron.job j, unnest(string_to_array(split_part(j.schedule, ' ', 1), ',')) m WHERE j.jobname = 'fold-ownership-periods')
  AND (SELECT max_runs_per_hour = 6 FROM public.job_registry WHERE jobname = 'fold-ownership-periods'));
\ir ../rollbacks/20261231053500_ownership_fold_quiet_minute_down.sql
SELECT pg_temp.ok('the undo gives back the schedule and the command word for word', (SELECT count(*) = 1 AND bool_and(j.command = b.command AND j.schedule = b.schedule) FROM cron.job j, _minute_before b));
\ir ../migrations/20261231053500_ownership_fold_quiet_minute.sql
SELECT pg_temp.ok('done: a quiet minute', (SELECT schedule LIKE '5,15,%' FROM cron.job WHERE jobname = 'fold-ownership-periods'));
