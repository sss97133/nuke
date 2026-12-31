-- The profile presents the result reported by this auction, with its currency.
-- Keep the existing stable invoker and all unrelated profile projections.
-- Do not update the sale or bid, grant access, or merge vehicle identities.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  after_arm constant text := '    bat_bound AS MATERIALIZED (';
  expected constant text := '15796654e4fa2442801fc64ec5773b531427feebb8c6ed0c9736e8c257482b27';
  installed constant text := '5c1bdde355f6cd4027a180d6aef48c1a8ca6e5044a495cce1c067cdf7bc45f46';
  replacement constant text := $section$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND relist_head#>>'{price,unit}'='USD' AND relist_head#>>'{price,source,kind}'='listing'
       AND relist_head#>>'{price,source,method}' IN ('sold','bid')
       AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL),false) THEN RETURN relist_doc; END IF;

  -- bat_direct_terminal_v1. Bind the posted result to the same listing,
  -- its retained comment and both closed events. Do not close an auction
  -- from elapsed time or the legacy vehicle status.
  IF relist_head#>>'{price,source,url}' ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'
     AND relist_head#>>'{price,source,label}' IN ('BAT','Bring a Trailer')
     AND EXISTS (SELECT FROM public.vehicles p WHERE p.id=p_vehicle_id
       AND p.is_public AND p.deleted_at IS NULL AND p.merged_into_vehicle_id IS NULL
       AND p.origin_metadata->>'source'='bat_auctions_page'
       AND p.listing_url=relist_head#>>'{price,source,url}' AND p.auction_outcome IN ('sold','reserve_not_met')) THEN
    relist_change := (
    WITH direct_lot AS MATERIALIZED (
      -- A public machine-created listing with a single native post.
      -- Restrict the indexed reads to this profile's own appearance.
      SELECT v.id car,e.id appearance,a.id auction,o.id witness,
        e.source_url url,e.source_url||'/' slash_url,e.ended_at,o.observed_at posted,a.high_bid amount,a.outcome,
        v.origin_metadata->>'external_id' native_post,o.source_identifier,o.content_hash,
        o.structured_data#>'{public_live_frame,data,comment}' msg,
        o.structured_data->>'received_at' received,
        o.observed_at AT TIME ZONE 'America/Los_Angeles' local_post,
        array_remove(ARRAY[v.sale_price_currency,e.currency_code,e.high_bid_currency,a.currency_code],NULL) units
      FROM public.vehicles v
      JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_url=v.listing_url
      JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id AND a.source='bat'
        AND a.source_url=e.source_url AND a.auction_end_date=e.ended_at
      -- Use the vehicle/time index under caller visibility. The exact
      -- terminal id ties a comment to this event even when it posts
      -- a few seconds after the final bidding clock.
      CROSS JOIN LATERAL (
        SELECT o.id,o.observed_at,o.source_url,o.vehicle_match_signals,o.source_identifier,
               o.structured_data,o.source_id,o.extraction_method,o.superseded_by,o.is_superseded,
               o.kind,o.content_hash
        FROM public.vehicle_observations o
        WHERE o.vehicle_id=e.vehicle_id AND o.kind='sale_result'
          AND o.observed_at>=e.ended_at AND o.observed_at<e.ended_at+interval '1 minute'
          AND o.id::text=e.metadata#>>'{live_stream,terminal_observation_id}'
        OFFSET 0
      ) o
      WHERE v.id=p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
        AND v.listing_kind='vehicle' AND v.status IN ('active','discovered') AND v.is_for_sale IS NOT TRUE
        AND v.user_id IS NULL AND v.owner_id IS NULL AND v.uploaded_by IS NULL
        AND v.owner_shop_id IS NULL AND v.created_by_user_id IS NULL AND v.ownership_verified IS NOT TRUE
        AND v.listing_url=relist_head#>>'{price,source,url}'
        AND v.origin_metadata->>'source'='bat_auctions_page' AND v.origin_metadata->>'platform'='bringatrailer'
        AND v.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
        AND (v.bat_auction_url IS NULL OR rtrim(v.bat_auction_url,'/')=e.source_url)
        AND (v.platform_url IS NULL OR rtrim(v.platform_url,'/')=e.source_url)
        AND CASE WHEN pg_input_is_valid(v.auction_end_date,'timestamptz')
          THEN v.auction_end_date::timestamptz BETWEEN e.ended_at-interval '1 day' AND e.ended_at END
        AND v.high_bid=a.high_bid AND relist_head#>'{price,value}'=to_jsonb(a.high_bid)
        AND v.auction_outcome=a.outcome AND v.canonical_outcome=a.outcome
        AND e.source_platform='bat' AND e.event_type='auction' AND e.source_listing_id=substr(e.source_url,9)
        AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL
        AND e.source_suspect IS NULL AND e.identity_check IS DISTINCT FROM 'mismatch'
        AND e.metadata->>'withdrawn_at' IS NULL AND e.metadata->'episode_supersessions' IS NULL
        AND e.sale_outcome IS NULL AND e.price_basis_conflict IS NOT TRUE
        AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL AND a.price_basis_conflict IS NOT TRUE
        AND a.canonical_listing_url=e.source_url AND a.raw_data->>'withdrawn_at' IS NULL
        AND a.raw_data->'post_auction_sale' IS NULL AND a.total_bids=e.bid_count AND e.bid_count>0
        AND a.high_bid BETWEEN 1 AND 999999999999 AND a.high_bid=trunc(a.high_bid)
        AND e.current_price=a.high_bid AND (e.high_bid IS NULL OR e.high_bid=a.high_bid)
        AND o.observed_at<=statement_timestamp() AND date_trunc('second',e.ended_at)=e.ended_at
        AND (e.ended_at AT TIME ZONE 'America/Los_Angeles')::date=(o.observed_at AT TIME ZONE 'America/Los_Angeles')::date
        AND ((a.outcome='reserve_not_met' AND e.event_status='ended' AND e.sold_at IS NULL
              AND e.final_price IS NULL AND a.winning_bid IS NULL AND a.hammer_price IS NULL
              AND v.sale_status IN ('auction_live','ended') AND (v.reserve_status IS NULL OR v.reserve_status='reserve_not_met')
              AND v.sale_price IS NULL AND v.sale_date IS NULL AND v.winning_bid IS NULL
              AND v.sold_price IS NULL AND v.bat_sold_price IS NULL AND v.bat_sale_date IS NULL
              AND relist_head#>>'{price,source,method}'='bid'
              AND ((relist_head->>'priceLabel'='Current bid' AND relist_head#>>'{price,observed_at}' IS NULL)
                OR (relist_head->>'priceLabel'='High bid' AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at)))))
          OR (a.outcome='sold' AND e.event_status='sold' AND e.sold_at=e.ended_at
              AND e.final_price=a.high_bid AND a.winning_bid=a.high_bid
              AND (a.hammer_price IS NULL OR a.hammer_price=a.high_bid)
              AND v.sale_status='sold' AND (v.reserve_status IS NULL OR v.reserve_status IN ('reserve_met','no_reserve'))
              AND v.sale_price=a.high_bid AND v.sale_date=(e.ended_at AT TIME ZONE 'UTC')::date
              AND (v.winning_bid IS NULL OR v.winning_bid=a.high_bid)
              AND (v.sold_price IS NULL OR v.sold_price=a.high_bid)
              AND (v.bat_sold_price IS NULL OR v.bat_sold_price=a.high_bid)
              AND (v.bat_sale_date IS NULL OR v.bat_sale_date=v.sale_date)
              AND relist_head#>>'{price,source,method}'='sold'
              AND relist_head->>'priceLabel'='Last recorded sale'
              AND relist_head#>'{price,observed_at}'=to_jsonb(date_trunc('day',e.ended_at))))
        AND o.source_url=e.source_url AND o.vehicle_match_signals->>'binding'='bat_auctions_page'
        AND o.vehicle_match_signals->>'source_url_match'='true'
        AND o.vehicle_match_signals->>'binding_resolved_by' IS NULL
        AND o.vehicle_match_signals->>'monitor_vehicle_id' IS NULL
        AND o.vehicle_match_signals->>'native_post_id'=v.origin_metadata->>'external_id'
        AND o.structured_data->>'native_post_id'=v.origin_metadata->>'external_id'
        AND o.structured_data#>>'{public_live_frame,data,post_id}'=v.origin_metadata->>'external_id'
        AND o.structured_data#>>'{public_live_frame,event}'='comment-added'
        AND o.structured_data->>'received_at'=e.metadata#>>'{live_stream,terminal_received_at}'
        AND o.structured_data->>'clock_basis'='native_comment_timestamp'
        AND o.structured_data->>'projection_error' IS NULL AND o.structured_data->>'withdrawn_at' IS NULL
        AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
        AND o.content_hash ~ '^[0-9a-f]{64}$' AND o.extraction_method='bat_public_live_v1'
        AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
        AND public.observation_is_public(o.kind,o.structured_data)
    ), verified_lot AS MATERIALIZED (
      -- A native amount, symbol and explicit denomination must all
      -- agree. The former scalar's display default supplies none of them.
      SELECT d.*,c.code,to_char(d.local_post,'YYYY-MM-DD') as on_day
      FROM direct_lot d CROSS JOIN (VALUES ('USD','[$]'),('EUR','€'),('GBP','£')) c(code,symbol)
      WHERE (SELECT count(*) FROM direct_lot)=1 AND c.code=ALL(d.units)
        AND d.msg->>'post'=d.native_post AND d.msg->>'id' ~ '^[1-9][0-9]+$'
        AND d.source_identifier='public-live:'||d.native_post||':comment-added:comment:'||(d.msg->>'id')||':'||d.content_hash
        AND d.msg->>'type'='bat-bid-reserve' AND d.msg->>'approved'='1' AND d.msg->>'wasEdited'='false'
        AND extract(epoch FROM d.posted)=trunc(extract(epoch FROM d.posted))
        AND d.msg->>'timestamp'=extract(epoch FROM d.posted)::bigint::text
        AND d.received ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?Z$'
        AND CASE WHEN pg_input_is_valid(d.received,'timestamptz')
          THEN d.received::timestamptz BETWEEN d.posted-interval '1 minute' AND statement_timestamp() END
        AND d.msg->>'content' ~ ('^'||CASE d.outcome WHEN 'sold' THEN 'Sold on ' ELSE 'Reserve not met on ' END
             ||to_char(d.local_post,'MM/DD/YY')||CASE d.outcome WHEN 'sold' THEN ' for ' ELSE ' at ' END
             ||c.code||' '||c.symbol||to_char(d.amount,'FM999,999,999,990')
             ||CASE d.outcome WHEN 'sold' THEN '[.]00 to [^[:cntrl:]]+$' ELSE '$' END)
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.vehicle_id=d.car AND s.id<>d.appearance
          AND (s.ended_at>=d.ended_at OR s.event_status IN ('active','live') OR s.event_type='auction' AND s.ended_at IS NULL))
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.vehicle_id=d.car AND s.id<>d.auction
          AND (s.auction_end_date IS NULL OR s.auction_end_date>=d.ended_at))
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.id<>d.appearance AND s.source_url=d.url)
        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.id<>d.appearance AND s.source_url=d.slash_url)
        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>d.auction
             AND lower(substring(s.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))
                =lower(substring(d.url FROM 'bringatrailer\.com/listing/([^/?#]+)')))
    )
    SELECT jsonb_build_object(
      'price',jsonb_build_object('value',b.amount,'unit',b.code,'observed_at',b.posted,
        'trust',CASE b.outcome WHEN 'sold' THEN 0.9 ELSE 0.7 END,
        'source',jsonb_build_object('kind','listing','label','Bring a Trailer','url',b.url,
          'method',CASE b.outcome WHEN 'sold' THEN 'sold' ELSE 'bid' END)),
      'priceLabel',CASE b.outcome WHEN 'sold' THEN 'Last recorded sale' ELSE 'High bid' END,
      'header_form',jsonb_build_object('version','auction_header_v1','form','auction_result_context',
        'appearance_id',b.appearance,'price_scope','appearance_only',
        'evidence',jsonb_build_object('binding','bat_direct_terminal_v1','source_url',b.url,
          'vehicle_id',b.car,'source_listing_id',b.native_post,'auction_event_id',b.auction,
          'observation_id',b.witness,'ended_at',b.ended_at,'source_checked_at',b.received),
        'items',jsonb_build_array(jsonb_build_object('key','auction_state','origin','bat_public_live_v1',
          'status','source_reported','action',jsonb_build_object('kind','source_listing','url',b.url),
          'value',jsonb_build_object('reported',b.outcome,'amount',b.amount,'currency',b.code,
            'result_kind',CASE b.outcome WHEN 'sold' THEN 'reported_sale' ELSE 'reported_unsuccessful' END,
            'on',b.on_day,'at',b.posted)))))
    FROM verified_lot b
    );
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;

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
             -- bat_unique already excludes a tracker with its own events.
             AND NOT EXISTS (SELECT FROM public.vehicle_events e WHERE e.vehicle_id=p.id)
             AND NOT EXISTS (SELECT FROM public.auction_events a WHERE a.vehicle_id=p.id)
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
      -- has no VIN or events. Its exact URL has its own index.
      SELECT r.id request_id,x.id event_id
      FROM bat_lookup r JOIN public.vehicle_events x ON x.vehicle_id=r.id
      WHERE r.vin IS NOT NULL AND x.source_platform='bat' AND x.event_type='auction'
        AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
      UNION ALL
      -- The candidate is a bare listing URL. Equal text already implies
      -- the same slug. Bind the indexed URL before checking its status.
      SELECT r.id,x.id FROM bat_lookup r
      CROSS JOIN LATERAL (
        SELECT x.id FROM public.vehicle_events x
        WHERE x.source_url=r.listing_url AND x.source_platform='bat' AND x.event_type='auction'
          AND x.event_status IN ('ended','sold') AND x.ended_at<=statement_timestamp()
        OFFSET 0
      ) x
      WHERE r.vin IS NULL AND r.listing_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'
    ),
$section$;
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  arm_end int;
  signature text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  arm_end := strpos(before_body,after_arm);
  IF pos=0 OR arm_end<=pos OR strpos(before_body,'-- bat_relisted_close_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before editing direct auction results';
  END IF;
  -- Match the complete branch, including all the unchanged relisting checks.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=left(before_body,pos-1)||replacement||substr(before_body,arm_end);
  IF encode(sha256(convert_to(substr(next_body,pos),'UTF8')),'hex')<>installed THEN
    RAISE EXCEPTION 'Unexpected BaT header replacement';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
