-- vehicle_hold reads the family's own period: month when the family is fitted monthly, else quarter.
--
-- Measured 2026-12-18 ~09:00Z: family_price_index holds 18 families by month and 41 by quarter (fitted 08:30Z). The
-- first reader joined period_kind = 'month' only, so every car in a quarterly family read index_month_missing: 3 of
-- the 6 such rows (G55, M5, Continental GTC). The other 3 (M3 coupe, 911 Turbo, S600) were bought 3 to 90 days before
-- their family's first period (2022-01-01).
--
--   vehicle_hold(vehicle)  replaced. The buy and sell index rows are the period containing each date, in the family's
--                          period kind. A purchase up to one period length (31 or 92 days) before the family's first
--                          period reads that first period and says so: method ends in _first_period.
--                          method is family_price_index_month | family_price_index_quarter [+ _first_period].
--                          unmeasured_reason index_month_missing is renamed index_period_missing.
-- Function only. REVERT: re-apply vehicle_hold from 20261218021500.

SET lock_timeout = '4s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_hold(p_vehicle_id uuid)
RETURNS TABLE (statement_id uuid, vehicle_id uuid, sell_event_id uuid, buy_event_id uuid, bought_on date, sold_on date,
               buy_usd numeric, sell_usd numeric, spend_usd numeric, statement_kind text, witness_class text,
               brand text, family_key text, method text, index_buy_usd numeric, index_sell_usd numeric,
               n_buy integer, n_sell integer, counterfactual_usd numeric, hold_cents numeric, hold_cents_low numeric,
               hold_cents_high numeric, unmeasured_reason text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH st AS (
    SELECT s.* FROM public.reported_spend_statements s
     WHERE s.vehicle_id = p_vehicle_id AND s.superseded_by IS NULL AND s.spend_scope <> 'task'
  ), sp AS (
    SELECT * FROM public.vehicle_resale_spans(p_vehicle_id)
  ), fam AS (
    SELECT f.brand, f.family_key FROM public.mv_family_sales f WHERE f.vehicle_id = p_vehicle_id
     ORDER BY f.sale_date DESC NULLS LAST LIMIT 1
  ), j AS (
    SELECT st.id, st.vehicle_id, st.sell_event_id, sp.buy_event_id, sp.bought_on, sp.sold_on, sp.buy_usd, sp.sell_usd,
           st.low_usd, st.statement_kind, st.witness_class, fam.brand, fam.family_key, sp.usable,
           ib.index_usd AS ib, ie.index_usd AS ie, ib.n AS nb, ie.n AS ne, ie.lo_usd AS ie_lo, ie.hi_usd AS ie_hi, pk.period_kind AS pkind, ib.edge AS edge,
           EXISTS (SELECT 1 FROM public.family_price_index x WHERE x.brand = fam.brand AND x.family_key = fam.family_key) AS fitted
      FROM st
      LEFT JOIN sp ON sp.sell_event_id = st.sell_event_id AND (st.since_event_id IS NULL OR st.since_event_id = sp.buy_event_id)
      LEFT JOIN fam ON true
      LEFT JOIN LATERAL (SELECT x.period_kind FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key
                          ORDER BY (x.period_kind = 'month') DESC LIMIT 1) pk ON true
      LEFT JOIN LATERAL (SELECT x.*, (sp.bought_on < x.period_start) AS edge FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.bought_on + CASE pk.period_kind WHEN 'month' THEN 31 ELSE 92 END
                            AND sp.bought_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start LIMIT 1) ib ON true
      LEFT JOIN LATERAL (SELECT x.* FROM public.family_price_index x
                          WHERE x.brand = fam.brand AND x.family_key = fam.family_key AND x.period_kind = pk.period_kind
                            AND x.period_start <= sp.sold_on
                            AND sp.sold_on < (x.period_start + CASE pk.period_kind WHEN 'month' THEN interval '1 month' ELSE interval '3 months' END)::date
                          ORDER BY x.period_start DESC LIMIT 1) ie ON true
  ), r AS (
    SELECT j.*, CASE
        WHEN j.usable IS NOT TRUE THEN 'no_usable_span'
        WHEN j.family_key IS NULL THEN 'no_family'
        WHEN NOT j.fitted THEN 'family_not_fitted'
        WHEN j.ib IS NULL OR j.ie IS NULL OR j.ib <= 0 THEN 'index_period_missing'
        WHEN least(j.nb, j.ne) < 12 THEN 'index_thin'
      END AS reason
      FROM j
  )
  SELECT r.id, r.vehicle_id, r.sell_event_id, r.buy_event_id, r.bought_on, r.sold_on, r.buy_usd, r.sell_usd, r.low_usd,
         r.statement_kind, r.witness_class, r.brand, r.family_key, ('family_price_index_' || coalesce(r.pkind, 'none') || CASE WHEN r.edge THEN '_first_period' ELSE '' END), r.ib, r.ie, r.nb, r.ne,
         CASE WHEN r.reason IS NULL THEN round(r.buy_usd * r.ie / r.ib) END,
         CASE WHEN r.reason IS NULL THEN round(100 * (r.sell_usd - r.buy_usd * r.ie / r.ib) / r.low_usd) END,
         CASE WHEN r.reason IS NULL THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_hi / r.ib) / r.low_usd) END,
         CASE WHEN r.reason IS NULL THEN round(100 * (r.sell_usd - r.buy_usd * r.ie_lo / r.ib) / r.low_usd) END,
         r.reason
    FROM r;
$fn$;
COMMENT ON FUNCTION public.vehicle_hold(uuid) IS
  'Hold per live spend statement of one vehicle: 100 x (sold - buy x index_sell/index_buy) / stated spend, by family_price_index months, with a low/high from the sell month band and unmeasured_reason when it cannot be measured. Reads reported_spend_statements and vehicle_resale_spans.';
REVOKE ALL ON FUNCTION public.vehicle_hold(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_hold(uuid) TO service_role;
