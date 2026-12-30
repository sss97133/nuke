-- card-cabinet-board runs every 15 minutes instead of every five.
--
-- Its first two runs on production took 13.7 s and 8.5 s (2026-12-30). The count itself is 0.95 s; the rest is 11,758 blocks,
-- 92 MB, read again from disk because the cache had dropped them since the last run (EXPLAIN (ANALYZE, BUFFERS), cold then
-- warm). Every five minutes that is up to 4.6% of the day, over the 2% the job is registered for. Every 15 minutes it is
-- 0.9% to 1.5%, and a third of the reading.
--
-- card_cabinets now believes a board of up to 50 minutes, so two missed runs don't send phones back to the slow count.
-- A lot whose car stops being public still leaves at read time.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '15s'
AS $function$
BEGIN
  IF p_live_ids IS NULL AND coalesce(p_hours, 720) = 720 THEN
    RETURN QUERY
      SELECT b.cabinet, b.cabinet_label, b.tier_key, cardinality(o.ids), b.asks, o.ids
        FROM public.card_cabinet_board b
       CROSS JOIN LATERAL (
         SELECT coalesce(array_agg(v.id), '{}') AS ids FROM public.vehicles v
          WHERE v.id = ANY (b.live_ids) AND v.is_public = true AND v.deleted_at IS NULL) o
       WHERE b.as_of > now() - interval '50 minutes'
       ORDER BY CASE WHEN b.cabinet = 0 THEN 9 ELSE b.cabinet END;
    IF FOUND THEN RETURN; END IF;
  END IF;
  RETURN QUERY SELECT * FROM public.card_cabinets_count(p_hours, p_live_ids);
END
$function$;
COMMENT ON FUNCTION public.card_cabinets(integer, uuid[]) IS
  'The feed''s cases (card_dress_tiers.cabinet; 0 = not shelved yet): per case the live lots with their vehicle ids and the asks on the board. The ordinary call reads card_cabinet_board (at most 50 minutes old, public cars checked now); any other call counts through card_cabinets_count.';

DO $job$
DECLARE v_job bigint;
BEGIN
  SELECT jobid INTO STRICT v_job FROM cron.job WHERE jobname = 'card-cabinet-board';
  PERFORM cron.alter_job(job_id := v_job, schedule := '2-59/15 * * * *');
END
$job$;
SELECT public.job_registry_set_budget('card-cabinet-board', 45000, 4, 0.2, interval '1 day', 0.02,
  'Four runs an hour. The first two took 13.7 s and 8.5 s (cron.job_run_details, 2026-12-30), 0.95 s of it counting and the rest reading 92 MB from disk. A run that fails leaves the last board, and after 50 minutes the reader counts for itself.',
  'migration 20261230060000_card_cabinet_board_every_15_minutes');

COMMIT;
