-- Read-only operator assay for native lot 127322016, the 1977 Porsche 911S Targa.
-- Use one exact event, never estimate a whole-market error rate from this fixture.
BEGIN READ ONLY;
SET LOCAL statement_timeout='5s';
SELECT a.id,a.high_bid AS legacy_high,a.winning_bid AS reported_later_sale,a.raw_data->'reserve_result' AS native_reserve_result,
 (SELECT vehicle_profile_read(a.vehicle_id)#>'{sections,0,header_form}') AS profile_context
 FROM auction_events a WHERE a.id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d';
-- Same current finish CTE with only the exact lot restricted before ranking.
  WITH fault AS (
    SELECT f.from_at, f.to_at, f.reason
    FROM (VALUES (timestamptz '2026-11-07 21:24:00+00', timestamptz '2026-11-07 21:25:00+00',
                  'written by the Mac writer while its clock ran 3 h 35 min slow, so hours to close are overstated')) f(from_at, to_at, reason)
  ), p_b AS (
    SELECT p.model_version AS model, p.auction_event_id AS lot, p.predicted_at, p.lot_close_at AS close_at, p.lot_outcome,
           p.predicted_low AS lo, p.predicted_hammer AS est, p.predicted_high AS hi,
           CASE
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 3600 THEN 0
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 21600 THEN 1
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 86400 THEN 6
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 259200 THEN 24
             ELSE 72
           END AS from_hours
    FROM public.hammer_predictions p
    WHERE p.model_version IN (32, 33) AND p.auction_event_id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d'
      AND p.lot_outcome IN ('sold', 'reserve_not_met')
      AND p.predicted_at <= p.lot_close_at
      AND p.predicted_low IS NOT NULL AND p.predicted_hammer IS NOT NULL AND p.predicted_high IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM fault f WHERE p.predicted_at >= f.from_at AND p.predicted_at < f.to_at)
  ), p_one_by_outcome AS MATERIALIZED (
    SELECT DISTINCT ON (b.model, b.lot, b.from_hours, b.lot_outcome) b.*
    FROM p_b b
    ORDER BY b.model, b.lot, b.from_hours, b.lot_outcome, b.predicted_at DESC
  ), distinct_lots AS MATERIALIZED (
    SELECT DISTINCT lot FROM p_one_by_outcome
  ), ae_lots AS MATERIALIZED (
    SELECT ae.id, ae.winning_bid, ae.high_bid,
           CASE WHEN ae.source = 'bat' AND ae.outcome = 'sold' AND ae.winning_bid > 0
                  AND ae.duplicate_of IS NULL AND ae.price_basis_conflict IS NOT TRUE
                  AND ae.raw_data->>'extractor' = 'extract-bat-core'
                  AND ae.raw_data->>'listing_url' = ae.source_url
                  AND r.result->>'reported' = 'reserve_not_met'
                  AND jsonb_typeof(r.result->'amount') = 'number'
                  AND r.result->>'amount' ~ '^[1-9][0-9]{0,11}$'
                  AND CASE WHEN pg_input_is_valid(r.result->>'at', 'timestamptz')
                           AND pg_input_is_valid(r.result->>'sale_recorded_at', 'timestamptz')
                       THEN (r.result->>'at')::timestamptz = ae.auction_end_date
                        AND (r.result->>'sale_recorded_at')::timestamptz > ae.auction_end_date
                        AND (r.result->>'sale_recorded_at')::timestamptz <= now() END
                THEN (r.result->>'amount')::numeric END AS reserve_close
    FROM distinct_lots dl
    JOIN public.auction_events ae ON ae.id = dl.lot
    CROSS JOIN LATERAL (SELECT ae.raw_data->'reserve_result' AS result) r
    WHERE ae.winning_bid > 0 OR ae.high_bid > 0
  ), one AS (
    SELECT DISTINCT ON (o.model, o.lot, o.from_hours)
      o.model, o.lot, o.predicted_at, o.close_at,
      CASE WHEN ae.reserve_close IS NOT NULL THEN 'reserve_not_met' ELSE o.lot_outcome END AS lot_outcome,
      o.lo, o.est, o.hi,
      CASE WHEN ae.reserve_close IS NOT NULL THEN ae.reserve_close
           WHEN o.lot_outcome = 'sold' AND ae.winning_bid > 0 THEN ae.winning_bid
           WHEN o.lot_outcome = 'reserve_not_met' AND ae.high_bid > 0 THEN ae.high_bid END AS final,
      o.from_hours,
      CASE o.from_hours WHEN 0 THEN 1 WHEN 1 THEN 6 WHEN 6 THEN 24 WHEN 24 THEN 72 ELSE NULL END AS to_hours
    FROM p_one_by_outcome o
    JOIN ae_lots ae ON ae.id = o.lot
    WHERE ae.reserve_close IS NOT NULL OR (o.lot_outcome = 'sold' AND ae.winning_bid > 0)
       OR (o.lot_outcome = 'reserve_not_met' AND ae.high_bid > 0)
    ORDER BY o.model, o.lot, o.from_hours, o.predicted_at DESC
)
SELECT model,count(*) AS windows,count(*) FILTER(WHERE lot_outcome='reserve_not_met') AS reserve_miss,
 count(*) FILTER(WHERE final BETWEEN lo AND hi) AS inside,min(final) AS min_final,max(final) AS max_final
 FROM one GROUP BY model ORDER BY model;
SELECT model_version,lot_outcome,count(*) AS stored_predictions,count(actual_hammer) AS stored_priced, min(actual_hammer),max(actual_hammer)
 FROM hammer_predictions WHERE auction_event_id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d'
 GROUP BY model_version,lot_outcome ORDER BY model_version,lot_outcome;
ROLLBACK;
