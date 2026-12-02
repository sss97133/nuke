-- pricing v2 promotion (20261202010000): make v2-fit-20261201 the active estimate model.
--
-- WHY. Out-of-time backtest (sold lots 2026-05-01..2026-12-01, comps strictly before each sale) in
-- pricing_v2_backtest run v2-fit-20261201: v2 beats the live v1 estimate on median % error for the same
-- vehicles, including v1 rows computed before the sale. Numbers are in pricing_runs.result and the PR body;
-- re-derive them with supabase/sql/pricing_v2_backtest_report.sql.
--
-- WHAT. Config only. deal_min_confidence 0.6 -> 0.35 (owner decision 2026-12-02). nuke_estimates (v1) is untouched, so v1 stays recoverable:
--   UPDATE public.pricing_config SET value = 'v1', set_at = now(), set_by = 'manual rollback' WHERE key = 'active_estimate_model';
--   then REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;
-- scoring_* keys point the pricing-v2-score cron (20261202010100) at the same fit and condition runs.
-- REVERT: supabase/rollbacks/20261202010000_pricing_v2_promote_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';

DO $chk$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.pricing_runs WHERE run_id = 'v2-fit-20261201')
     OR NOT EXISTS (SELECT 1 FROM public.pricing_runs WHERE run_id = 'cond-20261201') THEN
    RAISE NOTICE 'pricing v2 promote: runs v2-fit-20261201 / cond-20261201 not present; config left on v1';
    RETURN;
  END IF;
  UPDATE public.pricing_config SET value = 'v2-fit-20261201', set_at = now(), set_by = 'migration 20261202010000', reason = 'v2 beat live v1 on out-of-time MdAPE' WHERE key IN ('active_v2_run', 'scoring_v2_run');
  UPDATE public.pricing_config SET value = 'cond-20261201', set_at = now(), set_by = 'migration 20261202010000' WHERE key = 'scoring_condition_run';
  UPDATE public.pricing_config SET value = 'v2', set_at = now(), set_by = 'migration 20261202010000' WHERE key = 'active_estimate_model';
  UPDATE public.pricing_config SET value = '0.35', set_at = now(), set_by = 'migration 20261202010000',
         reason = 'owner decision 2026-12-02: calibrated confidence (share within 20%) tops out near 0.40; 0.6 flagged nothing'
   WHERE key = 'deal_min_confidence';
END
$chk$;

commit;
