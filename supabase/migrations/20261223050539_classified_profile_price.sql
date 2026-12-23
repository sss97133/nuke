-- A public Craigslist price belongs to its own ad and capture. Keep the
-- removal check separate. No testimony, amount, grant or valuation changes.
-- Revert with supabase/rollbacks/20261223050539_classified_profile_price_down.sql
BEGIN;
SET LOCAL statement_timeout='10s';
SET LOCAL lock_timeout='1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  definition text := pg_get_functiondef(target);
  before_body text;
  next_body text;
  previous_acl aclitem[];
  previous_config text[];
  marker constant text := $mark$  -- end_cab_paired_result_v1.
$mark$;
  addition constant text := $change$  -- craigslist_ask_v1. Bind an existing displayed amount to one native
  -- observation. The revisit records absence only. No sale is inferred.
  IF relist_doc->>'vehicle_id'=p_vehicle_id::text AND relist_head->>'kind'='masthead'
       AND relist_head->>'header_form' IS NULL AND relist_head->>'listing' IS NULL
       AND relist_head->>'priceLabel'='Asking · currency unrecorded' AND relist_head#>>'{price,unit}'=''
       AND relist_head#>>'{price,source,kind}'='listing' AND relist_head#>>'{price,source,method}'='ask'
       AND relist_head#>>'{price,source,label}'='CRAIGSLIST'
       AND relist_head#>>'{price,source,url}' ~ '^https://craigslist[.]org/view/d/[a-z0-9-]+/[A-Za-z0-9]+$'
       AND relist_head#>'{price,reported_agreement}' IS NULL AND relist_head#>'{price,qualification}' IS NULL THEN
    relist_change := (
      WITH ad AS MATERIALIZED (
        SELECT v.id car,e.id appearance,e.source_listing_id post,e.source_url url,e.current_price amount,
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
        WHERE v.id=p_vehicle_id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
          AND v.canonical_platform='craigslist' AND v.is_for_sale AND v.sale_status IN ('available','for_sale')
          AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.sale_price IS NULL AND v.sold_price IS NULL
          AND v.high_bid IS NULL AND v.winning_bid IS NULL AND v.auction_outcome IS NULL
          AND v.listing_url=relist_head#>>'{price,source,url}'
          AND v.listing_url=replace(e.source_url,'https://www.','https://')
          AND v.asking_price=e.current_price AND e.current_price>0 AND to_jsonb(e.current_price)=relist_head#>'{price,value}'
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
        SELECT a.appearance,o.id,o.observed_at,o.structured_data->'listing_asking_price' amount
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
      matched AS (
        SELECT a.*,r.id observation,r.observed_at
        FROM ad a JOIN reports r ON r.appearance=a.appearance AND r.id::text=a.report
        LEFT JOIN public.classified_asks_live q ON q.vehicle_id=a.car
        WHERE (SELECT count(*) FROM ad)=1 AND r.amount=to_jsonb(a.amount) AND isfinite(a.checked)
          AND r.observed_at<=a.checked AND a.checked<=now()
          AND NOT EXISTS (SELECT FROM reports later WHERE later.id<>r.id AND later.observed_at>=r.observed_at)
          AND ((a.status='active' AND q.source_platform='craigslist' AND q.event_id=a.appearance
               AND q.observation_id=r.id AND q.live_until>now() AND q.current_price=a.amount AND q.witnessed_at=a.checked)
            OR (a.status='ended' AND q.vehicle_id IS NULL AND a.ended_at=a.checked AND r.observed_at<a.ended_at))
      )
      SELECT jsonb_build_object(
        'priceLabel',CASE WHEN a.status='ended' THEN 'Last ask · currency unrecorded' ELSE relist_head->>'priceLabel' END,
        'price',relist_head->'price' || jsonb_build_object('observed_at',a.observed_at,
           'source',relist_head#>'{price,source}' || jsonb_build_object('id',a.observation,'url',a.url)) ||
          CASE WHEN a.status='ended' THEN jsonb_build_object('qualification',jsonb_build_object(
              'role','Last observed ask','limitation','The ad was removed. Sale outcome unknown.')) ELSE '{}'::jsonb END,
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
    );
    IF relist_change IS NOT NULL THEN
      RETURN jsonb_set(relist_doc,'{sections,0}',relist_head || relist_change,false);
    END IF;
  END IF;
  -- end_craigslist_ask_v1.
$change$;
BEGIN
  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
  FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s' AND prokind='f';
  IF length(definition)-length(replace(definition,before_body,''))<>length(before_body) OR
     length(before_body)-length(replace(before_body,marker,''))<>length(marker)
    THEN RAISE EXCEPTION 'Profile reader has no unique insertion point'; END IF;
  IF strpos(before_body,marker||addition)>0 THEN RETURN; END IF;
  IF strpos(before_body,'-- craigslist_ask_v1.')>0 OR strpos(before_body,'-- bat_relisted_close_v1.')=0
     OR strpos(before_body,'-- cab_appearance_v1.')=0 OR strpos(before_body,'/* cab_agreement_v1 */')=0
     OR strpos(before_body,$a$'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled))$a$)=0
    THEN RAISE EXCEPTION 'Recheck the installed auction reader before adding the classified history'; END IF;
  next_body := replace(before_body,marker,marker||addition);
  EXECUTE replace(definition,before_body,next_body);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
     AND prosrc=next_body)
  THEN RAISE EXCEPTION 'Unexpected profile signature change'; END IF;
END
$patch$;
COMMIT;
