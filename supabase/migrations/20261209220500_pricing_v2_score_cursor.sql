-- pricing-v2-score: pick the next vehicles from a keyset cursor over an ordered index, not by sorting every vehicle on each run.
--
-- WHY. pricing_v2_score_next() chose its 700 vehicles with `ORDER BY (is_for_sale OR sale_status = 'for_sale') DESC, updated_at DESC
-- LIMIT 700` behind two NOT EXISTS (fresh estimate, fresh skip). vehicles has no index for that order, so every run read all 1.2M
-- vehicle rows and sorted them on disk (EXPLAIN ANALYZE 2026-12-09: 24.9 s, 306k pages read, 2 x 28 MB temp sort) before scoring a
-- vehicle; 580k of 650k estimates are already fresh, so the first 700 unscored sit deep in that order. Runs took 30-100 s against
-- the cron's 55 s statement timeout and failed at 05:11, 06:41 and 08:41 AST today (and 6 times on 12-08).
--
-- WHAT. (1) idx_vehicles_pricing_v2_cursor: (for-sale flag, updated_at DESC, id DESC) on live vehicles with a year and an updated_at,
-- so a window of the order is an index range scan. (2) pricing_v2_cursor: one row per (run, class) holding the last position
-- reached. (3) pricing_v2_score_next() reads a window of 3000 vehicles after the cursor, keeps those with no fresh estimate or skip,
-- scores up to p_limit, moves the cursor past what it read, and stops after 8 windows in a run so its cost has a ceiling whatever
-- the data looks like. The for-sale class is read first, so for-sale vehicles still come before the rest and are revisited about
-- every 3 days (81k / 700 per run); the other class is a longer cycle. When a class runs out the cursor wraps to its head, and a
-- vehicle whose estimate is older than 7 days is picked again exactly as before. Scoring, skips and the 7-day freshness rule are unchanged.
-- Changes in order: vehicles with a NULL for-sale flag (sale_status NULL and is_for_sale false/NULL) used to sort first because DESC
-- puts NULL first; they now count as not-for-sale. Vehicles with a NULL updated_at are not reached by this path.
--
-- BUILD. The index is built CONCURRENTLY on deploy (psql -f, autocommit), as the 2026-12-08 index migrations are. It also drops
-- idx_vehicles_pricing_v2_queue, an invalid leftover of a first attempt that timed out at the MCP's 10 s limit.
SET statement_timeout = '20min';
-- CONCURRENTLY waits for every older transaction to finish; lock_timeout applies to those waits and cancelled the first deploy
-- (2m15s in, psql line 27, with the index left invalid), so no lock timeout for the build. An invalid copy of this index from that
-- attempt is dropped first so IF NOT EXISTS cannot keep it.
SET lock_timeout = 0;

DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_pricing_v2_queue;
DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicles_pricing_v2_cursor;
CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicles_pricing_v2_cursor ON public.vehicles
  ((coalesce(is_for_sale OR sale_status = 'for_sale', false)), updated_at DESC, id DESC)
  WHERE deleted_at IS NULL AND year IS NOT NULL AND updated_at IS NOT NULL;

RESET statement_timeout;
RESET lock_timeout;
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.pricing_v2_cursor (
  run_id text NOT NULL,
  for_sale boolean NOT NULL,
  after_ts timestamptz,
  after_id uuid,
  advanced_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_id, for_sale)
);
ALTER TABLE public.pricing_v2_cursor ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.pricing_v2_cursor IS 'Where pricing_v2_score_next() stopped reading vehicles, per run and for-sale class (NULL = start at the head). Written only by that function.';

CREATE OR REPLACE FUNCTION public.pricing_v2_score_next(p_limit integer DEFAULT 2000)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
 SET statement_timeout TO '300s'
AS $function$
DECLARE
  v_run text; v_cond text; v_ids uuid[] := '{}'; v_n int;
  v_cls boolean; v_ts timestamptz; v_id uuid;
  v_cnt int; v_last_ts timestamptz; v_last_id uuid; v_w_ids uuid[]; v_w_ts timestamptz[];
  v_room int; v_windows int := 0;
  v_win constant int := 3000; v_max_windows constant int := 8;
