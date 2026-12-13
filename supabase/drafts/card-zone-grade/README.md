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

## Testing the evidence behind the label

`review_evidence.sql` is an internal, read-only diagnostic. Run against a trusted database search path with psql and an explicit UUID array. It examines the first four input positions. Use the current vehicle key after a documented merge. A private, removed or redirected key produces no row.

```sh
psql -X -v ON_ERROR_STOP=1 -v vehicle_ids='{<vehicle-uuid>,<another-vehicle-uuid>}' -f supabase/drafts/card-zone-grade/review_evidence.sql
```

The query returns the previous number and eligibility side by side for comparison only. A number can exist even when its writer says the vehicle is ineligible. Neither field qualifies a case. No new grade, rule activation, table, function, grant, job or card zone is installed.

| Receipt | What it establishes | What remains open |
|---|---|---|
| `vehicles.id` and active `vehicle_vin_evidence.id` | A labelled pre-1981 chassis number counts even when the vehicle VIN cell is blank. Multiple labels or a disagreement with that cell stop review. | A short identifier by itself does not attest that this auction describes that car. |
| `vehicle_observations.vehicle_id` | Retained listing captures and their distinct recorded original URLs, falling back to the observed URL. The clock is ingestion. | URLs can change. One URL may be reused. No observation count or URL count grants independent credit. |
| `vehicle_listing_documents.image_id` | Each current service or receipt image counts once even with two document readings. | Authorship, amount, condition and whether two photos show the same page still need evidence. |
| `auction_events_canonical.id` | Each linked canonical listing key counts at most once. Activity requires at least two bidders, at least as many bids as bidders and comments **on the same event**. The clock is the latest event row update. | Activity supports review only. Missing bidder counts are unknown. The source name, seller, outcome and price cannot earn a grade. |

A shared key on another vehicle, missing lot key or flagged price basis sends the case to lot review. Repeated sales have separate event IDs. Check each event’s seller and dates on that event before displaying them. An auction stored only against a sibling or a registry appearance outside these tables can still exist. `no_direct_lot` means this bounded lookup found none on this key. The diagnostic returns no partial totals for a dimension over its limit of 128 event rows or 5,000 active listing captures.

Use `bash supabase/drafts/card-zone-grade/test_review_evidence.sh` with a disposable local PostgreSQL connection. All inputs are synthetic temporary views. The test replays a classified gaining its first auction, overlapping identities, a second sale, copied ads, revoked and duplicate evidence, source collisions, redirects and over-limit histories. Everything rolls back.

The next decision for a grade is which **keyed, independently attributable** appearances count as scrutiny. Keep that separate from the current lot’s audience, production rarity, an individual seller’s claims and the relative price of a single offer. Revisit only the affected vehicle when a receipt lands, is superseded or is reattached. A reattachment invalidates the old and new vehicle keys.
