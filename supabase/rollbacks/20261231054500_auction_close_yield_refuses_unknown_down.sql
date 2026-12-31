-- Undo 20261231054500_auction_close_yield_refuses_unknown.sql: one list, and a name that is not on it runs on without a word (20261126033500).
BEGIN;
SET LOCAL lock_timeout = '5s';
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
    RETURN false;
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
  'True while the named cron job must skip a run because monitored auctions are closing (rule row platform_config auction_close_yield). Called in the job command as WHERE NOT auction_close_yield(job).';
UPDATE public.platform_config SET updated_at = now(), config_value = config_value - 'runs_on',
  description = 'Cron jobs listed here skip a run while a monitored auction ends within minutes_before_end, ended under minutes_after_end ago, or is in soft close (ended under soft_close_max_minutes ago). Read by public.auction_close_yield(job).'
 WHERE config_key = 'auction_close_yield';
COMMIT;
