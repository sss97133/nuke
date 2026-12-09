-- undo 20261209280000: restore calibration-split intervals and the raw report, drop the new functions.
begin;
set local lock_timeout = '5s';
UPDATE public.pricing_v3_intervals SET q05 = (raw->>'q05')::float8, q10 = (raw->>'q10')::float8, q25 = (raw->>'q25')::float8,
       q50 = (raw->>'q50')::float8, q75 = (raw->>'q75')::float8, q90 = (raw->>'q90')::float8, q95 = (raw->>'q95')::float8,
       within20 = (raw->>'within20')::float8, raw = NULL
WHERE raw IS NOT NULL;
UPDATE public.pricing_runs SET result = result || jsonb_build_object('calibrate', result->'calibrate_raw') - 'calibrate_raw' - 'recal'
WHERE result ? 'calibrate_raw';
DROP FUNCTION IF EXISTS public.pricing_v3_recalibrate(text, double precision, text, double precision);
DROP FUNCTION IF EXISTS public.pricing_v3_deal_gate_reason(uuid, text);
commit;
