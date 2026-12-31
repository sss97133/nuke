-- Bucket List Villa's photos come in the agency's own 1,300 x 900 copy instead of the original.
--
-- WHY. Its size rule (20261230114100) named the original: 1,920 px wide and up to 1.0 MB. Nine photos were left out for that weight, so
-- one villa, in the app since this morning, opened on a bed and showed three bedrooms while its gate, terrace and pool deck were held back.
-- The agency's page also names a copy of every photo with "huge" before the file name. Asked on 2026-12-30: 136 of 136 load, 89 to 315 kB.
--
-- WHAT.
--   photo_size      the rule names that copy.
--   photo_address   the photos of this agency left out for their weight are shown again. Their rows stay and say what happened. A photo
--                   left out for another reason, or another agency's, stays out.
--   villa_photo     is folded in the same transaction, so a guest never sees half of it.
-- Contract: supabase/sql/test_island_listing_photos.sql
BEGIN;
SET LOCAL lock_timeout = '30s';  -- rows only, no DDL: the daily fold (14:49 UTC) writes the same table for a few seconds
SET LOCAL statement_timeout = '60s';

UPDATE island.photo_size SET wide_px = 1300, wide = '\1huge\2' WHERE host = 'bucketlistvilla';

UPDATE island.photo_address a
   SET left_out_at = NULL, width = i.width, height = i.height,
       basis = 'shown again since its agency''s 1,300 px copy weighs 315 kB at most; its original had been too heavy, 2026-12-30'
  FROM public.property_images i
  JOIN public.properties p ON p.id = i.property_id
 WHERE p.listing_host = 'bucketlistvilla' AND a.address_md5 = md5(i.url)
   AND i.width IS NOT NULL AND i.height IS NOT NULL
   AND a.left_out_at IS NOT NULL AND a.basis LIKE 'its copies weigh more%';

SELECT public.island_fold_villa_photos();

COMMIT;
