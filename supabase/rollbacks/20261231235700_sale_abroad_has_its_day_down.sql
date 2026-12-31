-- Undo 20261231235700: a sale in another currency is again shown in dollars without its house, its day and its own amount.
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
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND nullif(btrim(e.source_url), '') IS NOT NULL AND e.source_url ~* '^https://'
    AND lower(coalesce(e.source_platform, '')) NOT IN ('user-submission', 'user_submission', 'manual', '')
    AND coalesce(e.final_price, e.current_price) = p_amount
  ORDER BY e.sold_at DESC NULLS LAST, e.created_at DESC
  LIMIT 1
  );
END;
$function$;

DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  n1 text := $a$
                                 -- reported_currency_v1. The house's own amount, where the value above is its dollars.
                                 || CASE WHEN ev.s ? 'reported' THEN jsonb_build_object('reported', ev.s->'reported') ELSE '{}'::jsonb END$a$;
BEGIN
  IF cardinality(string_to_array(body, n1)) = 2 THEN EXECUTE replace(body, n1, ''); END IF;
END
$undo$;
COMMIT;
