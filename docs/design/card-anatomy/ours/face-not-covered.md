# Our card: what the face study did not cover

What this study of the face did not read, did not run, and could not establish.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 11. Not covered, and unknown

### 11.1 Not covered

| What | Why it matters | State |
|---|---|---|
| A device, a simulator or a screenshot | Every size, box and "prints" statement here is from the code. Overlap, truncation and wrapping at the type floor are not observed. | Not used |
| The live bodies of `vehicle_card_foil`, `card_cohort`, `card_cohort_fold_run`, `card_lot_engagement_read`, `card_print_credit` and `vehicle_card_production_evidence` | They decide the foil recipe, the make's ink, the cohort and the engagement the face prints. This folder says only what the Swift decodes from them. | Read in the backend sheets, not here: [`../backend/README.md`](../backend/README.md) |
| The live body of `vehicle_identity_artwork_batch`, and what makes a row `managed` | It decides whether a card's make prints as an image, a chrome wordmark or plain text (3.5). | Not read. It is not in the copy of live bodies |
| The rows of `card_dress_points`, `card_foil_sets`, `card_foil_parallels`, `card_foil_inks`, `card_design_imprints`, `card_price_points` and `card_market_price_quantiles` | They are the triggers behind the cabinet and the foil. | Read in the backend sheets: [`../backend/cohort-score.md`](../backend/cohort-score.md), [`../backend/rarity.md`](../backend/rarity.md), [`../backend/foil.md`](../backend/foil.md) |
| `CardFoil.metal` and `CardPrint.metal` | The shaders draw the foil, the grain and the field screen. This folder gives the arguments the Swift passes, not the shader maths. | Not dissected |
| The sheets a tap opens: the source sheet, the clock sheet, the bid sheet, the county sheet, the price evidence and the profile | A zone sheet may want what its door shows. | Only that they open, and from which key |
| `ExploreFilterBar.swift`, and `ExploreGlassCard.swift` beyond lines 15 to 34 | The "Liquid Glass cards" switch and the Filters sheet. | Not read |
| `NukeVehicleCard` | The other card in the app. | Not read |
| `LiveBoard.swift`, `LiveHouses.swift`, `CapturedListings.swift` beyond the lines cited | How the feed row's band, position and qualifiers are decoded. | Not read |
| The debug hosts, the previews and the tests | They show which states the authors exercise. | Only the single lines cited |
| The make marks' vector files | Which makes pass as vectors at the card's mark heights depends on each file's stroke widths. | Not measured |
| The iPad and landscape layouts | Beyond the thresholds in 4.10. | Not read further |

### 11.2 Unknown

- **The true one-across width on a given phone.** It depends on the Cars tab's header height, which was not
  established. Section 1.2 gives the ceiling.
- **Whether any card is drawn in the arcane frame without a pin.** The saved rows say no: arcane has weight 0 in
  `card_frames` and no dress tier names it (8.8). What remains unknown is whether the cohort fold can write a frame
  key outside its tier's list; its body was not read. The "Card frame" menu can pin arcane.
- **Whether a retired doctrine row would reach the phone.** The read does not filter on `retired_at` (`CD:331-332`);
  the table's policies, which could hide such a row, were not read.
- **How often a card's make prints as plain text.** It does until the artwork read lands, and whenever the read
  gives no usable row or a managed row with no selected make (3.5). The share of cards in each case depends on the
  reader's rows, which were not read.
- **Whether the grid's foil moves with the phone.** The code's default says it does (10.1). Not observed.
- **Whether "Opens at" prints twice on a card** (10.7), and whether the two notches show (10.7). Not observed.
- **Whether the unread columns are meant to be read** (the doctrine's shape, overflow, absence and tap; the
  palettes' texture and gradient; `card_type_roles`). The rows exist and the phone ignores them. Nothing in the
  code says which side is the intended one.
- **What the Metal shaders draw for each foil pattern.** The recipe's `pattern` number is passed through
  (`CF:351-352`); what each number looks like is in the shader.
