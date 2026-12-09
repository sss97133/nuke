# The grade as a card zone (DRAFT, NOT APPLIED)

- `001_card_zone_grade.sql` widens `card_zone_doctrine_purpose_class_check` by `grade`, inserts the `grade` row in
  `card_zone_doctrine` and its one datum in `card_zone_datums`. It writes no grade value and does not read `vehicle_grades`.
- `revert_001_card_zone_grade.sql` undoes it.

Row: purpose_class `grade`, shape `plate`, label role `label`, value role `figure`, palette `cell`, one line and one figure,
overflow `scale`, absence `print_unknown` (prints UNGRADED), density rank 1 (survives the thumb step), tap `grade sheet`.

Rule carried by the row (owner, 2026-12-08): a grade prints only for lots from public-scrutiny auction venues (BaT,
Cars & Bids and similar); classifieds always print UNGRADED. Eligibility is decided from the source's row in
`auction_venues`, not from a name list. `docs/features/nuke-grade/HANDOFF.md` has the same rule for the formula work.

Why a draft: the graded slab (PR #4577) draws a grade plate, and the doctrine has no zone for it. The grade formula is
being redesigned (`docs/features/nuke-grade/HANDOFF.md`); this row says where the number goes and what prints without it,
not how it is computed. Needs the owner's yes before it moves to `supabase/migrations/`. The phone side (CardZoneKey,
a frame that places the zone, CardZoneTests) follows after that and is not in this change.
