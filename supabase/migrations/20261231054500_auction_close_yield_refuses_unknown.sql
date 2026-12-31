-- auction_close_yield refuses a job that is on neither of its lists.
--
-- Defect, found live on 2026-12-30. A cron command asks "WHERE NOT auction_close_yield('<job>')" so that the job waits while auctions close. The reader answered no for
-- a name that is not in the rule row's jobs, and nothing said so: nine active jobs asked, were never listed and never waited. market-stats-cache-refresh says in its own
-- migration that it "yields to auction close" (20261202203000), and popup-source-intel-refresh was then built "like" it (20261213145300).
-- Fix: the rule row gets a second list, runs_on: names that ask and are told to run on. Every name that asks today, in a cron command or inside a function, and is not in jobs goes there, so no
-- job changes what it does. A name on neither list raises, as a missing rule row always has: a new job turns red on its first run, with the reason, instead of running through the closings.
-- Not a ruling that these nine should wait: between 16 and 22 UTC they use about 2% of one processor together, and the day's new listings need some of them.
-- Contract: supabase/sql/test_auction_close_yield_refuses_unknown.sql. Undo: supabase/rollbacks/20261231054500_auction_close_yield_refuses_unknown_down.sql
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
UPDATE public.platform_config c SET updated_at = now(),
  description = 'Cron jobs in jobs skip a run while a monitored auction ends within minutes_before_end, ended under minutes_after_end ago, or is in soft close (ended under soft_close_max_minutes ago). Jobs in runs_on ask too and are told to run on. A job in neither is refused. Read by public.auction_close_yield(job).',
  config_value = c.config_value || jsonb_build_object('runs_on', (
    SELECT coalesce(jsonb_agg(n.name ORDER BY n.name), '[]'::jsonb) FROM (
      SELECT m[1] AS name FROM (SELECT j.command AS body FROM cron.job j
        UNION ALL SELECT p.prosrc FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosrc LIKE '%auction_close_yield%') b, LATERAL regexp_matches(b.body, 'auction_close_yield\(''([^'']+)''\)', 'g') m
      UNION SELECT 'backfill-metric-drain'   -- asked through the API by a script of 2026-12-23, by hand
      UNION SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(c.config_value -> 'runs_on') = 'array' THEN c.config_value -> 'runs_on' ELSE '[]'::jsonb END)
    ) n WHERE NOT (c.config_value -> 'jobs') ? n.name))
 WHERE c.config_key = 'auction_close_yield' AND jsonb_typeof(c.config_value -> 'jobs') = 'array';

CREATE OR REPLACE FUNCTION public.auction_close_yield(p_job text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $f$
DECLARE
  r jsonb := (SELECT config_value FROM public.platform_config WHERE config_key = 'auction_close_yield');
  v_before integer;
  v_after integer;
  v_soft integer;
BEGIN
  IF r IS NULL OR jsonb_typeof(r -> 'jobs') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'auction_close_yield: rule row platform_config auction_close_yield is missing or has no jobs array';
  END IF;
  IF NOT (r -> 'jobs') ? p_job THEN
    IF coalesce((r -> 'runs_on') ? p_job, false) THEN
      RETURN false;
    END IF;
    RAISE EXCEPTION 'auction_close_yield: job % is on neither list of the rule row platform_config auction_close_yield. Add it to jobs (it waits while auctions close) or to runs_on (it does not).', coalesce(p_job, '(none)');
  END IF;
  v_before := CASE WHEN r ->> 'minutes_before_end' ~ '^\d{1,3}$' THEN (r ->> 'minutes_before_end')::integer END;
  v_after := CASE WHEN r ->> 'minutes_after_end' ~ '^\d{1,3}$' THEN (r ->> 'minutes_after_end')::integer END;
  v_soft := CASE WHEN r ->> 'soft_close_max_minutes' ~ '^\d{1,3}$' THEN (r ->> 'soft_close_max_minutes')::integer END;
  IF v_before IS NULL OR v_after IS NULL OR v_soft IS NULL THEN
    RAISE EXCEPTION 'auction_close_yield: rule row needs minutes_before_end, minutes_after_end and soft_close_max_minutes as whole minutes';
  END IF;
  RETURN EXISTS (
    SELECT 1 FROM public.monitored_auctions m
     WHERE m.is_live
       AND ((m.auction_end_time > now() - make_interval(mins => v_after)
             AND m.auction_end_time <= now() + make_interval(mins => v_before))
         OR (m.is_in_soft_close AND m.auction_end_time > now() - make_interval(mins => v_soft))));
END
$f$;
COMMENT ON FUNCTION public.auction_close_yield(text) IS
  'True while the named cron job must skip a run because monitored auctions are closing (rule row platform_config auction_close_yield: jobs wait, runs_on do not; a name on neither list raises). Called in the job command as WHERE NOT auction_close_yield(job).';

-- Every active job and every function that asks gets an answer: checked here, so that this either lands whole or not at all.
DO $$ DECLARE v text; BEGIN
  FOR v IN SELECT DISTINCT m[1] FROM (SELECT j.command AS body FROM cron.job j WHERE j.active
      UNION ALL SELECT p.prosrc FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosrc LIKE '%auction_close_yield%') b, LATERAL regexp_matches(b.body, 'auction_close_yield\(''([^'']+)''\)', 'g') m LOOP
    PERFORM public.auction_close_yield(v);
  END LOOP;
END $$;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
