-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.assay_card_face_live_folds(p_max_missing integer DEFAULT 50, p_stale_after interval DEFAULT '06:00:00'::interval, p_max_stale integer DEFAULT 500, p_raise boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_live integer; v_missing integer; v_stale integer; v_oldest timestamptz;
BEGIN
  -- Live cards = the card cohort of the last 48 hours, restricted to public non-deleted vehicles
  -- eligible for vehicle_card_face_fold (trg_card_face_fold_forget deletes folds on soft-delete/merge).
  -- Probing vehicles only when d.vehicle_id IS NULL uses idx_vehicles_id_public_active in <5 ms.
  WITH live AS MATERIALIZED (
    SELECT DISTINCT c.vehicle_id FROM public.vehicle_card_cohort c WHERE c.as_of > now() - interval '48 hours'
  ),
  joined AS (
    SELECT l.vehicle_id,
           d.folded_at,
           (d.vehicle_id IS NULL AND EXISTS (
             SELECT 1 FROM public.vehicles v
              WHERE v.id = l.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
           )) AS is_eligible_missing
      FROM live l
      LEFT JOIN public.vehicle_card_face_fold d ON d.vehicle_id = l.vehicle_id
  )
  SELECT (count(*) FILTER (WHERE folded_at IS NOT NULL)
          + count(*) FILTER (WHERE is_eligible_missing))::integer,
         count(*) FILTER (WHERE is_eligible_missing)::integer,
         count(*) FILTER (WHERE folded_at < now() - p_stale_after)::integer,
         min(folded_at)
    INTO v_live, v_missing, v_stale, v_oldest
    FROM joined;
  IF p_raise AND (v_missing > p_max_missing OR v_stale > p_max_stale) THEN
    RAISE EXCEPTION 'card face folds behind for live cards: % of % live cards have no fold (allowed %), % were folded more than % ago (allowed %; oldest fold %)',
      v_missing, v_live, p_max_missing, v_stale, p_stale_after, p_max_stale, v_oldest
      USING HINT = 'card_face_fold_run serves live cards first (missing, then source-changed, then oldest live); check its cron runs.';
  END IF;
  RETURN jsonb_build_object('status', CASE WHEN v_missing > p_max_missing OR v_stale > p_max_stale THEN 'behind' ELSE 'passed' END,
                            'live_cards', v_live, 'missing_fold', v_missing, 'stale', v_stale, 'oldest_fold', v_oldest,
                            'max_missing', p_max_missing, 'stale_after', p_stale_after::text, 'max_stale', p_max_stale, 'checked_at', now());
END $function$
