-- Use a current eBay observation to identify a published cover on the returned page only.
-- PG17 contract: scripts/ci/run-db-contracts.sh test_classified_ebay_observed_cover.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '4s';
DO $guard$
DECLARE
  target constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='704c2ceb614bbec0e31b43c13edf9390' THEN RETURN; END IF;
  replacement := replace(src,$was$            ), '{}'::jsonb) ELSE '{}'::jsonb END AS row_json$was$,$now$            ), '{}'::jsonb) ELSE '{}'::jsonb END
        /* A repeat ad may use an existing gallery image. Require the exact first URL
           in this ad's full observation. Later URLs can be shared dealer graphics.
           Never transfer the earlier image row or override an existing seller cover. */
        || CASE WHEN m.source_platform='ebay_motors' AND m.card->>'image' IS NULL
              AND m.card->>'source'=m.source_platform
              AND m.card->>'vehicle_id'=m.vehicle_id::text AND m.card->>'event_id'=m.event_id::text
              AND m.card->>'observation_id'=m.observation_id::text
              AND m.current_price>0 AND m.card->'asking_price'=to_jsonb(m.current_price)
              AND m.card->>'price_kind'='buy_it_now'
              AND m.card->>'url' ~ '^https://www[.]ebay[.]com/itm/[0-9]+$'
            THEN coalesce((
              SELECT jsonb_build_object('image',a.ad#>>'{image_urls,0}')
              FROM public.vehicle_events e
              JOIN public.vehicles v ON v.id=e.vehicle_id
              JOIN public.vehicle_observations o ON o.id=m.observation_id AND o.vehicle_id=v.id
              CROSS JOIN LATERAL (SELECT o.extraction_metadata->'raw' AS ad OFFSET 0) a
              WHERE e.id=m.event_id AND e.vehicle_id=m.vehicle_id AND e.source_platform=m.source_platform
                AND e.event_type='listing' AND e.ended_at IS NULL
                AND coalesce(e.event_status,'unknown') NOT IN ('ended','sold','removed')
                AND e.current_price=m.current_price AND e.source_url=m.card->>'url'
                AND e.source_url='https://www.ebay.com/itm/'||e.source_listing_id
                AND e.extraction_method='extract-ebay-motors:browse-sweep' AND e.metadata->>'source'='ebay-browse-api'
                AND e.metadata->>'observation_id'=o.id::text AND e.metadata->>'price_snapshot_id' IS NULL
                AND e.metadata->>'snapshot_id'=a.ad->>'snapshot_id' AND pg_input_is_valid(a.ad->>'snapshot_id','uuid')
                AND e.metadata->>'item_id'=a.ad->>'item_id' AND a.ad->>'item_id'='v1|'||e.source_listing_id||'|0'
                AND o.kind='listing' AND o.is_superseded IS FALSE AND o.source_url=e.source_url
                AND o.extraction_method='ebay_browse_api_v1'
                AND a.ad#>'{price,amount}'=to_jsonb(m.current_price) AND a.ad#>>'{price,currency}'='USD'
                AND a.ad#>>'{price,kind}'='buy_it_now' AND e.metadata->>'price_kind'='buy_it_now'
                AND jsonb_typeof(a.ad->'buying_options')='array'
                AND a.ad->'buying_options' ? 'FIXED_PRICE' AND NOT (a.ad->'buying_options' ? 'AUCTION')
                AND CASE WHEN jsonb_typeof(a.ad->'image_urls')='array'
                         THEN jsonb_array_length(a.ad->'image_urls') BETWEEN 1 AND 64
                          AND jsonb_array_length(a.ad->'image_urls')::text=e.metadata->>'image_count' ELSE false END
                AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
                AND v.year=m.year AND o.structured_data->>'year'=m.year::text
                AND lower(v.make)=lower(m.card->>'make') AND lower(o.structured_data->>'make')=lower(v.make)
                AND nullif(upper(btrim(v.vin)),'')=upper(o.structured_data->>'vin')
                /* Multiple earlier appearances can publish the very same URL. The ad
                   selects one URL. An eligible row grants no access to any other frame. */
                AND EXISTS (
                  SELECT 1 FROM public.vehicle_images_public i
                  WHERE i.vehicle_id=m.vehicle_id AND i.image_url=a.ad#>>'{image_urls,0}'
                    AND i.source='ebay_motors' AND i.is_external IS TRUE AND i.user_id IS NULL
                    AND i.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]+/?$'
                    AND i.image_url ~ '^https://i[.]ebayimg[.]com/images/g/[A-Za-z0-9_~-]+/s-l[0-9]+[.]jpg$'
                    AND i.is_sensitive IS FALSE AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE
                    AND i.is_approved IS TRUE AND i.verification_status='approved'
                    AND i.approval_status::text IN ('pending','approved','auto_approved')
                    AND i.redaction_level::text='none' AND public.vehicle_image_gallery_eligible(i)
                )
            ), '{}'::jsonb) ELSE '{}'::jsonb END AS row_json$now$);
  IF md5(src)<>'47a6240cd8effbbc97d96139f8629bf6' OR md5(replacement)<>'704c2ceb614bbec0e31b43c13edf9390' THEN
    RAISE EXCEPTION 'Classified page reader changed';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
