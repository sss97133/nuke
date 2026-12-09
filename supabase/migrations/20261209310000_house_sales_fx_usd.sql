-- Gooding / RM Sotheby's / Bonhams: sales priced in EUR, GBP, CHF... were counted as USD on the dashboard.
--
-- Why (read 2026-12-09): the extractors write vehicles.sale_price in the lot's own currency and leave
-- vehicles.sale_price_currency NULL (= "legacy USD"). mv_treemap_outcomes reads sale_price_usd only when
-- sale_price_currency is set and not USD, so a CHF 4,505,000 Zurich lot counted as USD 4,505,000. Before this
-- migration 172 vehicles were affected (RM: 94 EUR Paris-era Sept 8 sale, 54 EUR Munich, 16 CHF Zurich, 3 GBP London;
-- Gooding: 5 GBP). The event rows already carry currency_code.
--
-- Fix: for every sold house event whose currency_code is not USD and whose price equals vehicles.sale_price, label the
-- vehicle through the existing writer correct_vehicle_sale_provenance_batch: it sets sale_price_currency and derives
-- sale_price_usd + rate + rate date + citation from fx_rates at the sale-date rate (the same path
-- vehicle_sale_price_fx_usd uses for Collecting Cars). The native sale_price is never touched; a missing sale_date is
-- filled from the event day first (the rate needs it). Events missing fx_to_usd are queued to the price-basis writer
-- (backfill_price_basis_batch_v3, run house_fx_usd_<day>, revertible by revert_price_basis_run_v2). Only NULLs fill.
-- Rows with no rate within 7 days, an ambiguous currency, or a vehicle price that differs from the event price are
-- skipped, never guessed. Legacy rows with NULL currency_code (1,218 RM, 1,521 Gooding) stay unlabelled: currency unknown.
-- Reversible: UPDATE vehicles SET sale_price_currency=NULL, sale_price_usd=NULL, sale_price_fx_rate=NULL,
--   sale_price_fx_date=NULL, sale_price_fx_source=NULL WHERE provenance_metadata::text LIKE '%fx_settle_house_sales%';
--   SELECT cron.unschedule('house-sales-fx-usd'); DROP FUNCTION public.fx_settle_house_sales(text[], interval, integer);

CREATE OR REPLACE FUNCTION public.fx_settle_house_sales(
  p_platforms text[] DEFAULT ARRAY['rm-sothebys', 'gooding', 'bonhams'],
  p_since     interval DEFAULT NULL,
  p_limit     integer DEFAULT 40)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_rows   jsonb;
  v_res    jsonb;
  v_events integer;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'vehicle_id', c.vehicle_id,
      'reason', 'sold ' || c.source_platform || ' event priced in ' || c.ccy || ': label the native sale_price and derive sale_price_usd',
      'source', jsonb_build_object('type', 'house_event', 'ref', c.ref, 'event_id', c.event_id),
      'corrections', jsonb_build_object('sale_price_currency', jsonb_build_object('value', c.ccy, 'expected', NULL))
        || CASE WHEN c.sale_date IS NULL THEN jsonb_build_object('sale_date', jsonb_build_object('value', c.evd)) ELSE '{}'::jsonb END
    )), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT DISTINCT ON (e.vehicle_id)
           e.vehicle_id, e.id AS event_id, e.source_platform, upper(e.currency_code) AS ccy, v.sale_date,
           (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date AS evd,
           coalesce(e.source_url, 'vehicle_events/' || e.id) AS ref
    FROM public.vehicle_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE e.source_platform = ANY (p_platforms)
      AND e.event_status = 'sold'
      AND e.final_price > 0
      AND e.currency_code IS NOT NULL AND upper(e.currency_code) <> 'USD'
      AND coalesce(e.sold_at, e.ended_at) IS NOT NULL
      AND (p_since IS NULL OR e.updated_at > now() - p_since)
      AND v.sale_price_currency IS NULL
      AND v.sale_price = round(e.final_price)
      AND EXISTS (SELECT 1 FROM public.fx_rates f
                   WHERE f.base_currency = upper(e.currency_code) AND f.quote_currency = 'USD'
                     AND f.rate_date <= (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date
                     AND f.rate_date >= (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date - 7)
      -- one currency for this price on this vehicle, else leave it
      AND NOT EXISTS (SELECT 1 FROM public.vehicle_events o
                       WHERE o.vehicle_id = e.vehicle_id AND o.final_price = e.final_price
                         AND upper(coalesce(o.currency_code, '?')) <> upper(e.currency_code))
    ORDER BY e.vehicle_id, coalesce(e.sold_at, e.ended_at) DESC
    LIMIT p_limit
  ) c;

  IF jsonb_array_length(v_rows) > 0 THEN
    v_res := public.correct_vehicle_sale_provenance_batch(v_rows, 'fx_settle_house_sales',
      'house event currency labelled on the vehicle sale price; USD derived from fx_rates');
  ELSE
    v_res := '{}'::jsonb;
  END IF;

  -- events: the missing USD rate comes from the price-basis writer (derive_price_components_v3 through
  -- backfill_price_basis_batch_v3), which keeps each row's before-image in price_basis_backup_v2 under the run, so
  -- revert_price_basis_run_v2(run) restores it. Only events no earlier price-basis run derived are queued: a run's
  -- page-read basis is never recomputed here.
  INSERT INTO public.price_basis_backfill_queue_v3 (tbl, id, run_id)
  SELECT 'vehicle_events', e.id, 'house_fx_usd_' || to_char(now() AT TIME ZONE 'UTC', 'YYYYMMDD')
  FROM public.vehicle_events e
  WHERE e.source_platform = ANY (p_platforms)
    AND e.final_price > 0 AND e.fx_to_usd IS NULL AND e.price_basis_run_id IS NULL
    AND e.currency_code IS NOT NULL AND upper(e.currency_code) <> 'USD'
    AND coalesce(e.sold_at, e.ended_at) IS NOT NULL
    AND (p_since IS NULL OR e.updated_at > now() - p_since)
    AND EXISTS (SELECT 1 FROM public.fx_usd_rate(e.currency_code, (coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date))
  LIMIT p_limit * 3
  ON CONFLICT DO NOTHING;
  v_events := public.backfill_price_basis_batch_v3('vehicle_events',
    'house_fx_usd_' || to_char(now() AT TIME ZONE 'UTC', 'YYYYMMDD'), p_limit * 3);

  RETURN jsonb_build_object('vehicles', jsonb_array_length(v_rows), 'events_fx_filled', v_events, 'writer', v_res);
END;
$fn$;
REVOKE ALL ON FUNCTION public.fx_settle_house_sales(text[], interval, integer) FROM PUBLIC, anon, authenticated;

-- Steady state: a lot read in the last 3 days, every 15 minutes (a no-op when nothing needs it).
SELECT cron.schedule('house-sales-fx-usd', '8-59/15 * * * *',
  $$SET statement_timeout = '45s'; SELECT public.fx_settle_house_sales(ARRAY['rm-sothebys','gooding','bonhams'], interval '3 days', 40)$$);
