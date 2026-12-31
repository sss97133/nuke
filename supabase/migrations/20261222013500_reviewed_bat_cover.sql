-- When an old import promoted a country flag, the newest image can be the
-- last page of a document. Only the existing service review writer can
-- supply a checked lead. Never persist an override for future imports.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';
DO $reviewed$
DECLARE
  f regprocedure := 'public.recompute_vehicle_primary_image(uuid)'::regprocedure;
  original constant text := '00011b8ab380157462042716030cc755';
  anchor constant text := '  -- Tier 5: any approved non-dup image (scraped-only comps).';
  reviewed constant text := $tier$  -- A signed review can identify the actual cover while holding a site
  -- flag. Consult it only within that statement, after confirmed and owner
  -- images. The signal cannot assign a URL or move an image to another car.
  IF v_id IS NULL AND EXISTS (
    SELECT FROM public.vehicle_image_gate_changes c
    WHERE c.vehicle_id=p_vehicle_id AND c.changed_at=statement_timestamp()
      AND c.reverted_at IS NULL AND c.method='retained_bat_gallery_review_v2'
      AND c.signals ? 'reviewed_cover'
  ) THEN
    -- Fail the hold if the named replacement or its source has changed.
    SELECT h.id,h.image_url,coalesce(h.taken_at,h.created_at),h.vehicle_zone
      INTO STRICT v_id,v_url,v_taken,v_zone
    FROM public.vehicle_image_gate_changes c
    CROSS JOIN LATERAL (SELECT c.signals->'reviewed_cover' AS sig) r
    JOIN public.vehicles v ON v.id=c.vehicle_id
    JOIN public.vehicle_images flag ON flag.id=c.image_id AND flag.vehicle_id=c.vehicle_id
    JOIN public.vehicle_images prev ON prev.vehicle_id=c.vehicle_id AND prev.id=(r.sig->>'previous_id')::uuid
    JOIN public.vehicle_images h ON h.id=(r.sig->>'image_id')::uuid AND h.vehicle_id=c.vehicle_id
    JOIN public.listing_page_snapshots snap ON snap.id=(r.sig->>'snapshot_id')::uuid
    WHERE c.vehicle_id=p_vehicle_id AND c.changed_at=statement_timestamp()
      AND c.reverted_at IS NULL AND c.method='retained_bat_gallery_review_v2'
      AND c.signals ? 'reviewed_cover' AND c.signals->>'manifest_sha256' ~ '^[0-9a-f]{64}$'
      AND c.before_status IS NULL AND c.after_status='review_needed'
      AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.listing_kind='vehicle'
      AND flag.vision_gate_status='review_needed' AND flag.user_id IS NULL
      AND flag.user_confirmed_vehicle IS NOT TRUE AND flag.doc_flag IS NOT TRUE AND flag.is_sensitive IS NOT TRUE
      AND NOT public.junk_classifier_image_is_protected(flag.id)
      AND flag.source IN ('organization_import','external_import') AND flag.is_external IS FALSE
      AND flag.source_url='https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/countries/us.svg'
      AND snap.platform='bat' AND snap.success AND snap.html_sha256=r.sig->>'snapshot_sha256'
      AND rtrim(snap.listing_url,'/')=rtrim(flag.exif_data->>'discovery_url','/')
      AND EXISTS (SELECT FROM public.auction_events_canonical ev WHERE ev.vehicle_id=v.id AND ev.source='bat'
        AND ev.source_url IN (rtrim(snap.listing_url,'/'),rtrim(snap.listing_url,'/')||'/'))
      -- The primary sync trigger re-enters after clearing the old primary
      -- and again after setting the new one. Only the original primary,
      -- that brief empty state or this exact lead can be observed.
      AND (prev.is_primary OR (pg_trigger_depth()=1 AND NOT EXISTS (
        SELECT FROM public.vehicle_images k WHERE k.vehicle_id=v.id AND k.is_primary AND k.id<>h.id)))
      AND prev.user_id IS NULL AND prev.user_confirmed_vehicle IS NOT TRUE
      AND (prev.id=flag.id OR (
        r.sig->>'previous_kind'='listing_document' AND prev.source='bat_import' AND prev.is_external
        AND rtrim(prev.exif_data->>'source_url','/')=rtrim(snap.listing_url,'/')
        AND prev.source_url=r.sig->>'previous_source_url' AND public.vehicle_image_gallery_eligible(prev)))
      AND h.user_id IS NULL AND h.user_confirmed_vehicle IS NOT TRUE AND h.is_approved IS TRUE
      AND h.approval_status='auto_approved' AND h.vision_gate_status IS NULL AND h.redaction_level='none'
      AND h.doc_flag IS NOT TRUE AND h.is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(h)
      AND NOT public.junk_classifier_image_is_protected(h.id)
      AND h.source_url=r.sig->>'source_url' AND h.source_url LIKE 'https://bringatrailer.com/wp-content/uploads/%'
      AND h.position=h.display_order AND h.position>=0 AND h.position::text=r.sig->>'position'
      AND ((h.source='bat_import' AND h.is_external AND h.image_url=h.source_url
              AND rtrim(h.exif_data->>'source_url','/')=rtrim(snap.listing_url,'/'))
        OR (h.source='organization_import' AND h.is_external IS FALSE AND h.position=0
              AND h.exif_data->>'original_url'=h.source_url AND h.file_hash=r.sig->>'bytes_sha256'
              AND h.storage_path LIKE v.id::text||'/%'
              AND h.image_url ~ '^https://[^/]+/storage/v1/object/public/vehicle-images/'
              AND right(h.image_url,length(h.storage_path))=h.storage_path))
    FOR SHARE OF h,prev;
    v_tier := 'reviewed_bat_lead';
  END IF;
$tier$;
  src text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=f;
  IF strpos(src,reviewed)>0 AND md5(replace(src,reviewed,''))=original THEN RETURN; END IF;
  IF md5(src)<>original OR strpos(src,anchor)=0 THEN
    RAISE EXCEPTION 'Cover selector drift';
  END IF;
  EXECUTE replace(pg_get_functiondef(f),anchor,reviewed||anchor);
END
$reviewed$;
COMMIT;
