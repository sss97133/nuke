-- What somebody paid for a car stays with the car's people, also where it has been copied.
--
-- WHY. What an owner paid is for the car's own people (his rule of 2026-09-28): purchase_price, purchase_date and purchase_location are not granted to visitors on
--   vehicles, and get_vehicle_profile_data leaves them out. This file takes the same rule to what repeats the amount or is worked out from it.
-- THE ROWS
--   vehicle_valuations           a valuation worked out from an owner's papers (methodology expert_agent_v1: what was paid, and what was spent since) is read by the car's
--                                people, by a read policy and in the two readers that pass row security by, get_vehicle_profile_data and get_user_reconciliation. One worked
--                                out from public sales stays open.
--   vehicle_price_history        the same for what that script logged there (source expert_agent). Rows of type 'purchase' were closed already.
-- THE FUNCTIONS
--   get_user_garage, get_user_reconciliation, shop_priorities_read
--                                hand out purchase_price by vehicle_viewer_tied, the test of the rules above, and a shop's list of what is missing names it to the same people.
--   get_vehicle_investment_timeline
--                                lists the purchase for the car's people. 20261013170000 masked its amount for everybody else and kept its day on purpose; purchase_date is not
--                                granted on vehicles, so the day goes too. Receipts stay as they were, dated and without an amount.
--   recalculate_vehicle_value_from_evidence
--                                the trigger on timeline rows neither reads purchase_price nor writes a value of the car, as compute_vehicle_value since 20261124232500.
--   get_daily_value_trends, get_daily_import_trends, calculate_portfolio_value_server, refresh_portfolio_stats_cache
--                                sums over all public cars: purchase_price counts for nothing in them. Every other figure is as before.
--   market_segment_stats         compares today's values with the last logged price, whatever its kind; what was paid, and what the valuation script logged, is left out of that.
--   correct_vehicle_purchase_provenance
--                                keeps the old and the new price in superseded_rows and no longer on the car's own row (vehicles.provenance_metadata).
-- THE WORKING RELATIONS
--   vehicle_valuations_cache, vehicle_stats_cache, vehicle_validation_issues, price_change_alerts, build_cost_summary
--                                answer the service role only. No page, phone screen or function of ours reads them as a visitor; nor get_vehicle_summary, which adds up the
--                                first two and which nothing calls.
-- THE COPIES ON A CAR
--   retire_purchase_copies       takes them off named cars: the corrections kept on the row, a current_value that such a valuation or that trigger set, the deal score worked out
--                                from that value (vehicles, nuke_estimates; the estimate itself stays), and the rows of type 'current' that logged either or what was paid. All of
--                                it stays whole in superseded_rows, which only the service role reads. The stored copies behind the feed follow with the next run of their jobs.
-- WHAT STAYS OPEN. What a person typed on the page of their car, a current value or an asking price, also where it is what they paid: field_evidence holds it as user
--   input. The maker's list price; a price a public page states, such as a winning bid, where it stands as that. And a cost a shop wrote down itself
--   (organization_vehicles.cost_basis) stays with the members of that shop.
-- WHO THE CAR'S PEOPLE ARE. vehicle_viewer_tied: whoever the car's row names, who they let in, an approved owner, an administrator. The car page keeps its own, narrower
--   test (v_insider): whoever only made the page reads the valuation in the table and not on the page.
-- NOT DONE BY THIS FILE. No car changes when it is applied. retire_purchase_copies is called for named cars, first as a dry run, which is its default.
-- UNDO: supabase/rollbacks/20261231134700_what_was_paid_stays_with_the_car_down.sql. What was taken off cars is put back from superseded_rows, by hand.
SET lock_timeout = '3s';
SET statement_timeout = '60s';

DO $needs$
BEGIN
  IF to_regclass('public.superseded_rows') IS NULL OR to_regclass('public.field_evidence') IS NULL OR to_regclass('public.timeline_events') IS NULL
     OR to_regclass('public.nuke_estimates') IS NULL OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL
     OR to_regclass('public.vehicle_valuations_cache') IS NULL OR to_regclass('public.vehicle_stats_cache') IS NULL OR to_regclass('public.vehicle_validation_issues') IS NULL
     OR to_regclass('public.price_change_alerts') IS NULL OR to_regclass('public.build_cost_summary') IS NULL OR to_regprocedure('public.get_vehicle_summary(uuid)') IS NULL THEN
    RAISE EXCEPTION 'paid_facts: needs superseded_rows, field_evidence, timeline_events, nuke_estimates, vehicle_viewer_tied, the five working relations and get_vehicle_summary';
  END IF;
  IF has_column_privilege('anon', 'public.vehicles', 'purchase_price', 'SELECT') OR has_column_privilege('authenticated', 'public.vehicles', 'purchase_price', 'SELECT') THEN
    RAISE EXCEPTION 'paid_facts: purchase_price itself is open to visitors; a copy would be closed while the amount stands open';
  END IF;
