-- DRAFT, NOT APPLIED. Needs the owner's yes before it becomes a migration (a schema change on a doctrine table).
--
-- The grade as a card zone. The graded slab (PR #4577) prints one number as the main figure of its label. The zone
-- doctrine is the rule for every printed zone (card_zone_doctrine: purpose, shape, type roles, capacity, overflow,
-- absence, density rank), and the grade is not in it, so any phone code that draws it would draw it outside the
-- doctrine. This adds the row, with the zone's one datum, so the grade is a declared zone like the other thirteen.
--
-- Owner, 2026-12-08: the Nuke grade is the main number on the label; the current formula is not good enough and is
-- being redesigned (docs/features/nuke-grade/HANDOFF.md); until a real grade exists the card shows a designed
-- ungraded state, never a made-up or placeholder number. That is the `print_unknown` absence below: the zone prints
-- its UNGRADED state. This migration writes no grade value and reads none (vehicle_grades is not touched).
--
-- Owner, 2026-12-08: "Classifieds are basically ungraded. The only graded equivalents would be auctions like BaT, C&B and
-- others that are all public scrutiny." And, refining it: "the problem to hard code grades is grades change. classifieds
-- become museum pieces sometime over time." So eligibility is not a per-venue constant and not a fixed field on the car:
-- the grade is the vehicle's, at a point in time, derived from the public-scrutiny evidence that has built up (auction
-- lots now; museum, concours or registry appearances later). It is a recomputed value with its own as-of date and the
-- evidence it rests on. No venue whitelist anywhere. That is in the row's rule below and in docs/features/nuke-grade/HANDOFF.md.
--
-- Additive: one CHECK is widened by one member, one doctrine row and one datum row are inserted. Nothing existing
-- changes. The phone still needs the zone key in CardZoneKey and a frame that places it; those are not part of this.
--
-- REVERT: supabase/drafts/card-zone-grade/revert_001_card_zone_grade.sql

SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- purpose_class gains 'grade' (the six existing classes and the others stay).
ALTER TABLE public.card_zone_doctrine DROP CONSTRAINT card_zone_doctrine_purpose_class_check;
ALTER TABLE public.card_zone_doctrine ADD CONSTRAINT card_zone_doctrine_purpose_class_check
  CHECK (purpose_class = ANY (ARRAY['identity','state','market','engagement','spec','provenance','set','art','grade']));

INSERT INTO public.card_zone_doctrine
  (zone_key, purpose_class, purpose, shape, label_role, value_role, palette_key, capacity_lines, capacity_figures,
   overflow, absence, yields_to, density_rank, tap, rule, run_id) VALUES
  ('grade', 'grade',
   'How well Nuke knows this car: the Nuke grade, one number with its label, the main figure of the slab label.',
   'plate', 'label', 'figure', 'cell', 1, 1, 'scale', 'print_unknown', NULL, 1, 'grade sheet',
   'The one number a collector reads first. Prints the vehicle''s latest Nuke grade as of its as-of date, and nothing else; the formula is the grade handoff''s, not this row''s. The grade belongs to the vehicle at a point in time: a recomputed value derived from the public-scrutiny evidence that has built up (auction lots on BaT, Cars & Bids and similar; later museum, concours or registry appearances), carrying its own as-of date and the evidence it rests on. It is never a stored constant, never a property of the listing source, and no list of venues or names decides it (owner, 2026-12-08: grades change; classifieds can become museum pieces). A car seen only on classifieds has no such evidence today and prints UNGRADED; the same car prints a grade once its evidence exists. The rule reads the grade''s latest as-of value. With no grade the zone prints UNGRADED in its own designed state (the plate stays, the figure is replaced by the word), never a zero, a dash, a placeholder or an estimate. The label line carries the as-of date; the evidence count is printed instead only where the one-line capacity cannot hold the date. An example grade in a mockup is marked EXAMPLE. A tap opens the evidence: the dimensions, each cited source row behind them, and the as-of date.',
   'card-zone-grade-20261208');

INSERT INTO public.card_zone_datums (zone_key, datum_key, run_id) VALUES
  ('grade', 'grade', 'card-zone-grade-20261208');
