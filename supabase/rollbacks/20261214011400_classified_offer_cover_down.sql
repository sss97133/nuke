-- Only change subsequent folds. Preserve the existing function, grants, clocks and source rows.
-- Contract: python3 scripts/ci/test-classified-fold-receipts.py
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
DO $guard$
DECLARE
  target regprocedure := 'public.classified_asks_live_compute(uuid[])'::regprocedure;
  src text;
  replacement text;
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=target AND NOT prosecdef
    AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='b52575b835e3186fecac4eb8fb53fa1f' THEN RETURN; END IF;
  replacement := replace(replace(src,$was$v.mileage,
      CASE WHEN ev.source_platform IN ('craigslist','ebay_motors','facebook_marketplace')
           THEN cover.image_url ELSE v.primary_image_url END AS primary_image_url,$was$,$now$v.mileage, v.primary_image_url,$now$),$was$      AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
      AND (ev.source_platform NOT IN ('craigslist','ebay_motors','facebook_marketplace') OR (
        lower(btrim(v.make)) IS DISTINCT FROM 'parts and automobilia'
        AND NOT (coalesce(v.model,'') ~* '\m(sunglasses\M|engine cover[[:space:]]*$)'
          AND v.model !~* '\m(with\M|w/)' AND length(coalesce(btrim(v.vin),'')) <> 17)))
    -- Keep the ask when there is no safe frame. Never borrow another ad's cover.
    LEFT JOIN LATERAL (
      SELECT i.image_url
      FROM public.vehicle_images i
      WHERE ev.source_platform IN ('craigslist','ebay_motors','facebook_marketplace')
        AND i.vehicle_id=ev.vehicle_id AND i.is_superseded IS NOT TRUE AND i.is_sensitive IS FALSE
        AND coalesce(i.vision_gate_status::text,'') NOT IN ('rejected_personal','rejected_misattributed','review_needed')
        AND i.image_url LIKE 'https://%' AND ev.source_url LIKE 'https://%'
        AND (
          (rtrim(i.source_url,'/')=rtrim(ev.source_url,'/') AND public.vehicle_image_gallery_eligible(i))
          -- Marketplace stores the original CDN URL separately from the public stored primary.
          OR (ev.source_platform='facebook_marketplace' AND i.image_url=v.primary_image_url
            AND i.is_primary AND i.is_document IS NOT TRUE AND i.is_duplicate IS NOT TRUE
            AND coalesce(i.image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
            AND NOT public.vehicle_image_privacy_withheld(i.id)
            AND i.source_url ~ '^https://[a-zA-Z0-9.-]+[.]fbcdn[.]net/'
            AND EXISTS (SELECT 1 FROM public.marketplace_listings m WHERE m.vehicle_id=ev.vehicle_id
              AND rtrim(m.url,'/')=rtrim(ev.source_url,'/')
              AND (m.image_url=i.source_url OR i.source_url=ANY(m.all_images))))
        )
      ORDER BY (i.image_url=v.primary_image_url) DESC NULLS LAST, i.is_primary DESC NULLS LAST,
        i.display_order NULLS LAST, i.created_at, i.id LIMIT 1
    ) cover ON true$was$,$now$      AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')$now$);
  IF md5(src)<>'7dc4546a412c6b115b5481e775b4a8ef' OR md5(replacement)<>'b52575b835e3186fecac4eb8fb53fa1f' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
