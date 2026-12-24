-- Schedules the held-VIN merges (one car, two pages, one VIN) and a watch on both halves.
--
-- WHY. field_evidence_files_held_vin_pair files a pair when a listing states a VIN another vehicle holds. Reading and merging
-- those pairs ran by hand only. fold_held_vin_pairs(true, n) on a timer would jam: a pair it cannot merge stays approved at the
-- head of the walk (45 of the first 50 on 2026-12-24). held_vin_read_batch has the same head (5 readable in the first 20).
--
-- WHAT. No existing function changes: the verdict, the 0.90 gate and the approved-proposal rule are untouched.
--   1. held_vin_walk: where each walk ('fold', 'read') stands and when it last got all the way round. Ids are random, so a new
--      pair can land behind the place; the next lap takes it.
--   2. held_vin_fold_tick(n): the next n approved pairs, one call of fold_held_vin_pairs each, then the place moves on.
--      A holder that 3 or more pairs from the last 30 days name (merged ones count) is left for a person: a wrong VIN
--      gathers cars. 1,050 of 9,255 holders had 3 or more on 2026-12-24.
--   3. cron fold-held-vin-pairs, every 5 minutes, 10 pairs; it stands still while lots close.
--   4. held_vin_read_lap_done(): the reader on the owner's Mac (scripts/data/ebay-relist-read-tick.sh) reports a finished lap.
--   5. held_vin_walk_watch() and its cron, every 6 hours: fails when either walk has not got round for 36 hours.
-- Short serials and deleted holders are not scheduled here.
--
-- STOP. SELECT cron.unschedule('fold-held-vin-pairs');   One merge back: unmerge_vehicle(proposal, reason).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.held_vin_walk (
  walk text PRIMARY KEY CHECK (walk IN ('fold', 'read')),
  place uuid,
  lap_started_at timestamptz NOT NULL DEFAULT now(),
  lap jsonb NOT NULL DEFAULT '{}'::jsonb,
  last_lap_finished_at timestamptz,
  last_lap jsonb
);
COMMENT ON TABLE public.held_vin_walk IS
  'Where the scheduled held-VIN reader and merger stand in merge_proposals (place = last proposal id passed), and the counts of the current and last full lap. Written by held_vin_fold_tick and held_vin_read_lap_done.';
ALTER TABLE public.held_vin_walk ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.held_vin_walk FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.held_vin_walk TO service_role;
INSERT INTO public.held_vin_walk (walk) VALUES ('fold'), ('read') ON CONFLICT (walk) DO NOTHING;

