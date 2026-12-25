-- market_pulse_live fetches the pages of the last 30 minutes of observations together. Same answer.
--
-- WHY. Its first step reads every observation of the last 30 minutes, scattered over 640 to 2,900 pages of the table, one
-- page at a time. Timed alone on past half hours (2026-12-24), different ones for each form so neither found the other's
-- pages in memory: five with the old form took 1,020 to 3,510 ms (1.2 to 2.6 ms a page), six with the new one 157 to
-- 954 ms (0.2 to 0.4 ms a page).
-- WHAT. "after T-30" becomes "after T-30 up to T-15, or after T-15": the same rows, and PostgreSQL can only run the OR as
-- a bitmap scan of idx_vehicle_observations_ingested_at, which reads ahead. No new index.
--
-- The rest is production's text (e783a154), which this directory did not have: it had been edited there with no
-- migration (dd19a0b8 is what the migrations build). Any other definition stops the file.
-- Contract: supabase/sql/test_market_pulse_live_recent_pages.sql. Undo: supabase/sql/revert_20261225024500_market_pulse_live_recent_pages.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_now text := md5(pg_get_functiondef(to_regprocedure(p_fn)));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

SELECT pg_temp.swap_definition('public.market_pulse_live()', 'e783a154d33be2649639d000f679fc7b dd19a0b8d5073a13c12bbcb94e0359b3', 'ea91f4afdaf04fc4d872a9550fb8562e', $def$
CREATE OR REPLACE FUNCTION public.market_pulse_live()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  
WITH recent_native AS MATERIALIZED (
 SELECT DISTINCT o.vehicle_id FROM public.vehicle_observations o
 -- the last 30 minutes as two halves: an OR of ranges runs as one bitmap scan, so the pages are fetched together
 WHERE ((o.ingested_at>statement_timestamp()-interval '30 minutes' AND o.ingested_at<=statement_timestamp()-interval '15 minutes')
        OR o.ingested_at>statement_timestamp()-interval '15 minutes')
   AND o.extraction_method='bat_public_live_v1' AND o.source_identifier LIKE 'public-live:%'
   AND NOT coalesce(o.is_superseded,false)
), native AS MATERIALIZED (
 SELECT DISTINCT ON(v.id) v.id,coalesce(bound.year,v.year) AS year,
   CASE WHEN bound.id IS NOT NULL THEN bound.make ELSE coalesce(cm.canonical_name,v.make) END make,
   coalesce(bound.model,v.model) model,coalesce(bound.title,v.title) title,
   coalesce(bound.created_at,v.created_at) listed_at,coalesce(bound.primary_image_url,v.primary_image_url) image_url,
   e.source_url listing_url,coalesce(bound.sale_status,v.sale_status) sale_status,
   coalesce(((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'no_reserve')::boolean,false) no_reserve,
   e.id auction_event_id,e.outcome,e.high_bid native_bid,e.auction_end_date ends_at,
   EXISTS(SELECT 1 FROM public.auction_events_canonical closed
     WHERE closed.vehicle_id=v.id AND closed.source='bat'
       AND rtrim(closed.source_url,'/')=rtrim(e.source_url,'/')
       AND closed.outcome IN('sold','reserve_not_met','cancelled')) has_terminal,
   o.id observation_id,o.observed_at source_observed_at,o.ingested_at,
   receipt.received_at received_at,
   CASE WHEN bound.id IS NOT NULL THEN jsonb_build_object('source_url',e.source_url,
     'monitor_vehicle_id',bound.id,'native_post_id',o.structured_data->>'native_post_id',
     'year',bound.year,'make',bound.make,'model',bound.model,'title',bound.title,
     'basis','admitted_relisted_lot_binding') END source_listing_claims,
   CASE WHEN bound.id IS NOT NULL THEN jsonb_build_object('year',v.year,'make',v.make,'model',v.model,'title',v.title) END canonical_identity
 FROM recent_native recent JOIN public.vehicles v ON v.id=recent.vehicle_id
 JOIN public.auction_events_canonical e ON e.vehicle_id=v.id AND e.source='bat'
 JOIN LATERAL (SELECT o.id,o.vehicle_id,o.kind,o.source_id,o.source_url,o.source_identifier,o.extraction_method,
     o.is_superseded,o.observed_at,o.ingested_at,o.structured_data,o.vehicle_match_signals
   FROM public.vehicle_observations o
   WHERE o.id=CASE WHEN pg_input_is_valid(e.raw_data#>>'{live_stream,observation_id}','uuid')
     THEN (e.raw_data#>>'{live_stream,observation_id}')::uuid END AND o.vehicle_id=v.id
   OFFSET 0) o ON true
 CROSS JOIN LATERAL (SELECT CASE WHEN pg_input_is_valid(o.structured_data->>'received_at','timestamp with time zone')
   THEN (o.structured_data->>'received_at')::timestamptz END received_at) receipt
 LEFT JOIN LATERAL (
   SELECT locator.id,locator.year,locator.make,locator.model,locator.title,
     locator.created_at,locator.primary_image_url,locator.sale_status,locator.origin_metadata
   FROM public.vehicles locator
   WHERE locator.id=CASE WHEN pg_input_is_valid(o.vehicle_match_signals->>'monitor_vehicle_id','uuid')
       THEN (o.vehicle_match_signals->>'monitor_vehicle_id')::uuid END
     AND locator.id<>v.id AND locator.is_public AND locator.deleted_at IS NULL
     AND locator.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND o.vehicle_match_signals->>'binding_resolved_by'='lot_slug'
     AND o.vehicle_match_signals->>'source_url_match'='true'
     AND o.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
     AND locator.origin_metadata->>'source'='bat_auctions_page'
     AND locator.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
     AND locator.origin_metadata->>'external_id'=o.structured_data->>'native_post_id'
     AND locator.listing_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
     AND EXISTS(SELECT 1 FROM public.vehicle_events episode WHERE episode.vehicle_id=v.id
       AND episode.source_platform='bat' AND episode.event_type='auction'
       AND (e.outcome<>'live' OR episode.event_status IN('active','live'))
       AND episode.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/'))
     AND NOT EXISTS(SELECT 1 FROM public.vehicle_events other_episode
       WHERE lower(substring(other_episode.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
         =lower(substring(o.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
       AND other_episode.source_platform='bat'
       AND other_episode.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
       AND other_episode.vehicle_id IS DISTINCT FROM v.id)
     AND NOT EXISTS(SELECT 1 FROM public.auction_events other_lot
       WHERE lower(substring(other_lot.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
         =lower(substring(o.source_url,'bringatrailer\.com/listing/([^/?#]+)'))
       AND other_lot.source_url IN(rtrim(o.source_url,'/'),rtrim(o.source_url,'/')||'/')
       AND other_lot.vehicle_id IS DISTINCT FROM v.id)
 OFFSET 0
 ) bound ON true
 LEFT JOIN public.canonical_makes cm ON cm.id=v.canonical_make_id
 WHERE o.ingested_at>statement_timestamp()-interval '30 minutes'
   AND o.extraction_method='bat_public_live_v1' AND o.source_identifier LIKE 'public-live:%'
   AND NOT coalesce(o.is_superseded,false) AND o.structured_data->>'projection_error' IS NULL
   AND public.observation_is_public(o.kind,o.structured_data)
   AND v.is_public AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
   AND e.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
   AND rtrim(o.source_url,'/')=rtrim(e.source_url,'/')
   AND (bound.id IS NOT NULL OR (
     e.source_url IN(rtrim(v.listing_url,'/'),rtrim(v.listing_url,'/')||'/')
     AND v.origin_metadata->>'source'='bat_auctions_page'
     AND v.origin_metadata->>'external_id' ~ '^[1-9][0-9]{3,}$'
     AND v.origin_metadata->>'external_id'=o.structured_data->>'native_post_id'))
   AND e.outcome IN('live','sold','reserve_not_met','cancelled')
   AND isfinite(receipt.received_at) AND receipt.received_at<=statement_timestamp()+interval '1 minute'
   AND receipt.received_at>statement_timestamp()-interval '30 minutes'
   AND (e.outcome<>'live' OR (
     CASE WHEN pg_input_is_valid((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'last_sync','timestamp with time zone')
       THEN receipt.received_at>((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata ELSE v.origin_metadata END)->>'last_sync')::timestamptz ELSE true END
     AND CASE WHEN pg_input_is_valid(e.raw_data#>>'{source_read,at}','timestamp with time zone')
       THEN receipt.received_at>(e.raw_data#>>'{source_read,at}')::timestamptz OR (
         bound.id IS NOT NULL AND receipt.received_at=(e.raw_data#>>'{source_read,at}')::timestamptz
         AND e.raw_data->>'extractor'='extract-bat-core'
         AND e.raw_data#>>'{source_read,clock_version}'='1'
         AND e.raw_data#>>'{source_read,bid_amount_version}'='1'
         AND e.raw_data#>'{source_read,bid_amount}'=to_jsonb(e.high_bid)
         AND e.raw_data->>'listing_url' IN(rtrim(e.source_url,'/'),rtrim(e.source_url,'/')||'/')) ELSE true END))
 ORDER BY v.id,receipt.received_at DESC,o.ingested_at DESC,o.id
),
base AS MATERIALIZED (
  SELECT b.p,coalesce(b.c0,public.market_pulse_live_identity_candidates(b.p)) c
  FROM (SELECT coalesce(s.payload,public.market_pulse_live_build()) p,s.identity_candidates c0
    FROM (SELECT 1) one LEFT JOIN public.market_pulse_live_snapshot s ON s.id=1 OFFSET 0) b
),
native_rows AS MATERIALIZED (
  SELECT n.id,rtrim(n.listing_url,'/') AS lot_url,jsonb_build_array(n.id,n.year,n.make,n.model,
    CASE WHEN n.native_bid>=0 AND n.native_bid<'Infinity'::numeric THEN n.native_bid END,
    n.ends_at,n.received_at,n.listed_at,n.image_url,n.no_reserve,n.listing_url,n.title,
    hp.predicted_low,hp.predicted_hammer,hp.predicted_high,hp.price_tier,hp.comp_count) a
  FROM native n LEFT JOIN LATERAL (
    SELECT predicted_low,predicted_hammer,predicted_high,price_tier,comp_count FROM public.hammer_predictions h
    WHERE h.vehicle_id=n.id AND h.model_version=31 ORDER BY h.predicted_at DESC LIMIT 1
  ) hp ON true
  WHERE n.outcome='live' AND NOT n.has_terminal AND n.sale_status='auction_live' AND n.ends_at>now()
),
native_urls AS MATERIALIZED (
  SELECT DISTINCT rtrim(listing_url,'/') AS lot_url FROM native
),
snap_auctions AS MATERIALIZED (
  SELECT a, a->>0 AS vehicle_ref, rtrim(a->>10,'/') AS lot_url, (a->>5)::timestamptz AS ends_at
  FROM base CROSS JOIN LATERAL jsonb_array_elements(p->'auctions') a
),
stable_inventory AS MATERIALIZED (
  SELECT DISTINCT vehicle_ref::uuid AS locator_id, lot_url
  FROM snap_auctions
  WHERE ends_at>now() AND pg_input_is_valid(vehicle_ref,'uuid')
    AND lot_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+$'
),
stable_candidates AS MATERIALIZED (
  SELECT i.locator_id,i.lot_url,(x->>2)::uuid canonical_vehicle_id,(x->>3)::uuid episode_id,
   (x->>4)::uuid auction_event_id,(x->>5)::uuid observation_id
  FROM base CROSS JOIN LATERAL jsonb_array_elements(base.c) x
  JOIN stable_inventory i ON i.locator_id=(x->>0)::uuid AND i.lot_url=x->>1
  WHERE (x->>6)::timestamptz>now() AND (x->>7)::timestamptz>now()
),
inv_ambiguous AS (
  SELECT lot_url FROM stable_inventory GROUP BY lot_url HAVING count(*) > 1
),
ref_multi AS (
  SELECT vehicle_ref, min(lot_url) AS min_url, max(lot_url) AS max_url, bool_or(lot_url IS NULL) AS has_null
  FROM snap_auctions GROUP BY vehicle_ref
),
cand_multi AS (
  SELECT canonical_vehicle_id, min(lot_url) AS min_url, max(lot_url) AS max_url
  FROM stable_candidates GROUP BY canonical_vehicle_id
),
nat_multi AS (
  SELECT id, min(lot_url) AS min_url, max(lot_url) AS max_url
  FROM native_rows GROUP BY id
),
stable_links AS MATERIALIZED (
  SELECT candidate.*,
    CASE
      WHEN ia.lot_url IS NOT NULL THEN 'ambiguous_inventory_locator'
      WHEN (rm.vehicle_ref IS NOT NULL AND (rm.has_null OR rm.min_url IS DISTINCT FROM candidate.lot_url OR rm.max_url IS DISTINCT FROM candidate.lot_url))
        OR (cm2.canonical_vehicle_id IS NOT NULL AND (cm2.min_url <> candidate.lot_url OR cm2.max_url <> candidate.lot_url))
        OR (nm.id IS NOT NULL AND (nm.min_url <> candidate.lot_url OR nm.max_url <> candidate.lot_url))
      THEN 'multiple_lot_presentations'
    END AS refusal_reason
  FROM stable_candidates candidate
  LEFT JOIN inv_ambiguous ia ON ia.lot_url = candidate.lot_url
  LEFT JOIN ref_multi rm ON rm.vehicle_ref = candidate.canonical_vehicle_id::text
  LEFT JOIN cand_multi cm2 ON cm2.canonical_vehicle_id = candidate.canonical_vehicle_id
  LEFT JOIN nat_multi nm ON nm.id = candidate.canonical_vehicle_id
),
rows AS (
  SELECT CASE WHEN link.canonical_vehicle_id IS NOT NULL AND link.refusal_reason IS NULL
    THEN jsonb_set(sa.a,'{0}',to_jsonb(link.canonical_vehicle_id::text)) ELSE sa.a END
    - 17 AS a
  FROM snap_auctions sa
  LEFT JOIN stable_links link ON link.locator_id::text=sa.vehicle_ref AND link.lot_url=sa.lot_url
  LEFT JOIN native_urls nu ON nu.lot_url = sa.lot_url
  WHERE sa.ends_at>now() AND nu.lot_url IS NULL
  UNION ALL SELECT a FROM native_rows
)
SELECT jsonb_set((p - 'backtest')||CASE WHEN jsonb_typeof(p->'columns')='array'
    THEN jsonb_build_object('columns',(p->'columns')-'heat') ELSE '{}'::jsonb END,'{auctions}',coalesce((SELECT jsonb_agg(a ORDER BY (a->>5)::timestamptz) FROM rows),'[]'::jsonb))
  ||jsonb_build_object('native_state',coalesce((SELECT jsonb_object_agg(n.id::text,jsonb_build_object(
    'observation_id',n.observation_id,'auction_event_id',n.auction_event_id,'received_at',n.received_at,
    'ingested_at',n.ingested_at,'source_observed_at',n.source_observed_at,'basis','canonical_native_fold','currency','USD','source_listing_claims',n.source_listing_claims,'canonical_identity',n.canonical_identity))
    FROM native n JOIN native_rows r ON r.id=n.id),'{}'::jsonb))
  ||jsonb_build_object('identity_links',coalesce((SELECT jsonb_object_agg(link.lot_url,
    CASE WHEN link.refusal_reason='ambiguous_inventory_locator' THEN jsonb_build_object('applied',false,'refusal_reason',link.refusal_reason) ELSE jsonb_build_object('locator_vehicle_id',link.locator_id,'canonical_vehicle_id',link.canonical_vehicle_id,
      'episode_id',link.episode_id,'auction_event_id',link.auction_event_id,'observation_id',link.observation_id,
      'basis','retained_native_current_episode','applied',link.refusal_reason IS NULL,'refusal_reason',link.refusal_reason) END)
    FROM stable_links link LEFT JOIN native_urls nu ON nu.lot_url=link.lot_url WHERE nu.lot_url IS NULL),'{}'::jsonb))
FROM base
  INTO v_result;
  RETURN v_result;
END;
$function$
$def$);
COMMIT;
