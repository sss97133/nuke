-- Bound freshness checks by the batch that still fits. Keep the existing
-- two class cursors, eight 3000-row windows and seven-day retry rule.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid = 'public.pricing_v2_score_next(integer)'::regprocedure
    AND md5(pg_get_functiondef(oid)) IN ('1ba3341eb486fe5d48b5e88948f5b08c', '02b6e7241e2451c85afdc3e34e7f5552')
  ) THEN
    RAISE EXCEPTION 'pricing_v2_score_next changed since 20261209220500, recheck before replacing';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.pricing_v2_score_next(p_limit integer DEFAULT 2000)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '300s'
AS $function$
DECLARE
  v_run text; v_cond text; v_ids uuid[] := '{}'; v_n int;
  v_cls boolean; v_ts timestamptz; v_id uuid;
  v_last_ts timestamptz; v_last_id uuid; r record; v_windows int := 0;
  v_win constant int := 3000; v_max_windows constant int := 8;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;

  FOREACH v_cls IN ARRAY ARRAY[true, false] LOOP
    SELECT c.after_ts, c.after_id INTO v_ts, v_id FROM public.pricing_v2_cursor c WHERE c.run_id = v_run AND c.for_sale = v_cls;
    <<windows>>
    LOOP
      EXIT WHEN cardinality(v_ids) >= p_limit OR v_windows >= v_max_windows;
      v_windows := v_windows + 1;
      v_last_ts := NULL;
      v_last_id := NULL;

      -- Plan with this cursor so the NULL head case folds away on a deep
      -- seek. Stream in index order. Keep the two freshness probes keyed
      -- per vehicle, even when a run is small enough for a hashed subplan.
      FOR r IN EXECUTE $page$
        SELECT v.id, v.updated_at,
          EXISTS (SELECT FROM public.nuke_estimates_v2 e
                  WHERE e.vehicle_id = v.id AND e.run_id = $4
                    AND e.computed_at > now() - interval '7 days' OFFSET 0)
          OR EXISTS (SELECT FROM public.pricing_v2_skips k
                     WHERE k.vehicle_id = v.id AND k.run_id = $4
                       AND k.skipped_at > now() - interval '7 days' OFFSET 0) AS fresh
        FROM public.vehicles v
        WHERE v.deleted_at IS NULL AND v.year IS NOT NULL AND v.updated_at IS NOT NULL
          AND coalesce(v.is_for_sale OR v.sale_status = 'for_sale', false) = $1
          AND ($2 IS NULL OR (v.updated_at, v.id) < ($2, $3))
        ORDER BY v.updated_at DESC, v.id DESC LIMIT $5
      $page$ USING v_cls, v_ts, v_id, v_run, v_win LOOP
        v_last_ts := r.updated_at;
        v_last_id := r.id;
        CONTINUE WHEN r.fresh;
        -- One extra due row proves overflow. Leave the cursor on the last
        -- selected row, so the extra row is still due on the next call.
        EXIT windows WHEN cardinality(v_ids) >= p_limit;
        v_ids := array_append(v_ids, r.id);
        v_ts := r.updated_at;
        v_id := r.id;
      END LOOP;

      -- Without overflow consume the entire window, even a fresh tail
      -- after an exact fill. Only an empty window wraps this class.
      v_ts := v_last_ts;
      v_id := v_last_id;
      EXIT WHEN v_ts IS NULL;
    END LOOP windows;
    INSERT INTO public.pricing_v2_cursor AS c (run_id, for_sale, after_ts, after_id, advanced_at)
    VALUES (v_run, v_cls, v_ts, v_id, now())
    ON CONFLICT (run_id, for_sale) DO UPDATE SET after_ts = excluded.after_ts, after_id = excluded.after_id, advanced_at = now();
  END LOOP;

  IF cardinality(v_ids) = 0 THEN RETURN 0; END IF;
  v_n := public.pricing_v2_score_vehicles(v_run, v_cond, v_ids);
  -- A failed refresh can leave an older estimate in place.
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run
                    AND e.computed_at > now() - interval '7 days')
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $function$;
COMMIT;
