-- A correction older than a sale no longer blocks that sale.
-- Grain: one car per vehicle_sale_carry_plan row. Only that function changes; its base is 20261225020000 (live prosrc
-- md5 f496b6a49825a553ff140d549cdf2fb5).
--   1. held_sale_was_corrected_away read every past price correction as a ruling on the newest sale. In the first two
--      runs 3 of 4 cars held that way had a correction whose own evidence ended before the sale (a 2024-02-28 lot page
--      against a sale of 2024-04-05). The evidence date is in the correction (source.latest_auction_end_at,
--      source.latest_run_on); a correction dated more than 3 days before the sale is now skipped.
--   2. 93 sold auction_events rows from one importer carry January 1, a year with no day. That is not copied as a day.
--   3. Of the first 129 cars written, one got a lot that belongs to another model (held_lot_names_another_model) and one
--      an older sale in place of the price from its own later lot (car_page_is_newer). Both are now left alone.
--   4. About 1.5% of priced lots of one importer (11 of 727 with a VIN on both sides) sit on a car with another VIN. When
--      the stored page of the lot states a VIN, it must be the car's (held_lot_names_another_vin).
-- The job was paused for this change and is switched on again at the end.
-- The cars already held under rule 1 are queued again. Rollback: rollbacks/20261225031500_sale_carry_older_corrections_down.sql
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '3s';
DO $guard$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_sale_carry_plan(uuid[])'::regprocedure)
     <> 'f496b6a49825a553ff140d549cdf2fb5' THEN
    RAISE EXCEPTION 'vehicle_sale_carry_plan is not the body this file was built on'; END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.vehicle_sale_carry_plan(p_vehicles uuid[])
 RETURNS TABLE (vehicle_id uuid, event_id uuid, verdict text, correction jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH pick AS (
    SELECT v.id, v.year, v.sale_price, v.sale_date::date AS sale_date, v.sale_status, v.auction_outcome, v.is_for_sale,
           v.model, v.sale_price_currency, v.user_id, v.owner_id, v.vin, v.listing_url, v.provenance_metadata,
           e.id AS eid, e.source, e.source_url, e.winning_bid, e.hammer_price, e.gross_price, e.currency_code,
           e.lot_category, e.price_basis_conflict, (e.auction_end_date AT TIME ZONE 'UTC')::date AS sold_on,
           (e.created_at AT TIME ZONE 'UTC')::date AS loaded_on, e.raw_data AS lot
    FROM unnest(p_vehicles) x(vid)
    JOIN vehicles v ON v.id = x.vid AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                   AND v.status IS DISTINCT FROM 'merged'
    CROSS JOIN LATERAL (
      SELECT a.* FROM auction_events a
      WHERE a.vehicle_id = v.id AND a.outcome = 'sold' AND a.duplicate_of IS NULL
        AND a.auction_end_date IS NOT NULL AND a.auction_end_date <= now()
      ORDER BY a.auction_end_date DESC, a.id LIMIT 1) e
  ), judged AS (
    SELECT p.*,
      (p.sale_price IS NOT NULL AND (abs(p.sale_price - p.winning_bid) <= 1
        OR abs(p.sale_price - p.hammer_price) <= 1 OR abs(p.sale_price - p.gross_price) <= 1)) IS TRUE AS same_price,
      (p.sale_date IS NOT NULL AND abs(p.sale_date - p.sold_on) <= 3) AS same_day,
      coalesce(p.is_for_sale, false) OR EXISTS (
        SELECT 1 FROM auction_events l WHERE l.vehicle_id = p.id AND l.duplicate_of IS NULL AND l.outcome IS DISTINCT FROM 'sold'
          AND coalesce(l.auction_end_date, l.auction_start_date, l.created_at) > (p.sold_on + 1)::timestamp AT TIME ZONE 'UTC') AS on_market_since,
      EXISTS (
        SELECT 1 FROM auction_events o WHERE o.vehicle_id = p.id AND o.id <> p.eid AND o.outcome = 'sold' AND o.duplicate_of IS NULL
          AND abs((o.auction_end_date AT TIME ZONE 'UTC')::date - p.sold_on) <= 3
          AND abs(o.winning_bid - p.winning_bid) > 1) AS two_prices
    FROM pick p
  ), ruled AS (
    SELECT j.*, CASE
      WHEN abs(j.winning_bid - j.year) <= 1 THEN 'held_price_is_model_year'
      WHEN substring(j.source_url FROM '-((?:19|20)[0-9]{2})/') <> extract(year FROM j.sold_on)::text THEN 'held_sale_day_disagrees_with_page'
      WHEN j.sale_date > j.sold_on + 3 THEN 'car_has_newer_sale'
      -- the car's own page is a lot at a later auction than this sale; its price is not replaced by an older one
      WHEN substring(j.listing_url FROM '/(?:[a-z-]+-)?((?:19|20)[0-9]{2})(?:-[a-z-]+)?/docket/')::integer > extract(year FROM j.sold_on)
        THEN 'car_page_is_newer'
      WHEN j.same_day AND j.same_price AND (j.sale_status = 'sold' OR j.on_market_since) THEN 'current'
      WHEN j.user_id IS NOT NULL OR j.owner_id IS NOT NULL THEN 'held_owned_car'
      WHEN j.lot_category IS NOT NULL AND j.lot_category NOT IN ('car', 'motorcycle') THEN 'held_not_a_car_lot'
      WHEN coalesce(j.winning_bid, 0) <= 0 THEN 'held_newest_sale_has_no_price'
      WHEN coalesce(j.currency_code, 'USD') <> 'USD' OR coalesce(j.sale_price_currency, 'USD') <> 'USD'
        OR (j.currency_code IS NULL AND j.source NOT IN ('bat', 'mecum', 'barrett-jackson', 'cars_and_bids', 'pcarmarket'))
        THEN 'held_currency'
      WHEN j.price_basis_conflict IS TRUE OR j.two_prices THEN 'held_two_prices_one_sale'
      WHEN j.same_day AND NOT j.same_price AND j.sale_price IS NOT NULL THEN 'held_two_prices_one_sale'
      WHEN j.sale_date IS NULL AND j.sale_price IS NOT NULL AND NOT j.same_price
        AND (j.sale_status = 'sold' OR j.auction_outcome = 'sold') THEN 'held_undated_sale_other_price'
      -- house-ok: reads every house; this one importer stored the day it loaded a lot as the day it sold, so that date is held
      WHEN j.source = 'barrett-jackson' AND j.sold_on = j.loaded_on THEN 'held_sale_day_is_load_day'
      -- house-ok: the same importer stored January 1 when a page gave it only the year; no sale of theirs is held that day
      WHEN j.source = 'barrett-jackson' AND to_char(j.sold_on, 'MM-DD') = '01-01' THEN 'held_sale_day_is_placeholder'
      -- somebody already moved this car off this price, or said this lot did not sell, with a source: that stands
      -- (a 1970 Chevelle recorded sold at Mecum that Mecum's own index lists as bid goes on)
      WHEN EXISTS (
        SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(j.provenance_metadata -> 'sale_provenance_corrections') = 'array'
                                                THEN j.provenance_metadata -> 'sale_provenance_corrections' ELSE '[]'::jsonb END) c
        WHERE c ->> 'asserted_by' IS DISTINCT FROM 'vehicle_sale_carry_tick'
          -- evidence that ends before this sale says nothing about it: one house's archive took a later sale at another
          -- house off the car because it looked only at its own lots. A correction with no evidence date still stands
          AND coalesce(substring(c #>> '{source,latest_auction_end_at}' FROM '^[0-9]{4}-[0-9]{2}-[0-9]{2}'),
                       substring(c #>> '{source,latest_run_on}' FROM '^[0-9]{4}-[0-9]{2}-[0-9]{2}'), '9999')
              >= to_char(j.sold_on - 3, 'YYYY-MM-DD')
          AND (
          (c ->> 'field' = 'sale_price' AND NOT j.same_price
            AND CASE WHEN c ->> 'original' ~ '^[0-9]+([.][0-9]+)?$' THEN abs((c ->> 'original')::numeric - j.winning_bid) <= 1 END)
          OR (c ->> 'field' IN ('sale_status', 'auction_outcome') AND c ->> 'original' = 'sold' AND c ->> 'corrected' IS DISTINCT FROM 'sold'
            AND j.sale_status IS DISTINCT FROM 'sold'
            AND regexp_replace(lower(coalesce(j.listing_url, '')), '^https?://(www[.])?|/+$', '', 'g') = regexp_replace(lower(coalesce(j.source_url, '')), '^https?://(www[.])?|/+$', '', 'g')))) THEN 'held_sale_was_corrected_away'
      -- the stored page of the lot states a VIN and the car carries another one
      WHEN nullif(btrim(j.vin), '') IS NOT NULL AND (
        SELECT count(pv.pvin) > 0 AND NOT bool_or(position(pv.pvin IN pv.cvin) > 0 OR position(pv.cvin IN pv.pvin) > 0)
        FROM (SELECT regexp_replace(substring(p.markdown FROM '([A-Z0-9*-]{5,17})\s+Vin'), '[^A-Z0-9]', '', 'g') AS pvin,
                     regexp_replace(upper(j.vin), '[^A-Z0-9]', '', 'g') AS cvin
              FROM listing_page_snapshots p,
                   regexp_replace(j.source_url, '^https?://(www[.])?|/+$', '', 'g') k
              WHERE p.listing_url IN ('https://' || k, 'https://www.' || k, 'https://' || k || '/', 'https://www.' || k || '/')) pv
        WHERE pv.pvin ~ '[0-9]{4}') THEN 'held_lot_names_another_vin'
      -- a lot on another page than the car's own must not name another car
      WHEN regexp_replace(lower(coalesce(j.listing_url, '')), '^https?://(www[.])?|/+$', '', 'g')
           <> regexp_replace(lower(coalesce(j.source_url, '')), '^https?://(www[.])?|/+$', '', 'g') THEN CASE
        WHEN abs(substring(j.source_url FROM '/(?:marketplace-)?((?:19|20)[0-9]{2})-[^/]*/?$')::integer - j.year) > 0 THEN 'held_lot_names_another_year'
        WHEN regexp_replace(upper(coalesce(j.lot #>> '{listing_details,vin}', j.lot ->> 'vin', '')), '[^A-Z0-9]', '', 'g')
             NOT IN ('', regexp_replace(upper(coalesce(j.vin, '')), '[^A-Z0-9]', '', 'g')) THEN 'held_lot_names_another_vin'
        -- the lot's address must carry a word of the car's model (body words do not count): a 1967 Corvette's lot sat on a Camaro
        WHEN nullif(btrim(j.model), '') IS NOT NULL AND NOT EXISTS (
          SELECT 1 FROM regexp_split_to_table(lower(coalesce(j.model, '')), '[^a-z0-9]+') WITH ORDINALITY w(word, n)
          WHERE length(w.word) > 1 AND w.word NOT IN ('custom', 'coupe', 'convertible', 'sedan', 'pickup', 'door', 'roadster', 'hardtop',
                  'wagon', 'truck', 'edition', 'hatchback', 'cabriolet', 'fastback', 'special', 'series', 'dr', 'cpe', 'conv')
            AND position(w.word IN regexp_replace(lower(j.source_url), '^https?://[^/]+|[^a-z0-9]', '', 'g')) > 0)
          AND position(coalesce(nullif(substring(regexp_replace(lower(coalesce(j.model, '')), '[^a-z0-9]', '', 'g') FROM '^[a-z]{1,2}[0-9]+'), ''), '?')
                       IN regexp_replace(lower(j.source_url), '^https?://[^/]+|[^a-z0-9]', '', 'g')) = 0
          THEN 'held_lot_names_another_model'
        ELSE 'write' END
      ELSE 'write' END AS verdict
    FROM judged j
  )
  SELECT r.id, r.eid, r.verdict,
    CASE WHEN r.verdict = 'write' THEN jsonb_build_object(
      'vehicle_id', r.id,
      'source', jsonb_build_object('type', 'auction_event', 'ref', 'auction_events/' || r.eid, 'url', r.source_url,
                                   'title', r.source || ' sale closed ' || r.sold_on, 'run_id', 'vehicle_sale_carry'),
      'corrections',
        CASE WHEN r.same_price THEN '{}'::jsonb ELSE jsonb_build_object('sale_price',
          jsonb_build_object('value', round(r.winning_bid)::bigint::text, 'expected', r.sale_price::text)) END
        || CASE WHEN r.same_day THEN '{}'::jsonb ELSE jsonb_build_object('sale_date',
          jsonb_build_object('value', r.sold_on::text, 'expected', r.sale_date::text)) END
        || CASE WHEN r.on_market_since OR r.sale_status = 'sold' THEN '{}'::jsonb ELSE jsonb_build_object('sale_status',
          jsonb_build_object('value', 'sold', 'expected', r.sale_status)) END
        || CASE WHEN r.on_market_since OR r.auction_outcome = 'sold' THEN '{}'::jsonb ELSE jsonb_build_object('auction_outcome',
          jsonb_build_object('value', 'sold', 'expected', r.auction_outcome)) END) END
  FROM ruled r;
$function$;

INSERT INTO public.vehicle_sale_carry_queue (vehicle_id, reason)
SELECT h.vehicle_id, 'rule_changed' FROM public.vehicle_sale_carry_held h WHERE h.verdict = 'held_sale_was_corrected_away'
ON CONFLICT DO NOTHING;

DO $cron$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.alter_job(jobid, active := true) FROM cron.job WHERE jobname = 'vehicle-sale-carry';
  END IF;
END $cron$;
COMMIT;
