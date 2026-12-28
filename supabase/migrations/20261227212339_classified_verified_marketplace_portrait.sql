-- Project the current vehicle photo separately from the ad on classified pages.
-- PG17 contract: scripts/ci/run-db-contracts.sh test_classified_verified_marketplace_portrait.sql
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
  IF md5(src)='47a6240cd8effbbc97d96139f8629bf6' THEN RETURN; END IF;
  replacement := replace(src,$was$            ELSE c1 END) AS row_json$was$,$now$            ELSE c1 END) - 'vehicle_photo'
        -- Only this page read can supply a vehicle photo. Preserve the listing cover,
        -- including its absence. Never replay a previously cached portrait from card.
        || CASE WHEN m.source_platform='facebook_marketplace'
              AND nullif(btrim(m.card->>'image'),'') IS NULL
              AND m.card->>'source'=m.source_platform
              AND m.card->>'vehicle_id'=m.vehicle_id::text AND m.card->>'event_id'=m.event_id::text
              AND m.card->'asking_price'=to_jsonb(m.current_price)
              AND m.card->>'url' ~ '^https://www[.]facebook[.]com/marketplace/item/[0-9]+/?$'
            THEN coalesce((
              SELECT CASE WHEN count(*)=1 THEN jsonb_build_object('vehicle_photo',min(i.image_url)) END
              FROM public.vehicle_events e
              JOIN public.vehicles v ON v.id=e.vehicle_id
              JOIN public.vehicle_images_public i ON i.vehicle_id=v.id AND i.is_primary = true
              WHERE e.id=m.event_id AND e.vehicle_id=m.vehicle_id AND e.source_platform=m.source_platform
                AND e.event_type='listing' AND e.ended_at IS NULL
                AND coalesce(e.event_status,'unknown') NOT IN ('ended','sold','removed')
                AND e.current_price=m.current_price
                AND rtrim(e.source_url,'/')=rtrim(m.card->>'url','/')
                AND e.source_listing_id=substring(m.card->>'url' FROM '/([0-9]+)/?$')
                AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
                AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
                AND rtrim(v.listing_url,'/')=rtrim(m.card->>'url','/')
                -- This importer stored its own URL as source_url. Require the exact public
                -- object under both keys, the current primary and the current viewer's access.
                AND i.source='facebook_marketplace' AND i.user_id IS NULL AND i.is_external IS FALSE
                AND i.image_url=v.primary_image_url AND i.source_url=i.image_url
                AND i.storage_path='vehicle-images/'||m.vehicle_id::text||'/facebook_marketplace/'||e.source_listing_id||'.jpg'
                AND i.image_url='https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/'||i.storage_path
                AND i.is_document IS NOT TRUE AND i.doc_flag IS NOT TRUE AND i.is_duplicate IS NOT TRUE
                AND i.is_superseded IS NOT TRUE AND i.is_sensitive IS FALSE
                AND i.is_approved IS TRUE AND i.verification_status='approved'
                AND i.approval_status::text IN ('pending','approved','auto_approved')
                AND i.redaction_level::text='none' AND i.vision_gate_status::text IN ('pending','approved')
                AND coalesce(i.image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
                AND NOT public.vehicle_image_privacy_withheld(i.id)
            ), '{}'::jsonb) ELSE '{}'::jsonb END AS row_json$now$);
  IF md5(src)<>'b50774f7063fe9b1e4cc58a1348afe8b' OR md5(replacement)<>'47a6240cd8effbbc97d96139f8629bf6' THEN
    RAISE EXCEPTION 'Classified page reader changed';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
