-- pricing v3: recalibrate confidence and intervals per segment, and a stricter deal gate for private asks (20261210120000).
--
-- WHY. Full OOT report for v3-exp-20261209: stated confidence above 0.5 was overconfident (0.755 stated -> 0.642
-- realised) and 80% intervals under-covered d1|p3 (0.63-0.69) and d3|p2|full (0.57). Separately, live v2 plus labels on
-- Craigslist rose to ~3,580 (FB ~1,000): half ask < 35% of the channel value, half not updated in 30 days, most thin.
-- WHAT.
-- 1. pricing_v3_recalibrate(run, k=200, fold=null, k_int=30): per segment, confidence = realised OOT within-20 share
--    shrunk toward pooled (k lots); interval scale = conformal factor on OOT residuals shrunk toward pooled (k_int).
--    Calibration-split values kept in pricing_v3_intervals.raw; idempotent. 2-fold cross-fit (fit on one half of
--    the OOT lots, scored on the other): 50/80/90 coverage .502/.801/.898, every segment's 80% coverage .759-.824,
--    reliability stated/realised .361/.328, .435/.438, .550/.634. Applied here; v3 rows refreshed on the next cron passes.
-- 2. pricing_v3_deal_gate_reason(vehicle, run): why a v3 ask is NOT a deal (null = deal). A deal is an ask below the
--    pessimistic channel low with calibrated confidence >= deal_min_confidence, on a listing seen in the last 30 days,
--    with plausible mileage, an ask >= 20% of value, >= 3 photos, no non-running / project text, and none of the
--    title / incomplete-or-race / not-running / scam cues found in full reads of live CL listings (READS.md). On the 4,578
--    flagged CL/FB asks shadow-scored 2026-12-09 this keeps CL 129 of 3,572 and FB 0 of 1,006.
--    The feed does not read it yet (needs the feed MV rebuild); a follow-up feed PR adds it before v3 promotes.
--    adverse_private_mult stays 1.5: the backtest holds no private-sale outcomes to fit it on.
-- REVERT: supabase/rollbacks/20261210120000_pricing_v3_recalibrate_and_private_deal_gate_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '170s';

ALTER TABLE public.pricing_v3_intervals ADD COLUMN IF NOT EXISTS raw jsonb;

