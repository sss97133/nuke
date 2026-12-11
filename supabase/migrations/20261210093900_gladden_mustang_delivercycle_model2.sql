-- Gladden Mustang motorcycle lines the 20261210093100 rule missed: "Delivery Cycle" (spelled apart from Delivercycle)
-- and the first "Model 2". Ford-texted, dated before the Ford Mustang (1964): re-identified through
-- resync_vehicle_canonical_make, the same writer and trail as 20261210093100.
-- Revert: point the rule row (run_id gladden_mustang_delivercycle_model2_20261210093900) elsewhere and re-run
-- resync_vehicle_canonical_make on the 2 ids it named; superseded_rows holds their prior canonical make.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

INSERT INTO public.canonical_make_model_rules (make_text, model_pattern, canonical_make_id, year_min, year_max, rule, source_url, run_id)
SELECT 'Ford', '^mustang\s+(delivery\s*cycle|model\s*2)\M', cm.id, NULL, 1963,
       'make text Ford with the Gladden Mustang Delivercycle or Model 2 line dated before the Ford Mustang (1964) is the '
       || 'Gladden Products Mustang motorcycle (1946-1965), not a Ford',
       'https://en.wikipedia.org/wiki/Mustang_(motorcycle)', 'gladden_mustang_delivercycle_model2_20261210093900'
  FROM public.canonical_makes cm
 WHERE cm.id = '19005c04-1102-42a2-ae10-d8c37d456b91'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_make_model_rules r
                    WHERE r.run_id = 'gladden_mustang_delivercycle_model2_20261210093900');

DO $apply_make$
DECLARE v_ids uuid[];
BEGIN
  PERFORM set_config('statement_timeout', '10s', true);
  SELECT array_agg(v.id) INTO v_ids
    FROM public.vehicles v
   WHERE lower(btrim(v.make)) = 'ford' AND v.year <= 1963 AND v.model ~* '^mustang\s+(delivery\s*cycle|model\s*2)\M'
     AND v.deleted_at IS NULL
     AND v.canonical_make_id IS DISTINCT FROM '19005c04-1102-42a2-ae10-d8c37d456b91';
  IF v_ids IS NOT NULL THEN
    PERFORM public.resync_vehicle_canonical_make(v_ids, true);
  END IF;
END $apply_make$;
