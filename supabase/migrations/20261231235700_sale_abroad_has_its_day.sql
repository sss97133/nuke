-- vehicle_sold_event_source: a sale in pounds, euros or another currency gets its house, its day and the house's own amount.
--
-- vehicles keeps such a sale as the house stated it (sale_price, sale_price_currency) and in dollars at the sale day's rate
-- (sale_price_usd). The profile header shows the dollars and asks this reader for the sale record by that amount. The record
-- (vehicle_events) holds the house's amount, so nothing matched: the header said "Last recorded sale" with no day, and dollars
-- with no word that the car sold in pounds.
-- Measured 2026-12-31 in a 2 % sample of vehicles: 377 of 11,235 cars with a sale price carry one in another currency, about
-- 19,000 cars. Of 40 public ones read one by one, all 40 have a sold record with the same amount and currency.
--
--   vehicle_sold_event_source(car, amount)   also finds the record by the car's own amount and currency when the amount asked for
--                                            is that sale in dollars, and then adds "reported": {"amount", "currency"}.
--   vehicle_profile_read(car)                passes "reported" on inside the price's source.
-- Every other answer stays as it was. No row is changed.
-- Undo: supabase/rollbacks/20261231235700_sale_abroad_has_its_day_down.sql
DO $guard$ BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_sold_event_source(uuid,numeric)'::regprocedure)
     NOT IN ('235b83e4f9e3519aff97d3d99e539be1', 'f7603409d5e8b44fdc0d0b51631c5e94') THEN
    RAISE EXCEPTION 'Unexpected vehicle_sold_event_source, review it before adding sales in another currency';
  END IF;
END $guard$;
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_sold_event_source(p_vehicle_id uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
           'url', e.source_url,
           'label', CASE lower(e.source_platform) WHEN 'bat' THEN 'Bring a Trailer' WHEN 'cars_and_bids' THEN 'Cars & Bids'
                      ELSE initcap(replace(e.source_platform, '_', ' ')) END,
           'sold_at', e.sold_at,
           'event_date', CASE
             WHEN isfinite(e.sold_at) AND e.sold_at <= statement_timestamp()
              AND coalesce(cardinality(e.source_suspect),0)=0
              AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
              AND (e.sale_outcome IS NULL OR e.sale_outcome='sold')
              AND e.price_basis_conflict IS NOT TRUE AND (e.sale_truth_role IS NULL OR e.sale_truth_role='hammer')
             THEN CASE
               -- A corrected clock carries its own precision. Never borrow the old flag.
               WHEN CASE WHEN e.metadata ?| ARRAY['sold_at_precision','sold_at_method']
                         THEN e.metadata->>'sold_at_precision' ELSE e.sold_at_precision END
                    IN ('day','date','timestamp','exact')
                 THEN jsonb_build_object('on',(e.sold_at AT TIME ZONE 'UTC')::date,'precision','day')
               -- Unmarked is a date on file, without a claim about the exact day of sale.
               WHEN e.sold_at_precision IS NULL
                 AND (e.metadata ?| ARRAY['sold_at_precision','sold_at_method']) IS NOT TRUE
                 THEN jsonb_build_object('on',(e.sold_at AT TIME ZONE 'UTC')::date,'precision','unrecorded')
             END
           END)
       || CASE WHEN own.converted THEN jsonb_build_object('reported',
            jsonb_build_object('amount', coalesce(e.final_price, e.current_price), 'currency', upper(e.currency_code))) ELSE '{}'::jsonb END
  FROM public.vehicle_events e
  -- A sale in another currency is asked for with the dollars its car's row was converted to. The house's record holds the
  -- house's own amount, so it is found by that amount and currency, and the answer says both.
  LEFT JOIN public.vehicles car ON car.id = p_vehicle_id AND car.sale_price_usd = p_amount AND car.sale_price_currency <> 'USD'
  CROSS JOIN LATERAL (SELECT coalesce(upper(e.currency_code) = car.sale_price_currency
                                  AND round(coalesce(e.final_price, e.current_price)) = car.sale_price, false) AS converted) own
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND nullif(btrim(e.source_url), '') IS NOT NULL AND e.source_url ~* '^https://'
    AND lower(coalesce(e.source_platform, '')) NOT IN ('user-submission', 'user_submission', 'manual', '')
    AND (own.converted OR coalesce(e.final_price, e.current_price) = p_amount)
  ORDER BY own.converted DESC, e.sold_at DESC NULLS LAST, e.created_at DESC
  LIMIT 1
  );
END;
$function$;

DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o1 text := $a$'eventDate', ev.s->'event_date')$a$;
  n1 text := $a$'eventDate', ev.s->'event_date')
                                 -- reported_currency_v1. The house's own amount, where the value above is its dollars.
                                 || CASE WHEN ev.s ? 'reported' THEN jsonb_build_object('reported', ev.s->'reported') ELSE '{}'::jsonb END$a$;
BEGIN
  IF position('reported_currency_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o1)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before adding the reported amount', target;
  END IF;
  EXECUTE replace(body, o1, n1);
END
$patch$;
COMMIT;
