-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_fold_half_pages -f this-file.sql
-- Contract for 20261231052500_ownership_fold_half_pages.sql, on top of the job's own contract. Synthetic rows only.
--   * one job as before: same name, same minutes, still stepping aside while auctions close; only the size of its page and the time for them change;
--   * a slow page is the last one of its run, a quick one is followed by another; no car is walked twice or left out;
--   * applying twice changes nothing; the undo gives back the command word for word.
\ir test_ownership_periods_job.sql
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval,
  p_max_daily_db_share numeric, p_budget_basis text, p_actor text) RETURNS void LANGUAGE sql AS $$
  UPDATE public.job_registry SET max_runtime_ms = p_max_runtime_ms, max_runs_per_hour = p_max_runs_per_hour, max_daily_db_share = p_max_daily_db_share, budget_basis = p_budget_basis WHERE jobname = p_jobname $$;
CREATE TEMP TABLE _half_before AS SELECT schedule, command FROM cron.job WHERE jobname = 'fold-ownership-periods';
\ir ../migrations/20261231052500_ownership_fold_half_pages.sql
\ir ../migrations/20261231052500_ownership_fold_half_pages.sql
SELECT pg_temp.ok('one job, the same minutes, another command', (SELECT count(*) = 1 AND bool_and(j.schedule = b.schedule AND j.command <> b.command) FROM cron.job j, _half_before b)
  AND (SELECT count(*) = 1 AND bool_and(max_runtime_ms = 9000 AND max_runs_per_hour = 6 AND max_daily_db_share = 0.015) FROM public.job_registry WHERE jobname = 'fold-ownership-periods'));

-- 230 cars, one sold lot each, on the first walk.
TRUNCATE public.auction_events CASCADE;
INSERT INTO public.vehicles (id, is_public) SELECT pg_temp.u(1, n), true FROM generate_series(1001, 1230) n;
INSERT INTO public.external_identities (id, platform, handle) SELECT pg_temp.u(2, n), 'bat', 'half_' || n FROM generate_series(1001, 1002) n;
SELECT count(pg_temp.lot(n, n, 'half-' || n, 'sold', '2021-08-10 20:00+00', 1001, 1002)) FROM generate_series(1001, 1230) n;
UPDATE public.listing_place_writer_cursors SET after_id = NULL, pass = 0, last_seen = 0 WHERE writer = 'fold_vehicle_ownership_periods';
CREATE FUNCTION pg_temp.held() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.vehicle_ownerships o WHERE o.basis = 'auction_sale' AND o.superseded_at IS NULL AND o.vehicle_id >= pg_temp.u(1, 1001) AND o.vehicle_id <= pg_temp.u(1, 1230) $$;
SELECT public.fold_vehicle_ownership_periods_tick(0, 100) ->> 'walked' AS slow \gset
SELECT pg_temp.ok('no time for another page: a hundred cars', :slow = 100 AND pg_temp.held() = 200);
SELECT command AS half_command FROM cron.job WHERE jobname = 'fold-ownership-periods' \gset
INSERT INTO public.closing_now VALUES (1);
:half_command
SELECT pg_temp.ok('nothing while auctions close', pg_temp.held() = 200);
TRUNCATE public.closing_now;
:half_command
SELECT pg_temp.ok('the job as scheduled goes on from there, page after page, to the end', pg_temp.held() = 460
  AND (SELECT last_seen = 130 AND pass = 1 AND after_id IS NULL FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods'));

\ir ../rollbacks/20261231052500_ownership_fold_half_pages_down.sql
SELECT pg_temp.ok('the undo gives back the command word for word', (SELECT count(*) = 1 AND bool_and(j.schedule = b.schedule AND j.command = b.command) FROM cron.job j, _half_before b));
\ir ../migrations/20261231052500_ownership_fold_half_pages.sql
SELECT pg_temp.ok('done: half pages', (SELECT command ~ 'tick\(6500, 100\)' FROM cron.job WHERE jobname = 'fold-ownership-periods'));
