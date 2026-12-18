-- vehicle_hold: cents of each stated dollar of work a car kept, against where its model family went.
--
-- Skylar, 2026-12-17: "when a car holds a portion of its investment it means its worth investing into ... some hold
-- better than others, lets measure it"; "the hold though is supposed to be sql postgres schema level structure".
--
-- Measured 2026-12-18 ~02:10Z after 20261218013719 landed (reported_spend_statements: 22 rows, 22 cars, $463,500):
--   * vehicle_resale_spans found a pair for 19 of 22. The other 3 have two sold vehicle_events each, but
--     mv_source_episodes.happened_at is NULL on one: browse_source_clocks() builds the clock from ended_at and
--     metadata and never reads vehicle_events.sold_at. That is 77,530 of 453,984 sold episodes with no date
--     (barrettjackson 32,890, cars_and_bids 15,615, bat 14,310, mecum 4,966, gooding 4,850); a sample of 3,000 of the
--     bat ones had sold_at on every row. The clock function and the matview are the browse surface's and are not
--     changed here; the spans reader now takes coalesce(happened_at, sold_at).
--   * family_price_index (same-car index, 59 families) has both months for 5 of the 22 cars; 15 sit in a family that
--     was never fitted. A raw model-year median gives a different answer on the same car (77 vs 25, 55 vs 24,
--     -25 vs -28, -50 vs -2 cents). So the reader names its method, returns a range from the index's 95% band, and
--     returns NULL with a reason where the index cannot answer. No second method is offered until it is a rule row.
--
--   vehicle_resale_spans(vehicle)  replaced: the sale clock is coalesce(happened_at, vehicle_events.sold_at).
--   vehicle_hold(vehicle)          new reader (service role): one row per live spend statement of the car: the span
--                                  it sits in, the family, the index at the buy and sell months, the counterfactual
--                                  (buy x index_sell / index_buy), hold_cents = 100 x (sold - counterfactual) / spend,
--                                  its low and high from the sell month's band, the sales behind each index month,
--                                  witness_class, and unmeasured_reason (no_usable_span, no_family, family_not_fitted,
--                                  index_month_missing, index_thin: under 12 sales in either month).
--
-- Functions only; no table is created or written. REVERT: DROP FUNCTION public.vehicle_hold(uuid); re-apply
--   vehicle_resale_spans from 20261218013719.

SET lock_timeout = '4s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_resale_spans(p_vehicle_id uuid)
RETURNS TABLE (vehicle_id uuid, buy_event_id uuid, sell_event_id uuid, buy_usd numeric, sell_usd numeric,
               bought_on date, sold_on date, days_held integer, usable boolean, unusable_reason text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH ev AS (
    SELECT DISTINCT ON (coalesce(e.happened_at, ve.sold_at)::date, e.sold_price)
           e.event_id, e.vehicle_id, e.sold_price, coalesce(e.happened_at, ve.sold_at)::date AS d, ve.source_url,
           (ve.duplicate_of_event_id IS NOT NULL) AS dup, (coalesce(cardinality(ve.source_suspect), 0) > 0) AS suspect
      FROM public.mv_source_episodes e JOIN public.vehicle_events ve ON ve.id = e.event_id
     WHERE e.vehicle_id = p_vehicle_id AND e.status = 'sold' AND e.sold_price > 0
       AND coalesce(e.happened_at, ve.sold_at) IS NOT NULL
     ORDER BY coalesce(e.happened_at, ve.sold_at)::date, e.sold_price, e.event_id
  ), s AS (
    SELECT ev.*, lag(event_id) OVER w AS p_event, lag(sold_price) OVER w AS p_price, lag(d) OVER w AS p_d,
           lag(source_url) OVER w AS p_url, lag(dup) OVER w AS p_dup, lag(suspect) OVER w AS p_suspect
      FROM ev WINDOW w AS (ORDER BY d, event_id)
  )
  SELECT s.vehicle_id, s.p_event, s.event_id, s.p_price, s.sold_price, s.p_d, s.d, (s.d - s.p_d),
         r.reason IS NULL, r.reason
    FROM s CROSS JOIN LATERAL (SELECT CASE
           WHEN s.dup OR s.p_dup THEN 'duplicate_event'
           WHEN s.suspect OR s.p_suspect THEN 'source_suspect'
           WHEN regexp_replace(lower(coalesce(s.source_url, '')), '/+$', '') = regexp_replace(lower(coalesce(s.p_url, '')), '/+$', '') THEN 'same_listing'
           WHEN s.d - s.p_d < 60 THEN 'under_60_days'
         END AS reason) r
   WHERE s.p_event IS NOT NULL
   ORDER BY s.d;
$fn$;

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
           ib.index_usd AS ib, ie.index_usd AS ie, ib.n AS nb, ie.n AS ne, ie.lo_usd AS ie_lo, ie.hi_usd AS ie_hi,
           EXISTS (SELECT 1 FROM public.family_price_index x WHERE x.brand = fam.brand AND x.family_key = fam.family_key) AS fitted
      FROM st
      LEFT JOIN sp ON sp.sell_event_id = st.sell_event_id AND (st.since_event_id IS NULL OR st.since_event_id = sp.buy_event_id)
      LEFT JOIN fam ON true
      LEFT JOIN public.family_price_index ib ON ib.brand = fam.brand AND ib.family_key = fam.family_key
           AND ib.period_kind = 'month' AND ib.period_start = date_trunc('month', sp.bought_on)::date
      LEFT JOIN public.family_price_index ie ON ie.brand = fam.brand AND ie.family_key = fam.family_key
           AND ie.period_kind = 'month' AND ie.period_start = date_trunc('month', sp.sold_on)::date
  ), r AS (
    SELECT j.*, CASE
        WHEN j.usable IS NOT TRUE THEN 'no_usable_span'
        WHEN j.family_key IS NULL THEN 'no_family'
        WHEN NOT j.fitted THEN 'family_not_fitted'
        WHEN j.ib IS NULL OR j.ie IS NULL OR j.ib <= 0 THEN 'index_month_missing'
        WHEN least(j.nb, j.ne) < 12 THEN 'index_thin'
      END AS reason
      FROM j
  )
  SELECT r.id, r.vehicle_id, r.sell_event_id, r.buy_event_id, r.bought_on, r.sold_on, r.buy_usd, r.sell_usd, r.low_usd,
         r.statement_kind, r.witness_class, r.brand, r.family_key, 'family_price_index_month'::text, r.ib, r.ie, r.nb, r.ne,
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
