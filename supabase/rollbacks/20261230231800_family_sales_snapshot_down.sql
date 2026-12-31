-- Reverse 20261230231800_family_sales_snapshot: every family is assembled inline again, the default limit goes back to 12,000,
-- and the job stops filling the table. The table holds only copies of treemap_family_sales answers, so nothing is lost with it.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DO $patch$
DECLARE
  def text := pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure);
  a integer := position('  -- family_sales_snapshot_v1' IN def);
  b integer := position('  SELECT _sub._val INTO _res FROM (' IN def);
BEGIN
  IF a = 0 THEN RETURN; END IF;
  IF b < a THEN RAISE EXCEPTION 'treemap_family_sales anchors drifted; re-read the function before reversing'; END IF;
  EXECUTE replace(left(def, a - 1) || substr(def, b), 'p_limit integer DEFAULT 15000', 'p_limit integer DEFAULT 12000');
END
$patch$;

DO $jobs$
DECLARE j record;
BEGIN
  IF to_regclass('cron.job') IS NULL THEN RETURN; END IF;
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'refresh-family-sales';
  IF position('treemap_family_sales_snapshot_refresh' IN j.command) > 0 THEN
    PERFORM cron.alter_job(j.jobid, command := replace(j.command,
      ' COMMIT; SET statement_timeout = ''120s''; SELECT public.treemap_family_sales_snapshot_refresh(1000, 90);', ''));
  END IF;
END
$jobs$;

DROP FUNCTION IF EXISTS public.treemap_family_sales_snapshot_refresh(integer, integer);
DROP FUNCTION IF EXISTS public.treemap_family_sales_stored(text, text, integer);
DROP TABLE IF EXISTS public.treemap_family_sales_snapshot;
COMMIT;
