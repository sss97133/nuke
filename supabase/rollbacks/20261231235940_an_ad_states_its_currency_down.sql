-- Undo of 20261231235940_an_ad_states_its_currency.sql: a classified ad's price has no currency again. Each line goes back to what it was;
-- later changes to other parts of the two readers stay. No row is touched.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';

DO $facts$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])'::regprocedure;
  body text := pg_get_functiondef(target);
  edit text[];
BEGIN
  IF position('ad_currency_v1' IN body) = 0 THEN RETURN; END IF;
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    [$n$          -- ad_currency_v1. A currency the ad states is its unit, not a reason to pass it over.
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND coalesce(e.bid_count,0)=0
$n$, $o$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
$o$],
    [$n$        -- ad_currency_v1. The same for a card or an ad seen again.
$n$, $o$        AND e.currency_code IS NULL AND e.metadata->>'currency' IS NULL
$o$],
    [$n$           AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL AND e.metadata->>'price_kind' IS NULL
$n$, $o$           AND e.currency_code IS NULL AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL
           AND e.metadata->>'currency' IS NULL AND e.metadata->>'price_kind' IS NULL
$o$]] LOOP
    IF cardinality(string_to_array(body, edit[1])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this undo: %', target, edit[1];
    END IF;
    body := replace(body, edit[1], edit[2]);
  END LOOP;
  EXECUTE body;
END
$facts$;

DO $profile$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  edit text[];
BEGIN
  IF position('ad_currency_v1' IN body) = 0 THEN RETURN; END IF;
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    [$n$    ) WHEN p.classified THEN (
      -- ad_currency_v1. The newest ad of this car on this site at exactly this amount says what the amount is in.
      SELECT CASE WHEN p.price_kind = 'ask' AND ad.currency_code ~ '^[A-Z]{3}$' THEN ad.currency_code END
      FROM public.vehicle_events ad
      WHERE ad.vehicle_id = p_vehicle_id AND ad.event_type = 'listing' AND ad.current_price = p.price_amount
        AND lower(regexp_replace(ad.source_platform, '[_\-\s]+', '', 'g')) = lower(regexp_replace(p.platform, '[_\-\s]+', '', 'g'))
        AND ad.duplicate_of_event_id IS NULL AND ad.identity_check IS DISTINCT FROM 'mismatch'
        AND coalesce(cardinality(ad.source_suspect), 0) = 0 AND ad.price_basis_conflict IS NOT TRUE
      ORDER BY ad.created_at DESC, ad.id LIMIT 1
    ) ELSE 'USD' END AS price_unit
$n$, $o$    ) WHEN p.classified THEN NULL ELSE 'USD' END AS price_unit
$o$],
    [$n$         ((relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
             OR relist_head->>'priceLabel'='Asking' AND relist_head#>>'{price,unit}' ~ '^[A-Z]{3}$')
$n$, $o$         (relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
$o$],
    [$n$        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,e.currency_code money,
$n$, $o$        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
$o$],
    [$n$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND coalesce(e.bid_count,0)=0
$n$, $o$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
$o$],
    [$n$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount, currency.proof AS usd_id,
          CASE WHEN o.id::text IS DISTINCT FROM a.report OR a.money IS NULL THEN CASE WHEN currency.proof IS NOT NULL THEN 'USD' END
               WHEN currency.proof IS NULL OR a.money='USD' THEN a.money END AS unit,
$n$, $o$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount, currency.proof AS usd_id,
$o$],
    [$n$        SELECT a.*,r.id observation,r.observed_at,r.amount quote,r.unit
$n$, $o$        SELECT a.*,r.id observation,r.observed_at,r.amount quote,r.usd_id
$o$],
    [$n$        'priceLabel',CASE WHEN a.status='ended' THEN 'Last ask' ELSE 'Asking' END
                     || CASE WHEN a.unit IS NULL THEN ' · currency unrecorded' ELSE '' END,
$n$, $o$        'priceLabel',CASE WHEN a.usd_id IS NOT NULL THEN CASE WHEN a.status='ended' THEN 'Last ask' ELSE 'Asking' END
                          WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,
$o$],
    [$n$          || jsonb_build_object('unit',coalesce(a.unit,'')),
$n$, $o$          || CASE WHEN a.usd_id IS NOT NULL THEN '{"unit":"USD"}'::jsonb ELSE '{}'::jsonb END,
$o$],
    [$n$                  || CASE WHEN h.unit IS NULL THEN '{}'::jsonb
                          WHEN h.usd_id IS NOT NULL THEN jsonb_build_object('unit',h.unit,'unit_observation_id',h.usd_id)
                          ELSE jsonb_build_object('unit',h.unit,'unit_event_id',a.appearance) END
$n$, $o$                  || CASE WHEN h.usd_id IS NOT NULL THEN jsonb_build_object('unit','USD','unit_observation_id',h.usd_id)
                          ELSE '{}'::jsonb END
$o$]] LOOP
    IF cardinality(string_to_array(body, edit[1])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before this undo: %', target, edit[1];
    END IF;
    body := replace(body, edit[1], edit[2]);
  END LOOP;
  EXECUTE body;
END
$profile$;
COMMIT;
