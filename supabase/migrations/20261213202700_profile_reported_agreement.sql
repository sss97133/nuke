-- A published agreement after a failed auction is a separate, undated claim on
-- that bid's lot. No change to sale facts, timeline, pricing or the RPC's ACL.
-- Reverse with supabase/rollbacks/20261213202700_profile_reported_agreement_down.sql.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';
DO $migration$
DECLARE
  definition text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  anchor constant text := $anchor$'price', (SELECT claim FROM price_claim),$anchor$;
  projection constant text := $projection$'price', /* cab_agreement_v1 */ (
        SELECT c.claim ||
          CASE WHEN p.price_kind='bid' AND p.price_live IS FALSE AND c.label='High bid'
            AND p.platform IN ('cars-and-bids','cars_and_bids')
            AND p.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+/[a-zA-Z0-9-]+/?$'
            AND p.price_amount > 0 AND p.price_amount=trunc(p.price_amount)
            AND c.claim->>'unit'='USD' AND c.claim#>>'{source,url}'=p.source_url
          THEN coalesce((
            -- No work on other sources. Test uniqueness *before* qualification:
            -- a conflicting alias makes the native ID ambiguous even if one row
            -- would otherwise qualify. Both lookups are scoped to this vehicle.
            WITH lot AS (
              SELECT split_part(p.source_url,'/',5) AS key, rtrim(p.source_url,'/') AS url
            ), auctions AS MATERIALIZED (
              SELECT a.source,a.source_listing_id,a.source_url,a.lot_number,a.outcome,
                     a.high_bid,a.winning_bid,a.auction_end_date,a.currency_code,
                     a.price_basis_conflict,a.raw_data->'post_auction_sale' AS reported
                FROM public.auction_events_canonical a, lot l
               WHERE a.vehicle_id=p_vehicle_id AND
                 (a.source_listing_id=l.key OR split_part(a.source_url,'/',5)=l.key)
               LIMIT 2
            ), appearances AS MATERIALIZED (
              SELECT e.source_platform,e.source_listing_id,e.source_url,e.lot_number,e.event_type,
                     e.event_status,e.duplicate_of_event_id,e.sale_truth_role,e.identity_check,
                     e.source_suspect,e.price_basis_conflict,e.price_verification,e.currency_code,
                     e.ended_at,e.current_price,e.high_bid,e.final_price,e.sold_at,e.sale_outcome,
                     e.extraction_source,e.extraction_method,e.extracted_at,
                     e.metadata->>'withdrawn_at' AS withdrawn_at,e.metadata->'post_auction_sale' AS reported
                FROM public.vehicle_events e, lot l
               WHERE e.vehicle_id=p_vehicle_id AND
                 (e.source_listing_id=l.key OR split_part(e.source_url,'/',5)=l.key)
               LIMIT 2
            )
            SELECT jsonb_build_object('reported_agreement',jsonb_build_object(
              'value',a.reported->'price','unit',c.claim->'unit',
              'source',jsonb_build_object('kind','listing','url',l.url,'label','Cars & Bids',
                'lotNumber',l.key,'method','post_auction_sale'),
              -- One publisher copied to two records. Inherit the bid's source
              -- weight. The parser's observation is never the agreement date.
              'trust',c.claim->'trust','observed_at',e.extracted_at,'occurred_at',NULL,
              'qualification',jsonb_build_object('role','reported_agreement')))
              FROM lot l, auctions a, appearances e, public.vehicles subject
             WHERE subject.id=p_vehicle_id AND subject.is_public AND subject.deleted_at IS NULL
               AND subject.merged_into_vehicle_id IS NULL AND subject.sale_status='not_sold'
               AND subject.listing_kind IS DISTINCT FROM 'non_vehicle_item'
               AND (SELECT count(*) FROM auctions)=1 AND (SELECT count(*) FROM appearances)=1
               AND a.source='cars_and_bids' AND e.source_platform='cars_and_bids'
               AND a.source_listing_id=l.key AND e.source_listing_id=l.key
               AND a.source_url IN (l.url,l.url||'/') AND e.source_url IN (l.url,l.url||'/')
               AND coalesce(a.lot_number,l.key)=l.key AND coalesce(e.lot_number,l.key)=l.key
               AND a.outcome='reserve_not_met' AND a.winning_bid IS NULL
               AND e.event_type='auction' AND e.event_status='reserve_not_met'
               AND e.final_price IS NULL AND e.sold_at IS NULL AND e.sale_outcome IS NULL
               AND e.duplicate_of_event_id IS NULL AND e.sale_truth_role IS NULL
               AND e.identity_check IS NULL AND coalesce(cardinality(e.source_suspect),0)=0
               AND e.price_verification IS NULL AND e.withdrawn_at IS NULL
               AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE
               AND coalesce(a.currency_code,'USD')='USD' AND coalesce(e.currency_code,'USD')='USD'
               AND a.high_bid=p.price_amount AND e.current_price=p.price_amount
               AND coalesce(e.high_bid,p.price_amount)=p.price_amount
               AND e.ended_at=a.auction_end_date AND date_trunc('day',e.ended_at)=p.price_as_of
               AND e.extracted_at >= e.ended_at AND e.extracted_at <= now()
               AND e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
               AND e.reported=a.reported AND a.reported->>'kind'='post_auction_sale'
               AND a.reported->'occurred_at'='null'::jsonb
               AND jsonb_typeof(a.reported->'price')='number'
               AND a.reported->>'price' ~ '^[1-9][0-9]{0,14}$'
          ),'{}'::jsonb) ELSE '{}'::jsonb END
          FROM price_claim c CROSS JOIN price p
      ) /* end_cab_agreement_v1 */,$projection$;
BEGIN
  IF strpos(definition,projection)>0 THEN RETURN; END IF;
  IF strpos(definition,'cab_agreement_v1')>0 OR
     (length(definition)-length(replace(definition,anchor,'')))<>length(anchor) THEN
    RAISE EXCEPTION 'vehicle_profile_read price projection changed';
  END IF;
  EXECUTE replace(definition,anchor,projection);
END
$migration$;
COMMIT;
