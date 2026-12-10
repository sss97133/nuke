-- Fold a BaT sale witnessed on the listing page onto its vehicle when the vehicle record never took it.
--
-- Measured 2026-12-09 (read-only): 1,085 public, live vehicles have their newest event a BaT lot whose
-- sale_outcome_evidence quotes the page ("Stored page snapshot: Sold for USD $18,750", "Listing page fetched: Sold for
-- USD $…") with the same amount as final_price, while vehicles.sale_price is null and sale_status says not_sold.
-- 512 of them ended in the last 12 months ($28.8M), so the market fold (mv_treemap_outcomes reads vehicles.sale_price)
-- undercounts BaT sales. Example: 1994-porsche-968-coupe-40, page "sold for $18,750 on October 2, 2026"; vehicle and
-- auction_events say bid_to 14,250. sync_vehicle_sale_price_from_verified_event only fires on price_verification =
-- 'verified', which no BaT event carries, so nothing folded these.
--
-- Fix: fold_bat_witnessed_sales(p_limit) writes sale_price, sale_status, auction_outcome and sale_date through the
-- sanctioned writer correct_vehicle_sale_provenance_batch, citing the event, only when
--   * the event's quoted "Sold for" amount equals its final_price (the page is the witness),
--   * the event is the vehicle's newest (a later relist keeps the vehicle's current state),
--   * the vehicle has no sale_price (expected: null, so a concurrent write turns the row stale, never overwritten),
--   * identity is not flagged (identity_check <> 'mismatch', vehicle_id not in source_suspect, not a duplicate role).
-- Daily at 06:41 UTC, before treemap-refresh (07:10). Rollback: unschedule the job; each write is journaled by the
-- batch writer with its source.

SET lock_timeout = '5s';
SET statement_timeout = '5min';

CREATE OR REPLACE FUNCTION public.fold_bat_witnessed_sales(p_limit int DEFAULT 1000, p_dry_run boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rows jsonb;
  v_n int;
  v_result jsonb;
BEGIN
  IF p_limit < 1 OR p_limit > 5000 THEN RAISE EXCEPTION 'fold_bat_witnessed_sales: p_limit 1..5000'; END IF;

  WITH c AS (
    SELECT e.id AS event_id, e.vehicle_id, e.final_price, e.ended_at,
           replace((regexp_match(e.sale_outcome_evidence::text, 'Sold for[^0-9]*([0-9][0-9,]*)', 'i'))[1], ',', '')::numeric AS quoted
      FROM vehicle_events e
      JOIN vehicles v ON v.id = e.vehicle_id
     WHERE e.source_platform = 'bat'
       AND e.sale_outcome = 'sold'
       AND e.final_price > 0
       AND e.ended_at IS NOT NULL AND e.ended_at < now()
       AND e.sale_outcome_evidence::text ~* 'sold for'
       AND upper(coalesce(e.currency_code, 'USD')) = 'USD'
       AND coalesce(e.sale_truth_role, '') <> 'duplicate'
       AND coalesce(e.identity_check, '') <> 'mismatch'
       AND NOT ('vehicle_id' = ANY (coalesce(e.source_suspect, '{}'::text[])))
       AND v.sale_price IS NULL
       AND coalesce(v.sale_status, '') <> 'sold'
       AND v.merged_into_vehicle_id IS NULL
       AND v.deleted_at IS NULL
  ), w AS (
    SELECT c.* FROM c
     WHERE c.quoted = c.final_price
       AND NOT EXISTS (SELECT 1 FROM vehicle_events e2
                        WHERE e2.vehicle_id = c.vehicle_id AND e2.id <> c.event_id
                          AND coalesce(e2.ended_at, e2.created_at) > c.ended_at)
     ORDER BY c.ended_at DESC
     LIMIT p_limit
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'vehicle_id', w.vehicle_id,
           'reason', 'BaT listing page quoted "Sold for" ' || w.final_price || ' on event ' || w.event_id,
           'source', jsonb_build_object('type', 'vehicle_event_page_witness', 'ref', 'vehicle_events/' || w.event_id,
                                        'event_id', w.event_id),
           'corrections', jsonb_build_object(
             'sale_price', jsonb_build_object('value', round(w.final_price)::int, 'expected', NULL),
             'sale_status', jsonb_build_object('value', 'sold'),
             'auction_outcome', jsonb_build_object('value', 'sold'),
             'sale_date', jsonb_build_object('value', (w.ended_at AT TIME ZONE 'UTC')::date)))), '[]'::jsonb),
         count(*)
    INTO v_rows, v_n
    FROM w;

  IF p_dry_run OR v_n = 0 THEN
    RETURN jsonb_build_object('ok', true, 'dry_run', p_dry_run, 'candidates', v_n);
  END IF;

  v_result := correct_vehicle_sale_provenance_batch(v_rows, 'job:fold_bat_witnessed_sales',
                'a BaT sale quoted on its own listing page folds onto the vehicle');
  RETURN jsonb_build_object('ok', true, 'candidates', v_n,
                            'vehicles_corrected', v_result -> 'vehicles_corrected',
                            'stale', jsonb_array_length(coalesce(v_result -> 'stale', '[]'::jsonb)));
END
$$;

REVOKE ALL ON FUNCTION public.fold_bat_witnessed_sales(int, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_bat_witnessed_sales(int, boolean) TO service_role;

COMMENT ON FUNCTION public.fold_bat_witnessed_sales(int, boolean) IS
  'Daily job: a BaT event whose page-quoted "Sold for" amount equals its final_price, and is the vehicle''s newest event, folds sale_price/status/date onto an unpriced vehicle via correct_vehicle_sale_provenance_batch.';

-- Test: the candidate read runs and returns a count (dry run writes nothing).
DO $$
DECLARE r jsonb;
BEGIN
  r := public.fold_bat_witnessed_sales(5, true);
  IF NOT (r ->> 'ok')::boolean OR (r ->> 'candidates') IS NULL THEN
    RAISE EXCEPTION 'fold_bat_witnessed_sales dry run failed: %', r;
  END IF;
END
$$;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'fold-bat-witnessed-sales';
SELECT cron.schedule('fold-bat-witnessed-sales', '41 6 * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '10min'; SET lock_timeout = '5s'; SELECT public.fold_bat_witnessed_sales(2500)$cmd$);
