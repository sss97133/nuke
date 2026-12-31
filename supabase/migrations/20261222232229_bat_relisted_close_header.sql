-- Only a native close bound to the exact public tracking URL and its one
-- auction can replace an in-progress bid. No identifier or data mutation.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  old_start constant text := E'\nBEGIN\n  RETURN (\n';
  new_start constant text := E'\nDECLARE\n  relist_doc jsonb;\n  relist_head jsonb;\n  relist_change jsonb;\n  relist_candidate record;\nBEGIN\n  relist_doc := (\n';
  old_end constant text := E'\n  );\nEND;\n';
  before_body text;
  next_body text;
  previous_acl aclitem[];
  previous_config text[];
  addition constant text := $change$  -- bat_relisted_close_v1. A separate PL/pgSQL branch keeps the cross-record
  -- plan off unrelated profile reads. Never replace another typed header.
  relist_head := relist_doc#>'{sections,0}';
  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND relist_head#>>'{price,unit}'='USD' AND relist_head#>>'{price,source,kind}'='listing'
       AND relist_head#>>'{price,source,method}' IN ('sold','bid')
       AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL),false) THEN RETURN relist_doc; END IF;

  -- Locate a public tracker or the matching dated auction before preparing
  -- the evidence joins. No fallback by VIN, matching amount or make.
  SELECT p.id, p.listing_url, p.vin
    INTO relist_candidate
    FROM public.vehicles p
   WHERE p.id=p_vehicle_id AND p.is_public AND p.deleted_at IS NULL
     AND p.listing_kind='vehicle' AND p.status IN ('active','discovered')
     AND p.merged_into_vehicle_id IS NULL AND p.is_for_sale IS NOT TRUE
     AND p.high_bid>0 AND p.listing_url IS NOT NULL AND p.auction_end_date IS NOT NULL
     AND ((p.vin IS NULL AND p.origin_metadata->>'source'='bat_auctions_page'
             AND p.listing_url=relist_head#>>'{price,source,url}'
             AND p.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$')
       OR (p.vin IS NOT NULL AND EXISTS (
             SELECT FROM public.vehicle_events e WHERE e.vehicle_id=p.id
             AND e.source_platform='bat' AND e.event_type='auction'
             AND e.event_status IN ('ended','sold') AND e.ended_at<=statement_timestamp()
             AND e.source_url<>p.listing_url
             AND CASE WHEN pg_input_is_valid(p.auction_end_date,'timestamptz')
                   THEN p.auction_end_date::timestamptz=e.ended_at END)));
  IF NOT FOUND THEN RETURN relist_doc; END IF;

  relist_change := (
    WITH earlier_claim AS (SELECT relist_head->'price' AS claim),
    bat_lookup AS (SELECT relist_candidate.id, relist_candidate.listing_url, relist_candidate.vin),
    bat_lots AS MATERIALIZED (
      -- A vehicle with a VIN is looked up only by its own event. BaT's tracker
      -- has no VIN or events. Its listing slug uses the existing lot index.
      SELECT r.id request_id,x.id event_id
      FROM bat_lookup r JOIN public.vehicle_events x ON x.vehicle_id=r.id
      WHERE r.vin IS NOT NULL AND x.source_platform='bat' AND x.event_type='auction'
        AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
      UNION ALL
      SELECT r.id,x.id FROM bat_lookup r JOIN public.vehicle_events x
        ON lower(substring(x.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
         = lower(substring(r.listing_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
      WHERE r.vin IS NULL AND r.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+/?$'
        AND x.source_url=rtrim(r.listing_url,'/') AND x.source_platform='bat'
        AND x.event_type='auction' AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
    ),
    bat_bound AS MATERIALIZED (
      SELECT q.request_id,e.id appearance,e.vehicle_id car,e.source_url url,e.ended_at,
        a.id auction,a.outcome,a.high_bid amount,t.id tracker,o.id witness,
        t.origin_metadata->>'external_id' native_post, o.structured_data->>'received_at' received,
        e.ended_at AT TIME ZONE 'America/Los_Angeles' close_local,
        o.structured_data#>'{public_live_frame,data,comment}' msg,
        o.source_identifier,o.content_hash,v.sale_date,v.sale_price
      FROM bat_lots q
      JOIN public.vehicle_events e ON e.id=q.event_id
      JOIN public.vehicles v ON v.id=e.vehicle_id
      JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id AND a.source='bat'
        AND a.source_url=e.source_url AND a.auction_end_date=e.ended_at
      JOIN public.vehicle_observations o ON o.vehicle_id=e.vehicle_id AND o.observed_at=e.ended_at
        AND o.kind='sale_result' AND o.source_url=e.source_url
      JOIN public.vehicles t ON t.id=CASE WHEN pg_input_is_valid(o.vehicle_match_signals->>'monitor_vehicle_id','uuid')
        THEN (o.vehicle_match_signals->>'monitor_vehicle_id')::uuid END
      WHERE q.request_id IN (v.id,t.id) AND v.id<>t.id
        AND nullif(btrim(v.vin),'') IS NOT NULL AND t.vin IS NULL AND v.year=t.year AND lower(v.make)=lower(t.make)
        AND v.is_public AND t.is_public AND v.deleted_at IS NULL AND t.deleted_at IS NULL
        AND v.status IN ('active','discovered') AND t.status='active'
        AND v.merged_into_vehicle_id IS NULL AND t.merged_into_vehicle_id IS NULL
        AND v.listing_kind='vehicle' AND t.listing_kind='vehicle'
        AND v.user_id IS NULL AND v.owner_id IS NULL AND v.uploaded_by IS NULL
        AND v.owner_shop_id IS NULL AND v.created_by_user_id IS NULL AND v.ownership_verified IS NOT TRUE
        AND t.user_id IS NULL AND t.owner_id IS NULL AND t.uploaded_by IS NULL
        AND t.owner_shop_id IS NULL AND t.created_by_user_id IS NULL AND t.ownership_verified IS NOT TRUE
        AND v.is_for_sale IS NOT TRUE AND t.is_for_sale IS NOT TRUE
        AND t.sale_date IS NULL AND t.sale_price IS NULL AND t.sold_price IS NULL AND t.winning_bid IS NULL
        AND t.discovery_url IS NULL AND (t.listing_url IS NOT NULL AND t.listing_url<>v.listing_url)
        AND t.sale_status IN ('auction_live','ended') AND t.auction_status IN ('active','ended')
        AND t.auction_outcome IS NULL AND coalesce(t.asking_price,0)=0
        AND t.high_bid>0 AND t.high_bid<=a.high_bid AND v.high_bid=a.high_bid
        AND v.auction_end_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' AND t.auction_end_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
        AND CASE WHEN pg_input_is_valid(v.auction_end_date,'timestamptz')
              THEN v.auction_end_date::timestamptz=e.ended_at END
        AND CASE WHEN pg_input_is_valid(t.auction_end_date,'timestamptz')
              THEN t.auction_end_date::timestamptz BETWEEN e.ended_at-interval '1 day' AND e.ended_at END
        AND e.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'
        AND t.listing_url=e.source_url AND e.source_listing_id=substr(e.source_url,9)
        AND e.source_platform='bat' AND e.event_type='auction' AND e.duplicate_of_event_id IS NULL
        AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL AND e.source_suspect IS NULL
        AND e.identity_check IS DISTINCT FROM 'mismatch' AND e.metadata->>'withdrawn_at' IS NULL
        AND e.metadata->'episode_supersessions' IS NULL AND e.sale_outcome IS NULL
        AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
        AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE
        AND coalesce(e.currency_code,'USD')='USD' AND coalesce(a.currency_code,'USD')='USD'
        AND a.total_bids=e.bid_count AND e.bid_count>0 AND e.current_price=a.high_bid
        AND a.high_bid BETWEEN 1 AND 999999999999 AND a.high_bid=trunc(a.high_bid)
        AND (e.high_bid IS NULL OR e.high_bid=a.high_bid)
        AND ((a.outcome='sold' AND e.event_status='sold' AND e.sold_at=e.ended_at
              AND e.final_price=a.high_bid AND a.winning_bid=a.high_bid AND v.sale_price=a.high_bid
              AND v.auction_outcome='sold' AND v.sale_date=(e.ended_at AT TIME ZONE 'UTC')::date)
          OR (a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
              AND e.final_price IS NULL AND a.winning_bid IS NULL
              AND ((v.auction_outcome='reserve_not_met' AND v.sale_price IS NULL AND v.sale_date IS NULL)
                OR (v.auction_outcome='sold' AND v.sale_price>0 AND v.sale_date<(e.ended_at AT TIME ZONE 'UTC')::date))))
        AND t.origin_metadata->>'source'='bat_auctions_page' AND t.origin_metadata->>'platform'='bringatrailer'
        AND t.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
        AND o.vehicle_match_signals->>'binding_resolved_by'='lot_slug'
        AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
        AND o.vehicle_match_signals->>'source_url_match'='true'
        AND o.vehicle_match_signals->>'native_post_id'=t.origin_metadata->>'external_id'
        AND o.structured_data->>'native_post_id'=t.origin_metadata->>'external_id'
        AND o.structured_data#>>'{public_live_frame,data,post_id}'=t.origin_metadata->>'external_id'
        AND o.structured_data#>>'{public_live_frame,event}'='comment-added'
        AND o.structured_data->>'clock_basis'='native_comment_timestamp'
        AND o.structured_data->>'projection_error' IS NULL AND o.structured_data->>'withdrawn_at' IS NULL
        AND a.raw_data->>'withdrawn_at' IS NULL AND a.raw_data->'post_auction_sale' IS NULL
        AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
        AND o.content_hash ~ '^[0-9a-f]{64}$' AND o.extraction_method='bat_public_live_v1' AND o.is_superseded IS FALSE
        AND o.superseded_by IS NULL AND public.observation_is_public(o.kind,o.structured_data)
    ),
    -- Bound the equality joins before looking for overlapping appearances or
    -- other outcomes. Unrelated records stop before these index probes.
    bat_unique AS MATERIALIZED (
      SELECT b.* FROM bat_bound b
      WHERE (SELECT count(*) FROM bat_bound)=1
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.vehicle_id=b.tracker)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.vehicle_id=b.tracker)
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.vehicle_id=b.car AND s.id<>b.appearance
             AND (s.ended_at>=b.ended_at OR (s.event_type='auction' AND
                  (s.ended_at IS NULL OR s.event_status IN ('active','live')))))
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.vehicle_id=b.car AND s.id<>b.auction
             AND (s.auction_end_date IS NULL OR s.auction_end_date>=b.ended_at))
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.source_platform='bat' AND s.id<>b.appearance
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(b.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
    ),
    bat_verified AS MATERIALIZED (
      SELECT b.*,to_char(b.close_local,'YYYY-MM-DD') AS on_day
      FROM bat_unique b
      WHERE b.msg->>'post'=b.native_post AND b.msg->>'id' ~ '^[1-9][0-9]+$'
        AND b.source_identifier='public-live:'||b.native_post||':comment-added:comment:'||(b.msg->>'id')||':'||b.content_hash
        AND b.msg->>'type'='bat-bid-reserve' AND b.msg->>'approved'='1' AND b.msg->>'wasEdited'='false'
        AND extract(epoch FROM b.ended_at)=trunc(extract(epoch FROM b.ended_at))
        AND b.msg->>'timestamp'=extract(epoch FROM b.ended_at)::bigint::text
        AND b.received ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?Z$'
        AND CASE WHEN pg_input_is_valid(b.received,'timestamptz')
             THEN b.received::timestamptz BETWEEN b.ended_at-interval '1 minute' AND statement_timestamp() END
        AND b.msg->>'content' ~ ('^'||CASE b.outcome WHEN 'sold' THEN 'Sold on ' ELSE 'Reserve not met on ' END
           ||to_char(b.close_local,'MM/DD/YY')||CASE b.outcome WHEN 'sold' THEN ' for USD [$]' ELSE ' at USD [$]' END
           ||to_char(b.amount,'FM999,999,999,990')||CASE b.outcome WHEN 'sold' THEN '[.]00 to [^[:cntrl:]]+$' ELSE '$' END)
    ),
    bat_result AS (
      SELECT b.*,jsonb_build_object('value',b.amount,'unit','USD','source',jsonb_build_object(
            'kind','listing','url',b.url,'label','Bring a Trailer','method',CASE b.outcome WHEN 'sold' THEN 'sold' ELSE 'bid' END),
            'observed_at',b.ended_at,'trust',CASE b.outcome WHEN 'sold' THEN 0.9 ELSE 0.7 END) AS claim,
        CASE b.outcome WHEN 'sold' THEN 'Last recorded sale' ELSE 'High bid' END AS label,
        jsonb_build_object('version','auction_header_v1','form','auction_result_context',
          'appearance_id',b.appearance,'price_scope','appearance_only',
          'evidence',jsonb_build_object('source_url',b.url,'source_listing_id',b.native_post,
            'observation_id',b.witness,'source_checked_at',b.received,'auction_event_id',b.auction,
            'tracker_id',b.tracker,'vehicle_id',b.car),
          'items',jsonb_build_array(jsonb_build_object('key','auction_state','origin','bat_public_live_v1',
            'status','source_reported','value',jsonb_build_object('reported',b.outcome,'result_kind',b.outcome,
              'on',b.on_day,'at',b.ended_at,'amount',b.amount,'currency','USD'),
            'action',jsonb_build_object('kind','source_listing','url',b.url))))
          ||CASE WHEN b.request_id=b.car AND b.outcome='reserve_not_met' AND pc.claim#>>'{source,method}'='sold'
            THEN jsonb_build_object('prior_sale',pc.claim) ELSE '{}'::jsonb END AS doc
      FROM bat_verified b CROSS JOIN earlier_claim pc
      WHERE ((b.request_id=b.tracker AND pc.claim#>>'{source,method}'='bid'
            AND pc.claim#>>'{source,url}'=b.url AND (pc.claim->>'value')::numeric<=b.amount)
         OR (b.request_id=b.car AND (pc.claim->>'value')::numeric=b.amount AND
              ((b.outcome='sold' AND pc.claim#>>'{source,method}'='sold' AND pc.claim#>>'{source,url}'=b.url)
               OR (b.outcome='reserve_not_met' AND b.sale_price IS NULL AND pc.claim#>>'{source,method}'='bid')))
         OR (b.request_id=b.car AND b.outcome='reserve_not_met' AND pc.claim#>>'{source,method}'='sold'
            AND b.sale_price=(pc.claim->>'value')::numeric AND b.sale_date=((pc.claim->>'observed_at')::timestamptz AT TIME ZONE 'UTC')::date
            AND pc.claim#>>'{source,kind}'='listing' AND pc.claim->>'unit'='USD'
            AND pc.claim#>>'{source,url}' ~ '^https://[a-zA-Z0-9.-]+/[^[:space:]]+$'
            AND rtrim(pc.claim#>>'{source,url}','/')<>b.url AND EXISTS (
              SELECT FROM public.vehicle_events prior WHERE prior.vehicle_id=b.car AND prior.event_status='sold'
                AND prior.source_url=pc.claim#>>'{source,url}' AND prior.final_price=(pc.claim->>'value')::numeric
                AND prior.ended_at<b.ended_at AND (prior.ended_at AT TIME ZONE 'UTC')::date=
                 ((pc.claim->>'observed_at')::timestamptz AT TIME ZONE 'UTC')::date
                AND prior.duplicate_of_event_id IS NULL AND prior.merged_from_vehicle_id IS NULL
                AND prior.identity_check IS DISTINCT FROM 'mismatch' AND prior.source_suspect IS NULL
                AND prior.sale_truth_role IS DISTINCT FROM 'duplicate' AND prior.metadata->>'withdrawn_at' IS NULL
                AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'
                AND prior.metadata->'episode_supersessions' IS NULL)))
    )
    SELECT jsonb_build_object('price',claim,'priceLabel',label,'header_form',doc) FROM bat_result
  );
  IF relist_change IS NULL THEN RETURN relist_doc; END IF;
  RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
$change$;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  IF starts_with(before_body,new_start) AND strpos(before_body,addition)>0 THEN RETURN; END IF;
  IF NOT starts_with(before_body,old_start) OR right(before_body,length(old_end))<>old_end
    OR strpos(before_body,'relist_doc')>0 OR strpos(before_body,'bat_relisted_close_v1')>0
    OR strpos(before_body,'cab_appearance_v1')=0
    OR strpos(before_body,'FROM price_claim c CROSS JOIN price p')=0
    OR strpos(before_body,$a$'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))$a$)=0
    THEN RAISE EXCEPTION 'Recheck the installed vehicle header before extending it'; END IF;
  -- Leave the entire existing query in place, including future predicates.
  next_body := new_start || substr(before_body,length(old_start)+1,length(before_body)-length(old_start)-length(old_end))
      || E'\n  );\n' || addition || E'END;\n';
  IF length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Profile reader has no unique body';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