CREATE OR REPLACE FUNCTION public.pricing_v3_recalibrate(p_run text, p_k double precision DEFAULT 200, p_fold text DEFAULT NULL, p_k_int double precision DEFAULT 30)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_pool record; v_res jsonb;
BEGIN
  -- start from the calibration-split intervals every time (idempotent)
  UPDATE public.pricing_v3_intervals SET q05 = (raw->>'q05')::float8, q10 = (raw->>'q10')::float8, q25 = (raw->>'q25')::float8,
         q50 = (raw->>'q50')::float8, q75 = (raw->>'q75')::float8, q90 = (raw->>'q90')::float8, q95 = (raw->>'q95')::float8,
         within20 = (raw->>'within20')::float8
  WHERE run_id = p_run AND raw IS NOT NULL;
  UPDATE public.pricing_v3_intervals SET raw = jsonb_build_object('q05', q05, 'q10', q10, 'q25', q25, 'q50', q50, 'q75', q75,
         'q90', q90, 'q95', q95, 'within20', within20)
  WHERE run_id = p_run AND raw IS NULL;

  CREATE TEMP TABLE IF NOT EXISTS _v3_recal (seg text, n int, w float8, f50 float8, f80 float8, f90 float8) ON COMMIT DROP;
  TRUNCATE _v3_recal;
  INSERT INTO _v3_recal
  SELECT coalesce(seg, '*'), count(*), avg(hit::int),
         percentile_cont(0.5) WITHIN GROUP (ORDER BY s50), percentile_cont(0.8) WITHIN GROUP (ORDER BY s80),
         percentile_cont(0.9) WITHIN GROUP (ORDER BY s90)
  FROM (
    SELECT i.segment seg, abs(exp(b.pred_lp - b.actual_lp) - 1) <= 0.2 hit,
           CASE WHEN r >= 0 THEN r / nullif(i.q75 - i.q50, 0) ELSE r / nullif(i.q25 - i.q50, 0) END s50,
           CASE WHEN r >= 0 THEN r / nullif(i.q90 - i.q50, 0) ELSE r / nullif(i.q10 - i.q50, 0) END s80,
           CASE WHEN r >= 0 THEN r / nullif(i.q95 - i.q50, 0) ELSE r / nullif(i.q05 - i.q50, 0) END s90
    FROM public.pricing_v3_backtest b
    CROSS JOIN LATERAL public.pricing_v3_interval(p_run, b.segment) i
    CROSS JOIN LATERAL (SELECT b.actual_lp - b.pred_lp - i.q50 AS r) rr
    WHERE b.run_id = p_run AND b.split = 'oot' AND b.pred_lp IS NOT NULL AND b.pred_lp_v2 IS NOT NULL
      AND (p_fold IS NULL OR (p_fold = 'a') = (md5(b.vehicle_id::text) < '8'))) z
  GROUP BY GROUPING SETS ((seg), ());
  SELECT * INTO v_pool FROM _v3_recal WHERE seg = '*';

  -- shrink each segment toward the pooled value with weight k: confidence = realised within-20 share,
  -- interval scale = conformal factor that makes the stated level hold on the fitting lots
  UPDATE public.pricing_v3_intervals i SET
    within20 = (coalesce(a.n, i.n) * coalesce(a.w, i.within20) + p_k * v_pool.w) / (coalesce(a.n, i.n) + p_k),
    q25 = i.q50 + (i.q25 - i.q50) * x.f50, q75 = i.q50 + (i.q75 - i.q50) * x.f50,
    q10 = i.q50 + (i.q10 - i.q50) * x.f80, q90 = i.q50 + (i.q90 - i.q50) * x.f80,
    q05 = i.q50 + (i.q05 - i.q50) * x.f90, q95 = i.q50 + (i.q95 - i.q50) * x.f90
  FROM public.pricing_v3_intervals i0
  LEFT JOIN _v3_recal a ON a.seg = i0.segment
  CROSS JOIN LATERAL (SELECT (coalesce(a.n, 0) * coalesce(a.f50, 0) + p_k_int * v_pool.f50) / (coalesce(a.n, 0) + p_k_int) f50,
                             (coalesce(a.n, 0) * coalesce(a.f80, 0) + p_k_int * v_pool.f80) / (coalesce(a.n, 0) + p_k_int) f80,
                             (coalesce(a.n, 0) * coalesce(a.f90, 0) + p_k_int * v_pool.f90) / (coalesce(a.n, 0) + p_k_int) f90) x
  WHERE i.run_id = p_run AND i0.run_id = i.run_id AND i0.segment = i.segment;

  v_res := jsonb_build_object('k', p_k, 'k_int', p_k_int, 'fold', p_fold, 'fit_split', 'oot', 'pooled', jsonb_build_object('n', v_pool.n,
             'within20', round(v_pool.w::numeric, 3), 'f50', round(v_pool.f50::numeric, 3), 'f80', round(v_pool.f80::numeric, 3),
             'f90', round(v_pool.f90::numeric, 3)), 'at', now());
  IF p_fold IS NULL THEN
    UPDATE public.pricing_runs SET result = coalesce(result, '{}'::jsonb)
           || jsonb_build_object('calibrate_raw', coalesce(result->'calibrate_raw', result->'calibrate'), 'recal', v_res, 'calibrate', public.pricing_v3_report(p_run))
    WHERE run_id = p_run;
  END IF;
  RETURN v_res;
END $fn$;

