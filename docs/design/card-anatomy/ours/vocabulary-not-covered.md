# Our card vocabulary: not covered, and sources

No frame was run for the vocabulary sheets: every statement about what prints is read from code, and none is from a
simulator, a device or a screenshot. The source vocabulary, the other card (`NukeVehicleCard`) and the web renderer
were not reconciled. Look up here what was left out, what is unknown, and which files, rows and function bodies the
vocabulary sheets rest on.

Read: code at commit `2f3c49a7102269718cc067559d28fb061944f43a`; live rows and definitions on 2026-12-30, from about
22:57 to 23:43 AST.

## 13. Not covered, and unknown

- No frame was run. Every statement about what prints is read from code; none is from a simulator, a device or a
  screenshot. That includes the `counts` case in 5.4 ([vocabulary.md](vocabulary.md)) and the slab's behaviour.
- The live bodies of `private.record_my_research_batch` and of the functions behind `card_print_credit`,
  `card_lot_engagement_read` and `vehicle_card_production_evidence` were not read for vocabulary. The tier words of
  `vehicle_card_production_evidence` are taken from the rarity scale and from `vehicle_card_scarcity`.
- Private tables' rows were not read (`private.card_print_editions`, `card_print_runs`, `card_print_copies`,
  `research_card_panels`). The word `set_code` is taken from the brief.
- The source vocabulary was not reconciled: `card_venue_marks` (36 rows), `card_venue_inks` (14 rows), the Swift
  dictionary of venue marks and `organization_marks`. Nor were `card_foil_inks`, the make-mark eras or the county
  vocabulary.
- Not read line by line: `CardEmblem.swift`, `CardArtGate.swift`, `CardCounty.swift`, `CardPrintedFace.swift`,
  `CardSettingsRead.swift`, `ExploreCardSize.swift`, the two `.metal` shaders, and most of `CardFoil.swift`,
  `ExplorePagerCard.swift` and `ExploreBrowseGrid.swift` beyond the lines cited. A zone word used only there would be
  missing from table 3.2 ([vocabulary.md](vocabulary.md)); the grep for `zone("…")`, `prints("…")` and
  `card-zone-` covered all of `Sources`.
- `NukeVehicleCard` (the other card) and the web renderer were not reconciled. The web was checked only for the
  names of the zone tables and for `zone_key` (two files, the research history page and its test).
- The unmerged label-rename migration was read from its branch only; whether it will merge is unknown.
- Unknown: whether the readiness function or the requirement table is meant to gate printing on the phone. Today
  nothing on the phone reads either.
- Unknown: how many cars, if any, reach the parallel keys `superfractor` or `one_of_one`. Counting would need a scan
  of `vehicle_card_cohort`, which was outside the limits of this study.
- Reference cards are not covered here: see [`../reference/`](../reference/README.md).

## 14. Sources

Code, at commit `2f3c49a7102269718cc067559d28fb061944f43a` (unchanged at `db650482099089d62414e36fdf1784a3061a906f`,
except the brief, which is quoted from the newer commit); paths are relative to the repository root:
- `apps/nuke-capture-ios/Sources/NukeCapture/TradingCard.swift` (whole file), `CardMarks.swift`, `CardDoctrine.swift`,
  `CardCompact.swift`, `CardZoneMap.swift`, `CardProductionEvidence.swift`, `CardCabinets.swift`, `CardShowcase.swift`
  (whole files); `CardFoil.swift`, `CardPrintKit.swift`, `CardPrintImprint.swift`, `ExplorePagerCard.swift`,
  `ExploreBrowseGrid.swift`, `ExploreCardDrill.swift`, `ExploreSignals.swift`, `ExploreFeed.swift`,
  `DesignSystem.swift`, `Profile/ResearchActivity.swift`, `Debug/DebugCardHost.swift` (the lines cited)
- `apps/nuke-capture-ios/UnitTests/CardMarksTests.swift`, `UnitTests/CardCompactTests.swift`, and the UI tests named
  in section 3.2 ([vocabulary.md](vocabulary.md))
- `nuke_frontend/src/pages/settings/ResearchActivityPage.tsx`
- `supabase/migrations/20261205023128_personal_research_card_panel.sql`
- `supabase/drafts/card-zone-grade/001_card_zone_grade.sql`, `docs/features/nuke-grade/HANDOFF.md`
- `docs/PRODUCT_BRIEF.md`, `AGENTS.md`
- read from an unmerged branch with `git show`, not from main:
  `origin/fix/db-guest-safety-1225:supabase/migrations/20261225090510_plain_shelf_names.sql`

Live rows and live definitions, read on 2026-12-30 (AST):
- `docs/design/card-anatomy/backend/live/rows/` (rows, 23:01:15 to 23:01:31)
- `docs/design/card-anatomy/backend/live/functions/` (function bodies, about 22:58):
  `vehicle_card_face.sql`, `vehicle_card_face_fold_compute.sql`, `card_cohort_fold_run.sql`, `vehicle_card_foil.sql`,
  `vehicle_card_scarcity.sql`, `card_cohort.sql`, `card_cohorts_with_current_production.sql`, `card_cabinets.sql`,
  `card_cabinets_count.sql`, `card_zone_readiness.sql`, `card_zone_coverage.sql`,
  `card_frame_layers_zone_check.sql`
- `docs/design/card-anatomy/backend/live/tables.json` (constraints, 22:57:25)
- five further SELECTs on production, 23:42:55 to 23:43:33: the catalog's zone columns, the
  film zone constraints and keys, the zone-key matrix, and the frame, tier, parallel, rarity, point, state, palette,
  density, cabinet, type-role and foil-set rows

