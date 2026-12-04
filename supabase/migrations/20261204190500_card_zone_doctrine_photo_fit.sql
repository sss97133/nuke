-- card_zone_doctrine.photo_fit: how the art zone lays a photo into its window.
--
-- Owner, 2026-12-04, on the Browse grid: "ideally it fits into the frame not getting clipped the fuck out". The art
-- row's rule already says it in words ("the photo is fitted, not cropped to fill ... the stock shows around it");
-- this column says it as a value the renderers read, so the choice is a row and not a constant in the app.
--
--   fit   the whole photo is drawn inside the window, centred; the card stock shows in what is left over.
--   fill  the photo covers the window and what does not fit is cut off.
--
-- Only the art zone holds photos, so only it may state one (the check). The art row is set to 'fit'.
-- REVERT: ALTER TABLE public.card_zone_doctrine DROP COLUMN photo_fit.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.card_zone_doctrine
  ADD COLUMN IF NOT EXISTS photo_fit text;

ALTER TABLE public.card_zone_doctrine
  DROP CONSTRAINT IF EXISTS card_zone_doctrine_photo_fit_check;
ALTER TABLE public.card_zone_doctrine
  ADD CONSTRAINT card_zone_doctrine_photo_fit_check
  CHECK (photo_fit IS NULL OR (photo_fit IN ('fit', 'fill') AND zone_key = 'art'));

COMMENT ON COLUMN public.card_zone_doctrine.photo_fit IS
  'How the art zone lays a photo into its window: fit = the whole photo inside the window, centred, with the card stock showing in what is left over; fill = the photo covers the window and what does not fit is cut off. Only the art zone states one. Readers: the iOS trading card (TradingCard sets it on its art slot, NukePhoto draws it).';

UPDATE public.card_zone_doctrine
   SET photo_fit = 'fit'
 WHERE zone_key = 'art' AND photo_fit IS DISTINCT FROM 'fit';
