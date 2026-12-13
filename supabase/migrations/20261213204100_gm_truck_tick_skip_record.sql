-- gm_truck_tick_skip_record (20261213204100): a decode tick that yields is written down.
--
-- gm_truck_nomenclature_tick_v1 (20261213171300) returns {"skipped": ...} without touching gm_truck_decode_state
-- when the disk is busy or another tick holds the lock, and cron records that run as "succeeded". On production
-- 2026-12-13 17:22Z-18:42Z about half the ticks yielded (0.1-0.3 s runs); a fold that yields every time reads as a
-- healthy job with a stale last_tick_at and nothing else to tell the two apart.
--
-- Changed: gm_truck_decode_state gains last_work_at, last_skip_at, last_skip_reason, skips_since_work, skips_total.
-- New: gm_truck_tick_record_v1(jsonb) folds one tick result into those columns; gm_truck_nomenclature_tick_run_v1
-- runs the tick and records it. The job gm-truck-nomenclature-decode calls the run function (same minutes, same
-- timeouts). The tick itself, the rules and vehicle_nomenclature are not changed.
-- Read it: SELECT last_work_at, last_skip_at, last_skip_reason, skips_since_work, skips_total FROM gm_truck_decode_state;
-- Revert: point the job back at gm_truck_nomenclature_tick_v1(300, 4000) and drop the two functions; the columns stay.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.gm_truck_decode_state
  ADD COLUMN IF NOT EXISTS last_work_at timestamptz,
  ADD COLUMN IF NOT EXISTS last_skip_at timestamptz,
  ADD COLUMN IF NOT EXISTS last_skip_reason text,
  ADD COLUMN IF NOT EXISTS skips_since_work integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS skips_total bigint NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.gm_truck_decode_state.last_work_at IS 'When a tick last ran its decode pass (did not yield).';
COMMENT ON COLUMN public.gm_truck_decode_state.skips_since_work IS
  'Ticks that yielded (disk busy, or another tick held the lock) since last_work_at. A high count with sales_done false is a stalled fold, not a healthy one.';

CREATE OR REPLACE FUNCTION public.gm_truck_tick_record_v1(p_result jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE n integer;
BEGIN
  IF p_result IS NULL OR jsonb_typeof(p_result) <> 'object' THEN
    RAISE EXCEPTION 'gm_truck_tick_record_v1: a tick result object is required';
  END IF;
  -- never wait on a working tick's row lock: it is recording its own progress
  PERFORM 1 FROM public.gm_truck_decode_state WHERE id FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN p_result || jsonb_build_object('recorded', false); END IF;
  IF p_result ? 'skipped' THEN
    UPDATE public.gm_truck_decode_state
       SET last_skip_at = now(), last_skip_reason = left(p_result ->> 'skipped', 200),
           skips_since_work = skips_since_work + 1, skips_total = skips_total + 1
     WHERE id RETURNING skips_since_work INTO n;
  ELSE
    UPDATE public.gm_truck_decode_state SET last_work_at = now(), skips_since_work = 0 WHERE id RETURNING skips_since_work INTO n;
  END IF;
  RETURN p_result || jsonb_build_object('recorded', n IS NOT NULL, 'skips_since_work', n);
END;
$fn$;
COMMENT ON FUNCTION public.gm_truck_tick_record_v1(jsonb) IS
  'gm_truck_tick_skip_record: folds one gm_truck_nomenclature_tick_v1 result into gm_truck_decode_state: a {"skipped": reason} result raises skips_since_work / skips_total and stamps last_skip_at + reason; any other result stamps last_work_at and zeroes skips_since_work. Never waits on a row a working tick holds.';

CREATE OR REPLACE FUNCTION public.gm_truck_nomenclature_tick_run_v1(p_limit integer DEFAULT 300, p_walk integer DEFAULT 4000)
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
  SELECT public.gm_truck_tick_record_v1(public.gm_truck_nomenclature_tick_v1(p_limit, p_walk))
$fn$;
COMMENT ON FUNCTION public.gm_truck_nomenclature_tick_run_v1(integer, integer) IS
  'gm_truck_tick_skip_record: what the job gm-truck-nomenclature-decode runs: one gm_truck_nomenclature_tick_v1 pass, then its result recorded by gm_truck_tick_record_v1 (a yield is counted, not silent).';

REVOKE ALL ON FUNCTION public.gm_truck_tick_record_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_tick_record_v1(jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.gm_truck_nomenclature_tick_run_v1(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_nomenclature_tick_run_v1(integer, integer) TO service_role;

COMMIT;

SELECT cron.schedule('gm-truck-nomenclature-decode', '2-59/5 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '25s'; SET lock_timeout = '2s'; SELECT public.gm_truck_nomenclature_tick_run_v1(300, 4000);$c$);
