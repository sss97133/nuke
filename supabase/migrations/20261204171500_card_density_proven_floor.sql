-- card_density_steps.proven_min_pt_per_mm: the smallest size each step has been drawn and checked at.
--
-- Browse on iOS pinches into a grid (owner, 2026-12-04: "the browser i should be able to pinch and squeeze to have
-- more visible on the screen"). How many cards go across is not a constant in the app: the grid offers columns
-- while each card is still drawn at the least proven_min_pt_per_mm among these rows, or more.
--
-- min_pt_per_mm says which step a card of a given size prints; the thumb step's is 0 (any smaller card), so it
-- cannot say how small a card may get. This column does. Only the thumb step states one today: migration
-- 20261204150500 measured it on the iPhone Duo cover screen at about 180 pt, 2.86 pt per card millimetre. On a
-- 402 pt phone that allows two across (189 pt) and not three (123 pt, 1.96 pt/mm). When a step is drawn and
-- checked smaller, lowering its value (or adding a smaller step with one) widens the grid with no app change.
-- NULL means the step states no proven size.
-- REVERT: ALTER TABLE public.card_density_steps DROP COLUMN proven_min_pt_per_mm.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.card_density_steps
  ADD COLUMN IF NOT EXISTS proven_min_pt_per_mm numeric(4,2);

ALTER TABLE public.card_density_steps
  DROP CONSTRAINT IF EXISTS card_density_steps_proven_floor_check;
ALTER TABLE public.card_density_steps
  ADD CONSTRAINT card_density_steps_proven_floor_check
  CHECK (proven_min_pt_per_mm IS NULL OR (proven_min_pt_per_mm > 0 AND proven_min_pt_per_mm >= min_pt_per_mm));

COMMENT ON COLUMN public.card_density_steps.proven_min_pt_per_mm IS
  'The smallest size, in points per card millimetre (card width in pt / 63), at which this step has been drawn and checked. The least value among the rows is the smallest card a browser may draw: the iOS Browse grid offers columns only while each card stays at or above it. NULL: no proven size stated.';

UPDATE public.card_density_steps
   SET proven_min_pt_per_mm = 2.86
 WHERE step_key = 'thumb' AND proven_min_pt_per_mm IS DISTINCT FROM 2.86;
