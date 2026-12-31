-- project_bat_result_to_vehicle wrote the greater of a sold lot's winning_bid and high_bid onto the car as its last bid. On BaT
-- the sale is the last bid, unless the reserve was not met and the seller agreed a sale afterwards. Two faults came from it:
--   * such a later sale: the importer set the car's high_bid to the amount the auction closed at, and this function raised
--     it to the price again on every read;
--   * sold rows written in February 2026 by bat-extract:2.0.0 that carry another lot's bid in high_bid would have put that
--     amount on the car the next time the row changed.
-- extract-bat-core follows the same rule (closingBid.ts). Only this function's body changes; no row is written here.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.project_bat_result_to_vehicle(p_event_id uuid, p_apply boolean DEFAULT true, p_asserted_by text DEFAULT 'project_bat_result_to_vehicle'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  e        auction_events%ROWTYPE;
  v        vehicles%ROWTYPE;
  v_final  numeric;
  v_price  numeric;
  v_closed numeric;
  v_corr   jsonb := '{}'::jsonb;
  v_row    jsonb;
  v_result jsonb;
  v_day    date;
  v_cite   jsonb;
BEGIN
  SELECT * INTO e FROM auction_events WHERE id = p_event_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'missing'); END IF;
  IF e.source IS DISTINCT FROM 'bat' OR e.outcome IS NULL OR e.outcome NOT IN ('sold', 'reserve_not_met') THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'status', 'not_a_result');
  END IF;
  -- the lot's result: a sale is winning_bid. Never the greater of the two: some sold rows carry another lot's bid in high_bid
  v_final := CASE WHEN e.outcome = 'sold' THEN coalesce(nullif(e.winning_bid, 0), e.high_bid, 0)
                  ELSE greatest(coalesce(e.winning_bid, 0), coalesce(e.high_bid, 0)) END;
  IF v_final <= 0 THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'no_amount'); END IF;

  SELECT * INTO v FROM vehicles
  WHERE id = e.vehicle_id AND deleted_at IS NULL AND rtrim(listing_url, '/') = rtrim(e.source_url, '/');
  IF NOT FOUND THEN RETURN jsonb_build_object('event_id', p_event_id, 'status', 'other_listing'); END IF;
  -- listing_url can stay on an older lot while the sale columns follow a relist (a 2004 C320: listing_url the
  -- 2026-09-11 lot sold at 5,300, sale_price the 2026-10-14 relist's 4,750): only the vehicle's latest lot projects
  IF EXISTS (SELECT 1 FROM auction_events l WHERE l.vehicle_id = e.vehicle_id AND l.id <> e.id
               AND l.auction_end_date > e.auction_end_date) THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'later_lot');
  END IF;
  -- a cited sale correction for another listing, asserted after this lot closed, is the newer testimony: a 1965 Corvette
  -- (ff0fa142) sold on BaT 2026-09-24, then Mecum lot 312993 (bid goes on) was written over it on 2026-10-15
  -- (mecum-index-2026-10-15); the two venues conflict on one row, and this function does not decide between them
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v.provenance_metadata -> 'sale_provenance_corrections', '[]'::jsonb)) c
             WHERE c ->> 'field' IN ('sale_price', 'sale_status', 'auction_outcome', 'high_bid')
               AND (c ->> 'asserted_at') ~ '^\d{4}-\d{2}-\d{2}'
               AND (c ->> 'asserted_at')::timestamptz > coalesce(e.auction_end_date, '-infinity'::timestamptz)
               AND rtrim(coalesce(c -> 'source' ->> 'url', c -> 'source' ->> 'ref', ''), '/') <> rtrim(e.source_url, '/')) THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'later_other_source');
  END IF;

  IF e.outcome = 'sold' THEN
    -- a sale is one amount and its own day: this lot replaces the car's sale only as the same or a later one
    v_day := (e.auction_end_date AT TIME ZONE 'UTC')::date;
    IF v.sale_price IS NOT NULL AND v.sale_date > v_day + 3 THEN
      RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'car_has_newer_sale');
    END IF;
    -- a cited amount stands, also one cited to this lot's own page (somebody read the page and corrected the row); only a
    -- later sale, or a new reading of the result row that gave the amount, replaces it
    v_cite := public.standing_sale_citation(v.provenance_metadata, v.sale_price);
    IF v_cite IS NOT NULL AND v_cite #>> '{source,ref}' IS DISTINCT FROM 'auction_events/' || e.id
       AND coalesce(nullif(e.winning_bid, 0), v_final) <> v.sale_price AND (v_day > v.sale_date + 3) IS NOT TRUE THEN
      RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'cited_price_stands');
    END IF;
  END IF;

  IF greatest(coalesce(v.high_bid, 0), coalesce(v.sale_price, 0)) > v_final THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'vehicle_above_final',
                              'final', v_final, 'high_bid', v.high_bid, 'sale_price', v.sale_price);
  END IF;

  -- the last bid: the result, unless the lot sold after an unmet reserve; then the amount the auction closed at. When that
  -- amount is not on the row, the car's own last bid stays
  v_closed := CASE
    WHEN e.outcome = 'sold' AND jsonb_typeof(e.raw_data #> '{reserve_result,amount}') = 'number'
      THEN (e.raw_data #>> '{reserve_result,amount}')::numeric
    WHEN e.outcome = 'sold' AND 'reserve_not_met' IN (v.reserve_status, v.auction_outcome) THEN NULL
    ELSE v_final END;
  IF v_closed <= v_final AND coalesce(v.high_bid, 0) < v_closed THEN
    v_corr := v_corr || jsonb_build_object('high_bid', jsonb_build_object('value', round(v_closed)::bigint::text, 'expected', v.high_bid::text));
  END IF;
  IF e.outcome = 'sold' THEN
    v_price := coalesce(nullif(e.winning_bid, 0), v_final);
    IF v.sale_price IS NULL OR v.sale_price < v_price THEN
      v_corr := v_corr || jsonb_build_object('sale_price', jsonb_build_object('value', round(v_price)::bigint::text, 'expected', v.sale_price::text));
      -- the amount brings its day; within three days it is the same sale and the day on the car stays
      IF v_day IS NOT NULL AND (v.sale_date IS NULL OR v_day > v.sale_date + 3) THEN
        v_corr := v_corr || jsonb_build_object('sale_date', jsonb_build_object('value', v_day, 'expected', v.sale_date));
      END IF;
    END IF;
    IF v_corr ? 'sale_price' OR v.sale_status IS DISTINCT FROM 'sold' THEN
      IF v.sale_status IS DISTINCT FROM 'sold' THEN
        v_corr := v_corr || jsonb_build_object('sale_status', jsonb_build_object('value', 'sold', 'expected', v.sale_status));
      END IF;
      IF v.auction_outcome IS DISTINCT FROM 'sold' THEN
        v_corr := v_corr || jsonb_build_object('auction_outcome', jsonb_build_object('value', 'sold', 'expected', v.auction_outcome));
      END IF;
    END IF;
  ELSIF v.auction_outcome IS NULL AND v_corr <> '{}'::jsonb THEN
    v_corr := v_corr || jsonb_build_object('auction_outcome', jsonb_build_object('value', 'reserve_not_met', 'expected', NULL));
  END IF;
  IF v_corr = '{}'::jsonb THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'current');
  END IF;

  v_row := jsonb_build_object(
    'vehicle_id', v.id,
    'source', jsonb_build_object(
      'type', 'auction_event', 'ref', 'auction_events/' || e.id, 'url', e.source_url, 'outcome', e.outcome,
      'final', v_final, 'winning_bidder', e.winning_bidder,
      'basis', coalesce(e.raw_data #>> '{live_stream,clock_basis}', 'listing_page_read'),
      'method', 'the lot''s result row (BaT''s own record, native or page)'),
    'corrections', v_corr);
  IF NOT p_apply THEN
    RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id, 'status', 'planned', 'row', v_row);
  END IF;
  v_result := correct_vehicle_sale_provenance_batch(jsonb_build_array(v_row), p_asserted_by,
    'BaT result on record in auction_events, not yet on the vehicle row');
  RETURN jsonb_build_object('event_id', p_event_id, 'vehicle_id', v.id,
    'status', CASE WHEN coalesce((v_result ->> 'fields_corrected')::integer, 0) > 0 THEN 'corrected'
                   WHEN jsonb_array_length(coalesce(v_result -> 'stale', '[]'::jsonb)) > 0 THEN 'stale' ELSE 'noop' END,
    'row', v_row, 'writer', v_result);
END;
$function$;

COMMENT ON FUNCTION public.project_bat_result_to_vehicle(uuid, boolean, text) IS
  'Projects one BaT auction_events result (sold / reserve_not_met, amount > 0) onto the vehicles row that is that listing and whose latest lot it is, through correct_vehicle_sale_provenance_batch (cited auction_events/<id>, expected-value guarded, original kept). Never lowers. A sale is winning_bid; high_bid is the last bid: the price, or raw_data.reserve_result.amount for a sale after an unmet reserve, or left alone when that amount is unknown. A cited amount stands against an equally old lot, also on the lot''s own page (cited_price_stands); a later sale on the car stands (car_has_newer_sale); an amount brings its day.';
COMMIT;
