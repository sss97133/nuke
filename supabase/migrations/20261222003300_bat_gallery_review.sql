-- Public import review. Two copies of the old listing have the same 215
-- gallery entries. The relisting has 420. The signed exceptions below are
-- three site SVGs served as JPGs and 51 unrelated frames visually verified
-- against stored bytes, both galleries and repeated imports on other lots.
-- Never infer a hold just from absence on a page. Do not reassign any image.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

-- An imported batch can have hundreds of identical timestamps. On a tie
-- in the last fallback, take the gallery's leading frame if it is public.
-- Keep existing primaries, confirmed matches, owner shots and clocks first.
DO $tie$
DECLARE
  f regprocedure := 'public.recompute_vehicle_primary_image(uuid)'::regprocedure;
  src text;
  original constant text := 'b4f1ceda39bb5c7225b0aef45adab5a0';
  old_order constant text := $a$ORDER BY COALESCE(is_primary,false) DESC, COALESCE(taken_at,created_at) DESC LIMIT 1;$a$;
  new_order constant text := $a$ORDER BY COALESCE(is_primary,false) DESC, COALESCE(taken_at,created_at) DESC,
      CASE WHEN source='bat_import' AND is_external AND user_id IS NULL
             AND position=0 AND display_order=0 AND doc_flag IS NOT TRUE
             AND public.vehicle_image_gallery_eligible(vehicle_images)
           THEN 0 ELSE 1 END LIMIT 1;$a$;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=f;
  IF strpos(src,new_order)>0 AND md5(replace(src,new_order,old_order))=original THEN RETURN; END IF;
  IF md5(src)<>original OR strpos(src,old_order)=0 THEN
    RAISE EXCEPTION 'Cover selector drift';
  END IF;
  EXECUTE replace(pg_get_functiondef(f),old_order,new_order);
END
$tie$;

-- The private preflight contains the full before rows. A signature binds
-- the reviewed ids, both URLs, byte hashes where present, ordering, primary
-- flag, storage keys and row clocks. No expansion to similar rows.
-- Revert individual runs with revert_vehicle_image_review_hold after review.
DO $review$
DECLARE
  target constant uuid := '36072024-d50c-471d-ab94-509ab9b9c49a';
  lead_frame constant uuid := 'f205e82b-3936-4134-8220-31e63e9e8de6';
  prefix constant text := 'bat-public-review-20261222-';
  method_name constant text := 'retained_bat_gallery_review_v1';
  sizes constant integer[] := ARRAY[3,26,25];
  signatures constant text[] := ARRAY[
    '7d67c71ef7891ed508d71cc671362e93aabf651a69ba8bef6077e75c592fe53e',
    '77b5ff66f94d44e50e0ab9a6b3250a561a860e7751e2fd92ea0fea48b5105c31',
    '1367f3c3139772f160d42b2c4804072c03bf9137746b4a93c133faaef4113227'];
  batch record;
  result jsonb;
  applied integer := 0;
  prior integer;
  runner text;
  why text;
