-- card_density_steps: how many zones a card prints at the size it is drawn.
--
-- Measured 2026-12-04 (the Browse life-size lane, feat/ios-card-life-size): a card is drawn 380 pt wide at real size
-- (6.04 pt per card mm), about 340 pt on a short screen, and about 180 pt on the iPhone Duo cover screen (2.86 pt/mm).
-- The card's type has a 10.5 pt floor for legibility, so at 2.86 pt/mm a 1.2 mm label needs 3.7 mm: Skylar's 9:40
-- screenshot shows zone labels wrapping mid-word ("ENGI/NE", "TRA/NS") and the set name over the venue's name.
-- Doctrine overflow never truncates (card_zone_doctrine.overflow has no truncate member), so a card too small for a
-- zone does not print the zone: each zone's density_rank (1 = always) is compared with the step for the card's size.
-- The phone reads these rows (built-in copy until they arrive) and prints a zone only when its rank <= max_density_rank.
--
-- Engagement moves from rank 2 to 3: its four labelled cells need about 40 pt each, so the narrowest step keeps the
-- photo, the state, the name, the price with its band bar, and the venue's mark (ranks 1 and 2).
-- REVERT: DROP TABLE public.card_density_steps; UPDATE card_zone_doctrine SET density_rank = 2 WHERE zone_key = 'engagement'.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.card_density_steps (
  step_key          text PRIMARY KEY,
  min_pt_per_mm     numeric(4,2) NOT NULL UNIQUE CHECK (min_pt_per_mm >= 0),
  max_density_rank  smallint NOT NULL CHECK (max_density_rank BETWEEN 1 AND 9),
  compact_analysis  boolean NOT NULL DEFAULT false,
  rule              text NOT NULL,
  run_id            text NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.card_density_steps IS
  'How many card zones print at the size a card is drawn: a card at min_pt_per_mm or more (its width in pt / 63) prints the zones of card_zone_doctrine whose density_rank <= max_density_rank; compact_analysis prints the band as its bar alone (no sentence, no mark labels). The largest step whose min_pt_per_mm the card meets applies.';

ALTER TABLE public.card_density_steps ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS card_density_steps_read ON public.card_density_steps;
CREATE POLICY card_density_steps_read ON public.card_density_steps FOR SELECT USING (true);
REVOKE ALL ON public.card_density_steps FROM anon, authenticated;
GRANT SELECT ON public.card_density_steps TO anon, authenticated;

INSERT INTO public.card_density_steps (step_key, min_pt_per_mm, max_density_rank, compact_analysis, rule, run_id) VALUES
  ('full',  4.60, 9, false, 'About 290 pt wide and up (real size is 380 pt): every zone.', 'card-density-20261204'),
  ('mid',   3.60, 5, false, 'About 227 to 290 pt: the spec row and the set''s words drop; the rarity mark stays.', 'card-density-20261204'),
  ('thumb', 0.00, 2, true,  'Under about 227 pt (the Duo cover screen draws 180 pt): photo, state, name, price with its band bar, venue mark.', 'card-density-20261204')
ON CONFLICT (step_key) DO UPDATE SET min_pt_per_mm = EXCLUDED.min_pt_per_mm, max_density_rank = EXCLUDED.max_density_rank,
  compact_analysis = EXCLUDED.compact_analysis, rule = EXCLUDED.rule, run_id = EXCLUDED.run_id;

UPDATE public.card_zone_doctrine SET density_rank = 3 WHERE zone_key = 'engagement' AND density_rank <> 3;
