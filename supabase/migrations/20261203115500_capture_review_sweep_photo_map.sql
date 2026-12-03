-- 20261203115500 capture_review_sweep_photo_map
-- Function-only. capture_set_review_sweep (job capture-review-sweep, hourly :52, 55 s budget) reads each photo row once
-- per run, in heap order, and drops the quadratic coverage test. Same rows resolved, noted and re-armed.
--
-- Defect (prod, 2026-12-03, read-only EXPLAIN ANALYZE of each step; cron.job_run_details). The job ran 14-26 s through
-- 2026-12-02 15:52Z, then 42-55 s, and 7 of the 18 runs since 17:52Z were cancelled at 55 s. 2,584 open reviews hold
-- 11,779 photo slots (10,406 photos), one user.
--   step 1 (superseded) 18.4 s: 1,616 still-unfiled photos x every open review of the user, unnested per probe
--     (2,629,010 unnest rows) = 11.5 s; 1,603 vehicle_images primary-key probes at 4.2 ms each (cold heap) = 6.7 s.
--   step 2 (nothing left unfiled) 2.0 s: 2,598 more primary-key probes.
--   step 3 (re-arm) 16.5 s: the day of each open row (min taken_at of its photos) is computed twice per row (open_rows is
--     inlined into a filter and the select list: 2 x 2,584 subqueries, 7.3 s); the filing EXISTS re-sorts the 2,414 gated
--     links and probes vehicle_images for each (4.2 s), and looks up the day's last plan 520,608 times.
-- Photo rows of this user are scattered over the 60 GB heap: one primary-key probe is one random read. A bitmap scan of
-- the user's photos reads the same heap in block order: 32,554 rows, 8,827 blocks read, 1.04 s (prod 2026-12-03).
--
-- Fix (rows and semantics unchanged):
--   * pg_temp.csr_photo(id, user_id, vehicle_id, taken_at): the photos of every user with an open review in scope, read
--     once per run by user (EXECUTE with the user as a literal, so the planner sees its row count and takes the bitmap
--     plan); then any open-review photo owned by someone else by primary key (0 rows on 2026-12-03). Indexed on id.
--     Steps 1-3 read vehicle_images through it. The filing EXISTS of step 3 required vi.user_id = the day's user, so a
--     link whose photo is not that user's could never count: reading links through the map changes no answer.
--   * step 1 coverage: the open reviews' (review, user, photo) rows are materialized once and the "held by another open
--     review" test is a hashed anti-join, not a per-photo scan of every open review.
--   * step 3: open_rows is MATERIALIZED (the day is computed once per row); the day's last-plan watermark is read once per
--     day in per_day; gated filings are materialized once with their photo's user and capture day.
--   capture_day_replan_state, capture_sets_enqueue, the cron row and grants are unchanged.
-- Parent: live sweep prosrc md5 e569895db14709dd55e98b3061dc538e (20261115234000 + 20261113120600 re-arm, read live
-- 2026-12-03). Refuses to apply over any other body.
-- Test: supabase/sql/test_capture_review_sweep_photo_map.sql (same resolves, notes and re-arms as the parent on a fixture).
-- Revert: supabase/sql/revert_20261203115500_capture_review_sweep_photo_map.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$ BEGIN
  IF to_regprocedure('public.capture_set_review_sweep(uuid, integer)') IS NULL THEN
    RAISE EXCEPTION 'capture_set_review_sweep missing';
  END IF;
  IF md5((SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.capture_set_review_sweep(uuid, integer)'::regprocedure))
     NOT IN ('e569895db14709dd55e98b3061dc538e') AND position('capture_set_review_sweep_photo_map_v1' IN
     (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.capture_set_review_sweep(uuid, integer)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'capture_set_review_sweep drifted from the live 2026-12-03 body (md5 e569895d...); re-read before patching';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.capture_set_review_sweep(p_user uuid DEFAULT NULL::uuid, p_rearm_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE n_sup integer := 0; n_done integer := 0; n_arm integer := 0; n_uncovered integer := 0; n_uncovered_images integer := 0; rec record;
  u uuid;
BEGIN
  PERFORM set_config('lock_timeout', '2s', true);
  -- capture_set_review_sweep_photo_map_v1 (20261203115500): every photo row this run needs, read once, in heap order.
  DROP TABLE IF EXISTS pg_temp.csr_photo;
  CREATE TEMP TABLE csr_photo (id uuid, user_id uuid, vehicle_id uuid, taken_at timestamptz) ON COMMIT DROP;
  FOR u IN SELECT DISTINCT r.user_id FROM capture_set_review r
           WHERE r.status = 'open' AND (p_user IS NULL OR r.user_id = p_user) AND r.user_id IS NOT NULL LOOP
    EXECUTE format('INSERT INTO pg_temp.csr_photo SELECT v.id, v.user_id, v.vehicle_id, v.taken_at
                      FROM public.vehicle_images v WHERE v.user_id = %L::uuid', u);
  END LOOP;
  CREATE INDEX ON pg_temp.csr_photo (id);
  ANALYZE pg_temp.csr_photo;
  -- an open-review photo owned by someone else (none on 2026-12-03): by primary key
  INSERT INTO pg_temp.csr_photo
  SELECT v.id, v.user_id, v.vehicle_id, v.taken_at
  FROM (SELECT DISTINCT x.image_id FROM capture_set_review r CROSS JOIN LATERAL unnest(r.image_ids) AS x(image_id)
        WHERE r.status = 'open' AND (p_user IS NULL OR r.user_id = p_user)) m
  JOIN vehicle_images v ON v.id = m.image_id
  WHERE NOT EXISTS (SELECT 1 FROM pg_temp.csr_photo c WHERE c.id = m.image_id);

  -- 1. superseded: a newer row for the same set exists (the day was re-landed),
  --    but only when every still-unfiled photo is already in that newer open
  --    review or another open review (20261115230000). A still-unfiled photo is
  --    one with no vehicle_id, no active capture_set_link, and no active
  --    document page (is_duplicate / is_superseded do not exempt it). Otherwise
  --    leave the older row open and record the uncovered image_ids on evidence
  --    when that set changes.
  WITH candidates AS (
    SELECT r.id, r.user_id, r.image_ids
    FROM capture_set_review r
    WHERE r.status = 'open' AND (p_user IS NULL OR r.user_id = p_user)
      AND EXISTS (SELECT 1 FROM capture_set_review n
                  WHERE n.user_id = r.user_id AND n.set_key = r.set_key AND n.created_at > r.created_at)
  ), open_imgs AS MATERIALIZED (
    SELECT o.id, o.user_id, y.image_id
    FROM capture_set_review o CROSS JOIN LATERAL unnest(o.image_ids) AS y(image_id)
    WHERE o.status = 'open' AND (p_user IS NULL OR o.user_id = p_user)
  ), still_unfiled AS (
    SELECT c.id AS review_id, x.image_id
    FROM candidates c
    CROSS JOIN LATERAL unnest(c.image_ids) AS x(image_id)
    JOIN pg_temp.csr_photo v ON v.id = x.image_id
    WHERE v.vehicle_id IS NULL
      AND NOT EXISTS (SELECT 1 FROM capture_set_links l WHERE l.image_id = x.image_id AND l.reverted_at IS NULL)
      AND NOT EXISTS (SELECT 1 FROM capture_document_pages dp WHERE dp.image_id = x.image_id AND dp.revoked_at IS NULL)
  ), uncovered AS (
    SELECT s.review_id, s.image_id
    FROM still_unfiled s
    JOIN candidates c ON c.id = s.review_id
    WHERE NOT EXISTS (
      SELECT 1 FROM open_imgs o
      WHERE o.user_id = c.user_id AND o.image_id = s.image_id AND o.id <> c.id
    )
  ), uncovered_agg AS (
    SELECT review_id, jsonb_agg(image_id ORDER BY image_id) AS image_ids, count(*)::integer AS n
    FROM uncovered
    GROUP BY review_id
  ), sup AS (
    SELECT c.id FROM candidates c
    WHERE NOT EXISTS (SELECT 1 FROM uncovered u WHERE u.review_id = c.id)
  ), u AS (
    UPDATE capture_set_review r SET status = 'resolved',
      evidence = coalesce(r.evidence, '{}'::jsonb) || jsonb_build_object('resolved',
        jsonb_build_object('how', 'superseded_by_newer_run', 'by', 'capture_set_review_sweep', 'at', now()))
    FROM sup WHERE r.id = sup.id RETURNING 1
  ), noted AS (
    UPDATE capture_set_review r SET
      evidence = coalesce(r.evidence, '{}'::jsonb) || jsonb_build_object('uncovered_after_newer_run',
        jsonb_build_object('image_ids', a.image_ids, 'n', a.n, 'by', 'capture_set_review_sweep', 'at', now()))
    FROM uncovered_agg a
    WHERE r.id = a.review_id
      AND coalesce(r.evidence#>'{uncovered_after_newer_run,image_ids}', 'null'::jsonb) IS DISTINCT FROM a.image_ids
    RETURNING r.id
  )
  SELECT (SELECT count(*) FROM u),
         (SELECT count(*) FROM uncovered_agg),
         (SELECT coalesce(sum(n), 0) FROM uncovered_agg)
    INTO n_sup, n_uncovered, n_uncovered_images;
  -- 2. nothing left unfiled: every photo of the set is filed (has a vehicle_id),
  --    in an active capture_set_link, or landed as an active document page
  --    (20261115234000). A still-unfiled photo is one with no vehicle_id, no
  --    active capture_set_link, and no active document page (is_duplicate /
  --    is_superseded do not exempt it; same definition as the coverage clause).
  WITH done AS (
    SELECT r.id FROM capture_set_review r
    WHERE r.status = 'open' AND (p_user IS NULL OR r.user_id = p_user)
      AND NOT EXISTS (
        SELECT 1 FROM unnest(r.image_ids) i JOIN pg_temp.csr_photo v ON v.id = i
        WHERE v.vehicle_id IS NULL
          AND NOT EXISTS (SELECT 1 FROM capture_set_links l WHERE l.image_id = i AND l.reverted_at IS NULL)
          AND NOT EXISTS (SELECT 1 FROM capture_document_pages dp WHERE dp.image_id = i AND dp.revoked_at IS NULL))
  ), u AS (
    UPDATE capture_set_review r SET status = 'resolved',
      evidence = coalesce(r.evidence, '{}'::jsonb) || jsonb_build_object('resolved',
        jsonb_build_object('how', 'nothing_left_unfiled', 'by', 'capture_set_review_sweep', 'at', now()))
    FROM done WHERE r.id = done.id RETURNING 1)
  SELECT count(*) INTO n_done FROM u;
  -- 3. re-arm a day only on new evidence for THAT day: a gate-passed filing, newer than the day's newest open row,
  --    onto a vehicle the day's open rows propose, or in the same capture session (set_key) or capture day (20261113120100;
  --    before, any filing re-armed every day whose rows propose no vehicle: 200 days per filing). A day whose plan is still
  --    waiting on the gate, or whose last plan the gate refused with no new evidence since, is not re-armed
  --    (capture_day_replan_state, 20261113120000). Before: any filing anywhere re-armed up to 200 days every hour.
  --    The filing must also be newer than the day's last completed plan (20261113120600): a re-plan that wrote no new
  --    open row left the watermark at the old row, so every later filing on a proposed vehicle re-armed the day again
  --    (2026-10-28: 10 re-arms since 11-07, no new row since 11-04; 1,780 re-plans on 11-09, 15 filed).
  FOR rec IN
    WITH open_rows AS MATERIALIZED (
      SELECT r.user_id, r.created_at, r.to_vehicle_id, r.set_key,
             (SELECT (min(v.taken_at) AT TIME ZONE 'America/Los_Angeles')::date FROM pg_temp.csr_photo v WHERE v.id = ANY (r.image_ids)) d
      FROM capture_set_review r
      WHERE r.status = 'open' AND (p_user IS NULL OR r.user_id = p_user)
    ), per_day AS MATERIALIZED (
      SELECT g.*, greatest(g.newest_row, coalesce((SELECT q2.done_at FROM capture_set_rescore_queue q2
                                                   WHERE q2.user_id = g.user_id AND q2.day = g.d), '-infinity'::timestamptz)) AS since
      FROM (SELECT o.user_id, o.d, max(o.created_at) newest_row,
                   array_agg(DISTINCT o.to_vehicle_id) FILTER (WHERE o.to_vehicle_id IS NOT NULL) vehs,
                   array_agg(DISTINCT o.set_key) sets
            FROM open_rows o WHERE o.d IS NOT NULL
            GROUP BY o.user_id, o.d) g
    ), filed AS MATERIALIZED (
      SELECT vi.user_id, l.created_at, l.vehicle_id, l.set_key, (vi.taken_at AT TIME ZONE 'America/Los_Angeles')::date AS day
      FROM capture_set_links l
      JOIN filing_run_gate fg ON fg.run_id = l.run_id::text AND fg.passed
      JOIN pg_temp.csr_photo vi ON vi.id = l.image_id
      WHERE l.reverted_at IS NULL
    )
    SELECT p.user_id, p.d
    FROM per_day p
    WHERE EXISTS (
            SELECT 1 FROM filed f
            WHERE f.user_id = p.user_id AND f.created_at > p.since
              AND (f.vehicle_id = ANY (coalesce(p.vehs, '{}'::uuid[])) OR f.set_key = ANY (coalesce(p.sets, '{}'::text[]))
                   OR f.day = p.d))
      AND NOT EXISTS (SELECT 1 FROM capture_set_rescore_queue q WHERE q.user_id = p.user_id AND q.day = p.d AND q.done_at IS NULL)
      AND NOT coalesce((capture_day_replan_state(p.user_id, p.d)->>'blocked')::boolean, false)
    ORDER BY p.d
    LIMIT greatest(0, p_rearm_limit)
  LOOP
    PERFORM capture_sets_enqueue(rec.user_id, rec.d, jsonb_build_object('new_anchors', now()));
    n_arm := n_arm + 1;
  END LOOP;
  DROP TABLE IF EXISTS pg_temp.csr_photo;
  RETURN jsonb_build_object('superseded', n_sup, 'nothing_left_unfiled', n_done, 'rearmed', n_arm,
                            'uncovered_left_open', n_uncovered, 'uncovered_images', n_uncovered_images, 'at', now());
END $function$;
