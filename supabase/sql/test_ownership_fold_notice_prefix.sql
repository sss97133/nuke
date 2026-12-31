-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_fold_notice_prefix -f this-file.sql
-- Contract for 20261231062700_ownership_fold_notice_prefix.sql, on top of the quiet minute's contract. Synthetic rows only.
--   * still one job, the same schedule, and the same command behind the prefix;
--   * the command starts with the prefix v_cron_notice_risk looks for, so the job is no risk row;
--   * applying twice changes nothing; the undo gives back the command word for word.
\ir test_ownership_fold_quiet_minute.sql
CREATE TEMP TABLE _prefix_before AS SELECT schedule, command FROM cron.job WHERE jobname = 'fold-ownership-periods';
\ir ../migrations/20261231062700_ownership_fold_notice_prefix.sql
\ir ../migrations/20261231062700_ownership_fold_notice_prefix.sql
SELECT pg_temp.ok('one job, the same schedule, the same command behind the prefix', (SELECT count(*) = 1
  AND bool_and(j.schedule = b.schedule AND j.command = 'SET client_min_messages = error; ' || b.command) FROM cron.job j, _prefix_before b WHERE j.jobname = 'fold-ownership-periods'));
SELECT pg_temp.ok('the prefix v_cron_notice_risk excludes', (SELECT command ~* '^\s*set\s+client_min_messages' FROM cron.job WHERE jobname = 'fold-ownership-periods'));
SELECT pg_temp.ok('the command before had no prefix (the real fault)', (SELECT command !~* '^\s*set\s+client_min_messages' FROM _prefix_before));
\ir ../rollbacks/20261231062700_ownership_fold_notice_prefix_down.sql
SELECT pg_temp.ok('the undo gives back the command word for word', (SELECT count(*) = 1 AND bool_and(j.command = b.command AND j.schedule = b.schedule) FROM cron.job j, _prefix_before b WHERE j.jobname = 'fold-ownership-periods'));
\ir ../migrations/20261231062700_ownership_fold_notice_prefix.sql
SELECT pg_temp.ok('done: prefixed', (SELECT command LIKE 'SET client_min_messages = error; %' FROM cron.job WHERE jobname = 'fold-ownership-periods'));