END $needs$;

-- The functions. Each keeps its live text but for the lines named here; first every line is looked for in every function, then they are changed, all or none. The car page
-- answers any error with an empty page, so it is asked for one car before and after.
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
  -- function, how often the text stands in it, the text, what takes its place
  c_list   constant text[] := ARRAY[
    -- The car page: the rule of vehicle_valuations.
    [c_page, '1', $o$      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
$o$, $n$      FROM public.vehicle_valuations vv
      WHERE vv.vehicle_id = p_vehicle_id
        AND (v_insider OR vv.methodology IS DISTINCT FROM 'expert_agent_v1')  -- paid_facts_v1: vehicle_valuations_paid_read, the table's own rule
$n$],
    -- The corrector: one row for each car and call in superseded_rows, and nothing on the car's own row.
    [c_fix, '1', $o$        ELSE purchase_location END,
      provenance_metadata = COALESCE(provenance_metadata, '{}'::jsonb) || jsonb_build_object(
        'purchase_provenance_corrections',
          COALESCE(provenance_metadata -> 'purchase_provenance_corrections', '[]'::jsonb) || v_audit)
    WHERE id = v_id;
$o$, $n$        ELSE purchase_location END
    WHERE id = v_id;
    -- paid_facts_v1: what it was, what it is and who says so stay whole here; the car's own row is read by visitors.
    INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    VALUES ('vehicles', v_id, jsonb_build_object('purchase_provenance_corrections', v_audit),
            COALESCE(p_asserted_by, 'agent'), v_source, COALESCE(v_row ->> 'reason', p_reason, 'what was paid is corrected from the cited source'));
$n$],
    -- An account's own cars, by the test of the rules below.
    [c_garage, '1', $o$         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) THEN v.purchase_price END,
$o$, $n$         -- paid_facts_v1: what was paid is for the car's own people, as the car knows them
         CASE WHEN (SELECT is_own FROM viewer) AND (d.pr <> 6 OR o.reported) AND v.purchase_price IS NOT NULL AND public.vehicle_viewer_tied(v.id) THEN v.purchase_price END,
$n$],
    [c_recon, '1', $o$    FROM vehicle_valuations x WHERE x.vehicle_id IN (SELECT id FROM v)
$o$, $n$    FROM vehicle_valuations x WHERE x.vehicle_id IN (SELECT id FROM v)
      AND (x.methodology IS DISTINCT FROM 'expert_agent_v1' OR public.vehicle_viewer_tied(x.vehicle_id))  -- paid_facts_v1: vehicle_valuations_paid_read, the table's own rule
$n$],
    [c_recon, '1', $o$           'purchase_on_row_unsourced', CASE WHEN c.purchase_usd IS NULL THEN c.purchase_price END,
$o$, $n$           'purchase_on_row_unsourced', CASE WHEN c.purchase_usd IS NULL AND public.vehicle_viewer_tied(c.id) THEN c.purchase_price END,  -- paid_facts_v1
$n$],
    -- A shop's own cars: the same, for what was paid and when.
    [c_shop, '1', $o$      coalesce(ov.cost_basis, v.purchase_price) AS basis,
      CASE WHEN ov.cost_basis IS NOT NULL THEN 'organization_vehicles.cost_basis'
           WHEN v.purchase_price IS NOT NULL THEN 'vehicles.purchase_price' END AS basis_source,
      coalesce(v.purchase_date, ov.start_date) AS acquired_on,
$o$, $n$      coalesce(ov.cost_basis, paid.price) AS basis,
      CASE WHEN ov.cost_basis IS NOT NULL THEN 'organization_vehicles.cost_basis'
           WHEN paid.price IS NOT NULL THEN 'vehicles.purchase_price' END AS basis_source,
      coalesce(paid.day, ov.start_date) AS acquired_on,
$n$],
    [c_shop, '1', $o$    FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.relationship_type = 'owner' AND ov.status = 'active'
$o$, $n$    FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
    -- paid_facts_v1: what was paid, and when, is for the car's own people, as the car knows them
    LEFT JOIN LATERAL (SELECT v.purchase_price AS price, v.purchase_date AS day
                       WHERE (v.purchase_price IS NOT NULL OR v.purchase_date IS NOT NULL) AND public.vehicle_viewer_tied(v.id)) paid ON true
    WHERE p_org IS NOT NULL AND ov.organization_id = p_org AND ov.relationship_type = 'owner' AND ov.status = 'active'
$n$],
    [c_shop, '1', $o$    ORDER BY ov.vehicle_id, coalesce(ov.cost_basis, v.purchase_price) NULLS LAST, ov.created_at
$o$, $n$    ORDER BY ov.vehicle_id, coalesce(ov.cost_basis, paid.price) NULLS LAST, ov.created_at
$n$],
    [c_shop, '1', $o$          CASE WHEN h.basis IS NULL THEN 'purchase_price' END,
          CASE WHEN h.acquired_on IS NULL THEN 'acquisition_date' END,
$o$, $n$          -- paid_facts_v1: to anybody else it is not missing but not theirs to read
          CASE WHEN h.basis IS NULL AND public.vehicle_viewer_tied(h.vehicle_id) THEN 'purchase_price' END,
          CASE WHEN h.acquired_on IS NULL AND public.vehicle_viewer_tied(h.vehicle_id) THEN 'acquisition_date' END,
$n$],
    -- The curve of what went into a car.
    [c_curve, '1', $o$  IF v_purchase_price IS NOT NULL AND v_purchase_price > 0 THEN
$o$, $n$  IF v_owner AND v_purchase_price > 0 THEN  -- paid_facts_v1: the purchase, its day included, is for the car's own people
$n$],
    [c_curve, '1', $o$                  'note', 'No purchase_price or no dated receipt to anchor a baseline.')),
