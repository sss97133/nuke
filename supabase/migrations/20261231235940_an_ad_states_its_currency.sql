-- An ad's price has the currency the ad's own record states.
--
-- vehicle_profile_read(car)   gave a classified ad's price no currency, whatever its record says (WHEN classified THEN NULL). It now
--                             reads vehicle_events.currency_code of the newest ad of this car on this site at exactly the amount
--                             shown. No such ad, or one that states none: no currency, as before. The dated form of a Craigslist ad
--                             (craigslist_ask_v2) gives that unit to the quote filed under the ad's record (metadata.observation_id)
--                             and to no older one. A separate currency receipt (craigslist_offer_currency_v1) counts as before, and
--                             where the two disagree the amount has no currency.
-- vehicle_price_facts(cars)   three of its branches date or revise an ask only when the ad states no currency. An ad that states one
--                             is no longer passed over.
--
-- Measured 2026-12-31 between 17:12 and 17:35 UTC on live asks drawn at random: 462 of 1,200 Facebook Marketplace ads state USD on their
-- record, while the page said "currency unrecorded"; none of 600 Craigslist ads states one yet (its writer is the next change). Where the
-- car's price and its live ad's agree, the newest ad at that amount is the ad the live board holds in 481 of 483; the other two ads are
-- filed under another car.
-- No row is changed. Undo: supabase/rollbacks/20261231235940_an_ad_states_its_currency_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '15s';

DO $facts$
DECLARE
  target constant regprocedure := 'public.vehicle_price_facts(uuid[])'::regprocedure;
  body text := pg_get_functiondef(target);
  edit text[];
BEGIN
  IF position('ad_currency_v1' IN body) > 0 THEN RETURN; END IF;
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    -- A Craigslist ad read as a page.
    [$o$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
$o$, $n$          -- ad_currency_v1. A currency the ad states is its unit, not a reason to pass it over.
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND coalesce(e.bid_count,0)=0
$n$],
    -- A search card or a Marketplace ad seen again at another price.
    [$o$        AND e.currency_code IS NULL AND e.metadata->>'currency' IS NULL
$o$, $n$        -- ad_currency_v1. The same for a card or an ad seen again.
$n$],
    -- A Marketplace ad still at its first price.
    [$o$           AND e.currency_code IS NULL AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL
           AND e.metadata->>'currency' IS NULL AND e.metadata->>'price_kind' IS NULL
$o$, $n$           AND e.price_kind IS NULL AND e.metadata->>'observation_id' IS NULL AND e.metadata->>'price_kind' IS NULL
$n$]] LOOP
    IF cardinality(string_to_array(body, edit[1])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before reading an ad''s currency: %', target, edit[1];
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
  IF position('ad_currency_v1' IN body) > 0 THEN RETURN; END IF;
  FOREACH edit SLICE 1 IN ARRAY ARRAY[
    -- The headline.
    [$o$    ) WHEN p.classified THEN NULL ELSE 'USD' END AS price_unit
$o$, $n$    ) WHEN p.classified THEN (
      -- ad_currency_v1. The newest ad of this car on this site at exactly this amount says what the amount is in.
      SELECT CASE WHEN p.price_kind = 'ask' AND ad.currency_code ~ '^[A-Z]{3}$' THEN ad.currency_code END
      FROM public.vehicle_events ad
      WHERE ad.vehicle_id = p_vehicle_id AND ad.event_type = 'listing' AND ad.current_price = p.price_amount
        AND lower(regexp_replace(ad.source_platform, '[_\-\s]+', '', 'g')) = lower(regexp_replace(p.platform, '[_\-\s]+', '', 'g'))
        AND ad.duplicate_of_event_id IS NULL AND ad.identity_check IS DISTINCT FROM 'mismatch'
        AND coalesce(cardinality(ad.source_suspect), 0) = 0 AND ad.price_basis_conflict IS NOT TRUE
      ORDER BY ad.created_at DESC, ad.id LIMIT 1
    ) ELSE 'USD' END AS price_unit
$n$],
    -- The dated form of a Craigslist ad: it opens for an ask with a currency too.
    [$o$         (relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
$o$, $n$         ((relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
             OR relist_head->>'priceLabel'='Asking' AND relist_head#>>'{price,unit}' ~ '^[A-Z]{3}$')
$n$],
    [$o$        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
$o$, $n$        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,e.currency_code money,
$n$],
    [$o$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
$o$, $n$          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND coalesce(e.bid_count,0)=0
$n$],
    -- The unit goes with the quote filed under the ad's record. An older quote keeps only its own receipt.
    [$o$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount, currency.proof AS usd_id,
$o$, $n$        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount, currency.proof AS usd_id,
          CASE WHEN o.id::text IS DISTINCT FROM a.report OR a.money IS NULL THEN CASE WHEN currency.proof IS NOT NULL THEN 'USD' END
               WHEN currency.proof IS NULL OR a.money='USD' THEN a.money END AS unit,
$n$],
    [$o$        SELECT a.*,r.id observation,r.observed_at,r.amount quote,r.usd_id
$o$, $n$        SELECT a.*,r.id observation,r.observed_at,r.amount quote,r.unit
$n$],
    [$o$        'priceLabel',CASE WHEN a.usd_id IS NOT NULL THEN CASE WHEN a.status='ended' THEN 'Last ask' ELSE 'Asking' END
                          WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,
$o$, $n$        'priceLabel',CASE WHEN a.status='ended' THEN 'Last ask' ELSE 'Asking' END
                     || CASE WHEN a.unit IS NULL THEN ' · currency unrecorded' ELSE '' END,
$n$],
    [$o$          || CASE WHEN a.usd_id IS NOT NULL THEN '{"unit":"USD"}'::jsonb ELSE '{}'::jsonb END,
$o$, $n$          || jsonb_build_object('unit',coalesce(a.unit,'')),
$n$],
    [$o$                  || CASE WHEN h.usd_id IS NOT NULL THEN jsonb_build_object('unit','USD','unit_observation_id',h.usd_id)
                          ELSE '{}'::jsonb END
$o$, $n$                  || CASE WHEN h.unit IS NULL THEN '{}'::jsonb
                          WHEN h.usd_id IS NOT NULL THEN jsonb_build_object('unit',h.unit,'unit_observation_id',h.usd_id)
                          ELSE jsonb_build_object('unit',h.unit,'unit_event_id',a.appearance) END
$n$]] LOOP
    IF cardinality(string_to_array(body, edit[1])) <> 2 THEN
      RAISE EXCEPTION 'Unexpected % definition, review it before reading an ad''s currency: %', target, edit[1];
    END IF;
    body := replace(body, edit[1], edit[2]);
  END LOOP;
  EXECUTE body;
END
$profile$;
COMMIT;
