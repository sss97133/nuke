-- get_effective_observations and get_vehicle_observations: create them where a database built from main has none.
--
-- WHY THIS NUMBER. 20261223020000 edits both and refuses if they are missing. No file on main creates them; these are the
-- bodies production had until that file, which masks contact details in the text they return.
-- PRODUCTION: nothing is written. Both functions exist there, and an existing one is never touched.
-- Undo: supabase/sql/revert_20261223015900_observation_readers_before_viewer_text.sql
-- Contract: supabase/sql/test_replay_reader_gaps.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $readers$
BEGIN
  IF to_regprocedure('public.get_effective_observations(uuid,numeric,text[])') IS NULL THEN
    EXECUTE $create$CREATE OR REPLACE FUNCTION public.get_effective_observations(p_vehicle_id uuid, p_min_effective_confidence numeric DEFAULT 0.10, p_kinds text[] DEFAULT NULL::text[])
 RETURNS TABLE(observation_id uuid, kind text, observed_at timestamp with time zone, stored_confidence numeric, effective_confidence numeric, freshness text, content_text text, structured_data jsonb, source_display_name text, source_category text)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    vo.id,
    vo.kind::text,
    vo.observed_at,
    vo.confidence_score::numeric as stored_confidence,
    compute_decayed_confidence(vo.confidence_score::numeric, vo.observed_at, vo.kind::text) as effective_confidence,
    CASE 
      WHEN ohl.half_life_days >= 999999 THEN 'permanent'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days * 0.25 THEN 'fresh'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days THEN 'aging'
      WHEN EXTRACT(EPOCH FROM (now() - vo.observed_at)) / 86400.0 < ohl.half_life_days * 2 THEN 'stale'
      ELSE 'expired'
    END,
    vo.content_text,
    vo.structured_data,
    os.display_name,
    os.category::text
  FROM vehicle_observations vo
  LEFT JOIN observation_half_lives ohl ON vo.kind::text = ohl.kind
  LEFT JOIN observation_sources os ON vo.source_id = os.id
  WHERE vo.vehicle_id = p_vehicle_id
    AND NOT vo.is_superseded
    AND (p_kinds IS NULL OR vo.kind::text = ANY(p_kinds))
    AND compute_decayed_confidence(vo.confidence_score::numeric, vo.observed_at, vo.kind::text) >= p_min_effective_confidence
  ORDER BY effective_confidence DESC, vo.observed_at DESC;
END;
$function$
$create$;
  END IF;
  IF to_regprocedure('public.get_vehicle_observations(uuid,observation_kind[],numeric)') IS NULL THEN
    EXECUTE $create$CREATE OR REPLACE FUNCTION public.get_vehicle_observations(p_vehicle_id uuid, p_kinds observation_kind[] DEFAULT NULL::observation_kind[], p_min_confidence numeric DEFAULT 0)
 RETURNS TABLE(observation_id uuid, kind observation_kind, source_name text, observed_at timestamp with time zone, content_text text, structured_data jsonb, confidence_score numeric)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
    RETURN QUERY
    SELECT
        vo.id,
        vo.kind,
        os.display_name,
        vo.observed_at,
        vo.content_text,
        vo.structured_data,
        vo.confidence_score
    FROM vehicle_observations vo
    JOIN observation_sources os ON os.id = vo.source_id
    WHERE vo.vehicle_id = p_vehicle_id
      AND (p_kinds IS NULL OR vo.kind = ANY(p_kinds))
      AND COALESCE(vo.confidence_score, 0.5) >= p_min_confidence
      AND NOT vo.is_superseded
    ORDER BY vo.confidence_score DESC NULLS LAST, vo.observed_at DESC;
END;
$function$
$create$;
  END IF;
END
$readers$;

COMMIT;
