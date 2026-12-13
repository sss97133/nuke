-- Disposable PG17 cron stub. No job is scheduled or invoked.
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('cron.job') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable contract database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text, command text, active boolean, edits int DEFAULT 0);
CREATE FUNCTION cron.alter_job(jobid bigint, schedule text) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  UPDATE cron.job j SET schedule=$2,edits=j.edits+1 WHERE j.jobid=$1
$$;
INSERT INTO cron.job(jobid,jobname,schedule,command,active) VALUES
  (11,'classified-asks-live-fold','3-59/10 * * * *',
    $job$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.classified_asks_live_refold()$job$,false),
  (12,'other-job','3-59/10 * * * *','unchanged',true);
-- Mirror the managed extension. Its owner grants SELECT and the routine,
-- not UPDATE on the catalog (including row-locking reads).
CREATE ROLE offset_deployer NOLOGIN;
GRANT USAGE ON SCHEMA cron TO offset_deployer;
GRANT SELECT ON cron.job TO offset_deployer;
GRANT EXECUTE ON FUNCTION cron.alter_job(bigint,text) TO offset_deployer;
SET ROLE offset_deployer;
DO $$ BEGIN
  ASSERT NOT has_table_privilege('cron.job','UPDATE');
END $$;
\ir ../migrations/20261213051647_classified_refresh_offset.sql
\ir ../migrations/20261213051647_classified_refresh_offset.sql
DO $$ BEGIN
  ASSERT (SELECT NOT active AND schedule='7-59/10 * * * *' AND edits=1
           AND md5(command)='40178cc4bc2c34abe53fe7d5757e46e6' FROM cron.job WHERE jobid=11);
  ASSERT (SELECT active AND schedule='3-59/10 * * * *' AND edits=0 AND command='unchanged' FROM cron.job WHERE jobid=12);
END $$;
RESET ROLE;
