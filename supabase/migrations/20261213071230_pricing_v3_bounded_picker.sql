-- The active listing index is on the clock alone. A full freshness join reads
-- every ask, and a time-only cursor can strand a tied or NULL clock forever.
-- Reuse the run's params for two bounded walks and check the latest 64 each time.
-- No scoring or scheduling on apply.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid = 'public.pricing_v3_score_next(integer)'::regprocedure
    AND md5(pg_get_functiondef(oid)) IN ('0bdfe5d63b3a9a521b63386b5b655bd5', '1b6d6e67eec1acb972ebf0bcddbe6bf1')
  ) THEN
    RAISE EXCEPTION 'pricing_v3_score_next changed since 20261213032900, review before replacing';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.pricing_v3_score_next(p_limit integer DEFAULT 800)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '170s'
AS $function$
DECLARE
  v_run text; v_src text; v_ids uuid[]; v_n int; v_cur uuid; v_last uuid;
  v_page uuid[]; v_cover boolean; v_wrap boolean; v_sweep_n int;
  v_before timestamptz; v_after uuid; v_resume uuid;
  v_next_before timestamptz; v_next_after uuid; v_next_resume uuid; v_progress jsonb;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v3_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;
  SELECT params->>'src_run', (params->>'score_cursor')::uuid,
         (params->>'ask_before')::timestamptz, (params->>'ask_after')::uuid, (params->>'ask_resume')::uuid,
         coalesce((params->>'ask_wrap_due')::boolean, false)
    INTO v_src, v_cur, v_before, v_after, v_resume, v_wrap
  FROM public.pricing_runs WHERE run_id = v_run AND params ? 'disp_cut1';
  IF v_src IS NULL OR p_limit = 0 THEN RETURN 0; END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'expected a bounded batch of up to 2000 vehicles';
  END IF;

  -- Read the newest 64 on every call, independent of both cursors. Use the
  -- clock-only partial index. No tie expansion, year or freshness probes
  -- until after the raw limit. The latest 64 never advance the dated cursor.
  WITH latest AS MATERIALIZED (
    SELECT v.id, v.listing_updated_at AS ts, v.year
    FROM public.vehicles v
    WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL
      AND v.asking_price IS NOT NULL AND v.asking_price > 0
      AND v.listing_updated_at IS NOT NULL
    ORDER BY v.listing_updated_at DESC NULLS LAST LIMIT 64
  ),
  -- Keep only complete timestamp groups in the walk. A group larger than
  -- the window still participates in the UUID walk.
  dated AS MATERIALIZED (
    SELECT v.id, v.listing_updated_at AS ts, v.year
    FROM public.vehicles v
    WHERE v.is_for_sale IS TRUE AND v.deleted_at IS NULL
      AND v.asking_price IS NOT NULL AND v.asking_price > 0
      AND v.listing_updated_at IS NOT NULL
      AND v.listing_updated_at < coalesce(v_before, 'infinity'::timestamptz)
    ORDER BY v.listing_updated_at DESC NULLS LAST LIMIT 801
  ), edge AS (
    SELECT ts FROM dated ORDER BY ts DESC OFFSET 800 LIMIT 1
  ), front AS MATERIALIZED (
    SELECT * FROM dated WHERE ts > (SELECT ts FROM edge) OR NOT EXISTS (SELECT FROM edge)
  ),
  -- Apply the primary-key bound before testing eligibility. This makes the
  -- amount of work independent of how sparse the asks or dense the ties are.
  sweep AS MATERIALIZED (
    SELECT v.id, v.listing_updated_at AS ts, v.year, v.is_for_sale, v.deleted_at, v.asking_price
    FROM public.vehicles v
    WHERE NOT v_wrap AND v.id >= coalesce(v_resume, v_after, '00000000-0000-0000-0000-000000000000'::uuid)
      AND (v_after IS NULL OR v.id <> v_after)
    ORDER BY v.id LIMIT 2048
  ), candidates AS (
    SELECT id, ts, true AS in_walk, false AS in_sweep
    FROM front WHERE year IS NOT NULL AND EXISTS (SELECT FROM sweep)
    UNION ALL
    SELECT id, ts, true, true FROM sweep WHERE year IS NOT NULL AND is_for_sale IS TRUE
      AND deleted_at IS NULL AND asking_price IS NOT NULL AND asking_price > 0
    UNION ALL
    SELECT id, ts, false, false FROM latest WHERE year IS NOT NULL
  ), asks AS (
    -- One freshness check per vehicle. Keep both memberships even when
    -- the same key is also in the latest 64.
    SELECT id, ts, bool_or(in_walk) AS in_walk, bool_or(in_sweep) AS in_sweep
    FROM candidates GROUP BY id, ts
  ), due AS MATERIALIZED (
    SELECT a.* FROM asks a
    WHERE NOT EXISTS (SELECT FROM public.nuke_estimates_v2 e
                      WHERE e.vehicle_id = a.id AND e.run_id = v_run
                        AND e.computed_at > now() - interval '7 days' OFFSET 0)
      AND NOT EXISTS (SELECT FROM public.pricing_v2_skips k
                      WHERE k.vehicle_id = a.id AND k.run_id = v_run
                        AND k.skipped_at > now() - interval '7 days' OFFSET 0)
  ), first_due AS (
    SELECT id FROM due WHERE in_sweep ORDER BY id LIMIT 1
  ), picked AS MATERIALIZED (
    -- Under saturation reserve one place for the first due sweep ID.
    -- Always hand the scorer the original listing order, including NULLs last.
    SELECT * FROM due ORDER BY (id = (SELECT id FROM first_due)) DESC,
                              ts DESC NULLS LAST, id LIMIT p_limit
  ), deferred AS (
    SELECT d.id FROM due d WHERE d.in_sweep
      AND NOT EXISTS (SELECT FROM picked p WHERE p.id = d.id)
    ORDER BY d.id LIMIT 1
  )
  SELECT (SELECT array_agg(id ORDER BY ts DESC NULLS LAST, id) FROM picked),
         CASE WHEN NOT EXISTS (SELECT FROM sweep) THEN v_before
              WHEN EXISTS (SELECT FROM edge) THEN coalesce((SELECT min(ts) FROM front), (SELECT ts FROM edge)) END,
         (SELECT id FROM sweep ORDER BY id DESC LIMIT 1),
         (SELECT id FROM deferred), (SELECT count(*) FROM sweep),
         NOT EXISTS (SELECT FROM due WHERE in_walk)
    INTO v_ids, v_next_before, v_next_after, v_next_resume, v_sweep_n, v_cover;

  -- On overflow resume AT the first deferred ID, so new arrivals in the
  -- preceding gap cannot keep displacing it. Otherwise resume AFTER the
  -- last key. A short busy page owes coverage a turn even if a higher
  -- UUID arrives before the next invocation.
  v_cover := v_cover AND (v_sweep_n = 0 OR coalesce(cardinality(v_ids), 0) < p_limit);
  IF v_sweep_n < 2048 AND v_cover THEN
    v_next_after := NULL;
  END IF;
  v_progress := jsonb_build_object('ask_before', v_next_before, 'ask_resume', v_next_resume,
                                  'ask_after', CASE WHEN v_next_resume IS NULL THEN v_next_after END,
                                  'ask_wrap_due', v_sweep_n < 2048 AND v_next_after IS NOT NULL AND v_next_resume IS NULL);

  -- When both walks are clear, share the cap with the latest asks. On wrap
  -- reserve at least one source slot even if the latest asks fill the batch.
  -- Coverage checks fresh estimates only, including when a fresh skip exists.
  IF v_cover THEN
    SELECT array_agg(vehicle_id ORDER BY vehicle_id) INTO v_page FROM (
      SELECT e.vehicle_id FROM public.nuke_estimates_v2 e
      WHERE e.run_id = v_src AND e.vehicle_id > coalesce(v_cur, '00000000-0000-0000-0000-000000000000'::uuid)
      ORDER BY e.vehicle_id LIMIT greatest(1, p_limit - coalesce(cardinality(v_ids), 0))) q;
    -- Advance over the entire raw page, including duplicates and a fresh tail.
    v_last := v_page[cardinality(v_page)];
    v_progress := v_progress || jsonb_build_object('score_cursor', v_last);
    SELECT array_agg(i ORDER BY i) INTO v_page FROM unnest(v_page) i
    WHERE NOT (i = ANY(coalesce(v_ids, '{}'::uuid[])))
      AND NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days' OFFSET 0);
    -- Only a full head on a wrap can need to give back a slot. Keep it
    -- when the one source key is fresh, already selected or absent.
    IF cardinality(v_ids) = p_limit AND v_page IS NOT NULL THEN
      v_ids := v_ids[1:p_limit - 1];
    END IF;
    v_ids := v_ids || v_page;
  END IF;

  v_n := 0;
  IF v_ids IS NOT NULL THEN
    v_n := public.pricing_v3_score_vehicles(v_run, v_ids);
    -- An attempted refresh can produce no row while an old estimate remains.
    -- Apply the same seven-day retry window as for a missing estimate.
    INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
    SELECT i, v_run FROM unnest(v_ids) i
    WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                      AND e.computed_at > now() - interval '7 days')
    ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  END IF;

  -- Save the walk with the batch. Don't hold a pricing_runs row lock
  -- during scoring or overwrite a concurrent walk's newer checkpoint.
  UPDATE public.pricing_runs SET params = params || v_progress
  WHERE run_id = v_run AND params->>'src_run' = v_src
    AND (params->>'ask_before')::timestamptz IS NOT DISTINCT FROM v_before
    AND (params->>'ask_after')::uuid IS NOT DISTINCT FROM v_after
    AND (params->>'ask_resume')::uuid IS NOT DISTINCT FROM v_resume
    AND coalesce((params->>'ask_wrap_due')::boolean, false) = v_wrap
    AND (params->>'score_cursor')::uuid IS NOT DISTINCT FROM v_cur;
  RETURN v_n;
END $function$;
COMMIT;
