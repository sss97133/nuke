-- Undo of 20261231134700_what_was_paid_stays_with_the_car.sql: the twelve functions get their live texts of 2026-12-31 back, the two read rules go, the five
-- working relations and get_vehicle_summary answer visitors again, and the watch forgets the five lines. It opens what somebody paid for a car to every visitor again, so apply it
-- only when the rules themselves are the problem.
-- NOT PUT BACK. What retire_purchase_copies took off a car, and the corrections kept since, stay in superseded_rows (source_table 'vehicles', 'nuke_estimates' and
-- 'vehicle_price_history', keyed by row_id): put a row back by hand, only for a car whose figure turns out not to be what somebody paid. The rights to write through build_cost_summary do not come
-- back either: it groups rows, so nothing could ever be written through it.
SET lock_timeout = '3s';
SET statement_timeout = '60s';

DO $patches$
DECLARE
  c_garage constant text := 'public.get_user_garage(uuid)';
  c_recon  constant text := 'public.get_user_reconciliation(uuid,text)';
  c_shop   constant text := 'public.shop_priorities_read(timestamp with time zone,uuid)';
  c_days   constant text := 'public.get_daily_value_trends(integer)';
  c_in     constant text := 'public.get_daily_import_trends(integer)';
  c_all    constant text := 'public.calculate_portfolio_value_server()';
  c_stats  constant text := 'public.refresh_portfolio_stats_cache()';
  c_segm   constant text := 'public.market_segment_stats(uuid)';
  c_curve  constant text := 'public.get_vehicle_investment_timeline(uuid)';
  c_trig   constant text := 'public.recalculate_vehicle_value_from_evidence()';
  c_page   constant text := 'public.get_vehicle_profile_data(uuid)';
  c_fix    constant text := 'public.correct_vehicle_purchase_provenance(jsonb,text,text)';
  -- function, how often the text stands in it, the text of the migration, the live text before it
  c_list   constant text[] := ARRAY[
    [c_page, '1', $n$      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
        AND (v_insider OR vv.methodology IS DISTINCT FROM 'expert_agent_v1')  -- paid_facts_v1: vehicle_valuations_paid_read, the table's own rule
$n$, $o$      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
$o$],
    [c_fix, '1', $n$        ELSE purchase_location END
    WHERE id = v_id;
    -- paid_facts_v1: what it was, what it is and who says so stay whole here; the car's own row is read by visitors.
    INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    VALUES ('vehicles', v_id, jsonb_build_object('purchase_provenance_corrections', v_audit),
            COALESCE(p_asserted_by, 'agent'), v_source, COALESCE(v_row ->> 'reason', p_reason, 'what was paid is corrected from the cited source'));
$n$, $o$        ELSE purchase_location END,
      provenance_metadata = COALESCE(provenance_metadata, '{}'::jsonb) || jsonb_build_object(
        'purchase_provenance_corrections',
          COALESCE(provenance_metadata -> 'purchase_provenance_corrections', '[]'::jsonb) || v_audit)
    WHERE id = v_id;
$o$],
    [c_garage, '1', $n$         -- paid_facts_v1: what was paid is for the car's own people, as the car knows them
         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) AND v.purchase_price IS NOT NULL AND public.vehicle_viewer_tied(v.id) THEN v.purchase_price END,
$n$, $o$         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) THEN v.purchase_price END,
$o$],
    [c_recon, '1', $n$    FROM vehicle_valuations x WHERE x.vehicle_id IN (SELECT id FROM v)
      AND (x.methodology IS DISTINCT FROM 'expert_agent_v1' OR public.vehicle_viewer_tied(x.vehicle_id))  -- paid_facts_v1: vehicle_valuations_paid_read, the table's own rule
$n$, $o$    FROM vehicle_valuations x WHERE x.vehicle_id IN (SELECT id FROM v)
$o$],
    [c_recon, '1', $n$           'purchase_on_row_unsourced', CASE WHEN c.purchase_usd IS NULL AND public.vehicle_viewer_tied(c.id) THEN c.purchase_price END,  -- paid_facts_v1
$n$, $o$           'purchase_on_row_unsourced', CASE WHEN c.purchase_usd IS NULL THEN c.purchase_price END,
$o$],
    [c_shop, '1', $n$      coalesce(ov.cost_basis, paid.price) AS basis,
      CASE WHEN ov.cost_basis IS NOT NULL THEN 'organization_vehicles.cost_basis'
           WHEN paid.price IS NOT NULL THEN 'vehicles.purchase_price' END AS basis_source,
      coalesce(paid.day, ov.start_date) AS acquired_on,
$n$, $o$      coalesce(ov.cost_basis, v.purchase_price) AS basis,
      CASE WHEN ov.cost_basis IS NOT NULL THEN 'organization_vehicles.cost_basis'
           WHEN v.purchase_price IS NOT NULL THEN 'vehicles.purchase_price' END AS basis_source,
      coalesce(v.purchase_date, ov.start_date) AS acquired_on,
$o$],
    [c_shop, '1', $n$    FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
    -- paid_facts_v1: what was paid, and when, is for the car's own people, as the car knows them
    LEFT JOIN LATERAL (SELECT v.purchase_price AS price, v.purchase_date AS day
                       WHERE (v.purchase_price IS NOT NULL OR v.purchase_date IS NOT NULL) AND public.vehicle_viewer_tied(v.id)) paid ON true
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.relationship_type = 'owner' AND ov.status = 'active'
$n$, $o$    FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.relationship_type = 'owner' AND ov.status = 'active'
$o$],
    [c_shop, '1', $n$    ORDER BY ov.vehicle_id, coalesce(ov.cost_basis, paid.price) NULLS LAST, ov.created_at
$n$, $o$    ORDER BY ov.vehicle_id, coalesce(ov.cost_basis, v.purchase_price) NULLS LAST, ov.created_at
$o$],
    [c_shop, '1', $n$          -- paid_facts_v1: to anybody else it is not missing but not theirs to read
          CASE WHEN h.basis IS NULL AND public.vehicle_viewer_tied(h.vehicle_id) THEN 'purchase_price' END,
          CASE WHEN h.acquired_on IS NULL AND public.vehicle_viewer_tied(h.vehicle_id) THEN 'acquisition_date' END,
$n$, $o$          CASE WHEN h.basis IS NULL THEN 'purchase_price' END,
          CASE WHEN h.acquired_on IS NULL THEN 'acquisition_date' END,
$o$],
    [c_curve, '1', $n$  IF v_owner AND v_purchase_price > 0 THEN  -- paid_facts_v1: the purchase, its day included, is for the car's own people
$n$, $o$  IF v_purchase_price IS NOT NULL AND v_purchase_price > 0 THEN
$o$],
    [c_curve, '1', $n$                  'note', CASE WHEN v_owner THEN 'No purchase_price or no dated receipt to anchor a baseline.' ELSE 'What was paid for a car is for its own people.' END)),
