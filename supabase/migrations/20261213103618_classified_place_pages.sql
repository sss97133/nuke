-- Revert before the fair-turns rollback with supabase/rollbacks/20261213103618_classified_place_pages_down.sql
-- Test with python3 scripts/ci/test-classified-fold-receipts.py
-- Same location evidence, job, privileges and budget. Progress moves only with a committed fold.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $drain$
DECLARE
  stage regprocedure := 'public.classified_asks_live_refold_stage(boolean)'::regprocedure;
  src text;
  previous constant text := $old$  -- Place drain: fold rows without a point whose own listing has one in vehicle_place_search (same URL, as the compute
  -- reads it), oldest folded first. A re-folded row gains its point and leaves this set.
  v_drain_ids := ARRAY(SELECT f.vehicle_id FROM public.classified_asks_live f
                        JOIN public.vehicle_place_search p ON p.vehicle_id = f.vehicle_id AND p.is_public IS TRUE
                          AND p.lat IS NOT NULL AND p.listing_url = f.card->>'url'
                        WHERE f.latitude IS NULL AND NOT (f.vehicle_id = ANY (coalesce(v_ids, '{}')))
                        ORDER BY f.folded_at, f.vehicle_id LIMIT v_drain);$old$;
  replacement constant text := $new$  -- Bound the *inspection*, including when none of the places match.
  -- Freeze each pass so new tail arrivals cannot prevent a wrap to the head.
  v_drain_ids := '{}';
  IF v_drain > 0 THEN
    DECLARE
      after_at timestamptz := coalesce((st->>'drain_after_at')::timestamptz, '-infinity');
      after_id uuid := coalesce((st->>'drain_after_id')::uuid, '00000000-0000-0000-0000-000000000000');
      stop_at timestamptz := coalesce((st->>'drain_stop_at')::timestamptz, now());
      examined int;
      tail_at timestamptz;
      tail_id uuid;
    BEGIN
      WITH page AS MATERIALIZED (
        SELECT f.folded_at, f.vehicle_id, f.card->>'url' AS url
        FROM public.classified_asks_live f
        WHERE f.latitude IS NULL AND (f.folded_at, f.vehicle_id) > (after_at, after_id)
          AND f.folded_at <= stop_at
        ORDER BY f.folded_at, f.vehicle_id LIMIT v_drain
      ), tail AS (
        SELECT folded_at, vehicle_id FROM page ORDER BY folded_at DESC, vehicle_id DESC LIMIT 1
      )
      SELECT (SELECT count(*) FROM page), (SELECT folded_at FROM tail), (SELECT vehicle_id FROM tail),
             ARRAY(SELECT q.vehicle_id FROM page q
                   JOIN LATERAL (
                     SELECT 1 FROM public.vehicle_place_search p
                     WHERE p.vehicle_id = q.vehicle_id AND p.is_public IS TRUE
                       AND p.lat IS NOT NULL AND p.listing_url = q.url LIMIT 1
                   ) found_place ON true
                   WHERE NOT (q.vehicle_id = ANY (coalesce(v_ids, '{}')))
                   ORDER BY q.folded_at, q.vehicle_id)
        INTO examined, tail_at, tail_id, v_drain_ids;
      st := st || jsonb_build_object('last_place_examined', examined);
      IF examined < v_drain THEN
        st := st - 'drain_after_at' - 'drain_after_id' - 'drain_stop_at';
      ELSE
        st := st || jsonb_build_object('drain_after_at', tail_at, 'drain_after_id', tail_id,
                                       'drain_stop_at', stop_at);
      END IF;
    END;
  ELSE
    st := st || jsonb_build_object('last_place_examined', 0);
  END IF;$new$;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid = stage AND NOT prosecdef
    AND provolatile = 'v' AND proconfig = ARRAY['search_path=public, pg_temp']
    AND pg_get_userbyid(proowner) = 'postgres';
  IF md5(src) = '91fe7a8a1812ba37c83ffe1d3936d6a1' THEN RETURN; END IF;
  IF md5(src) <> 'fbbcee36dc0f84385f8a479738c22e4e'
     OR md5(replace(src, previous, replacement)) <> '91fe7a8a1812ba37c83ffe1d3936d6a1' THEN
    RAISE EXCEPTION 'Classified stage drifted before changing place inspection';
  END IF;
  EXECUTE replace(pg_get_functiondef(stage), previous, replacement);
END
$drain$;
COMMIT;