CREATE OR REPLACE FUNCTION public.held_vin_fold_tick(p_max integer DEFAULT 10)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE
  w record; q record; r jsonb; v_before uuid; v_named int; v_seen int := 0; v_place uuid; v_lap jsonb; v_why text;
  v_merged int := 0; v_skipped int := 0; v_crowded int := 0; v_whys jsonb := '{}';
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  SELECT * INTO w FROM held_vin_walk WHERE walk = 'fold' FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('busy', true); END IF;
  v_place := w.place;
  -- the pick of fold_held_vin_pairs; the row lock held here means its own SKIP LOCKED never passes over the pair
  FOR q IN
    SELECT m.id, CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_b_id ELSE m.vehicle_a_id END AS holder
      FROM merge_proposals m JOIN vehicles d ON d.id = CASE WHEN m.preferred_primary = 'B' THEN m.vehicle_a_id ELSE m.vehicle_b_id END AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND m.id > coalesce(w.place, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_place := q.id;
    SELECT count(*) INTO v_named FROM (
      SELECT m.id FROM merge_proposals m WHERE m.vehicle_a_id = q.holder AND m.preferred_primary IS DISTINCT FROM 'B'
         AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.status IN ('approved', 'executed') AND m.created_at > now() - interval '30 days'
      UNION ALL
      SELECT m.id FROM merge_proposals m WHERE m.vehicle_b_id = q.holder AND m.preferred_primary = 'B'
         AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.status IN ('approved', 'executed') AND m.created_at > now() - interval '30 days') x;
    IF v_named >= 3 THEN v_crowded := v_crowded + 1; CONTINUE; END IF;
    SELECT m.id INTO v_before FROM merge_proposals m WHERE m.id < q.id ORDER BY m.id DESC LIMIT 1;
    r := fold_held_vin_pairs(true, 1, v_before);
    IF (r ->> 'last')::uuid IS DISTINCT FROM q.id THEN RAISE EXCEPTION 'fold took % when asked for %', r ->> 'last', q.id; END IF;
    v_merged := v_merged + jsonb_array_length(r -> 'merged');
    IF jsonb_array_length(r -> 'skipped') > 0 THEN
      v_skipped := v_skipped + 1; v_why := left(r -> 'skipped' -> 0 ->> 'why', 80);
      v_whys := v_whys || jsonb_build_object(v_why, coalesce((v_whys ->> v_why)::int, 0) + 1);
    END IF;
  END LOOP;
  v_lap := jsonb_build_object('seen', coalesce((w.lap ->> 'seen')::int, 0) + v_seen, 'merged', coalesce((w.lap ->> 'merged')::int, 0) + v_merged,
    'skipped', coalesce((w.lap ->> 'skipped')::int, 0) + v_skipped, 'crowded', coalesce((w.lap ->> 'crowded')::int, 0) + v_crowded);
  IF v_seen < p_max THEN
    UPDATE held_vin_walk SET place = NULL, lap_started_at = now(), lap = '{}', last_lap_finished_at = now(), last_lap = v_lap WHERE walk = 'fold';
  ELSE
    UPDATE held_vin_walk SET place = v_place, lap = v_lap WHERE walk = 'fold';
  END IF;
  RETURN jsonb_build_object('seen', v_seen, 'merged', v_merged, 'skipped', v_skipped, 'why', v_whys, 'crowded', v_crowded, 'lap_finished', v_seen < p_max);
END $fn$;
COMMENT ON FUNCTION public.held_vin_fold_tick(integer) IS
  'Merges the next approved held-VIN pairs through fold_held_vin_pairs, one at a time, and keeps its place in held_vin_walk so a pair that cannot merge never blocks the ones after it. Leaves a holder named by 3 or more pairs in 30 days alone. Run by cron fold-held-vin-pairs.';

CREATE OR REPLACE FUNCTION public.held_vin_read_lap_done(p_tally jsonb DEFAULT '{}'::jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
  UPDATE held_vin_walk SET lap_started_at = now(), last_lap_finished_at = now(), last_lap = coalesce(p_tally, '{}'::jsonb) WHERE walk = 'read';
$fn$;
COMMENT ON FUNCTION public.held_vin_read_lap_done(jsonb) IS
  'The held-VIN reader (scripts/data/fold-ebay-relists.mjs read --held-vin) reports that it reached the end of the filed pairs. The tally is of its last run only.';

CREATE OR REPLACE FUNCTION public.held_vin_walk_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v_late text;
BEGIN
  SELECT string_agg(format('%s (last full lap %s)', walk, coalesce(to_char(last_lap_finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'never')), ', ' ORDER BY walk)
    INTO v_late FROM held_vin_walk WHERE coalesce(last_lap_finished_at, lap_started_at) < now() - interval '36 hours';
  IF v_late IS NOT NULL THEN
    RAISE EXCEPTION 'held-VIN walk behind: % (read = the Mac job ag.nuke.ebay-relist-read, log ~/nuke-logs/ebay-relist-read/launchd.log; fold = cron fold-held-vin-pairs)', v_late;
  END IF;
  RETURN (SELECT jsonb_object_agg(walk, jsonb_build_object('last_lap_finished_at', last_lap_finished_at, 'last_lap', last_lap)) FROM held_vin_walk);
END $fn$;
COMMENT ON FUNCTION public.held_vin_walk_watch() IS
  'Fails when the scheduled held-VIN reader or merger has not got all the way round its pairs for 36 hours. Reads only. Run by cron held-vin-walk-watch.';

REVOKE ALL ON FUNCTION public.held_vin_fold_tick(integer), public.held_vin_read_lap_done(jsonb), public.held_vin_walk_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.held_vin_fold_tick(integer), public.held_vin_read_lap_done(jsonb), public.held_vin_walk_watch() TO service_role;

UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["fold-held-vin-pairs"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'fold-held-vin-pairs';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('fold-held-vin-pairs', '1-59/5 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.held_vin_fold_tick(10) WHERE NOT public.auction_close_yield('fold-held-vin-pairs');$cmd$);
    PERFORM cron.schedule('held-vin-walk-watch', '41 */6 * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.held_vin_walk_watch();$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('fold-held-vin-pairs', 'skylar',
  'Merges a page whose listing states a VIN another vehicle holds into that vehicle, for pairs with an approved merge_proposals row only, so one car keeps one public page.',
  30000, 12, 0.10, interval '1 hour', 0.05,
  'fold-held-vin-pairs: same merge path as fold-ebay-relists, about 0.5 s a merge (120 in the minute 2026-12-23 09:36Z), so 10 a call is about 5 s; budget is six times that.',
  'migration 20261225023000_schedule_held_vin_fold', false, 3,
  'supabase/migrations/20261225023000_schedule_held_vin_fold.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'fold-held-vin-pairs');

SELECT public.job_registry_register('held-vin-walk-watch', 'skylar',
  'Fails when the held-VIN reader or merger has not got all the way round its pairs for 36 hours, so a jammed or stopped walk is seen.',
  5000, 1, 0.34, interval '1 day', 0.01,
  'held-vin-walk-watch: reads a two-row table.',
  'migration 20261225023000_schedule_held_vin_fold', true, 3,
  'supabase/migrations/20261225023000_schedule_held_vin_fold.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'held-vin-walk-watch');

COMMIT;
