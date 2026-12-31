-- Preserve the high bid and the later reported sale on one public listing.
-- The sale stays one sale. No changes to observations, prices, roles, or permissions.
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  first_line constant text := $anchor$  IF NOT coalesce((relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'$anchor$;
  after_arm constant text := $anchor$  END IF;

  -- Locate a public tracker or the matching dated auction before preparing$anchor$;
  addition constant text := $section$
    -- bat_after_reserve_v1. Only consider existing BaT sales on this
    -- public lot if the native direct-close branch found no match.
    IF relist_head->>'priceLabel'='Last recorded sale'
       AND relist_head#>>'{price,source,method}'='sold'
       AND EXISTS (SELECT FROM public.vehicles v WHERE v.id=p_vehicle_id
                   AND v.reserve_status='reserve_not_met' AND v.auction_outcome='sold') THEN
      relist_change := (
      WITH sale_lot AS MATERIALIZED (
        -- A later accepted price can occupy the old high-bid fields. Use those
        -- only to check the existing sale, never to reconstruct the bid.
        SELECT v.id car,e.id appearance,a.id auction,e.source_url url,e.source_url||'/' slash_url,
          v.origin_metadata->>'external_id' native_post,e.ended_at,e.sold_at,v.sale_date,
          e.metadata#>>'{live_stream,terminal_observation_id}' final_id,
          e.metadata#>>'{live_stream,terminal_received_at}' first_receipt,
          e.metadata->>'sale_time_basis' sale_clock,a.winning_bid amount,
          a.raw_data#>>'{source_read,basis}' sale_basis,a.raw_data#>>'{source_read,at}' sale_read
        FROM public.vehicles v
        JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_url=v.listing_url
        JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id AND a.source='bat'
          AND a.source_url=e.source_url AND a.auction_end_date=e.ended_at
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
            THEN v.auction_end_date::timestamptz=e.ended_at END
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
          AND v.reserve_status='reserve_not_met' AND v.sale_status='sold' AND a.outcome='sold'
          AND e.event_status='sold' AND e.metadata->>'reserve_status'='reserve_not_met'
          AND e.metadata->>'source'='extract-bat-core'
          AND e.ended_at=date_trunc('second',e.ended_at) AND e.ended_at<=statement_timestamp()
          AND v.sale_date=(e.ended_at AT TIME ZONE 'America/Los_Angeles')::date
          AND relist_head#>'{price,observed_at}'=to_jsonb(v.sale_date::timestamp AT TIME ZONE 'UTC')
          AND 'USD'=ALL(array_remove(ARRAY[v.sale_price_currency,e.currency_code,e.high_bid_currency,a.currency_code],NULL))
          AND a.winning_bid BETWEEN 1 AND 999999999999 AND a.winning_bid=trunc(a.winning_bid)
          AND v.sale_price=a.winning_bid AND e.final_price=a.winning_bid AND a.high_bid=a.winning_bid
          AND e.current_price=a.winning_bid AND e.high_bid IS NULL
          AND (a.hammer_price IS NULL OR a.hammer_price=a.winning_bid)
          AND (v.winning_bid IS NULL OR v.winning_bid=a.winning_bid)
          AND (v.sold_price IS NULL OR v.sold_price=a.winning_bid)
          AND (v.bat_sold_price IS NULL OR v.bat_sold_price=a.winning_bid)
          AND (v.bat_sale_date IS NULL OR v.bat_sale_date=v.sale_date)
      ), receipts AS MATERIALIZED (
        -- Count first. An extra active result on this listing, even malformed,
        -- makes it unsafe to pick two reports and a page reading.
        SELECT e.*,o.id witness,o.observed_at posted,o.source_identifier,o.content_hash,o.extraction_method,
          o.vehicle_match_signals,o.structured_data
        FROM sale_lot e
        CROSS JOIN LATERAL (
          SELECT x.id,x.observed_at,x.vehicle_match_signals,x.source_identifier,
                 x.structured_data,x.source_id,x.extraction_method,x.superseded_by,
                 x.kind,x.content_hash,count(*) OVER () AS n
          FROM public.vehicle_observations x
          WHERE x.vehicle_id=e.car AND x.kind='sale_result' AND x.source_url=e.url
            AND x.observed_at>=e.ended_at AND x.observed_at<e.ended_at+interval '1 day'
            AND x.is_superseded IS FALSE
          OFFSET 0
        ) o
        WHERE (SELECT count(*) FROM sale_lot)=1 AND o.n=3
          AND o.observed_at<=statement_timestamp()
          AND o.structured_data->>'projection_error' IS NULL AND o.structured_data->>'withdrawn_at' IS NULL
          AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
          AND o.content_hash ~ '^[0-9a-f]{64}$' AND o.superseded_by IS NULL
          AND public.observation_is_public(o.kind,o.structured_data)
      ), page_read AS MATERIALIZED (
        -- One later reading of the same listing must give BOTH numbers.
        -- This corroborates the extraction, not a second seller or sale.
        SELECT r.witness page_id,r.posted page_read_at,r.structured_data->'high_bid' bid
        FROM receipts r
        WHERE r.extraction_method='html_match'
          AND r.structured_data->'sale_price'=to_jsonb(r.amount)
          AND jsonb_typeof(r.structured_data->'high_bid')='number'
          AND r.structured_data->>'high_bid' ~ '^[1-9][0-9]{0,11}$'
          AND 'USD'=ALL(array_remove(ARRAY[r.structured_data->>'currency',r.structured_data->>'sale_price_currency',
                                           r.structured_data->>'high_bid_currency'],NULL))
      ), reports AS MATERIALIZED (
        SELECT d.*,d.structured_data->>'received_at' received,d.structured_data->>'transport' transport,
          d.structured_data#>'{public_live_frame,data,comment}' msg
        FROM receipts d
        WHERE d.extraction_method='bat_public_live_v1'
          AND (d.posted AT TIME ZONE 'America/Los_Angeles')::date=d.sale_date
          AND d.vehicle_match_signals->>'binding'='bat_auctions_page'
          AND d.vehicle_match_signals->>'source_url_match'='true'
          AND d.vehicle_match_signals->>'binding_resolved_by' IS NULL
          AND d.vehicle_match_signals->>'monitor_vehicle_id' IS NULL
          AND d.vehicle_match_signals->>'native_post_id'=d.native_post
          AND d.structured_data->>'native_post_id'=d.native_post
          AND d.structured_data#>>'{public_live_frame,data,post_id}'=d.native_post
          AND d.structured_data#>>'{public_live_frame,event}'='comment-added'
          AND d.structured_data->>'clock_basis'='native_comment_timestamp'
      ), checked AS MATERIALIZED (
        SELECT d.*,d.msg->>'id' comment_id,
          CASE WHEN pg_input_is_valid(d.received,'timestamptz') THEN d.received::timestamptz END seen
        FROM reports d
        WHERE d.msg->>'post'=d.native_post AND d.msg->>'id' ~ '^[1-9][0-9]{1,18}$'
          AND d.source_identifier='public-live:'||d.native_post||':comment-added:comment:'||(d.msg->>'id')||':'||d.content_hash
          AND d.msg->>'approved'='1' AND d.msg->>'wasEdited'='false'
          AND extract(epoch FROM d.posted)=trunc(extract(epoch FROM d.posted))
          AND d.msg->>'timestamp'=extract(epoch FROM d.posted)::bigint::text
          AND d.received ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?Z$'
      ), close_report AS MATERIALIZED (
        SELECT c.*,p.page_id,p.page_read_at,(p.bid::text)::numeric bid
        FROM checked c CROSS JOIN page_read p
        WHERE c.msg->>'type'='bat-bid-reserve' AND c.transport='public_pusher'
          AND c.posted<c.ended_at+interval '1 minute' AND c.received=c.first_receipt
          AND c.seen BETWEEN c.posted-interval '1 minute' AND statement_timestamp()
          AND c.msg->>'content'='Reserve not met on '||to_char(c.sale_date,'MM/DD/YY')||
            ' at USD $'||to_char((p.bid::text)::numeric,'FM999,999,999,990')
      ), accepted AS MATERIALIZED (
        -- A reserve miss and a subsequent native acceptance on this same
        -- post. Each has its own publication time and retrieval time.
        SELECT d.*,c.bid,c.page_id,c.page_read_at,c.witness close_id,c.comment_id close_comment,c.posted close_posted,c.received close_seen
        FROM checked d JOIN close_report c ON c.car=d.car AND c.witness<>d.witness
        WHERE d.msg->>'type'='bat-rnm-accepted' AND d.transport='direct_html'
          AND d.witness::text=d.final_id AND d.comment_id<>c.comment_id
          AND d.posted>c.posted AND d.seen>c.seen AND c.bid<d.amount
          AND c.seen<d.posted
          AND c.page_read_at BETWEEN d.seen AND d.seen+interval '2 minutes'
          AND d.seen BETWEEN d.posted-interval '1 minute' AND statement_timestamp()
          AND d.msg->>'content' ~ ('^Sold on '||to_char(d.sale_date,'MM/DD/YYYY')||
            ' for [$]'||to_char(d.amount,'FM999,999,999,990')||' to [^[:cntrl:]]+$')
          AND ((d.sold_at=d.posted AND d.sale_clock='native_system_comment_timestamp'
                AND d.sale_basis='direct_fetch' AND d.sale_read=d.received)
            OR (d.sold_at=(d.sale_date::timestamp AT TIME ZONE 'UTC') AND d.sale_clock IS NULL
                AND d.sale_basis='cached_snapshot' AND d.sale_read ~ '^[0-9-]+T[0-9:.]+Z$'
                AND CASE WHEN pg_input_is_valid(d.sale_read,'timestamptz')
                  THEN d.sale_read::timestamptz BETWEEN d.seen AND least(statement_timestamp(),d.seen+interval '2 minutes') END))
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
        'price',jsonb_set(relist_head->'price','{source,label}','"Bring a Trailer"'::jsonb,false)
          ||jsonb_build_object('observed_at',b.posted),
        'header_form',jsonb_build_object('version','auction_header_v1','form','auction_result_context',
          'appearance_id',b.appearance,'price_scope','appearance_only',
          'evidence',jsonb_build_object('binding','bat_after_reserve_v1','source_url',b.url,
            'vehicle_id',b.car,'source_listing_id',b.native_post,'auction_event_id',b.auction,
            'observation_id',b.witness,'ended_at',b.ended_at,'source_checked_at',b.received,'comment_id',b.comment_id,
            'page_observation_id',b.page_id,'page_observed_at',b.page_read_at),
          'reserve_result',jsonb_build_object('amount',b.bid,'currency','USD','reported','reserve_not_met',
            'observation_id',b.close_id,'comment_id',b.close_comment,'at',b.close_posted,'source_checked_at',b.close_seen),
          'items',jsonb_build_array(jsonb_build_object('key','auction_state','origin','bat_public_live_v1',
            'status','source_reported','action',jsonb_build_object('kind','source_listing','url',b.url),
            'value',jsonb_build_object('reported','sold','amount',b.amount,'currency','USD','result_kind','reported_sale',
              'on',to_char(b.sale_date,'YYYY-MM-DD'),'at',b.posted)))))
      FROM accepted b
      );
      IF relist_change IS NOT NULL THEN
        RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
      END IF;
    END IF;
$section$;
  expected constant text := '5c1bdde355f6cd4027a180d6aef48c1a8ca6e5044a495cce1c067cdf7bc45f46';
  installed constant text := '2e5f26a6fb67572e7e0a61b149f892a1d115466c89aff6605e449aae49451300';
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
  IF pos=0 OR arm_end<=pos OR strpos(before_body,'-- bat_direct_terminal_v1.')=0
     OR length(definition)-length(replace(definition,before_body,''))<>length(before_body) THEN
    RAISE EXCEPTION 'Recheck the installed vehicle header before editing later acceptances';
  END IF;
  -- Match the complete branch, including all the unchanged relisting checks.
  -- Earlier, independent projections can advance without being replaced.
  signature:=encode(sha256(convert_to(substr(before_body,pos),'UTF8')),'hex');
  IF signature=installed THEN RETURN; END IF;
  IF signature<>expected THEN RAISE EXCEPTION 'The BaT profile branch changed, rebase the patch'; END IF;
  next_body:=left(before_body,arm_end-1)||addition||substr(before_body,arm_end);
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