BEGIN
  SELECT value INTO v_run FROM public.pricing_config WHERE key = 'scoring_v2_run';
  SELECT value INTO v_cond FROM public.pricing_config WHERE key = 'scoring_condition_run';
  IF coalesce(v_run, '') = '' THEN RETURN 0; END IF;

  FOREACH v_cls IN ARRAY ARRAY[true, false] LOOP
    SELECT c.after_ts, c.after_id INTO v_ts, v_id FROM public.pricing_v2_cursor c WHERE c.run_id = v_run AND c.for_sale = v_cls;
    LOOP
      EXIT WHEN cardinality(v_ids) >= p_limit OR v_windows >= v_max_windows;
      v_windows := v_windows + 1;
      WITH w AS MATERIALIZED (
        SELECT v.id, v.updated_at FROM public.vehicles v
        WHERE v.deleted_at IS NULL AND v.year IS NOT NULL AND v.updated_at IS NOT NULL
          AND coalesce(v.is_for_sale OR v.sale_status = 'for_sale', false) = v_cls
          AND (v_ts IS NULL OR (v.updated_at, v.id) < (v_ts, v_id))
        ORDER BY v.updated_at DESC, v.id DESC LIMIT v_win),
      u AS MATERIALIZED (
        SELECT w.id, w.updated_at FROM w
        WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = w.id AND e.run_id = v_run
                          AND e.computed_at > now() - interval '7 days')
          AND NOT EXISTS (SELECT 1 FROM public.pricing_v2_skips k WHERE k.vehicle_id = w.id AND k.run_id = v_run
                          AND k.skipped_at > now() - interval '7 days'))
      SELECT (SELECT count(*) FROM w),
             (SELECT updated_at FROM w ORDER BY updated_at, id LIMIT 1),
             (SELECT id FROM w ORDER BY updated_at, id LIMIT 1),
             coalesce((SELECT array_agg(u.id ORDER BY u.updated_at DESC, u.id DESC) FROM u), '{}'),
             coalesce((SELECT array_agg(u.updated_at ORDER BY u.updated_at DESC, u.id DESC) FROM u), '{}')
        INTO v_cnt, v_last_ts, v_last_id, v_w_ids, v_w_ts;
      IF v_cnt = 0 THEN  -- the class is read to its end: start again from its head on the next run
        v_ts := NULL; v_id := NULL;
        EXIT;
      END IF;
      v_room := p_limit - cardinality(v_ids);
      IF cardinality(v_w_ids) > v_room THEN
        v_ids := v_ids || v_w_ids[1:v_room];
        -- stop right after the last vehicle taken: a keyset on (updated_at, id) needs that vehicle's own id
        v_ts := v_w_ts[v_room]; v_id := v_w_ids[v_room];
      ELSE
        v_ids := v_ids || v_w_ids;
        v_ts := v_last_ts; v_id := v_last_id;
      END IF;
    END LOOP;
    INSERT INTO public.pricing_v2_cursor AS c (run_id, for_sale, after_ts, after_id, advanced_at)
    VALUES (v_run, v_cls, v_ts, v_id, now())
    ON CONFLICT (run_id, for_sale) DO UPDATE SET after_ts = excluded.after_ts, after_id = excluded.after_id, advanced_at = now();
  END LOOP;

  IF cardinality(v_ids) = 0 THEN RETURN 0; END IF;
  v_n := public.pricing_v2_score_vehicles(v_run, v_cond, v_ids);
  INSERT INTO public.pricing_v2_skips (vehicle_id, run_id)
  SELECT i, v_run FROM unnest(v_ids) i
  WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = i AND e.run_id = v_run)
  ON CONFLICT (vehicle_id, run_id) DO UPDATE SET skipped_at = now();
  RETURN v_n;
END $function$;
COMMIT;
