-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.get_day_card_context(p_vehicle_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_total_sessions   INT;
  v_session_number   INT;
  v_total_minutes    BIGINT;
  v_signals          JSONB;
BEGIN
  -- Level 1: vehicle build arc (real work sessions only — exclude comms/backfill)
  SELECT count(*)::INT INTO v_total_sessions
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  IF v_total_sessions = 0 THEN
    RETURN jsonb_build_object(
      'total_sessions', 0,
      'session_number', 0,
      'total_minutes', 0,
      'signals', '[]'::jsonb
    );
  END IF;

  -- Session number chronologically (rank by date, where this date sits)
  SELECT count(*)::INT INTO v_session_number
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND days[1] <= p_date
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  -- Total labor minutes across the build (real work only)
  SELECT COALESCE(SUM(duration_minutes), 0)::BIGINT INTO v_total_minutes
    FROM public.work_sessions
   WHERE vehicle_id = p_vehicle_id
     AND (session_type IS NULL OR session_type NOT IN ('imessage_sync','baseline_backfill'));

  -- Level 2: comparable signals (from analysis_signals if table exists).
  -- Subquery-then-aggregate so ORDER BY/LIMIT are valid; reasons is text[] so
  -- to_jsonb it. Defensive catch — signals are optional and must never break
  -- the build-arc counts above.
  BEGIN
    SELECT COALESCE(jsonb_agg(sig.obj), '[]'::jsonb) INTO v_signals
    FROM (
      SELECT jsonb_build_object(
        'widget_slug', widget_slug,
        'score', score,
        'label', label,
        'reasons', COALESCE(to_jsonb(reasons), '[]'::jsonb),
        'evidence', COALESCE(to_jsonb(evidence), '{}'::jsonb)
      ) AS obj
      FROM public.analysis_signals
      WHERE vehicle_id = p_vehicle_id
        AND widget_slug IN ('build_progress', 'cost_analysis', 'labor_efficiency', 'specialty_mix')
      ORDER BY computed_at DESC NULLS LAST
      LIMIT 3
    ) sig;
  EXCEPTION WHEN OTHERS THEN
    v_signals := '[]'::jsonb;
  END;

  RETURN jsonb_build_object(
    'total_sessions', v_total_sessions,
    'session_number', v_session_number,
    'total_minutes', v_total_minutes,
    'signals', v_signals
  );
END;
$function$