$o$, $n$                  'note', CASE WHEN v_owner THEN 'No purchase_price or no dated receipt to anchor a baseline.' ELSE 'What was paid for a car is for its own people.' END)),
$n$],
    -- Sums over all public cars.
    [c_days, '1', $o$      SUM(COALESCE(purchase_price, 0)) FILTER (WHERE purchase_price > 0) AS cost_value,
$o$, $n$      0::numeric AS cost_value,  -- paid_facts_v1: what was paid for a car is not counted
$n$],
    [c_days, '1', $o$          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
$o$, $n$          NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$],
    [c_in, '2', $o$          NULLIF(current_value, 0),
          NULLIF(purchase_price, 0),
$o$, $n$          NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$],
    [c_in, '1', $o$FILTER (WHERE COALESCE(sale_price, asking_price, current_value, purchase_price) > 0) AS avg_value
$o$, $n$FILTER (WHERE COALESCE(sale_price, asking_price, current_value) > 0) AS avg_value
$n$],
    [c_all, '2', $o$            NULLIF(current_value, 0),
            NULLIF(purchase_price, 0),
$o$, $n$            NULLIF(current_value, 0),  -- paid_facts_v1: and not what was paid
$n$],
    [c_all, '1', $o$      SUM(purchase_price) FILTER (WHERE purchase_price > 0) as value_cost_total,
$o$, $n$      0::numeric as value_cost_total,  -- paid_facts_v1: what was paid for a car is not counted
$n$],
    [c_stats, '1', $o$            THEN COALESCE(NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
$o$, $n$            THEN COALESCE(NULLIF(current_value,0), 0)  -- paid_facts_v1: what was paid for a car is not counted
$n$],
    [c_stats, '1', $o$            NULLIF(asking_price,0), NULLIF(current_value,0), NULLIF(purchase_price,0), 0)
$o$, $n$            NULLIF(asking_price,0), NULLIF(current_value,0), 0)
$n$],
    [c_segm, '2', $o$      WHERE ph.vehicle_id = v.id
$o$, $n$      WHERE ph.vehicle_id = v.id
        AND ph.price_type <> 'purchase' AND ph.source <> 'expert_agent'  -- paid_facts_v1: visitors read the change, so neither what was paid nor a valuation from papers is in it
$n$],
    -- The trigger on timeline rows.
    [c_trig, '1', $o$  photo_count INTEGER;
  v_purchase_price NUMERIC;
BEGIN
  -- Get vehicle purchase price
  SELECT COALESCE(v.purchase_price, 0) INTO v_purchase_price
  FROM vehicles v
  WHERE v.id = NEW.vehicle_id;

$o$, $n$  photo_count INTEGER;
BEGIN
  -- paid_facts_v1: what was paid is neither read nor written here, and no value of the car is made of it; visitors read both columns
$n$],
    [c_trig, '1', $o$    current_value = v_purchase_price + parts_value + labor_value,
    value_breakdown = jsonb_build_object(
      'purchase_price', v_purchase_price,
$o$, $n$    value_breakdown = jsonb_build_object(
$n$]];
  i int; v_def text; v_new text[] := '{}'; v_car uuid; v_before boolean;
BEGIN
  -- Every line is looked up before the first change. A function that carries the mark from an earlier run is left alone.
  FOR i IN 1 .. array_length(c_list, 1) LOOP
    v_def := pg_get_functiondef(c_list[i][1]::regprocedure);
    CONTINUE WHEN position('paid_facts_v1' IN v_def) > 0;
    IF (length(v_def) - length(replace(v_def, c_list[i][3], ''))) / length(c_list[i][3]) <> c_list[i][2]::int THEN
      RAISE EXCEPTION 'paid_facts: % does not carry the text of line % of the list % time(s); read its live text first', c_list[i][1], i, c_list[i][2];
    END IF;
    v_new := v_new || c_list[i][1];
  END LOOP;

  SELECT v.id INTO v_car FROM public.vehicles v WHERE v.is_public AND v.deleted_at IS NULL LIMIT 1;
  v_before := public.get_vehicle_profile_data(v_car) IS NOT NULL;
  FOR i IN 1 .. array_length(c_list, 1) LOOP
    CONTINUE WHEN c_list[i][1] <> ALL (v_new);
    EXECUTE replace(pg_get_functiondef(c_list[i][1]::regprocedure), c_list[i][3], c_list[i][4]);
  END LOOP;
  IF v_before AND public.get_vehicle_profile_data(v_car) IS NULL THEN RAISE EXCEPTION 'paid_facts: get_vehicle_profile_data stopped answering; every patch is taken back'; END IF;
END $patches$;

-- The rows themselves. The methodology and the source say where a figure was worked out from; that decides who reads it, not what the row looks like.
-- The price history comes first, as in a call that sets a value: the trigger on vehicles logs it, then the valuation is written. Both rules come in one step or neither.
DO $policies$
DECLARE v_try int := 0;
BEGIN
  LOOP
    BEGIN
      v_try := v_try + 1;
      DROP POLICY IF EXISTS vehicle_price_history_paid_read ON public.vehicle_price_history;
      CREATE POLICY vehicle_price_history_paid_read ON public.vehicle_price_history AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (CASE WHEN source <> 'expert_agent' THEN true ELSE coalesce(public.vehicle_viewer_tied(vehicle_id), false) END);
      DROP POLICY IF EXISTS vehicle_valuations_paid_read ON public.vehicle_valuations;
      CREATE POLICY vehicle_valuations_paid_read ON public.vehicle_valuations AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (CASE WHEN methodology IS DISTINCT FROM 'expert_agent_v1' THEN true ELSE coalesce(public.vehicle_viewer_tied(vehicle_id), false) END);
      EXIT;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF v_try >= 10 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
END $policies$;
COMMENT ON POLICY vehicle_valuations_paid_read ON public.vehicle_valuations IS
  'A valuation worked out from an owner''s papers (methodology expert_agent_v1: what was paid, and what was spent since) is read by the car''s own people only, as vehicles.purchase_price is.';
COMMENT ON POLICY vehicle_price_history_paid_read ON public.vehicle_price_history IS
  'What the valuation from an owner''s papers logged as a price (source expert_agent) is read by the car''s own people only, as vehicles.purchase_price is.';

-- The working relations, and the one function that adds two of them up. The service role keeps all of it. The view's own source, build_cost_comparison, was closed already.
REVOKE SELECT ON public.vehicle_valuations_cache, public.vehicle_stats_cache, public.vehicle_validation_issues, public.price_change_alerts FROM anon, authenticated;
REVOKE ALL ON public.build_cost_summary FROM anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.get_vehicle_summary(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_vehicle_summary(uuid) TO service_role;
COMMENT ON FUNCTION public.correct_vehicle_purchase_provenance(jsonb, text, text) IS
  'Sanctioned writer for vehicles.purchase_price/purchase_date/purchase_location. Cited (source.ref), expected-value guarded. Old and new, who says so, from what and why are kept in superseded_rows (source_table vehicles, row_data purchase_provenance_corrections), one row for each car and call; the car''s own row carries no trace. Service role only.';

-- The one writer that takes the copies off a car. A new function may be called by everybody until that is revoked, and this one not even for that moment: it is made
-- empty and closed in one statement, and the text below keeps what it finds.
DO $closed$
BEGIN
  IF to_regprocedure('public.retire_purchase_copies(uuid[],jsonb,text,text,boolean)') IS NULL THEN
    CREATE FUNCTION public.retire_purchase_copies(p_vehicle_ids uuid[], p_source jsonb, p_reason text, p_asserted_by text DEFAULT 'agent', p_dry_run boolean DEFAULT true)
      RETURNS jsonb LANGUAGE sql AS 'SELECT NULL::jsonb';
    REVOKE ALL ON FUNCTION public.retire_purchase_copies(uuid[], jsonb, text, text, boolean) FROM PUBLIC, anon, authenticated;
  END IF;
END $closed$;

-- Each car is one step that holds or falls alone, its lock included: a car somebody else is writing is refused after two seconds, and the others go on. A dry run does the whole step and takes it back, so it finds what a real run would find. Counts and column names come
-- back, never an amount; why a car was refused is a code, a constraint or a function's name, because the message of an error can hold the amount.
CREATE OR REPLACE FUNCTION public.retire_purchase_copies(p_vehicle_ids uuid[], p_source jsonb, p_reason text, p_asserted_by text DEFAULT 'agent', p_dry_run boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET lock_timeout = '2s' AS $f$
DECLARE
  c_dry constant boolean := p_dry_run IS DISTINCT FROM false;
  -- What a valuation sets, the trigger on vehicles logs in the same call; the script writes the valuation right after.
  c_same constant interval := interval '10 minutes';
  v_id uuid; v_car public.vehicles; v_kept jsonb; v_paid numeric[]; v_sums numeric[]; v_typed numeric[]; v_worth boolean; v_score boolean; v_history int; v_says jsonb; v_code text; v_name text; v_where text;
  v_out jsonb := '[]'; v_missing jsonb := '[]'; v_refused jsonb := '[]';
BEGIN
  IF coalesce(cardinality(p_vehicle_ids), 0) NOT BETWEEN 1 AND 50 THEN RAISE EXCEPTION 'retire_purchase_copies: between 1 and 50 cars a call'; END IF;
  IF coalesce(p_source ->> 'ref', '') = '' OR coalesce(btrim(p_reason), '') = '' OR coalesce(btrim(p_asserted_by), '') = '' THEN
    RAISE EXCEPTION 'retire_purchase_copies: a cited source (source.ref), a reason and who says so are required';
  END IF;
  FOR v_id IN SELECT DISTINCT i FROM unnest(p_vehicle_ids) i WHERE i IS NOT NULL ORDER BY 1 LOOP
    v_says := NULL;
    BEGIN
      SELECT v.* INTO v_car FROM public.vehicles v WHERE v.id = v_id FOR UPDATE;
      IF NOT FOUND THEN v_missing := v_missing || to_jsonb(v_id); CONTINUE; END IF;
      v_kept := v_car.provenance_metadata -> 'purchase_provenance_corrections';
      -- Every price known to have been paid: on the car, in its closed price log, and in its corrections, those kept on the row and those kept in superseded_rows since.
      SELECT coalesce(array_agg(DISTINCT round(a, 2)), '{}') INTO v_paid FROM (
        SELECT v_car.purchase_price::numeric
        UNION ALL SELECT h.value FROM public.vehicle_price_history h WHERE h.vehicle_id = v_id AND h.price_type = 'purchase'
        UNION ALL SELECT CASE WHEN pg_input_is_valid(j #>> '{}', 'numeric') THEN (j #>> '{}')::numeric END
                    FROM (SELECT v_kept UNION ALL SELECT s.row_data -> 'purchase_provenance_corrections' FROM public.superseded_rows s WHERE s.source_table = 'vehicles' AND s.row_id = v_id) k (kept),
                         jsonb_path_query(k.kept, 'lax $[*] ? (@.field == "purchase_price").*') j WHERE jsonb_typeof(j) IN ('string', 'number')) x (a) WHERE a > 0;
      -- What the trigger on timeline rows made of it, as those rows stand now: what was paid, 50 for every detected part and 150 for every row that names some.
      SELECT coalesce(array_agg(p + r.round_sum), '{}') INTO v_sums FROM unnest(v_paid) p, (
        SELECT 150 * count(*) + 50 * coalesce(sum(jsonb_array_length(CASE WHEN jsonb_typeof(t.metadata -> 'ai_detected_parts') = 'array' THEN t.metadata -> 'ai_detected_parts' ELSE '[]' END)), 0) AS round_sum
          FROM public.timeline_events t WHERE t.vehicle_id = v_id AND t.metadata ? 'ai_detected_parts') r WHERE r.round_sum > 0;
      -- What a person typed as the value of the car stays, and so does its log, whatever it repeats.
      SELECT coalesce(array_agg(DISTINCT round(n, 2)), '{}') INTO v_typed FROM (
        SELECT CASE WHEN pg_input_is_valid(y.words, 'numeric') THEN y.words::numeric END
          FROM (SELECT regexp_replace(f.proposed_value, '[$, ]', '', 'g') FROM public.field_evidence f
                 WHERE f.vehicle_id = v_id AND f.field_name = 'current_value' AND f.source_type LIKE 'user\_input%') y (words)) x (n) WHERE n IS NOT NULL;
      -- The shown value goes when that trigger or a valuation from the owner's papers set it. Being the same amount is not enough: the log says when it was set.
      v_worth := coalesce(v_car.current_value <> ALL (v_typed) AND (v_car.current_value = ANY (v_sums) OR EXISTS (
        SELECT 1 FROM public.vehicle_valuations w JOIN public.vehicle_price_history h ON h.vehicle_id = w.vehicle_id AND h.price_type = 'current' AND h.source = 'db_trigger' AND h.value = v_car.current_value
         WHERE w.vehicle_id = v_id AND w.methodology = 'expert_agent_v1' AND w.estimated_value > 0 AND round(w.estimated_value, 2) = v_car.current_value
           AND h.created_at BETWEEN w.created_at - c_same AND w.created_at + c_same)), false);

      -- In the log the amount is enough, whenever it was set: a row that repeats what was paid or such a valuation says it to everybody. A person's own entries stay, and
      -- the log of a value that stays; the script's rows stay too, closed by the read rule.
      WITH gone AS (DELETE FROM public.vehicle_price_history h WHERE h.vehicle_id = v_id AND h.price_type = 'current' AND h.source NOT IN ('dealer_input', 'admin_bulk_editor', 'admin_csv_import', 'expert_agent')
                       AND round(h.value, 2) <> ALL (v_typed) AND (v_worth OR h.value IS DISTINCT FROM v_car.current_value)
                       AND (round(h.value, 2) = ANY (v_paid || v_sums) OR EXISTS (
                         SELECT 1 FROM public.vehicle_valuations w WHERE w.vehicle_id = v_id AND w.methodology = 'expert_agent_v1' AND w.estimated_value > 0 AND round(w.estimated_value, 2) = round(h.value, 2)))
                     RETURNING h.*)
      INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason) SELECT 'vehicle_price_history', g.id, to_jsonb(g), p_asserted_by, p_source, p_reason FROM gone g;
      GET DIAGNOSTICS v_history = ROW_COUNT;

      -- A score that was worked out from the shown value and a public estimate gives the value back, so it goes with it. The estimate stays.
      v_score := false;
      IF v_worth THEN
        WITH gone AS (UPDATE public.nuke_estimates e SET deal_score = NULL, deal_score_label = NULL
                        FROM (SELECT o.id, o.deal_score, o.deal_score_label FROM public.nuke_estimates o WHERE o.vehicle_id = v_id AND o.deal_score IS NOT NULL FOR UPDATE) was
                       WHERE e.id = was.id RETURNING was.*)
        INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
        SELECT 'nuke_estimates', g.id, jsonb_build_object('deal_score', g.deal_score, 'deal_score_label', g.deal_score_label), p_asserted_by, p_source, p_reason FROM gone g;
        v_score := FOUND OR v_car.deal_score IS NOT NULL;
      END IF;

      IF v_worth OR v_kept IS NOT NULL THEN
        INSERT INTO public.superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
        VALUES ('vehicles', v_id, CASE WHEN v_worth THEN jsonb_strip_nulls(jsonb_build_object('current_value', v_car.current_value, 'deal_score', v_car.deal_score)) ELSE '{}' END
                               || CASE WHEN v_kept IS NOT NULL THEN jsonb_build_object('purchase_provenance_corrections', v_kept) ELSE '{}' END, p_asserted_by, p_source, p_reason);
        UPDATE public.vehicles v SET current_value = CASE WHEN v_worth THEN NULL ELSE v.current_value END, deal_score = CASE WHEN v_worth THEN NULL ELSE v.deal_score END,
               provenance_metadata = CASE WHEN v_kept IS NULL THEN v.provenance_metadata ELSE v.provenance_metadata - 'purchase_provenance_corrections' END WHERE v.id = v_id;
        IF EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = v_id AND (v_worth AND (v.current_value IS NOT NULL OR v.deal_score IS NOT NULL) OR v_kept IS NOT NULL AND v.provenance_metadata ? 'purchase_provenance_corrections')) THEN
          RAISE EXCEPTION USING ERRCODE = 'PF001', MESSAGE = 'retire_purchase_copies: a trigger put the figure back';
        END IF;
      END IF;
      IF v_worth OR v_kept IS NOT NULL OR v_history > 0 THEN
        v_says := jsonb_build_object('vehicle_id', v_id, 'current_value', v_worth, 'deal_score', v_score, 'corrections', v_kept IS NOT NULL, 'history', v_history);
      END IF;
      IF c_dry THEN RAISE EXCEPTION USING ERRCODE = 'PF002', MESSAGE = 'retire_purchase_copies: a dry run takes its work back'; END IF;
    EXCEPTION
      WHEN SQLSTATE 'PF002' THEN NULL;
      WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_name = CONSTRAINT_NAME, v_where = PG_EXCEPTION_CONTEXT;
        v_refused := v_refused || jsonb_build_object('vehicle_id', v_id, 'because', CASE WHEN v_code = 'PF001' THEN 'a trigger put the figure back'
                                    ELSE concat_ws(' ', v_code, nullif(v_name, ''), substring(v_where FROM 'function ([a-z0-9_.]+)')) END);
    END;
    IF v_says IS NOT NULL THEN v_out := v_out || v_says; END IF;
  END LOOP;
  RETURN jsonb_build_object('dry_run', c_dry, 'cars', jsonb_array_length(v_out), 'changed', v_out, 'refused', v_refused, 'missing', v_missing);
END $f$;
COMMENT ON FUNCTION public.retire_purchase_copies(uuid[], jsonb, text, text, boolean) IS
  'Takes the copies of what somebody paid off named cars: the corrections kept in provenance_metadata, a current_value that a valuation from the owner''s papers or the trigger on timeline rows set, the deal score worked out from it, and the history rows of type current that logged either or what was paid. What a person typed stays. Everything is kept whole in superseded_rows. Service role only; a dry run unless told otherwise; 1 to 50 cars a call; answers without an amount.';
REVOKE ALL ON FUNCTION public.retire_purchase_copies(uuid[], jsonb, text, text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retire_purchase_copies(uuid[], jsonb, text, text, boolean) TO service_role;

-- get_vehicle_profile_data repeats the rules of vehicle_valuations now, so its copy of them is recorded: when one changes, the watch says which reader to read again.
DO $copies$
DECLARE c_filter constant text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL OR to_regprocedure('public.private_row_policy_hash(text,text)') IS NULL THEN RETURN; END IF;
  INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note, active)
  SELECT 'get_vehicle_profile_data(uuid)', 'vehicle_valuations', c_filter, h.policy_hash, 'paid-facts', '20261231134700 restates vehicle_valuations_paid_read for the latest valuation', true
    FROM public.private_row_policy_hash('vehicle_valuations', c_filter) h
  ON CONFLICT (reader, relation, policy_filter) DO UPDATE SET recorded_hash = EXCLUDED.recorded_hash, recorded_at = now(), note = EXCLUDED.note, owner_lane = EXCLUDED.owner_lane, active = true;
END $copies$;

-- The four-hourly watch asks as a visitor. The first two lines find rows a rule closes; the others find nothing once the copies are off the cars.
INSERT INTO public.private_row_probes (relation, subject_kind, subject_column, reader, row_key, sample_filter, sample_size, audiences, rank, owner_lane, note, active) VALUES
  ('vehicle_valuations', 'private_column', 'estimated_value', '', 'id', $q$x.methodology = 'expert_agent_v1'$q$, 10, ARRAY['anon','authenticated'], 83, 'paid-facts',
   'a valuation worked out from the papers of an owner is read by the people of the car, not by a visitor', true),
  ('vehicle_price_history', 'private_column', 'value', '', 'id',
   $q$x.source = 'expert_agent' AND x.vehicle_id = ANY (ARRAY(SELECT v.vehicle_id FROM public.vehicle_valuations v WHERE v.methodology = 'expert_agent_v1'))$q$, 10, ARRAY['anon','authenticated'], 84, 'paid-facts',
   'what such a valuation logged as a price is read by the people of the car, not by a visitor', true),
  ('vehicles', 'private_column', 'current_value', '', 'id',
   $q$x.id = ANY (ARRAY(SELECT v.id FROM public.vehicle_valuations w JOIN public.vehicles v ON v.id = w.vehicle_id
          JOIN public.vehicle_price_history h ON h.vehicle_id = v.id AND h.price_type = 'current' AND h.source = 'db_trigger' AND h.value = v.current_value
         WHERE w.methodology = 'expert_agent_v1' AND w.estimated_value > 0 AND v.current_value = round(w.estimated_value, 2)
           AND h.created_at BETWEEN w.created_at - interval '10 minutes' AND w.created_at + interval '10 minutes'
           AND NOT EXISTS (SELECT 1 FROM public.field_evidence f WHERE f.vehicle_id = v.id AND f.field_name = 'current_value' AND f.source_type LIKE 'user\_input%'
             AND CASE WHEN pg_input_is_valid(regexp_replace(f.proposed_value, '[$, ]', '', 'g'), 'numeric') THEN round(regexp_replace(f.proposed_value, '[$, ]', '', 'g')::numeric, 2) = v.current_value END)))$q$, 10, ARRAY['anon','authenticated'], 85, 'paid-facts',
   'the value shown on a public car was not set by a valuation from the papers of its owner', true),
  ('vehicles', 'private_column', 'provenance_metadata', '', 'id',
   $q$x.id = ANY (ARRAY(SELECT v.id FROM public.vehicle_valuations w JOIN public.vehicles v ON v.id = w.vehicle_id WHERE v.provenance_metadata ? 'purchase_provenance_corrections'))$q$, 10, ARRAY['anon','authenticated'], 86, 'paid-facts',
   'a correction of what somebody paid is not kept on the row of the car, which visitors read', true),
  ('nuke_estimates', 'private_column', 'deal_score', '', 'id',
   $q$x.vehicle_id = ANY (ARRAY(SELECT v.id FROM public.vehicle_valuations w JOIN public.vehicles v ON v.id = w.vehicle_id
         WHERE w.methodology = 'expert_agent_v1' AND v.current_value IS NULL AND v.asking_price IS NULL))$q$, 10, ARRAY['anon','authenticated'], 88, 'paid-facts',
   'a deal score goes with the value it was worked out from: a car that shows neither a value nor an asking price has none', true)
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE
  SET row_key = EXCLUDED.row_key, sample_filter = EXCLUDED.sample_filter, sample_size = EXCLUDED.sample_size, audiences = EXCLUDED.audiences, rank = EXCLUDED.rank, owner_lane = EXCLUDED.owner_lane,
      note = EXCLUDED.note, active = EXCLUDED.active;

-- A later version of one of these functions, written from an older text, would lose its line without a sound; a new grant would open a relation again.
INSERT INTO public.done_checks (key, expectation, count_sql, stall_days, said_done_in) VALUES
  ('paid-facts-patches-in-place', 'What was paid for a car follows the rule of the purchase price in twelve functions and five working relations.',
   $q$SELECT count(*) FILTER (WHERE NOT x.ok) AS left_n, count(*) AS of_n FROM (
        SELECT coalesce(position('paid_facts_v1' IN p.prosrc), 0) > 0 AS ok
          FROM (VALUES ('public.get_vehicle_profile_data(uuid)'), ('public.correct_vehicle_purchase_provenance(jsonb,text,text)'), ('public.get_user_garage(uuid)'),
                       ('public.get_user_reconciliation(uuid,text)'), ('public.shop_priorities_read(timestamp with time zone,uuid)'), ('public.get_daily_value_trends(integer)'),
                       ('public.get_daily_import_trends(integer)'), ('public.calculate_portfolio_value_server()'), ('public.recalculate_vehicle_value_from_evidence()'),
                       ('public.get_vehicle_investment_timeline(uuid)'), ('public.refresh_portfolio_stats_cache()'), ('public.market_segment_stats(uuid)')) f (n)
          LEFT JOIN pg_catalog.pg_proc p ON p.oid = to_regprocedure(f.n)
        UNION ALL SELECT NOT (has_table_privilege('anon', c.oid, 'SELECT') OR has_table_privilege('authenticated', c.oid, 'SELECT'))
          FROM pg_catalog.pg_class c WHERE c.oid IN (to_regclass('public.vehicle_valuations_cache'), to_regclass('public.vehicle_stats_cache'), to_regclass('public.vehicle_validation_issues'),
                                                     to_regclass('public.price_change_alerts'), to_regclass('public.build_cost_summary'))) x$q$,
   0, 'supabase/migrations/20261231134700_what_was_paid_stays_with_the_car.sql')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, stall_days = EXCLUDED.stall_days, said_done_in = EXCLUDED.said_done_in;