CREATE OR REPLACE FUNCTION public.pricing_v3_deal_gate_reason(p_vehicle uuid, p_run text DEFAULT NULL)
RETURNS text LANGUAGE sql STABLE SET search_path = public AS $fn$
  SELECT CASE
    WHEN e.vehicle_id IS NULL THEN 'no_v3_estimate'
    WHEN v.asking_price IS NULL OR v.asking_price <= 0 THEN 'no_active_ask'
    WHEN e.confidence IS NULL OR e.confidence < coalesce((SELECT value::numeric FROM public.pricing_config WHERE key = 'deal_min_confidence'), 0.35) THEN 'low_confidence'
    WHEN e.value_channel_low IS NULL OR v.asking_price >= e.value_channel_low THEN 'not_below_pessimistic_low'
    WHEN coalesce(v.listing_updated_at, v.created_at) < now() - interval '30 days' THEN 'stale_listing'
    WHEN (v.mileage <= 1000 AND v.year < extract(year FROM now()) - 2) OR v.mileage IN (11111, 111111, 99999, 999999, 123456, 12345) THEN 'placeholder_mileage'
    WHEN v.asking_price < 0.2 * e.value_channel THEN 'implausible_ask'
    WHEN coalesce((e.terms->'evidence'->>'n_photos')::int, 0) < 3 THEN 'few_photos'
    WHEN jsonb_typeof(e.terms->'text') = 'object' AND (e.terms->'text') ?| ARRAY['nonrun', 'project_d', 'project_t', 'tmu'] THEN 'project_or_nonrunning'
    -- cues from full reads of live CL listings (2026-12-09): every false plus_3 was one of these
    WHEN coalesce(v.title_status, '') ~* '(missing|lost|none|salvage|parts|bill of sale)'
      OR t.tx ~* '((no|without|missing|lost) (clean |clear )?title|title (is )?(missing|lost)|bill of sale only|salvage title|no vin)' THEN 'title_problem'
    WHEN t.tx ~* '(roller|rolling chassis|\mshell\M|no (motor|engine|trans|transmission|drivetrain)|without (an? )?(motor|engine|trans)|drag (car|shell)|race car|parts (car|truck|only))' THEN 'incomplete_or_race'
    WHEN t.tx ~* '(not running|doesn.?t run|does not run|non.?runn|needs (a |an )?(motor|engine|trans)|blown (motor|engine|head)|no brake)' THEN 'not_running'
    WHEN t.tx ~* '((@|📧|\(at\)) ?(gmail|yahoo|hotmail|outlook|icloud|aol)|(gmail|yahoo|hotmail|outlook|icloud) ?(dot )?com|gift card|deployed|shipping (is )?included|ebay (motors )?protection|refundable deposit)'
      OR (v.asking_price < 0.5 * e.value_channel AND coalesce((e.terms->'evidence'->>'n_photos')::int, 0) < 5) THEN 'scam_signals'
  END
  FROM public.vehicles v
  CROSS JOIN LATERAL (SELECT lower(concat_ws(' ', v.listing_title, v.title::text, v.highlights::text, v.known_flaws::text, v.modifications::text,
                                             left(coalesce(v.description, ''), 6000))) AS tx) t
  LEFT JOIN public.nuke_estimates_v2 e ON e.vehicle_id = v.id
       AND e.run_id = coalesce(p_run, (SELECT value FROM public.pricing_config WHERE key = 'scoring_v3_run'))
  WHERE v.id = p_vehicle
$fn$;

REVOKE ALL ON FUNCTION public.pricing_v3_recalibrate(text, double precision, text, double precision) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v3_recalibrate(text, double precision, text, double precision) TO service_role;
REVOKE ALL ON FUNCTION public.pricing_v3_deal_gate_reason(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pricing_v3_deal_gate_reason(uuid, text) TO service_role;

SELECT public.pricing_v3_recalibrate('v3-exp-20261209');
-- let pricing-v3-score rewrite existing v3 rows with the recalibrated intervals
UPDATE public.nuke_estimates_v2 SET computed_at = computed_at - interval '8 days' WHERE run_id = 'v3-exp-20261209';

commit;
