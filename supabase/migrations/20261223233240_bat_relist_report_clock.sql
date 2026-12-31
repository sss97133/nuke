-- Distinguish a relisted auction’s recorded end from its published result.
-- A later comment needs the exact terminal observation, first receipt and earlier end.
-- Both events must agree on any retired record, with its merge, holder, auction and
-- nonterminal bid all accounted for. The invoker and grants stay unchanged.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  prior_input constant text := $part$  relist_change := (
    WITH earlier_claim AS (SELECT relist_head->'price' AS claim),$part$;
  next_input constant text := $part$  -- Do not attempt to convert a malformed price supplied by an earlier reader.
  IF jsonb_typeof(relist_head#>'{price,value}') IS DISTINCT FROM 'number'
     OR (relist_head#>>'{price,source,method}'='sold'
         AND pg_input_is_valid(relist_head#>>'{price,observed_at}','timestamptz') IS NOT TRUE)
  THEN RETURN relist_doc; END IF;
  relist_change := (
    WITH earlier_claim AS (SELECT relist_head->'price' AS claim),$part$;
  prior_link constant text := $part$        a.id auction,a.outcome,a.high_bid amount,t.id tracker,o.id witness,$part$;
  next_link constant text := $part$        a.id auction,a.outcome,a.high_bid amount,t.id tracker,o.id witness,
        o.observed_at posted,e.bid_count,e.merged_from_vehicle_id absorbed,old.high_bid retired_bid,
        (e.metadata#>>'{live_stream,terminal_observation_id}'=o.id::text
          AND e.metadata#>>'{live_stream,terminal_received_at}'=o.structured_data->>'received_at'
          AND o.structured_data->>'previous_scheduled_end' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([.][0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$'
          AND CASE WHEN pg_input_is_valid(o.structured_data->>'previous_scheduled_end','timestamptz')
                   THEN (o.structured_data->>'previous_scheduled_end')::timestamptz=e.ended_at END) terminal_link,$part$;
  prior_join constant text := $part$      JOIN public.vehicle_observations o ON o.vehicle_id=e.vehicle_id AND o.observed_at=e.ended_at
        AND o.kind='sale_result' AND o.source_url=e.source_url$part$;
  next_join constant text := $part$      -- The comment's timestamp can follow the last bidding deadline.
      -- Use an indexed range for discovery and require the specific receipt below.
      CROSS JOIN LATERAL (
        SELECT o.id,o.observed_at,o.vehicle_match_signals,o.source_identifier,
               o.structured_data,o.source_id,o.extraction_method,o.superseded_by,o.is_superseded,
               o.kind,o.content_hash
        FROM public.vehicle_observations o
        WHERE o.vehicle_id=e.vehicle_id AND o.kind='sale_result' AND o.source_url=e.source_url
          AND o.observed_at>=e.ended_at AND o.observed_at<e.ended_at+interval '1 minute'
          AND o.observed_at<=statement_timestamp()
          AND (o.observed_at AT TIME ZONE 'America/Los_Angeles')::date=
              (e.ended_at AT TIME ZONE 'America/Los_Angeles')::date
        OFFSET 0
      ) o$part$;
  prior_sale constant text := $part$        AND ((a.outcome='sold' AND e.event_status='sold' AND e.sold_at=e.ended_at$part$;
  next_sale constant text := $part$        AND ((a.outcome='sold' AND e.event_status='sold'
              AND ((e.sold_at=e.ended_at AND e.metadata->>'sale_time_basis' IS NULL)
                OR (e.sold_at=o.observed_at AND e.metadata->>'sale_time_basis'='native_system_comment_timestamp'))$part$;
  prior_qualify constant text := $part$      WHERE (SELECT count(*) FROM bat_bound)=1$part$;
  next_qualify constant text := $part$      WHERE (SELECT count(*) FROM bat_bound)=1
        AND ((b.posted=b.ended_at AND b.absorbed IS NULL) OR (b.terminal_link AND length(b.msg->>'id')<=19))$part$;
  prior_merged_holder constant text := $part$      WHERE q.request_id IN (v.id,t.id) AND v.id<>t.id$part$;
  next_merged_holder constant text := $part$      LEFT JOIN public.vehicles old ON old.id=e.merged_from_vehicle_id
      WHERE q.request_id IN (v.id,t.id) AND v.id<>t.id$part$;
  prior_merged_event constant text := $part$        AND e.merged_from_vehicle_id IS NULL AND e.sale_truth_role IS NULL AND e.source_suspect IS NULL$part$;
  next_merged_event constant text := $part$        AND e.merged_from_vehicle_id IS NOT DISTINCT FROM a.merged_from_vehicle_id
        AND e.sale_truth_role IS NULL AND e.source_suspect IS NULL$part$;
  prior_merged_lot constant text := $part$        AND a.duplicate_of IS NULL AND a.merged_from_vehicle_id IS NULL
        AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE$part$;
  next_merged_lot constant text := $part$        AND a.duplicate_of IS NULL
        -- Both event records must name the same retired locator. It must
        -- point straight back to this car and the same public auction post.
        AND (a.merged_from_vehicle_id IS NULL OR (
          old.status='merged' AND old.deleted_at<e.ended_at AND old.merged_into_vehicle_id=v.id
          AND old.id NOT IN (v.id,t.id) AND old.is_public AND old.vin IS NULL AND old.listing_kind='vehicle'
          AND old.year=v.year AND lower(old.make)=lower(v.make) AND old.listing_url=e.source_url
          AND old.origin_metadata->>'source'='bat_auctions_page' AND old.origin_metadata->>'platform'='bringatrailer'
          AND old.origin_metadata->>'external_id'=t.origin_metadata->>'external_id'
          AND old.high_bid>0 AND old.high_bid<=a.high_bid AND a.outcome='sold'
          AND old.is_for_sale IS NOT TRUE AND old.sale_price IS NULL AND old.sold_price IS NULL
          AND old.sale_date IS NULL AND old.winning_bid IS NULL AND old.auction_outcome IS NULL
          AND old.user_id IS NULL AND old.owner_id IS NULL AND old.uploaded_by IS NULL
          AND old.owner_shop_id IS NULL AND old.created_by_user_id IS NULL AND old.ownership_verified IS NOT TRUE))
        AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE$part$;
  prior_prior_match constant text := $part$            AND rtrim(pc.claim#>>'{source,url}','/')<>b.url AND EXISTS (
              SELECT FROM public.vehicle_events prior WHERE prior.vehicle_id=b.car AND prior.event_status='sold'
                AND prior.source_url=pc.claim#>>'{source,url}' AND prior.final_price=(pc.claim->>'value')::numeric
                AND prior.ended_at<b.ended_at AND (prior.ended_at AT TIME ZONE 'UTC')::date=
                 ((pc.claim->>'observed_at')::timestamptz AT TIME ZONE 'UTC')::date
                AND prior.duplicate_of_event_id IS NULL AND prior.merged_from_vehicle_id IS NULL
                AND prior.identity_check IS DISTINCT FROM 'mismatch' AND prior.source_suspect IS NULL
                AND prior.sale_truth_role IS DISTINCT FROM 'duplicate' AND prior.metadata->>'withdrawn_at' IS NULL
                AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'
                AND coalesce(b.sale_unit,'USD')='USD'
                AND (b.native_unit='USD' OR prior.currency_code='USD')
                AND prior.metadata->'episode_supersessions' IS NULL)))$part$;
  next_prior_match constant text := $part$            AND rtrim(pc.claim#>>'{source,url}','/')<>b.url AND earlier.n=1))$part$;
  prior_prior_link constant text := $part$      FROM bat_verified b CROSS JOIN earlier_claim pc
      WHERE ((b.request_id=b.tracker$part$;
  next_prior_link constant text := $part$      FROM bat_verified b CROSS JOIN earlier_claim pc
      LEFT JOIN LATERAL (
        -- Keep a reported hammer amount qualified even though the current
        -- appearance has a new and independently witnessed result.
        SELECT count(*) n, bool_or(prior.sale_truth_role='hammer_unverified') held
        FROM public.vehicle_events prior
        WHERE b.request_id=b.car AND b.outcome='reserve_not_met' AND pc.claim#>>'{source,method}'='sold'
          AND prior.vehicle_id=b.car AND prior.event_status='sold'
          AND prior.source_url=pc.claim#>>'{source,url}' AND prior.final_price=(pc.claim->>'value')::numeric
          AND prior.ended_at<b.ended_at AND (prior.ended_at AT TIME ZONE 'UTC')::date=
            ((pc.claim->>'observed_at')::timestamptz AT TIME ZONE 'UTC')::date
          AND prior.duplicate_of_event_id IS NULL AND prior.merged_from_vehicle_id IS NULL
          AND prior.identity_check IS DISTINCT FROM 'mismatch' AND prior.source_suspect IS NULL
          AND (prior.sale_truth_role IS NULL OR prior.sale_truth_role IN ('hammer','hammer_unverified')) AND prior.metadata->>'withdrawn_at' IS NULL
          AND prior.price_basis_conflict IS NOT TRUE AND coalesce(prior.currency_code,'USD')='USD'
          AND coalesce(b.sale_unit,'USD')='USD'
          AND (b.native_unit='USD' OR prior.currency_code='USD')
          AND prior.metadata->'episode_supersessions' IS NULL
      ) earlier ON true
      WHERE ((b.request_id=b.tracker$part$;
  prior_prior_role constant text := $part$            THEN jsonb_build_object('prior_sale',pc.claim) ELSE '{}'::jsonb END AS doc$part$;
  next_prior_role constant text := $part$            THEN jsonb_build_object('prior_sale',pc.claim ||
              CASE WHEN earlier.held THEN jsonb_build_object('sale_truth_role','hammer_unverified')
                   ELSE '{}'::jsonb END) ELSE '{}'::jsonb END AS doc$part$;
  prior_closed_copy constant text := $part$        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.vehicle_id=b.car AND s.id<>b.appearance
             AND (s.ended_at>=b.ended_at OR (s.event_type='auction' AND
                  (s.ended_at IS NULL OR s.event_status IN ('active','live')))))$part$;
  next_closed_copy constant text := $part$        AND NOT EXISTS (SELECT FROM public.vehicle_events s WHERE s.vehicle_id=b.car AND s.id<>b.appearance
             AND (s.ended_at>=b.ended_at OR (s.event_type='auction' AND
                  (s.ended_at IS NULL OR s.event_status IN ('active','live'))))
             -- An undated C&B duplicate may retain a minute in sold_at even
             -- after its outcome was corrected to unsold. Only its explicit
             -- original can establish that this was an earlier reserve miss.
             AND NOT EXISTS (
               SELECT FROM public.vehicle_events original
               WHERE original.id=s.duplicate_of_event_id AND original.vehicle_id=b.car
                 AND s.event_status='unsold' AND s.ended_at IS NULL AND s.price_kind='high_bid_unsold'
                 AND s.source_platform='cars_and_bids' AND original.source_platform=s.source_platform
                 AND original.source_url=s.source_url AND s.source_url ~ '^https://carsandbids[.]com/auctions/[A-Za-z0-9]{8}/[a-zA-Z0-9-]+$'
                 AND original.source_listing_id=split_part(s.source_url,'/',5)
                 AND original.event_type='auction' AND original.event_status='reserve_not_met'
                 AND original.sale_outcome='bid_to' AND original.sold_at IS NULL AND original.final_price IS NULL
                 AND original.ended_at<b.ended_at AND date_trunc('minute',original.ended_at)=s.sold_at
                 AND s.final_price>0 AND s.final_price=original.high_bid AND original.current_price=original.high_bid
                 AND s.high_bid IS NULL AND s.current_price IS NULL
                 AND s.currency_code='USD' AND original.currency_code='USD'
                 AND s.sale_truth_role IS NULL AND original.sale_truth_role IS NULL
                 AND original.duplicate_of_event_id IS NULL AND original.merged_from_vehicle_id IS NULL
                 AND s.merged_from_vehicle_id IS NULL AND s.identity_check IS NULL AND original.identity_check IS NULL
                 AND s.source_suspect IS NULL AND original.source_suspect IS NULL
                 AND s.price_basis_conflict IS NOT TRUE AND original.price_basis_conflict IS NOT TRUE
                 AND s.metadata->>'withdrawn_at' IS NULL AND original.metadata->>'withdrawn_at' IS NULL
                 AND original.metadata->'episode_supersessions' IS NULL
                 AND s.metadata->'episode_supersessions' @> '[{"corrections":{"event_status":{"replacement":"unsold"}}}]'::jsonb))$part$;
  prior_alias constant text := $part$        AND NOT EXISTS (SELECT FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.url)$part$;
  next_alias constant text := $part$        -- The other slug checks still apply. Only one unfinished earlier bid
        -- on this exact retired holder can coexist with the reported sale.
        AND (SELECT count(*)=0 OR (count(*)=1 AND count(*) FILTER (WHERE
               s.vehicle_id=b.absorbed AND s.source='bat' AND s.source_url=b.url
               AND s.canonical_listing_url=b.url AND s.outcome='live' AND s.winning_bid IS NULL
               AND s.high_bid=b.retired_bid AND s.total_bids BETWEEN 1 AND b.bid_count
               AND coalesce(s.currency_code,'USD')='USD'
               AND s.updated_at<b.ended_at AND s.auction_end_date BETWEEN b.ended_at-interval '1 day' AND b.ended_at
               AND s.duplicate_of IS NULL AND s.merged_from_vehicle_id IS NULL AND s.price_basis_conflict IS NOT TRUE
               AND s.raw_data->>'withdrawn_at' IS NULL AND s.raw_data->'post_auction_sale' IS NULL)=1)
             FROM public.auction_events s WHERE s.id<>b.auction AND s.source_url=b.url)$part$;
  prior_published constant text := $part$        AND b.msg->>'timestamp'=extract(epoch FROM b.ended_at)::bigint::text$part$;
  next_published constant text := $part$        AND extract(epoch FROM b.posted)=trunc(extract(epoch FROM b.posted))
        AND b.msg->>'timestamp'=extract(epoch FROM b.posted)::bigint::text$part$;
  prior_seen constant text := $part$THEN b.received::timestamptz BETWEEN b.ended_at-interval '1 minute' AND statement_timestamp() END$part$;
  next_seen constant text := $part$THEN b.received::timestamptz BETWEEN b.posted-interval '1 minute' AND statement_timestamp() END$part$;
  prior_claim constant text := $part$'observed_at',b.ended_at,'trust',CASE b.outcome$part$;
  next_claim constant text := $part$'observed_at',b.posted,'trust',CASE b.outcome$part$;
  prior_clock constant text := $part$            ||CASE WHEN b.native_unit='USD' THEN '{}'::jsonb$part$;
  next_clock constant text := $part$            ||CASE WHEN b.terminal_link AND length(b.msg->>'id')<=19 THEN jsonb_build_object(
                   'binding','bat_relisted_comment_v1','comment_id',b.msg->>'id','ended_at',b.ended_at)
              WHEN b.native_unit='USD' THEN '{}'::jsonb$part$;
  prior_item constant text := $part$'on',b.on_day,'at',b.ended_at,'amount',b.amount,'currency',b.native_unit$part$;
  next_item constant text := $part$'on',b.on_day,'at',b.posted,'amount',b.amount,'currency',b.native_unit$part$;
  expected constant text := '765aa6d80dfab39471b1beeb6f2daaf84f651a90584b62db7cf5d8a63315a8ed';
  installed constant text := '0f24e6188761a06e16a9a8c770751ad67cfc004e156267f7fa3350e1ef66791e';
  previous_acl aclitem[];
  previous_config text[];
  before_body text;
  next_body text;
  pos int;
  signature text;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prorettype='jsonb'::regtype
    AND prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql');
  pos := strpos(before_body,first_line);
  IF pos=0 OR strpos(before_body,'-- bat_after_reserve_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before changing the relist result';
  END IF;
  -- Match the complete BaT branch before editing the relist result.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=substr(before_body,pos);
  next_body:=replace(next_body,prior_input,next_input);
  next_body:=replace(next_body,prior_link,next_link);
  next_body:=replace(next_body,prior_join,next_join);
  next_body:=replace(next_body,prior_sale,next_sale);
  next_body:=replace(next_body,prior_qualify,next_qualify);
  next_body:=replace(next_body,prior_merged_holder,next_merged_holder);
  next_body:=replace(next_body,prior_merged_event,next_merged_event);
  next_body:=replace(next_body,prior_merged_lot,next_merged_lot);
  next_body:=replace(next_body,prior_prior_match,next_prior_match);
  next_body:=replace(next_body,prior_prior_link,next_prior_link);
  next_body:=replace(next_body,prior_prior_role,next_prior_role);
  next_body:=replace(next_body,prior_closed_copy,next_closed_copy);
  next_body:=replace(next_body,prior_alias,next_alias);
  next_body:=replace(next_body,prior_published,next_published);
  next_body:=replace(next_body,prior_seen,next_seen);
  next_body:=replace(next_body,prior_claim,next_claim);
  next_body:=replace(next_body,prior_clock,next_clock);
  next_body:=replace(next_body,prior_item,next_item);
  next_body:=left(before_body,pos-1)||next_body;
  IF encode(sha256(convert_to(substr(next_body,pos),'UTF8')),'hex')<>installed THEN
    RAISE EXCEPTION 'Unexpected change to the BaT header';
  END IF;
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected change to the profile reader'; END IF;
END
$patch$;
COMMIT;
