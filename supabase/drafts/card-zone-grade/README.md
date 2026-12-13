# The grade as a card zone (DRAFT, NOT APPLIED)

- `001_card_zone_grade.sql` widens `card_zone_doctrine_purpose_class_check` by `grade`, inserts the `grade` row in
  `card_zone_doctrine` and its one datum in `card_zone_datums`. It writes no grade value and does not read `vehicle_grades`.
- `revert_001_card_zone_grade.sql` undoes it.

Row: purpose_class `grade`, shape `plate`, label role `label`, value role `figure`, palette `cell`, one line and one figure,
overflow `scale`, absence `print_unknown` (prints UNGRADED), density rank 1 (survives the thumb step), tap `grade sheet`.

Rule carried by the row (owner, 2026-12-08): the grade belongs to the vehicle at a point in time. It is a recomputed value
with its own as-of date, derived from the public-scrutiny evidence the car has accumulated (auction lots on BaT, Cars &
Bids and similar; later museum, concours or registry appearances), never a stored constant, never a property of the
listing source, and no venue whitelist. A car seen only on classifieds prints UNGRADED today and can earn a grade later.
The zone reads the grade's latest as-of value, prints UNGRADED when there is none, shows the as-of date (or the evidence
count where capacity is short), and its tap opens the evidence. `docs/features/nuke-grade/HANDOFF.md` has the same rule.

Why a draft: the graded slab (PR #4577) draws a grade plate, and the doctrine has no zone for it. The grade formula is
being redesigned (`docs/features/nuke-grade/HANDOFF.md`); this row says where the number goes and what prints without it,
not how it is computed. Needs the owner's yes before it moves to `supabase/migrations/`. The phone side (CardZoneKey,
a frame that places the zone, CardZoneTests) follows after that and is not in this change.
