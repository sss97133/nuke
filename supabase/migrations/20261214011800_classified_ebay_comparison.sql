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
  IF md5(src)='aa84707bba09de118a6741dbcd273c00' THEN RETURN; END IF;
  replacement := replace(src,$was$SELECT CASE WHEN fa.as_of IS NOT NULL AND s.current_price > 0 AND s.created_at < fa.as_of::date$was$,$now$SELECT CASE
        -- The asked pool takes one row per vehicle from Craigslist, KSL and Marketplace.
        -- An eBay listing is never that row. If another source may have included this
        -- vehicle we cannot remove its unknown historical price from the sorted array.
        WHEN fa.as_of IS NOT NULL AND s.source_platform='ebay_motors' THEN
          CASE WHEN EXISTS (
            SELECT 1 FROM public.vehicle_events peer WHERE peer.vehicle_id=s.vehicle_id
              AND peer.source_platform IN ('craigslist','ksl','facebook_marketplace')
              AND peer.current_price>0 AND peer.created_at>=fa.as_of::date-365 AND peer.created_at<fa.as_of::date
          ) OR EXISTS (
            SELECT 1 FROM public.marketplace_listings ad WHERE ad.vehicle_id=s.vehicle_id
              AND ad.price>0 AND coalesce(ad.status,'') NOT IN ('duplicate','blocked')
              AND ad.first_seen_at>=fa.as_of::date-365 AND ad.first_seen_at<fa.as_of::date
          ) THEN NULL::integer ELSE 0 END
        WHEN fa.as_of IS NOT NULL AND s.current_price > 0 AND s.created_at < fa.as_of::date$now$);
  IF md5(src)<>'7dc4546a412c6b115b5481e775b4a8ef' OR md5(replacement)<>'aa84707bba09de118a6741dbcd273c00' THEN
    RAISE EXCEPTION 'Unexpected definition of %',target;
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
END
$guard$;
COMMIT;
