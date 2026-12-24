-- A confirmed removal ends the offer even when a vehicle scalar still says
-- available. An earlier price sighting remains history. No vehicle, event,
-- schedule, grant or observation is changed here.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='10s';

-- Compile the same receipt into the two existing invoker reads. No new
-- endpoint, grant or access to the private listing archive is required.
DO $change$
DECLARE
  receipt constant text := $cte$WITH ad AS MATERIALIZED (
        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
          e.metadata->>'snapshot_id' opening_page,
          e.event_status status,e.ended_at,e.metadata->>'observation_id' report,
          e.metadata->'removal' gone,src.observation_source_id publisher,
          -- The removal sweep also advances the source and board clocks for
          -- a 403. Only show a later sighting for a successful revisit.
          e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND (NOT (e.metadata?'last_check_status') OR e.metadata->'last_check_status'='200'::jsonb) revisit_ok,
          CASE WHEN e.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
                 AND pg_input_is_valid(e.metadata->>'source_observed_at','timestamptz')
               THEN (e.metadata->>'source_observed_at')::timestamptz END checked
        FROM public.vehicles v
        JOIN public.vehicle_events e ON e.vehicle_id=v.id AND e.source_platform='craigslist' AND e.event_type='listing'
        JOIN public.classified_ask_sources src ON src.source_platform=e.source_platform AND src.admitted
        WHERE v.id=__subject__ AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
          AND v.canonical_platform='craigslist' AND v.is_for_sale AND v.sale_status IN ('available','for_sale')
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.sale_price IS NULL AND v.sold_price IS NULL
          AND v.high_bid IS NULL AND v.winning_bid IS NULL AND v.auction_outcome IS NULL
          AND v.listing_url=replace(e.source_url,'https://www.','https://')
          AND v.asking_price=e.current_price AND e.current_price>0
          AND e.source_listing_id ~ '^[0-9]{6,24}$' AND e.source_url ~ '^https://www[.]craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
          AND e.metadata->>'source'='ingest' AND e.metadata->>'withdrawn_at' IS NULL
          AND e.metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND e.event_status IN ('active','ended') AND e.duplicate_of_event_id IS NULL
          AND e.merged_from_vehicle_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL AND e.high_bid IS NULL
          AND e.sale_outcome IS NULL AND e.price_kind IS NULL AND e.currency_code IS NULL AND coalesce(e.bid_count,0)=0
          AND e.identity_check IS NULL AND e.source_suspect IS NULL AND e.price_basis_conflict IS NOT TRUE
          AND e.price_verification IS NULL
          AND (e.event_status='active' OR (
            e.metadata->>'last_checked_at'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,observed_at}'=e.metadata->>'source_observed_at'
            AND e.metadata#>>'{removal,basis}'='revisit'
            AND e.metadata#>'{removal,http_status}' IN ('404'::jsonb,'410'::jsonb)
            AND e.metadata#>>'{removal,snapshot_id}' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            AND e.metadata#>>'{removal,snapshot_id}'<>e.metadata->>'snapshot_id'
            AND NOT EXISTS (SELECT FROM public.vehicle_events z WHERE z.vehicle_id=v.id AND z.id<>e.id
                  AND z.duplicate_of_event_id IS NULL)))
          AND (e.event_status<>'active' OR (e.ended_at IS NULL AND NOT (e.metadata?'removal')))
      ),
      -- Compare only literal amounts from this post. A similar car, a seller
      -- edit time and a second URL with the same number never supply a quote.
      reports AS MATERIALIZED (
        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount,
          -- An older capture can fill the gap between the last detail ingest
          -- and a removal. Require the price-only writer's own dated citation.
          o.structured_data=jsonb_build_object('listing_asking_price',o.structured_data->'listing_asking_price')
          AND o.source_snapshot_id::text NOT IN (a.opening_page,a.gone->>'snapshot_id')
          AND o.extraction_metadata#>>'{raw,basis}'='retained_craigslist_ask_v1'
          AND o.extraction_metadata#>>'{raw,post_id}'=a.post
          AND o.extraction_metadata#>'{raw,asking_price}'=o.structured_data->'listing_asking_price'
          AND o.extraction_metadata#>>'{raw,source_capture,snapshot_id}'=o.source_snapshot_id::text
          AND o.extraction_metadata#>>'{raw,source_capture,html_sha256}' ~ '^[0-9a-f]{64}$'
          AND o.observed_at=CASE
            WHEN o.extraction_metadata#>>'{raw,source_capture,observed_at}' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
             AND pg_input_is_valid(o.extraction_metadata#>>'{raw,source_capture,observed_at}','timestamptz')
            THEN (o.extraction_metadata#>>'{raw,source_capture,observed_at}')::timestamptz END
          AND o.citation_excerpt=CASE WHEN o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
            THEN '$'||to_char((o.structured_data->>'listing_asking_price')::bigint,'FM999,999,990') END AS cited
        FROM ad a JOIN public.vehicle_observations o ON o.vehicle_id=a.car AND o.source_id=a.publisher
        WHERE o.kind='listing' AND o.source_identifier=a.post AND o.source_url=a.url
          AND o.extraction_method='html_parse' AND o.subject_type='vehicle' AND (o.subject_id IS NULL OR o.subject_id=a.car)
          AND coalesce(o.structured_data->>'subject_type','vehicle')='vehicle'
          AND o.is_superseded IS FALSE AND o.superseded_by IS NULL
          AND o.ingested_at<=now() AND isfinite(o.observed_at) AND o.observed_at<=now()
          AND public.observation_is_public(o.kind,o.structured_data)
          AND jsonb_typeof(o.structured_data->'listing_asking_price')='number'
          AND o.structured_data->>'listing_asking_price' ~ '^[1-9][0-9]{0,8}$'
      ),
      anchored AS MATERIALIZED (
        SELECT a.*,r.id original,r.observed_at first_at
        FROM ad a JOIN reports r ON r.appearance=a.appearance AND r.id::text=a.report
        LEFT JOIN public.classified_asks_live q ON q.vehicle_id=a.car
        WHERE (SELECT count(*) FROM ad)=1 AND r.amount=to_jsonb(a.amount) AND isfinite(a.checked)
          AND r.observed_at<=a.checked AND a.checked<=now()
          AND ((a.status='active' AND q.source_platform='craigslist' AND q.event_id=a.appearance
               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount AND q.witnessed_at=a.checked)
            OR (a.status='ended' AND q.vehicle_id IS NULL AND a.ended_at=a.checked AND r.observed_at<a.ended_at))
      ),
      matched AS (
        SELECT a.*,r.id observation,r.observed_at,r.amount quote
        FROM anchored a JOIN reports r ON r.appearance=a.appearance
        WHERE (r.id=a.original OR (a.status='ended' AND r.cited AND r.observed_at>a.first_at AND r.observed_at<a.ended_at))
          AND NOT EXISTS (SELECT FROM reports later WHERE later.id<>r.id AND later.observed_at>=r.observed_at)
      )$cte$;
  header text := $header$  -- craigslist_ask_v2. An ended offer has no current ask. Only a
  -- qualifying receipt can provide a separate historical price.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND (
         (relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
           AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
           AND relist_head#>>'{price,source,label}'='CRAIGSLIST'
           AND relist_head#>>'{price,source,url}' ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
           AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL)
         OR (relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL
           AND EXISTS (SELECT FROM public.vehicles v WHERE v.id=p_vehicle_id AND v.canonical_platform='craigslist'
             AND v.is_public AND v.deleted_at IS NULL AND v.asking_price>0))
       ) THEN
    relist_change := (
      __receipt__
      SELECT jsonb_build_object(
        'priceLabel',CASE WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,
        'price',CASE WHEN a.status='ended' THEN jsonb_build_object(
            'value',a.quote,'unit','','observed_at',a.observed_at,'trust',0.5,
            'source',jsonb_build_object('id',a.observation,'url',a.url,'kind','listing','label','CRAIGSLIST','method','ask'),
            'qualification',jsonb_build_object('role','Last observed ask','limitation','The ad was removed. Sale outcome unknown.'))
          ELSE relist_head->'price' || jsonb_build_object('observed_at',a.observed_at,
           'source',relist_head#>'{price,source}' || jsonb_build_object('id',a.observation,'url',a.url)) END,
        'header_form',jsonb_build_object('kind','classified_ask','method','craigslist_ask_v1',
          'vehicle_id',a.car,'event_id',a.appearance,'post_id',a.post,'url',a.url,
          'checked_at',CASE WHEN a.status='ended' OR a.revisit_ok THEN a.checked ELSE a.observed_at END,
          'status',CASE WHEN a.status='ended' THEN 'removed' ELSE 'seen' END,
          'http_status',a.gone->'http_status','reports',(
             SELECT jsonb_agg(jsonb_build_object('id',h.id,'observed_at',h.observed_at,'amount',h.amount)
                              ORDER BY h.observed_at DESC)
             FROM (SELECT r.* FROM reports r
                   WHERE NOT EXISTS (SELECT FROM reports conflict WHERE conflict.id<>r.id AND conflict.observed_at=r.observed_at)
                   ORDER BY r.observed_at DESC LIMIT 5) h)))
      FROM matched a
      WHERE (a.status='ended' AND relist_head->>'price' IS NULL AND relist_head->>'priceLabel' IS NULL)
        OR (a.status='active' AND replace(a.url,'https://www.','https://')=relist_head#>>'{price,source,url}'
            AND a.quote=relist_head#>'{price,value}')
    );
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_craigslist_ask_v2.$header$;
  step text[];
  target regprocedure;
  before_body text;
  previous_settings jsonb;
  after_body text;
  definition text;
  old_block text;
  start_pos int;
  end_pos int;
  stop_marker constant text := '  -- end_craigslist_ask_v1.';
  version text;
BEGIN
  FOREACH target IN ARRAY ARRAY['public.vehicle_price_facts(uuid[])'::regprocedure,
                                 'public.vehicle_profile_read(uuid)'::regprocedure] LOOP
    SELECT p.prosrc,to_jsonb(p)-'prosrc',pg_get_functiondef(p.oid) INTO STRICT before_body,previous_settings,definition
    FROM pg_proc p WHERE oid=target AND p.prokind='f' AND NOT p.prosecdef AND p.provolatile='s';
    IF cardinality(string_to_array(definition,before_body))<>2 THEN
      RAISE EXCEPTION 'No unique function body in %',target;
    END IF;
    version := md5(before_body);
    IF target='public.vehicle_price_facts(uuid[])'::regprocedure THEN
      -- The SQL harness exercises the same price clauses as the batched
      -- PL/pgSQL reader. Retain the implementation and plan settings of each.
      IF version IN ('2b93122175a11e6dd5e6e5756e1e5d47','94f30c5760f785b5e2cf03070b05c9c4') THEN CONTINUE; END IF;
      IF version NOT IN ('cc22b08c6713460768fa68a3219e1c50','ae2e712819aac792ceb270d7c882e2aa') THEN
        RAISE EXCEPTION 'Review price reader %',version;
      END IF;
      after_body := before_body;
      FOREACH step SLICE 1 IN ARRAY ARRAY[
        ARRAY[$old$coalesce(changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at$old$,
              $new$coalesce(craigslist.received_at, changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at$new$],
        ARRAY[$old$changed_ask.current_offer AS ebay_offer,$old$,
              $new$changed_ask.current_offer AS ebay_offer, craigslist.removed AS removed_ad,$new$],
        ARRAY[$old$COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) AS f_ask,$old$,
              $new$CASE WHEN craigslist.removed THEN craigslist.amount
           ELSE COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) END AS f_ask,$new$],
        ARRAY[$old$AND changed_ask.current_offer IS NOT FALSE AS f_ask_active$old$,
              $new$AND changed_ask.current_offer IS NOT FALSE AND craigslist.removed IS NOT TRUE AS f_ask_active$new$],
        ARRAY[$old$WHEN f.ebay_offer IS FALSE THEN 'unknown'$old$,
              $new$WHEN f.removed_ad THEN 'ended'
         WHEN f.ebay_offer IS FALSE THEN 'unknown'$new$],
        ARRAY[$old$    ) changed_ask ON true$old$,
              $new$    ) changed_ask ON true
    -- craigslist_ask_v2. Only plan the keyed receipt read for a Craigslist
    -- candidate. Keep a removed post's last ask out of the active headline.
    LEFT JOIN LATERAL (
      SELECT receipt.* FROM (
        SELECT v.id AS car
        WHERE v.canonical_platform='craigslist' AND v.is_public AND v.basis IS NULL AND v.is_for_sale
          AND v.asking_price>0 AND v.sale_status IN ('available','for_sale')
          AND v.source_url ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
        OFFSET 0
      ) requested
      CROSS JOIN LATERAL (
      __receipt__
      SELECT (SELECT status='ended' FROM anchored) AS removed,
        (SELECT (quote#>>'{}')::numeric FROM matched) AS amount,
        (SELECT observed_at FROM matched) AS received_at
      ) receipt
    ) craigslist ON true$new$]
      ] LOOP
        IF cardinality(string_to_array(after_body,step[1]))<>2 THEN
          RAISE EXCEPTION 'Missing or repeated price clause %',step[1];
        END IF;
        after_body := replace(after_body,step[1],replace(step[2],'__receipt__',replace(receipt,'__subject__','requested.car')));
      END LOOP;
      IF md5(after_body)<>(CASE version WHEN 'cc22b08c6713460768fa68a3219e1c50'
                    THEN '2b93122175a11e6dd5e6e5756e1e5d47' ELSE '94f30c5760f785b5e2cf03070b05c9c4' END) THEN
        RAISE EXCEPTION 'Review amended price body %',md5(after_body);
      END IF;
    ELSE
      header := replace(header,'__receipt__',replace(receipt,'__subject__','p_vehicle_id'));
      IF strpos(before_body,header)>0 AND strpos(before_body,stop_marker)=0 THEN CONTINUE; END IF;
      start_pos := strpos(before_body,'  -- craigslist_ask_v1.');
      end_pos := strpos(before_body,stop_marker);
      IF start_pos=0 OR end_pos<=start_pos OR strpos(before_body,'-- craigslist_ask_v2.')>0 THEN
        RAISE EXCEPTION 'Expected the original Craigslist profile receipt';
      END IF;
      old_block := substr(before_body,start_pos,end_pos+length(stop_marker)-start_pos);
      IF md5(old_block)<>'ded4760a69edb35c608683b022210289' OR cardinality(string_to_array(before_body,old_block))<>2 THEN
        RAISE EXCEPTION 'Review changed profile receipt %',md5(old_block);
      END IF;
      after_body := replace(before_body,old_block,header);
    END IF;
    EXECUTE replace(definition,before_body,after_body);
    IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=after_body
      AND previous_settings=(to_jsonb(p)-'prosrc')) THEN
      RAISE EXCEPTION 'Unexpected definition, settings or permissions for %',target;
    END IF;
  END LOOP;
END $change$;
COMMIT;
