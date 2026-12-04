-- make_sweep_unresolved_index_v1: a partial index on the vehicles make-resolve-sweep reads, and a smaller tick.
--
-- WHY. make-resolve-sweep (20261204011700, every 2 min, 500 a run, 10 s budget) failed 6 of its first 8 runs
-- (01:29-01:43Z 2026-12-04) with a statement timeout, mostly in the tick's first statement:
--   SELECT id FROM vehicles WHERE canonical_make_id IS NULL AND deleted_at IS NULL AND nullif(btrim(make),'') IS NOT NULL
--     AND id > <cursor> ORDER BY id LIMIT 500
-- The plan is a vehicles_pkey range scan with the three tests as a heap filter: about 22 heap rows fetched per
-- unresolved row (74k of 1.6M). Measured 2026-12-04 ~01:50Z: 500 rows in 4,361 ms; 150 rows from 1,859 ms to over
-- 10 s depending on which heap pages were cold. The writer itself (resync_vehicle_canonical_make(uuid[], false))
-- took 364 ms for 500 ids. Cutting the batch does not bound a cold scan; an index does.
--
-- WHAT.
--   1. idx_vehicles_make_unresolved: btree (id) WHERE the tick's three tests, built CONCURRENTLY (two passes over the
--      2.4 GB vehicles heap, once; no lots close 01:00-05:00Z 2026-12-04 per monitored_auctions). Size: the ~74k
--      unresolved rows, shrinking as the sweep resolves them. The tick reads it in id order.
--   2. resync_vehicle_canonical_make_tick: the cursor test becomes id > coalesce(cursor, nil uuid) (one range condition,
--      no OR), default batch 300.
--   3. Job make-resolve-sweep: every minute, 300 a run (one pass over ~74k rows in about 4 h).
-- Tables touched: vehicles (one index). No rows change here.
-- REVERT: DROP INDEX CONCURRENTLY public.idx_vehicles_make_unresolved; re-run 20261204011700's tick and schedule.
SET lock_timeout = '300s';
SET statement_timeout = '900s';
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_make_unresolved
  ON public.vehicles USING btree (id)
  WHERE canonical_make_id IS NULL AND deleted_at IS NULL AND nullif(btrim(make), '') IS NOT NULL;
-- a failed concurrent build leaves an INVALID index that IF NOT EXISTS would then skip: refuse it
DO $valid$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indexrelid = to_regclass('public.idx_vehicles_make_unresolved')
                   AND i.indisvalid AND i.indisready) THEN
    RAISE EXCEPTION 'idx_vehicles_make_unresolved is missing or invalid; DROP INDEX CONCURRENTLY it and re-run';
  END IF;
END
$valid$;

SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.resync_vehicle_canonical_make_tick(p_n integer DEFAULT 300)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer CONSTANT text := 'resync_vehicle_canonical_make';
  v_after uuid;
  v_pass integer;
  v_ids uuid[];
  v_r jsonb;
BEGIN
  IF p_n IS NULL OR p_n < 1 OR p_n > 1000 THEN
    RAISE EXCEPTION 'resync_vehicle_canonical_make_tick: n between 1 and 1000';
  END IF;
  SELECT after_id, pass INTO v_after, v_pass FROM public.listing_place_writer_cursors WHERE writer = c_writer FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO public.listing_place_writer_cursors (writer) VALUES (c_writer) RETURNING after_id, pass INTO v_after, v_pass;
  END IF;

  -- make_sweep_unresolved_index_v1: these three tests are idx_vehicles_make_unresolved's predicate; one range test on id
  SELECT array_agg(s.id ORDER BY s.id) INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
     WHERE v.canonical_make_id IS NULL AND v.deleted_at IS NULL AND nullif(btrim(v.make), '') IS NOT NULL
       AND v.id > coalesce(v_after, '00000000-0000-0000-0000-000000000000'::uuid)
     ORDER BY v.id LIMIT p_n) s;

  IF v_ids IS NULL THEN
    UPDATE public.listing_place_writer_cursors SET after_id = NULL, pass = pass + 1, last_seen = 0, last_rows = 0, updated_at = now()
     WHERE writer = c_writer;
    RETURN jsonb_build_object('wrapped', true, 'pass', v_pass + 1);
  END IF;

  v_r := public.resync_vehicle_canonical_make(v_ids, true);
  UPDATE public.listing_place_writer_cursors
     SET after_id = v_ids[cardinality(v_ids)], last_seen = (v_r->>'read')::integer, last_rows = (v_r->>'changed')::integer, updated_at = now()
   WHERE writer = c_writer;
  RETURN (v_r - 'samples') || jsonb_build_object('pass', v_pass, 'after_id', v_ids[cardinality(v_ids)]);
END;
$function$;
REVOKE ALL ON FUNCTION public.resync_vehicle_canonical_make_tick(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resync_vehicle_canonical_make_tick(integer) TO service_role;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'make-resolve-sweep';
    PERFORM cron.schedule('make-resolve-sweep', '* * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '10s'; SET lock_timeout = '5s'; SELECT public.resync_vehicle_canonical_make_tick(300);$job$);
  END IF;
END $cron$;
