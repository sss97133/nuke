-- A reserve miss and a subsequent active auction have different prices.
-- Use the same admitted listing as the board, preserving the earlier event
-- and all qualified, typed, private and unrelated profile claims.
-- Reverse with supabase/rollbacks/20261228220506_profile_active_relist_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '1d141745de510444a2af12ea0f4b6cbe' THEN 'f0b130149ee5d2e1cf8380c3d65d7362'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('f0b130149ee5d2e1cf8380c3d65d7362') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$  relist_head := relist_doc#>'{sections,0}';$a$,
     $b$  relist_head := relist_doc#>'{sections,0}';
  -- active_relist_v1. A previous reserve miss can carry the next
  -- auction's deadline on vehicles, even after its active flag is cleared.
  -- Stay off the market reader on ordinary profiles and typed headers.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
     AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
     AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='bid'
     AND relist_head#>>'{price,source,url}' ~ '^https?://[^/]+/[^[:space:]#]+$'
     AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL
     AND relist_head->>'priceLabel' IN ('High bid','Current bid','Current bid · currency unrecorded') THEN
    SELECT max(a.auction_end_date) AS closed_at, max(a.high_bid) AS prior_bid, max(e.sold_at) AS sale_marker,
           max(CASE WHEN coalesce(a.currency_code,e.currency_code) ~ '^[A-Z]{3}$'
             THEN coalesce(a.currency_code,e.currency_code) END) AS unit
      INTO relist_candidate
      FROM public.vehicles v
      JOIN public.auction_events_canonical a ON a.vehicle_id=v.id AND nullif(a.source,'') IS NOT NULL
        AND rtrim(a.source_url,'/')=rtrim(v.listing_url,'/')
      JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_platform=a.source AND e.event_type='auction'
        AND rtrim(e.source_url,'/')=rtrim(a.source_url,'/') AND e.ended_at=a.auction_end_date
     WHERE v.id=p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
       AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
       AND v.sale_status IN ('auction_live','ended') AND v.auction_outcome='reserve_not_met'
       AND rtrim(v.listing_url,'/')=rtrim(relist_head#>>'{price,source,url}','/')
       AND a.outcome='reserve_not_met' AND a.auction_end_date<=now() AND a.winning_bid IS NULL
       AND CASE WHEN pg_input_is_valid(v.auction_end_date,'timestamptz')
                THEN v.auction_end_date::timestamptz>a.auction_end_date ELSE false END
       AND e.event_status IN ('ended','reserve_not_met') AND e.duplicate_of_event_id IS NULL
       AND (e.sale_outcome IS NULL OR e.sale_outcome='bid_to')
       AND e.final_price IS NULL AND e.current_price=a.high_bid
       AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE
       AND (a.currency_code IS NULL OR e.currency_code IS NULL OR a.currency_code=e.currency_code)
       AND a.high_bid>0 AND a.high_bid<'Infinity'::numeric AND relist_head#>'{price,value}'=to_jsonb(v.high_bid)
       AND EXISTS (SELECT FROM public.vehicle_events later
         WHERE later.vehicle_id=v.id AND nullif(later.source_platform,'') IS NOT NULL AND later.event_type='auction'
           AND later.duplicate_of_event_id IS NULL AND later.event_status IN ('active','live')
           AND later.sold_at IS NULL AND later.ended_at>now()
           AND rtrim(later.source_url,'/')<>rtrim(a.source_url,'/'))
       AND NOT EXISTS (SELECT FROM public.auction_events_canonical also
         WHERE also.vehicle_id=v.id AND also.source=a.source AND also.id<>a.id
           AND rtrim(also.source_url,'/')=rtrim(a.source_url,'/'))
       AND NOT EXISTS (SELECT FROM public.vehicle_events another
         WHERE another.vehicle_id=v.id AND another.source_platform=a.source AND another.event_type='auction'
           AND another.duplicate_of_event_id IS NULL AND another.id<>e.id
           AND rtrim(another.source_url,'/')=rtrim(a.source_url,'/'))
    HAVING count(*)=1;
    IF FOUND THEN
      -- A stale, absent or ambiguous board cannot promote a different lot.
      -- Keep the old source, unit and actual close day as the fallback.
      relist_change := (
        WITH board AS MATERIALIZED (SELECT public.market_pulse_live() AS b),
        lots AS (
          SELECT x, rtrim(x->>10,'/') AS url, count(*) OVER () AS n
          FROM board CROSS JOIN LATERAL jsonb_array_elements(b->'auctions') x
          WHERE x->>0=p_vehicle_id::text
        ), candidate AS (
          SELECT x, url, b->'bid_units'->>url AS unit, b->'identity_links'->url AS link,
                 b->'native_state'->(p_vehicle_id::text) AS native
          FROM lots CROSS JOIN board
          WHERE n=1 AND url ~ '^https?://[^/]+/[^[:space:]#]+$'
            AND url<>rtrim(relist_head#>>'{price,source,url}','/')
        )
        SELECT jsonb_build_object('price',jsonb_build_object(
            'value',x->4,'unit',coalesce(unit,''),'trust',0.7,'observed_at',NULL,
            'source',jsonb_build_object('kind','listing','method','bid','label',upper(translate(admitted.source,'-_','  ')),'url',x->>10)),
          'priceLabel',CASE WHEN unit IS NULL THEN 'Current bid · currency unrecorded' ELSE 'Current bid' END)
        FROM candidate c
        CROSS JOIN LATERAL (
          SELECT a.source FROM public.auction_events_canonical a
          JOIN public.vehicle_events e ON e.vehicle_id=a.vehicle_id AND e.source_platform=a.source
            AND e.event_type='auction' AND e.event_status IN ('active','live')
            AND e.duplicate_of_event_id IS NULL AND e.sold_at IS NULL AND e.ended_at>now()
            AND rtrim(e.source_url,'/')=c.url
          WHERE a.vehicle_id=p_vehicle_id AND nullif(a.source,'') IS NOT NULL AND rtrim(a.source_url,'/')=c.url
            AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE
            AND a.outcome='live' AND a.auction_end_date>now()
            AND a.high_bid>0 AND a.high_bid<'Infinity'::numeric AND to_jsonb(a.high_bid)=x->4
            AND NOT EXISTS (SELECT FROM public.auction_events_canonical conflict
              WHERE conflict.vehicle_id=a.vehicle_id AND conflict.source=a.source AND conflict.id<>a.id
                AND rtrim(conflict.source_url,'/')=c.url)
            AND NOT EXISTS (SELECT FROM public.vehicle_events other
              WHERE other.vehicle_id=e.vehicle_id AND nullif(other.source_platform,'') IS NOT NULL AND other.event_type='auction'
                AND other.duplicate_of_event_id IS NULL AND other.id<>e.id
                AND other.event_status IN ('active','live') AND other.sold_at IS NULL AND other.ended_at>now())
            AND ((link->>'applied'='true' AND link->>'canonical_vehicle_id'=p_vehicle_id::text
                  AND link->>'episode_id'=e.id::text AND link->>'auction_event_id'=a.id::text)
              OR (native->>'auction_event_id'=a.id::text
                  AND native#>>'{source_listing_claims,basis}'='admitted_relisted_lot_binding'
                  AND rtrim(native#>>'{source_listing_claims,source_url}','/')=c.url))
        ) admitted
      );
      IF relist_change IS NULL AND relist_candidate.sale_marker IS NOT NULL THEN
        -- A conflicting sale marker on the earlier lot cannot date a bid.
        -- Do not assert either result if the new auction cannot be verified.
        relist_change := jsonb_build_object('price',NULL,'priceLabel',NULL);
      ELSIF relist_change IS NULL THEN
        relist_change := jsonb_build_object('price', (relist_head->'price')||jsonb_build_object(
          'value',relist_candidate.prior_bid,'unit',coalesce(relist_candidate.unit,''),
          'observed_at',date_trunc('day',relist_candidate.closed_at)),
          'priceLabel',CASE WHEN relist_candidate.unit IS NULL THEN 'High bid · currency unrecorded' ELSE 'High bid' END);
      END IF;
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_active_relist_v1.$b$)
  ) AS changes(previous, replacement) LOOP
    IF cardinality(string_to_array(body, edit.previous)) <> 2 THEN
      RAISE EXCEPTION 'Ambiguous or missing edit in %', target;
    END IF;
    body := replace(body, edit.previous, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) <> expected THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;