BEGIN
  IF NOT EXISTS (SELECT FROM public.vehicles WHERE id=target) THEN RETURN; END IF;
  SELECT count(*) INTO prior FROM public.vehicle_image_gate_changes
    WHERE vehicle_id=target AND run IN (prefix||1,prefix||2,prefix||3);
  -- Reapplying must respect a later review or reversal.
  IF prior=54 THEN RETURN; END IF;
  IF prior<>0 THEN RAISE EXCEPTION 'Partial prior review'; END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=
      'public.hold_vehicle_images_for_review(uuid,jsonb,text,text,text,boolean)'::regprocedure)
      IS DISTINCT FROM '92dc6e44f49c327184742e4b0ad2ae62'
    THEN RAISE EXCEPTION 'Review writer changed'; END IF;

  PERFORM 1 FROM public.vehicles v
    JOIN public.vehicle_images h ON h.vehicle_id=v.id AND h.id=lead_frame
    WHERE v.id=target AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind='vehicle'
      AND v.bat_auction_url='https://bringatrailer.com/listing/2007-ford-mustang-shelby-gt-75'
      AND h.source='bat_import' AND h.position=0 AND h.display_order=0
      AND h.image_url='https://bringatrailer.com/wp-content/uploads/2026/12/DSC07995-scaled-49fbcfae6ac2fb153f1d93e5067bfb82.jpg'
      AND h.exif_data->>'source_url'=v.bat_auction_url
      AND h.user_id IS NULL AND h.is_sensitive IS NOT TRUE AND h.doc_flag IS NOT TRUE
      AND public.vehicle_image_gallery_eligible(h)
      AND EXISTS (SELECT FROM public.vehicle_images f WHERE f.vehicle_id=v.id AND f.is_primary
          AND f.image_url=v.primary_image_url AND f.source_url LIKE '%/countries/us.svg')
    FOR NO KEY UPDATE OF v,h NOWAIT;
  IF NOT FOUND OR (SELECT count(*) FROM public.vehicle_images i WHERE i.vehicle_id=target)<>492
    THEN RAISE EXCEPTION 'Vehicle, lead frame or gallery changed'; END IF;

  FOR batch IN
    WITH proposed AS MATERIALIZED (
      SELECT i.id, i.source_url, i.file_hash, i.position, i.image_url, i.storage_path, i.is_primary, i.updated_at,
      CASE WHEN i.file_hash IS NULL THEN 1 WHEN i.position <= 26 THEN 2 ELSE 3 END AS part
    FROM public.vehicle_images i
    WHERE i.vehicle_id = target AND i.source='organization_import' AND i.is_external IS FALSE
      AND i.user_id IS NULL AND i.user_confirmed_vehicle IS NOT TRUE
      AND i.vision_gate_status IS NULL AND i.image_vehicle_match_status IS NULL
      AND i.is_sensitive IS NOT TRUE AND i.doc_flag IS NOT TRUE AND i.is_document IS NOT TRUE
      AND i.is_duplicate IS NOT TRUE AND i.is_superseded IS NOT TRUE
      AND i.storage_path IS NOT NULL AND i.image_url ~ '^https://[^/]+/storage/v1/object/public/vehicle-images/'
      AND public.vehicle_image_gallery_eligible(i)
      AND NOT public.junk_classifier_image_is_protected(i.id)
      AND NOT EXISTS (SELECT FROM public.image_observations io WHERE io.image_id=i.id AND io.is_active)
      AND (
        (i.file_hash IS NULL AND i.source_url IN (
           'https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/countries/us.svg',
           'https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/listings/comments.svg',
           'https://bringatrailer.com/wp-content/themes/bringatrailer/assets/img/partial-load.svg')
         AND i.exif_data->>'discovery_url'='https://bringatrailer.com/listing/2007-shelby-gt-sc-4/')
        OR (i.file_hash IS NOT NULL AND i.position BETWEEN 1 AND 51 AND i.is_primary IS NOT TRUE
          AND i.source_url LIKE 'https://bringatrailer.com/wp-content/uploads/2025/%'
          AND i.exif_data->>'original_url'=i.source_url
          AND EXISTS (
            SELECT 1 FROM public.vehicle_images other
            WHERE other.file_hash=i.file_hash AND other.file_hash IS NOT NULL
              AND other.vehicle_id<>target AND other.source='organization_import'
              AND other.source_url=i.source_url AND other.user_id IS NULL
              AND other.created_at BETWEEN i.created_at - interval '20 minutes' AND i.created_at + interval '20 minutes'
            LIMIT 1 OFFSET 4))
      )
    FOR NO KEY UPDATE OF i NOWAIT
    ), checked AS (
      SELECT part,encode(sha256(convert_to(string_agg(
        jsonb_build_array(id, source_url, file_hash, position, image_url, storage_path, is_primary,
          extract(epoch FROM updated_at))::text, E'\n' ORDER BY id), 'UTF8')),'hex') sig FROM proposed GROUP BY part
    )
    SELECT part,sig,count(*) n,jsonb_agg(jsonb_build_object('image_id',id,'signals',
        jsonb_build_object('verified_stored_bytes',true,'site_asset',part=1,'repeated_on_unrelated_lots',part<>1,
          'not_in_retained_galleries',true,'manifest_sha256',sig)) ORDER BY id) items,
      CASE WHEN part=1 THEN 'Verified theme SVG stored under a photo name. Reversible review of a site control.'
        ELSE 'Same stored bytes and origin recur on five or more unrelated lots. Manual inspection and both retained galleries do not support this frame. Reversible review.' END reason
    FROM proposed JOIN checked USING(part) GROUP BY part,sig ORDER BY part
  LOOP
    IF batch.n IS DISTINCT FROM sizes[batch.part] OR batch.sig IS DISTINCT FROM signatures[batch.part]
      THEN RAISE EXCEPTION 'Review manifest changed for group %',batch.part; END IF;
    runner := prefix || batch.part;
    why := batch.reason;
    result := public.hold_vehicle_images_for_review(target,batch.items,method_name,why,runner,false);
    IF (result->>'would_hold')::integer IS DISTINCT FROM batch.n
      THEN RAISE EXCEPTION 'Review dry run changed for %',runner; END IF;
    result := public.hold_vehicle_images_for_review(target,batch.items,method_name,why,runner,true);
    IF (result->>'held')::integer IS DISTINCT FROM batch.n
      THEN RAISE EXCEPTION 'Partial review for %',runner; END IF;
    applied := applied + batch.n;
  END LOOP;
  IF applied<>54 OR (SELECT count(*) FROM public.vehicle_image_gate_changes c
      JOIN public.vehicle_images i ON i.id=c.image_id AND i.vehicle_id=c.vehicle_id
      WHERE c.vehicle_id=target AND c.run IN (prefix||1,prefix||2,prefix||3)
        AND c.method=method_name AND c.reverted_at IS NULL AND c.before_status IS NULL
        AND i.vision_gate_status='review_needed' AND NOT public.vehicle_image_gallery_eligible(i))<>54
    OR NOT EXISTS (
      SELECT FROM public.vehicles v JOIN public.vehicle_images i ON i.vehicle_id=v.id
      WHERE v.id=target AND i.id=lead_frame AND i.is_primary AND i.image_url=v.primary_image_url
        AND public.vehicle_image_gallery_eligible(i) AND v.image_count=438
        AND v.image_count=(SELECT count(*) FROM public.vehicle_images g WHERE g.vehicle_id=v.id
                           AND public.vehicle_image_gallery_eligible(g))
    ) THEN RAISE EXCEPTION 'Review evidence, public count or cover mismatch'; END IF;
END
$review$;

COMMIT;