$n$, $o$                  'note', 'No purchase_price or no dated receipt to anchor a baseline.')),
$o$],
    [c_days, '1', $n$      0::numeric AS cost_value,  -- paid_facts_v1: what was paid for a car is not counted
$n$, $o$      SUM(COALESCE(purchase_price, 0)) FILTER (WHERE purchase_price > 0) AS cost_value,
$o$],
    [c_days, '1', $n$          NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$, $o$          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
$o$],
    [c_in, '2', $n$          NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$, $o$          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
$o$],
    [c_in, '1', $n$FILTER (WHERE COALESCE(sale_price, asking_price, current_value) > 0) AS avg_value
$n$, $o$FILTER (WHERE COALESCE(sale_price, asking_price, current_value, purchase_price) > 0) AS avg_value
$o$],
    [c_all, '2', $n$            NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$, $o$            NULLIF(current_value, 0),
            NULLIF(purchase_price, 0),
$o$],
    [c_all, '1', $n$      0::numeric as value_cost_total,  -- paid_facts_v1: what was paid for a car is not counted
$n$, $o$      SUM(purchase_price) FILTER (WHERE purchase_price > 0) as value_cost_total,
$o$],
    [c_stats, '1', $n$            THEN COALESCE(NULLIF(current_value,0), 0)  -- paid_facts_v1: what was paid for a car is not counted
$n$, $o$            THEN COALESCE(NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
$o$],
    [c_stats, '1', $n$            NULLIF(asking_price,0), NULLIF(current_value,0), 0)
$n$, $o$            NULLIF(asking_price,0), NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
$o$],
    [c_segm, '2', $n$      WHERE ph.vehicle_id = v.id
        AND ph.price_type <> 'purchase' AND ph.source <> 'expert_agent'  -- paid_facts_v1: visitors read the change, so neither what was paid nor a valuation from papers is in it
$n$, $o$      WHERE ph.vehicle_id = v.id
$o$],
    [c_trig, '1', $n$  photo_count INTEGER;
BEGIN
  -- paid_facts_v1: what was paid is neither read nor written here, and no value of the car is made of it; visitors read both columns
$n$, $o$  photo_count INTEGER;
  v_purchase_price NUMERIC;
BEGIN
  -- Get vehicle purchase price
  SELECT COALESCE(v.purchase_price, 0) INTO v_purchase_price
  FROM vehicles v
  WHERE v.id = NEW.vehicle_id;

$o$],
    [c_trig, '1', $n$    value_breakdown = jsonb_build_object(
$n$, $o$    current_value = v_purchase_price + parts_value + labor_value,
    value_breakdown = jsonb_build_object(
      'purchase_price', v_purchase_price,
$o$]];
  i int; v_def text; v_marked text[] := '{}';
BEGIN
  -- Every line is looked up before the first change. A function without the mark is left alone.
  FOR i IN 1 .. array_length(c_list, 1) LOOP
    v_def := pg_get_functiondef(c_list[i][1]::regprocedure);
    CONTINUE WHEN position('paid_facts_v1' IN v_def) = 0;
    IF (length(v_def) - length(replace(v_def, c_list[i][3], ''))) / length(c_list[i][3]) <> c_list[i][2]::int THEN
      RAISE EXCEPTION 'paid_facts undo: % carries the mark, not the text of line % of the list; read its live text first', c_list[i][1], i;
    END IF;
    v_marked := v_marked || c_list[i][1];
  END LOOP;
  FOR i IN 1 .. array_length(c_list, 1) LOOP
    CONTINUE WHEN c_list[i][1] <> ALL (v_marked);
    EXECUTE replace(pg_get_functiondef(c_list[i][1]::regprocedure), c_list[i][3], c_list[i][4]);
  END LOOP;
END $patches$;
COMMENT ON FUNCTION public.correct_vehicle_purchase_provenance(jsonb, text, text) IS
  'Sanctioned writer for vehicles.purchase_price/purchase_date/purchase_location. Cited (source.ref), expected-value guarded, audited in provenance_metadata.purchase_provenance_corrections. Service role only.';

DO $policies$
DECLARE v_try int := 0;
BEGIN
  LOOP
    BEGIN
      v_try := v_try + 1;
      DROP POLICY IF EXISTS vehicle_valuations_paid_read ON public.vehicle_valuations;
      DROP POLICY IF EXISTS vehicle_price_history_paid_read ON public.vehicle_price_history;
      EXIT;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF v_try >= 10 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $policies$;

GRANT SELECT ON public.vehicle_valuations_cache, public.vehicle_stats_cache, public.vehicle_validation_issues, public.price_change_alerts, public.build_cost_summary TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_vehicle_summary(uuid) TO PUBLIC, anon, authenticated;

DROP FUNCTION IF EXISTS public.retire_purchase_copies(uuid[], jsonb, text, text, boolean);

DO $watch$
BEGIN
  DELETE FROM public.private_row_probes p WHERE p.owner_lane = 'paid-facts' AND (p.relation, p.subject_kind, p.subject_column, p.reader) IN (
    ('vehicle_valuations', 'private_column', 'estimated_value', ''), ('vehicle_price_history', 'private_column', 'value', ''),
    ('vehicles', 'private_column', 'current_value', ''), ('vehicles', 'private_column', 'provenance_metadata', ''),
    ('nuke_estimates', 'private_column', 'deal_score', ''));
  IF to_regclass('public.private_row_policy_copies') IS NOT NULL THEN
    DELETE FROM public.private_row_policy_copies c WHERE c.reader = 'get_vehicle_profile_data(uuid)' AND c.relation = 'vehicle_valuations' AND c.owner_lane = 'paid-facts';
  END IF;
  DELETE FROM public.done_check_runs r WHERE r.key = 'paid-facts-patches-in-place';
  DELETE FROM public.done_checks d WHERE d.key = 'paid-facts-patches-in-place';
END $watch$;
