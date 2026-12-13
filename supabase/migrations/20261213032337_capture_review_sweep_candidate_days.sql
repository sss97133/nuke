-- capture-review-sweep timed out in 12 of 24 runs (2026-12-13 UTC).
-- The plan called capture_day_replan_state before checking for a fresh
-- filing. For refused days the helper could then reread every open set's
-- photo clocks for each filing. Put both cheap filters ahead of the work.
-- Patch only those statements in the live bodies. No job, grant or table
-- changes. See supabase/sql/test_capture_review_sweep_candidate_days.sql.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '5s';

DO $patch$
DECLARE
  sweep constant regprocedure := 'public.capture_set_review_sweep(uuid,integer)'::regprocedure;
  replan constant regprocedure := 'public.capture_day_replan_state(uuid,date)'::regprocedure;
  sweep_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = sweep);
  replan_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = replan);
  new_sweep constant text := '8b99a1ca232e4c8640811887112094fa';
  new_replan constant text := '8fea9b568f20f55a96bd14d1dd4bdb7d';
BEGIN
  IF sweep_hash = new_sweep AND replan_hash = new_replan THEN RETURN; END IF;
  IF sweep_hash IS DISTINCT FROM '9fcea932adfca8d4569c6cbf993d61a7'
     OR replan_hash IS DISTINCT FROM '42378613b6e1dd0904a9c496d1a8eda8' THEN
    RAISE EXCEPTION 'capture_set_review_sweep or capture_day_replan_state drifted, rebase the patch';
  END IF;

  EXECUTE replace(pg_get_functiondef(sweep), $old$    )
    SELECT p.user_id, p.d
    FROM per_day p
    WHERE EXISTS (
            SELECT 1 FROM filed f
            WHERE f.user_id = p.user_id AND f.created_at > p.since
              AND (f.vehicle_id = ANY (coalesce(p.vehs, '{}'::uuid[])) OR f.set_key = ANY (coalesce(p.sets, '{}'::text[]))
                   OR f.day = p.d))
      AND NOT EXISTS (SELECT 1 FROM capture_set_rescore_queue q WHERE q.user_id = p.user_id AND q.day = p.d AND q.done_at IS NULL)
      AND NOT coalesce((capture_day_replan_state(p.user_id, p.d)->>'blocked')::boolean, false)
$old$, $new$    ), candidate_days AS MATERIALIZED (
      -- A filter on per_day can run before either semi/anti join. Only check
      -- replan state for days with a fresh related filing and no queued work.
      SELECT p.user_id, p.d
      FROM per_day p
      WHERE EXISTS (
              SELECT 1 FROM filed f
              WHERE f.user_id = p.user_id AND f.created_at > p.since
                AND (f.vehicle_id = ANY (coalesce(p.vehs, '{}'::uuid[])) OR f.set_key = ANY (coalesce(p.sets, '{}'::text[]))
                     OR f.day = p.d))
        AND NOT EXISTS (SELECT 1 FROM capture_set_rescore_queue q WHERE q.user_id = p.user_id AND q.day = p.d AND q.done_at IS NULL)
      ORDER BY p.d
    )
    SELECT p.user_id, p.d FROM candidate_days p
    WHERE NOT coalesce((capture_day_replan_state(p.user_id, p.d)->>'blocked')::boolean, false)
$new$);

  EXECUTE replace(pg_get_functiondef(replan), $old$  SELECT EXISTS (
           WITH vehs AS (
             SELECT array_agg(DISTINCT r.to_vehicle_id) FILTER (WHERE r.to_vehicle_id IS NOT NULL) a, array_agg(DISTINCT r.set_key) s
             FROM capture_set_review r
             WHERE r.user_id = p_user AND r.status = 'open'
               AND (SELECT (min(v.taken_at) AT TIME ZONE 'America/Los_Angeles')::date FROM vehicle_images v WHERE v.id = ANY (r.image_ids)) = p_day)
           SELECT 1 FROM capture_set_links l
           JOIN filing_run_gate fg ON fg.run_id = l.run_id::text AND fg.passed
           JOIN vehicle_images vi ON vi.id = l.image_id, vehs
           WHERE l.reverted_at IS NULL AND vi.user_id = p_user AND l.created_at > c.at
             AND (l.vehicle_id = ANY (coalesce(vehs.a, '{}'::uuid[])) OR l.set_key = ANY (coalesce(vehs.s, '{}'::text[]))
                  OR (vi.taken_at AT TIME ZONE 'America/Los_Angeles')::date = p_day))
$old$, $new$  -- A same-day filing needs no open review. For a vehicle or session
  -- match, find the related open reviews before reading their photo clocks.
  WITH recent AS MATERIALIZED (
    SELECT l.vehicle_id, l.set_key, (vi.taken_at AT TIME ZONE 'America/Los_Angeles')::date AS day
    FROM capture_set_links l
    JOIN filing_run_gate fg ON fg.run_id = l.run_id::text AND fg.passed
    JOIN vehicle_images vi ON vi.id = l.image_id
    WHERE l.reverted_at IS NULL AND vi.user_id = p_user AND l.created_at > c.at
  ), related_reviews AS MATERIALIZED (
    SELECT r.image_ids
    FROM capture_set_review r
    WHERE r.user_id = p_user AND r.status = 'open'
      AND (r.to_vehicle_id IN (SELECT vehicle_id FROM recent)
           OR r.set_key IN (SELECT set_key FROM recent))
  )
  SELECT EXISTS (SELECT 1 FROM recent WHERE day = p_day)
      OR EXISTS (
        SELECT 1 FROM related_reviews r
        WHERE (SELECT (min(v.taken_at) AT TIME ZONE 'America/Los_Angeles')::date
               FROM vehicle_images v WHERE v.id = ANY (r.image_ids)) = p_day)
$new$);

  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = sweep) IS DISTINCT FROM new_sweep
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid = replan) IS DISTINCT FROM new_replan THEN
    RAISE EXCEPTION 'capture review sweep patch did not produce the tested bodies';
  END IF;
END $patch$;
COMMIT;
