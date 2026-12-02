-- v_pricing_accuracy (20261202160000): measured estimate error per pricing run and split.
--
-- WHY. The MCP connector's describe_platform claimed "6.3% MAPE across 773K estimates" as a typed
-- string (removed in #4258). The measured, leak-free error already lives in pricing_v2_backtest
-- (one row per held-out auction event: actual_lp vs pred_lp, log price). This view folds it so any
-- reader can cite the active run's out-of-time error instead of a typed number.
--
-- WHAT. One row per (run_id, split): n, median absolute % error, mean absolute % error, median
-- signed % error (bias), share within 10% / 20%. APE = |exp(pred_lp - actual_lp) - 1|.
-- security_invoker: callers see it only if they can read pricing_v2_backtest (service_role today).
-- Read cost: ~70 ms over 49,588 rows (explain analyze, 2026-12-02).
-- REVERT: drop view public.v_pricing_accuracy;

create or replace view public.v_pricing_accuracy
with (security_invoker = true) as
select
  b.run_id,
  b.split,
  count(*)::int as n,
  round((percentile_cont(0.5) within group (order by abs(exp(b.pred_lp - b.actual_lp) - 1)))::numeric * 100, 1) as median_ape_pct,
  round(avg(abs(exp(b.pred_lp - b.actual_lp) - 1))::numeric * 100, 1) as mean_ape_pct,
  round((percentile_cont(0.5) within group (order by exp(b.pred_lp - b.actual_lp) - 1))::numeric * 100, 1) as median_bias_pct,
  round(avg((abs(exp(b.pred_lp - b.actual_lp) - 1) <= 0.10)::int)::numeric * 100, 1) as within_10_pct,
  round(avg((abs(exp(b.pred_lp - b.actual_lp) - 1) <= 0.20)::int)::numeric * 100, 1) as within_20_pct,
  min(b.event_at) as first_event_at,
  max(b.event_at) as last_event_at
from public.pricing_v2_backtest b
where b.pred_lp is not null and b.actual_lp is not null
group by b.run_id, b.split;

revoke all on public.v_pricing_accuracy from anon, authenticated;
grant select on public.v_pricing_accuracy to service_role;

comment on view public.v_pricing_accuracy is
  'Measured estimate error per pricing run and split, folded from pricing_v2_backtest. Cite the active run (pricing_config.active_v2_run), split oot.';
