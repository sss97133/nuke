# Handoff: design the Nuke grade

For Skylar's local coding CLI (Claude Code, Codex or a Fable session). Written 2026-12-08 by Grok Bot.
Start with: `git pull && read docs/features/nuke-grade/HANDOFF.md`

Read first, and do not copy their contents into this file:
- [`README.md`](../../../README.md) and [`docs/PRODUCT_BRIEF.md`](../../PRODUCT_BRIEF.md) (the product brief)
- [`docs/ledger/theory/data-machine.md`](../../ledger/theory/data-machine.md) (the data model) and its case ledger
- [`docs/design/CONSTRAINTS.md`](../../design/CONSTRAINTS.md) and [`AGENTS.md`](../../../AGENTS.md) (working rules)

Before the job, write one `Serves the brief:` sentence. After it, write one `Learned for the brief:` sentence (AGENTS.md).

## 1. Why

A collector or buyer looking at a slab wants one number that says how well this car is known: is it the car it
claims to be, is its history backed by independent evidence, and how much of that evidence Nuke actually holds.
Today that takes opening several sheets and judging the sources by hand. The graded slab card
(PR #4577, branch `ios/slab-cards`) is built around that number on its label, the way PSA or CGC print a grade.
Skylar, 2026-12-08: "the nuke grade is trash. its not based on a really good formula yet. im very excited but
youll need help from fable to pull that off", then "you need the grade wtf", then "or we need to hand off to my cli".

Serves the brief: the brief says honesty comes from citations and confidence scores, and that a claim becomes a
fact only by agreement across independent readings, a document, or the owner's confirmation. The grade is that
rule turned into one cited number on the card.

Owner decisions that bind the design (2026-12-08):
- The grade is the main number on the label.
- Until a real grade exists, the card shows a designed **ungraded** state. Never print a made-up or placeholder number.
- The slab and the card inside it are portrait, never landscape.
- Who can be graded: Skylar, 2026-12-08: "Classifieds are basically ungraded. The only graded equivalents would be
  auctions like BaT, C&B and others that are all public scrutiny." Then: "the problem to hard code grades is grades
  change. classifieds become museum pieces sometime over time." So eligibility is not a per-venue constant and not a
  fixed field on the car. The grade belongs to the vehicle at a point in time: a recomputed value with its own as-of
  date and the evidence it rests on, derived from the public-scrutiny evidence that has built up (auction lots on BaT,
  Cars & Bids and similar; later museum, concours or registry appearances). A car seen only on classifieds prints
  UNGRADED today; the same car can earn a grade later. No venue whitelist.

## 2. What exists today, and why it falls short

**`public.vehicle_grades`** (one row per vehicle, 814,413 rows). Written by `persist_vehicle_grade(uuid)`, which
calls `compute_vehicle_grade(uuid)`. Both functions live on prod only; neither has a migration file
([`docs/function-drift-20261107.md`](../../function-drift-20261107.md)). `persist_vehicle_grade` also copies the
number onto `vehicles.quality_grade` and `vehicles.investment_grade`.
Columns: `grade`, `grade_label`, `grade_floor`, `grade_ceiling`, `confidence`, `is_gradeable`, `total_evidence`,
`dimensions` (jsonb), `doc_score`, `maint_score`, `prov_score`, `photo_score`, `market_score`, `condition_score`.

Read on 2026-12-08:
- `grade` runs from 3.5 to 7.7, median 4.2. Nothing reaches the top labels (Concours 9.5+, Exceptional 8.5+). One car is "Excellent".
- 171,439 rows have `is_gradeable = false` and `confidence = 'insufficient'`, and **every one of them still carries a number** (3.7 to 4.4, "Below Average").
- `maint_score` is exactly 3.0 (its base) on 814,091 rows, and `market_score` is exactly 4.0 (its base) on 790,726.

Why it is trash:
1. **It counts rows, not independent witnesses.** Each dimension adds points at thresholds of row counts:
   photos ≥1, ≥5, ≥15, ≥30, ≥60, ≥100; `field_evidence` rows; `ownership_transfers` rows. Copies of one listing
   raise the score.
2. **Every dimension starts from a base score** (3.0, 4.0 or 5.0) even when there is no evidence, so an unknown
   car reads "average-ish" instead of ungraded.
3. **VIN is `length(vehicles.vin) >= 11` on the vehicle row only.** It misses evidence-held VINs and pre-1981
   chassis numbers shorter than 11 characters. Its note says "VIN verified", but nothing is verified.
4. **It mixes condition, market validation and documentation** into one number, so the number means nothing specific.
5. **It is live-written by triggers** on `vehicle_images`, `timeline_events`, `service_records` and
   `ownership_transfers` (`trg_regrade_on_*`). That adds write load to tables the DB already struggles with.

Other "grade" objects, none of them the slab grade:
- `vehicle_facet_grades` (vehicle_id, item_key, status claim/established/conflict, n_witnesses, by_class, basis,
  logic_key `establishment_rules/default/1`): per-item establishment over witnesses, 71k vehicles. Useful input.
- `data_set_member_grades` (set_kind, grade mentioned/supported/established, n_witnesses, witness_classes):
  per data-set. Its `n_witnesses` also counts copies (the Firebird in section 5 has 132 for `engine_cid`).
- `vehicle_quality_scores` (has_vin, has_images, image_count, overall_score): a completeness checklist.
- `hammer_predictions` grading (job 727 `grade-closed-hammer-predictions`) grades price predictions against
  outcomes. `retained-projection-grade` (job 773, off) grades retained-listing projection verdicts. Neither grades a car.

## 3. Evidence Nuke holds per vehicle

Counts are from 2026-12-08, read-only. "Sample" means `TABLESAMPLE` on `vehicles` over live rows
(`merged_into_vehicle_id is null`, 1,520,362 live vehicles).

| Evidence | Where | Coverage |
|---|---|---|
| VIN on the vehicle row | `vehicles.vin`, `vin_source`, `vin_confidence` | no VIN 1,057,652; 17-char 267,186; short pre-1981 182,023; short 1981+ 12,704. Pre-1981 live cars: 554,766 no VIN, 85,379 VIN under 11 chars, 97,308 VIN 11–16 chars. `vin_confidence` sits near 50 for every class, so it separates nothing. |
| VIN evidence | `vehicle_vin_evidence` (vin_value, vin_class, label_kind, outcome, check_digit_valid) | 9.8k rows; 6,116 are `labeled_chassis_pre1981`, all `class_not_validated`. VINs also sit in `field_evidence` (`field_name='vin'`) without reaching `vehicles.vin`. |
| Photos | `vehicle_images` (source, timeline_event_id, is_duplicate, bbox, angle) | Sample of 3,139: 40% no photos, 45% 5+ photos; of the 5+ group, **96% come from one `source`**. `bbox` is empty on every row; angle on about 0.2% of rows. |
| Photo angles | `image_angle_observations` | 32k rows on 2,257 vehicles. The per-photo frame columns (bbox shape, view_class, shot_type, people_present) are proposed, not applied (branch `data/card-art-frame-geometry`, migration `20261208215000_vehicle_images_card_art_frame.sql`). |
| Documents | `vehicle_listing_documents` (receipt_invoice, service_record), `vehicle_documents` | 146 and 21 vehicles. Document mentions in listing text (for example "Broadcast sheet") are claims, not held documents. |
| Provenance chain | `vehicle_observations.original_source_id`, `lineage_chain`, `discovered_via_id`, `source_observation_id`, `observer_id`; `field_evidence_source_type_map` (method, artifact_kind, copied_via) | Sample of 49k observations: `original_source_id` 0, `observer_id` 0, `lineage_chain` 2, `source_observation_id` 9.7% (99.7% of those point to the same source). `copied_via` is set on 1 of 168 source types. **Observer, asserter and copier are not distinguished in the data yet.** |
| Field evidence status | `field_evidence.status` | Sample: pending 61.8%, accepted 38.2%, superseded/rejected/conflicted about 0%. Sample of 3,047 vehicles: 43% have no `field_evidence`, 21% have rows but none accepted, 36% have accepted rows. |
| Observations | `vehicle_observations` (kind, source_id, content_hash) | Sample of 4,414: 28% have 0 observations, 29% have 2+ distinct sources, 7% have 3+. |
| Auction history | `auction_events` (outcome, winning_bid, duplicate_of, canonical_listing_url); marks in `auction_event_duplicate_mark` (scope same_vehicle/cross_vehicle) | Sample of 4,818: 37% have a live auction row, 28% a sold one. Duplicate marks: 214,052 same-vehicle (22,655 vehicles), 527 cross-vehicle (449 vehicles). |
| Ownership | `vehicle_ownerships` (basis, chain_flag, sale_confirmation), `ownership_transfers` | Sample: 12% have an ownership row, 0.5% a `confirmed_next_lot` sale. `vehicle_ownerships.basis` is `auction_sale` on nearly every row; `ownership_transfers` is triggered by `auction_events` only. Ownership is auction history restated, not an independent chain. |

## 4. Principles the formula must respect

1. **Provenance lineage.** Track who observed, who asserted, who copied and what was inferred. Repeated copies of
   one claim are one witness. Count distinct independent origins, not rows.
2. **Inferred from evidence, never self-declared.** No user or seller says what grade a car gets. A listing's
   claim ("Broadcast sheet") counts as a claim until a held document or photo backs it.
3. **Ontological grouping.** Group by identity keys (VIN or chassis number by class, keyed lot, keyed source),
   never by matching year/make/model strings. Lots attached to the wrong car must not add evidence.
4. **Explainable and cited.** Every component names its evidence rows and its rule, and the label number opens
   that breakdown. The phone reads a server reader; it never computes the grade.
5. **Fixes go in the data model.** If a component needs a missing field (for example copy lineage, or VIN class),
   add it as a typed column, rule row or reference table with a test. Do not patch rows.
6. **Honest absence.** Too little evidence means ungraded, not a middle number.
7. **The grade is the vehicle's, as of a date, from public-scrutiny evidence.** Never a stored constant, never decided
   by the listing source, and no list of venue names in code, data or formula. The evidence that counts is public
   scrutiny of the car itself: auction lots (BaT, Cars & Bids and similar), later museum, concours and registry
   appearances. How an evidence kind earns that status is a typed, cited rule row (so a new kind is a row, not code),
   and Skylar decides which kinds count. `public.auction_venues` describes sale formats, not scrutiny, so it is not the
   test. A car with no such evidence is `ungraded` with a reason naming the rule; when evidence arrives the next
   recompute grades it, with the new as-of date. The card's grade zone reads the latest as-of value, shows the as-of
   date (or the evidence count where capacity is short), and its tap opens the evidence.

## 5. Hard cases (real vehicle ids, read 2026-12-08)

| Case | Vehicle | What the data shows | Current grade | A good formula must |
|---|---|---|---|---|
| Documented car, no VIN | `2eb67288-86d0-4311-bfa9-15ad92d40031` 1978 Porsche 911SC Targa | 7 stored listing documents (5 receipt_invoice, 2 service_record), 89 photos from one source, no VIN anywhere | no grade row | Credit held documents; not grade identity as verified without a VIN. |
| Documented car, no VIN on the row, VIN in evidence | `55824d7c-123f-4647-9346-1396a25b492d` 1970 Plymouth Cuda | `field_evidence` vin `BS23V0B179043` (mecum, pending); listing text says "Broadcast sheet"; 53 photos, all `external_import` | 4.4 Below Average; doc note "VIN: No" | Read VIN evidence beyond `vehicles.vin`; separate a claimed document from a held one. |
| Many copies of one listing | `20d21fb0-4651-4469-a0ba-e751309a1e54` 1973 Pontiac Firebird (Skylar's Trans Am) | 132 BaT `listing` observations from **1** URL; 597 same-vehicle duplicate marks of 1 listing; 1,385 photos (890 `bat_import`, 792 of them flagged duplicate; 422 owner iOS captures) | 5.0 Average, confidence high, `total_evidence` 1,440; visual 8.5 (ev 1,385) | Count the BaT listing once. Credit the owner's own captures as a separate origin. |
| Photos all from one listing | `34a1b62f-c8ad-4668-b1e1-ceca69b6ed2b` 2004 Ferrari 360 Spider | 454 photos, all `bat_import` | 5.6 Good, confidence high; visual 8.5 (ev 454) | Not treat photo volume from one listing as broad visual coverage. |
| Pre-1981 short VIN | `6f3a8063-f281-4b51-8573-60e440b10105` 1958 Lincoln Continental Mark III | `vehicles.vin` `H8YG408566` (10 chars), `vehicle_vin_evidence` class `labeled_chassis_pre1981` | 4.3 Below Average; notes "VIN: No", "VIN verified: No" | Treat a labeled pre-1981 chassis number as identity evidence, by VIN class, not length. |
| Lots possibly of other cars | `854974d4-ae70-4040-ac59-3685664e7d41` 1999 Shelby Series 1 | 10 Barrett-Jackson auction rows, 9 distinct canonical URLs across 2007–2022, 1 marked duplicate | no grade row | Question each lot's origin before counting it as this car's history. |

Also: `5df1233e-6404-4b9d-a66f-696f5348f64a` 1970 Cuda has a labeled chassis `BS23N0B217897` in
`vehicle_vin_evidence`, no `vehicles.vin` and no grade row.

## 6. Interface

**Card (iOS).** PR #4577 (branch `ios/slab-cards`, open, not merged; its `build-and-test` check failed on
2026-12-08). In `apps/nuke-capture-ios/Sources/NukeCapture/TradingCard.swift`, `GradedFrame.label`:
- `bigNumber` (about line 2496) is the bottom-right large number. **It still prints the bid or ask**
  (`k.amountText`, wrapped in the price tap `k.price`). No grade field exists in the code yet.
- `CardPriceLabel` (top right of the label) prints the price label, and the cert line `CERT <8 chars>` with a
  barcode sits bottom left (`GradedSlab.cert`, `CardPrintImprint.swift`).
- `card_zone_datums` has no grade datum. The price zone owns `price`. PR #4588 drafts the `grade` zone row (not applied); its rule carries the as-of, public-scrutiny rule above.

So the grade needs: a grade datum with one owning zone on the label, a reader the app calls, and a designed
ungraded state. Where the price goes once the grade takes the big-number slot is a design decision for Skylar.

**Proposed DB home (proposal only, not applied):**
- `nuke_grade_formulas`: `formula_version` pk, definition, status (draft/active/retired), created_at.
- `nuke_vehicle_grades`: (`vehicle_id`, `formula_version`) pk, `status` (`graded`/`ungraded`), `grade` numeric
  null (null exactly when ungraded, enforced by a check), `grade_label`, `components` jsonb (per component:
  score, distinct independent origins, cited evidence ids, rule key), `input_fingerprint`, `computed_at`.
- A reader, for example `nuke_vehicle_grade_read(vehicle_id)`, that returns the active formula's row or ungraded.
- Written incrementally from changed evidence (a queue keyed by vehicle), not by row triggers on hot tables.
- Do not write onto `vehicles.quality_grade`. Leave `vehicle_grades` as it is until Skylar decides to retire it.

## 7. Constraints

- No extra Supabase compute, and never suggest increasing it. Keep new jobs small and skippable when idle.
- Every SQL statement under 55 s. Use samples or keyed lookups on big tables.
- Back up before any migration and give Skylar a heads-up in chat. Schema migrations are one of the few things
  that still need him.
- Never run or build on `scripts/deep-image-analysis-byok.mjs`.
- Never touch `_app_secrets`, and never print secrets.
- No vehicle merges or creations without approval.
- PRs open ready to merge and merge on green. Never force-push to main. Merging to main deploys.

## 8. Done means

1. A written formula: what the number means, its scale, its components, how independent origins are counted,
   and the rule for ungraded. Each component cites the tables and columns it reads.
2. Principle 7 is enforced in the reader: a vehicle with no public-scrutiny evidence returns `ungraded`; the same
   vehicle, after a qualifying lot or appearance is added, returns a grade with a newer as-of date. Test both, and test
   that changing only the listing source (Craigslist vs BaT) with the same evidence changes nothing.
3. A versioned, typed home for grade values with a component breakdown (section 6), applied only after backup
   and heads-up.
3. A validation table over the section 5 hard cases, showing the new grade, its components and its citations
   next to the current `vehicle_grades` number, with a one-line reason per case why the new result is right.
4. Checks that hold: copies of one listing do not raise the grade; a car with no independent evidence is
   ungraded; a labeled pre-1981 chassis number counts as identity evidence; every printed component opens its source.
5. The distribution is reported: share graded vs ungraded, and the spread of grades. A formula that puts nearly
   every car in one band, like today's 3.5–7.7 with median 4.2, is not done.
6. The iOS label reads the grade from the reader and shows the ungraded state, judged on Skylar's phone. Nothing
   ships to TestFlight until Skylar says the design is right.
