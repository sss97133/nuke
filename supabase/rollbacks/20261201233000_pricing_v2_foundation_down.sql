-- Rollback for 20261201233000_pricing_v2_foundation.sql: drops only the objects that migration created.
-- No existing table, view or function is touched by the forward migration, so nothing else needs restoring.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.pricing_v2_score_next(int);
DROP FUNCTION IF EXISTS public.pricing_v2_score_vehicles(text, text, uuid[]);
DROP FUNCTION IF EXISTS public.pricing_v2_fit_channel(text, timestamptz);
DROP FUNCTION IF EXISTS public.pricing_v2_calibrate(text, text);
DROP FUNCTION IF EXISTS public.pricing_condition_index_build(text, uuid[]);
DROP FUNCTION IF EXISTS public.pricing_v2_backtest_batch(text, text, timestamptz, timestamptz, int);
DROP FUNCTION IF EXISTS public.pricing_v2_base(text, uuid, text, int, text, double precision, timestamptz, uuid);
DROP FUNCTION IF EXISTS public.pricing_v2_term(text, uuid, text, text);
DROP FUNCTION IF EXISTS public.pricing_v2_fit(text, timestamptz);
DROP FUNCTION IF EXISTS public.pricing_v2_load_sales(text, text, timestamptz);
DROP FUNCTION IF EXISTS public.pricing_price_band(numeric);
DROP FUNCTION IF EXISTS public.pricing_comp_band(int);
DROP FUNCTION IF EXISTS public.pricing_family_of(text, text);
DROP TABLE IF EXISTS public.pricing_v2_skips, public.nuke_estimates_v2, public.vehicle_condition_index,
  public.pricing_channel_adjustments, public.pricing_v2_backtest, public.pricing_v2_calibration,
  public.pricing_v2_coefficients, public.pricing_v2_sales, public.nuke_estimate_supersessions,
  public.pricing_channel_map, public.pricing_runs, public.pricing_config;
COMMIT;
