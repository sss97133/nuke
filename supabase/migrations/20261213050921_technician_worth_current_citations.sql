-- The legacy invoker counted all testimony minutes, then selected the credited
-- vehicle by image id alone, including superseded images and held merges.
-- Replace only that reader. No grant, writer, testimony or provider changes.
-- Preimage and revert definition in test_technician_worth_current_citations.sql.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';

-- The previous function was live-only. Require its exact definition (ignoring
-- trailing blanks on lines) or this revision, never create a new exposed RPC.
DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('public.technician_worth_proof(uuid,date,date)')
      AND NOT prosecdef AND provolatile = 's' AND proconfig IS NULL
      AND md5(regexp_replace(prosrc, E'[ \t]+\n', E'\n', 'g')) IN
          ('43a2b0b7495bdcc60d6726a48eb648f6', 'b5b22a575824a10a7d6b24bcf9c73e20')
  ) OR to_regprocedure('public.vehicle_merge_terminal(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Missing resolver or unexpected technician_worth_proof definition';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.technician_worth_proof(p_technician_id uuid, p_from_date date, p_to_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_tech RECORD;
  v_evidence_count INT;
  v_total_minutes INT;
  v_claimed_value NUMERIC;
  v_inferred_low NUMERIC := 0;
  v_inferred_high NUMERIC := 0;
  v_vehicle_breakdown JSONB;
  v_cited uuid[];
  v_bound uuid[];
BEGIN
  SELECT * INTO v_tech FROM public.technicians WHERE id = p_technician_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('error','technician not found'); END IF;

  -- Keep current, unassigned photo testimony for time only. A one-sided
  -- vehicle key cannot establish agreement. Never substitute a successor.
  SELECT coalesce(array_agg(t.id) FILTER (WHERE t.vehicle_id IS NULL AND i.vehicle_id IS NULL), '{}'),
         array_agg(t.id) FILTER (WHERE t.vehicle_id IS NOT NULL AND i.vehicle_id IS NOT NULL)
    INTO v_cited, v_bound
  FROM public.technician_work_evidence t
  JOIN public.vehicle_images i ON i.id = t.derived_from_image_id
  WHERE t.technician_id = p_technician_id
    AND i.is_superseded IS NOT TRUE AND i.superseded_by IS NULL AND i.superseded_at IS NULL
    AND i.is_duplicate IS NOT TRUE AND i.duplicate_of IS NULL;

  IF v_bound IS NOT NULL THEN
    -- Keep the restricted call in its own statement. Never follow a move
    -- without the sanctioned resolver, including its held-merge check.
    IF has_function_privilege('public.vehicle_merge_terminal(uuid)', 'EXECUTE') THEN
      SELECT v_cited || array_agg(t.id) INTO v_cited
      FROM public.technician_work_evidence t
      JOIN public.vehicle_images i ON i.id = t.derived_from_image_id
      WHERE t.id = ANY(v_bound) AND public.vehicle_merge_terminal(t.vehicle_id) = i.vehicle_id;
    ELSIF has_column_privilege('public.vehicles', 'id', 'SELECT')
      AND has_column_privilege('public.vehicles', 'merged_into_vehicle_id', 'SELECT')
      AND has_column_privilege('public.vehicles', 'deleted_at', 'SELECT')
      AND has_column_privilege('public.vehicles', 'status', 'SELECT') THEN
      -- A direct citation needs no traversal. Require a visible live parent
      -- with the same terminal conditions as vehicle_merge_terminal.
      SELECT v_cited || array_agg(t.id) INTO v_cited
      FROM public.technician_work_evidence t
      JOIN public.vehicle_images i ON i.id = t.derived_from_image_id AND i.vehicle_id = t.vehicle_id
      JOIN public.vehicles v ON v.id = t.vehicle_id
      WHERE t.id = ANY(v_bound) AND v.merged_into_vehicle_id IS NULL
        AND v.deleted_at IS NULL AND coalesce(v.status::text, '') NOT IN ('merged', 'deleted');
    END IF;
  END IF;

  -- Durations retain the observation clock. Non-photo records retain their
  -- prior treatment and do not create vehicle days.
  SELECT count(*)::int, coalesce(sum(t.duration_minutes), 0)::int
    INTO v_evidence_count, v_total_minutes
  FROM public.technician_work_evidence t
  WHERE t.technician_id = p_technician_id
    AND t.observed_at::date BETWEEN p_from_date AND p_to_date
    AND (t.derived_from_image_id IS NULL OR t.id = ANY(v_cited));

  v_claimed_value := COALESCE(v_tech.claimed_hourly_rate, 0) * (v_total_minutes::NUMERIC / 60);

  -- Use the same accepted citations for the period, all-time denominator
  -- and breakdown. Skip zero-weight vehicles before calling the nested reader.
  WITH days AS (
    SELECT i.vehicle_id AS vid,
      count(DISTINCT i.taken_at::date) FILTER (WHERE i.taken_at::date BETWEEN p_from_date AND p_to_date) AS n,
      count(DISTINCT i.taken_at::date) AS total
    FROM public.technician_work_evidence t
    JOIN public.vehicle_images i ON i.id = t.derived_from_image_id
    WHERE t.technician_id = p_technician_id AND t.id = ANY(v_cited) AND i.vehicle_id IS NOT NULL
    GROUP BY i.vehicle_id
  ), touched AS MATERIALIZED (
    SELECT vid, n, n::numeric / nullif(total, 0) AS fraction,
           public.vehicle_full_picture(vid)->'inferred_value' AS valuation
    FROM days WHERE n > 0
  )
  SELECT coalesce(sum((valuation->>'range_low_USD')::numeric * fraction), 0),
         coalesce(sum((valuation->>'range_high_USD')::numeric * fraction), 0),
         jsonb_object_agg(vid::text, jsonb_build_object('days_worked', n))
  INTO v_inferred_low, v_inferred_high, v_vehicle_breakdown
  FROM touched;

  RETURN jsonb_build_object(
    'technician', jsonb_build_object('id', v_tech.id, 'name', v_tech.name, 'tier', v_tech.tier_inferred),
    'period', jsonb_build_object('from', p_from_date, 'to', p_to_date),
    'evidence_atoms', v_evidence_count, 'total_minutes', v_total_minutes, 'total_hours', round(v_total_minutes::NUMERIC / 60, 1),
    'claimed_hourly_rate', v_tech.claimed_hourly_rate,
    'claimed_value', round(v_claimed_value, 2),
    'inferred_value', jsonb_build_object(
      'low_USD', round(v_inferred_low, 2),
      'high_USD', round(v_inferred_high, 2),
      'mid_USD', round((v_inferred_low + v_inferred_high) / 2, 2)
    ),
    'delta', jsonb_build_object(
      'underclaimed_low_USD', round(v_inferred_low - v_claimed_value, 2),
      'underclaimed_high_USD', round(v_inferred_high - v_claimed_value, 2),
      'underclaimed_mid_USD', round((v_inferred_low + v_inferred_high) / 2 - v_claimed_value, 2)
    ),
    'vehicles_touched', COALESCE(v_vehicle_breakdown, '{}'::jsonb)
  );
END;
$function$;
COMMIT;
