# Our card: decisions made in Swift, not by a rule row

What a generative structure would have to move into data: every decision about the card that lives in Swift, with the rule row that covers the same
ground, if there is one. The largest is geometry. Every box of every frame is a literal in the code.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 9. Decisions made in Swift, not by a rule row

Each item is decided by code on the phone. Where a rule row covers the same ground and is not read, the last
column says so. This is the list a generative structure would have to move into data.

### 9.1 Geometry and layout

| Decision | Where | Row that covers the same ground |
|---|---|---|
| Every box, padding, spacing, corner, shape and stacking order of every frame | `TC:1068-2737`, `CC:112-456` | `card_frame_layers` holds a box per layer for six frames. The phone uses the rows only for the zone-map overlay, the gallery's list and the compact body's block order. |
| The card's size: 63 x 88 mm; the ppi table (pad 264, phone at 3x 460, else 326); life size or the largest whole card | `ES:10-41` | none |
| The imprint strip's height `clamp(0.051 W, 17, 24)`, the label's width `max(118, 0.60 face)`, the face corner 3.2 mm | `PI:63-71` | The `*` row `publisher_imprint` gives a box (0, 84.8, 63, 3.2) that the Swift does not use: the strip sits under the 88 mm face (`PI:75-77`). |
| The slab's measures: rim 1.3, label 12.5, gap 1.0, well pad 1.0, well radius 1.9, card radius 1.6, block radius 2.6, card border 1.3, name line 4.6, stat row 6.2 (mm) | `PI:129-152` | none: no `graded` rows exist |
| The compact body's art floor (16 mm) and its board, style, name plate and price panel per frame | `CC:118`, `CC:161-242`, `CC:288-309`, `CC:418-435` | none |
| Tech's three layouts by step and its art height | `TC:1868-1974`, `TC:2037-2117` | none |
| House's shift `dy` 10.4 mm when the lower row is empty | `TC:2213` | none |
| The grid: gap 8 pt, cell width, the smallest cell (built-in 2.86 pt/mm, else the least `proven_min_pt_per_mm`) | `EG:17-109` | `card_density_steps.proven_min_pt_per_mm` (read) |
| The action placement thresholds: 64 pt beside, 52 pt beneath, 240 pt for the back | `ES:29-33` | none |
| The drop shadow under the one-across card: black 0.18, radius 8, y 4 | `EP:556` | none |
| The slab's two shadows (black 0.55 radius 1.5 y 2; black 0.5 radius 12 y 12), its bevel strokes and glare stops | `PI:93-103`, `PI:116-121` | none |

### 9.2 Type

| Decision | Where | Row that covers the same ground |
|---|---|---|
| All 115 literal sizes and 27 computed ones, each with its weight, width and design | section 5 | `card_type_roles` holds nine roles. No Swift file reads it (8.6). |
| The floor, 10.5 pt | `TC:873` | none |
| Which texts may shrink, and how far (`minimumScaleFactor`, 64 uses from 0.4 to 0.9; 22 of them 0.85) | per site | `card_type_roles.min_scale`, 0.8 to 0.9, unread; `card_zone_doctrine.overflow`, unread |
| Uppercase or as written, and monospaced digits or not, per site | per site | `card_type_roles.letter_case` and `digits`, unread |
| The font family: the system font in four designs | `TC:871-876` | none |

### 9.3 Colour and material

Fixed inks, typed as RGB in Swift. Hex is converted from it and rounded. [computed]

| Ink | RGB in code | Hex | Where | Used for |
|---|---|---|---|---|
| `CardInk.black` | 0.105, 0.098, 0.094 | #1B1918 | `PK:16` | Rich black: the dark type and outlines on light stock |
| `CardInk.paper` | 0.972, 0.962, 0.938 | #F8F5EF | `PK:18` | The stock of creature and house; the set mark's badge |
| `CardInk.parchment` | 0.948, 0.927, 0.88 | #F2ECE0 | `PK:20` | Text boxes: creature's (`TC:1194`), stages' (`TC:1848`) and arcane's (`TC:2489`), and the compact body's price panels (`CC:427`, `CC:433`) |
| `CardInk.core` | 0.9, 0.89, 0.86 | #E6E3DB | `PK:22` | The board's core, as the stroke around the card's edge in the varnish layer (`PK:227`) |
| `CardInk.silverHi` | 0.96, 0.965, 0.97 | #F5F6F7 | `PK:23` | Silver metal, highlight |
| `CardInk.silver` | 0.74, 0.75, 0.77 | #BDBFC4 | `PK:24` | Silver metal, middle |
| `CardInk.silverLo` | 0.42, 0.43, 0.46 | #6B6E75 | `PK:25` | Silver metal, shade |
| `CardInk.goldHi` | 0.98, 0.9, 0.62 | #FAE69E | `PK:26` | Gold metal, highlight |
| `CardInk.gold` | 0.8, 0.64, 0.3 | #CCA34C | `PK:27` | Gold metal, middle |
| `CardInk.goldLo` | 0.45, 0.33, 0.12 | #73541F | `PK:28` | Gold metal, shade |
| `CardInk.clockRed` | 0.74, 0.1, 0.07 | #BD1A12 | `PK:30` | Creature's headline figure (`TC:1121`) and house's clock (`TC:2257`) |
| `CardInk.clockRedLight` | 1, 0.45, 0.34 | #FF7357 | `PK:31` | Set only in battle's compact style (`CC:230`), in a field nothing reads (10.3) |
| `CardInk.night` | 0.055, 0.058, 0.075 | #0E0F13 | `PK:33` | The stock of battle, stages, tech, arcane and the slab |
| `GradedSlab.labelPaper` | 0.976, 0.969, 0.949 | #F9F7F2 | `PI:160` | The slab label's paper |
| `GradedSlab.labelInk` | 0.067, 0.067, 0.067 | #111111 | `PI:161` | The slab label's type |
| `GradedSlab.labelMuted` | 0.42, 0.4, 0.37 | #6B665E | `PI:162` | The slab label's captions |
| `GradedSlab.labelRule` | 0.85, 0.83, 0.78 | #D9D4C7 | `PI:163` | The slab label's rules |
| `GradedSlab.liveRed` | 0.816, 0.125, 0.122 | #D0201F | `PI:164` | The slab label's state and clock |
| `GradedSlab.face` | 0.059, 0.059, 0.063 | #0F0F10 | `PI:184` | The face of the card in the well (`TC:2683`), inside the foil border (`TC:2686`) |
| `GradedSlab.goldHi` | 0.91, 0.79, 0.47 | #E8C978 | `PI:185` | The year on the card in the well (`TC:2698`) |
| `GradedSlab.goldLine` | 0.722, 0.573, 0.227 | #B8923A | `PI:186` | The 0.5 pt rules and the spec dividers on the card in the well (`TC:2661`, `TC:2663`, `TC:2724`) |
| `GradedSlab.goldInk` | 0.788, 0.647, 0.306 | #C9A54E | `PI:187` | The labels of the engagement cells and the specs on the card in the well (`TC:2672`, `TC:2727`) |
| `print.ink default` | 0.75, 0.78, 0.8 | #BFC7CC | `TC:497` | The make's ink when the foil row gives none |

- The slab label's holographic strip is six fixed stops, top to bottom (`PI:165-168`): #D9C27A, #F5EDC7, #9ED4E8, #D6B8F0, #F2E3A6, #BA9945.
- The foil border of the card in the well is seven fixed stops, top left to bottom right (`PI:179-183`): #7A591C, #E8D48F, #B58A33, #FFF2BF, #A8822B, #EBD499, #7D5C1F.
- Metal is silver or gold by `foil.gold > 0.3` or a tier of grail or one-off (`PK:47-50`); a metal tinted by the
  make's ink mixes 0.7 toward white, 0.25 toward white and 0.5 toward black (`PK:42-44`).
- The stock per frame (`TC:325-331`) and the light or dark scheme per frame (`TC:714`).
- Where the venue's ink replaces the make's (`TC:2795`), and where it does not (house, the compact body).
- Every mix amount in section 4 (for example "the field ink mixed 0.35 toward black").
- The grain on plates (mottle, tooth and seed per call) and the three Metal shaders' constants (`PK`,
  `CardPrint.metal`). `card_zone_palettes.texture` and `gradient` name a texture and a gradient per state and are
  not read.
- What the rows do decide: the state plate's fill, ink and accent; the band accent; the venue's ink; the foil
  recipe and the make's ink (from `vehicle_card_foil`).

### 9.4 Which frame, which body, which lots get the slab

| Decision | Where | Row that covers the same ground |
|---|---|---|
| The frame a card draws in: the pin (`nuke.card.frame.v2`), else the slab when a showcase exists, else the face row's `frameKey`, else house | `TC:355-362` | The server picks `frameKey` (`vehicle_card_face`). The pin, the slab and the house fallback are Swift's. |
| The house frame holds the card until the face row is read, and stands in when the row names `graded` or an unknown key | `TC:360` | none |
| An environment variable `NUKE_DEBUG_CARD_FRAME` overrides the pin; the read is not inside `#if DEBUG` | `TC:356` | none |
| Which lots get the slab: a guard of 38 clauses, then a switch (17 rows in 6.6) | `CS:18-49` (section 6.6) | none. The cohort row (`card_cohort`) supplies the cabinet and dress tier the last test reads (`CS:41`). |
| Below the full step five frames draw one shared body; tech and the slab draw themselves | `TC:643`, `CC:26` | The step and the ranks come from rows; the swap is Swift's. |
| The slab's label swaps to its compact form below the full step | `TC:2514` | none |
| The compact body's block order falls back to a built-in order per frame | `CC:60-66` | `card_frame_layers` (read) |
| The frame names shown in the menu, "Nuke" for house and "Slab preview" for the slab | `TC:333-343` | `card_frames.name` ("Nuke" for house); the face row's `frame_name` is decoded and never used (`TC:42`, `TC:91`) |

### 9.5 State, wording and thresholds

| Decision | Where | Row that covers the same ground |
|---|---|---|
| The five state keys and their order of tests | `CM:108-116` | `card_state_marks.rule` says the same in words; the phone does not parse it |
| `final_day`: under 24 hours left | `CD:150-155` | The palette row exists; the 24 hours are Swift's |
| The price label's words and the last-hour rule (3,600 s) | `EF:1498-1506`, `EF:187`, `EF:208` | none |
| The amount's words: "No price listed", "No bids yet", "Amount unavailable", "Opens at …" | `TC:464-468`, `TC:947`, `EF:92-98` | none |
| The clock's words and its 900 s grace | `EF:1561-1568` | none |
| The analysis: which reader wins (estimate, then band, then sold bracket), its validity tests, the bar's 0.9 and 1.1 margins | `CM:186-216` | none |
| The position tests and the eight verdict sentences | `CD:172-202` | The accent per position is a row; the tests and words are Swift's |
| The phrase rules and the comparable-asks threshold | `TC:472-478`, `ER:60-74`, `ED:172-182` | none |
| "Low ask": 74 pt of room and the tests in 6.3 | `TC:665-671`, `CS:87-121` | none |
| The headline prints only when its label is "HP" | `TC:411-414` | The server also sends L, CI, CYL and YR |
| Which specs print and in what order: the reader's order; claims replace Drive, Trans, Color, Inside, Fuel, Body in that order | `TC:437-444` | none |
| Creature's stat band takes only Engine, Trans, Drive, Miles, Title, Color, Cond, three at most | `TC:1310-1312` | none |
| The slab's spec order Miles, Trans, Engine, Color; a spec the name already says is dropped | `PI:198-208` | none |
| Placeholder words that print nothing: unspecified, unknown, n/a, na, none, not specified, a dash | `TC:459-462` | none |
| On a classified: a title spec that differs from the ad's own title status is hidden; when the ad's condition reads "no engine or transmission", the Engine, Trans, Cyl, Drive, Fuel and Cond specs are hidden | `TC:416-425`, `CS:78-80` | none |
| Miles hidden when the listing has an odometer note | `TC:429-431` | none |
| The make mark's form thresholds and the 16 pt tilt threshold | `MF:176-228`, `MF:116` | none |
| The bundled wordmarks: 34 makes, 13 with a first year | `apps/nuke-capture-ios/Resources/MakeIdentity/make-wordmarks.json`, `apps/nuke-capture-ios/Resources/MakeWordmarkEras/make-wordmark-eras.json` (3.5) | Identity artwork comes first when present |
| Which make and model artwork a card may show: the row guards, the slot guard, the catalogue's row rule, the image checks, and when the bundled wordmark is allowed | `VA:74-88`, `VA:167-212`, `VA:346-359`, `CM:316` (3.5) | none read by the phone. The reader's row supplies the bindings; the catalogue is a bundled file of 37 rows. |
| The production tier's glyphs and which tiers are gold | `PE:11-37` | [registry, read 23:01:25 AST] `card_production_rarity_scale` (6 rows) names a mark per tier: one dot, one diamond, one star, two silver stars, three gold stars, a 1 in a gold rosette. The Swift's `switch` draws the same six and does not read the table. The tier itself arrives on the foil row (`TC:502-506`). |
| The grade: 1 to 10, rounded to a half; never set today | `PI:190-194`, `TC:377-379` | none |
| The slab's ID: the vehicle id's first eight characters | `PI:216-218` | none |
| The design key `nuke-frame-2026-v1` and the built-in notice "Card design © 2026 NUKE LTD" | `PI:8`, `PI:40` | `card_print_credit` (read only with a copy id or an open imprint panel) |

### 9.6 Taps

| Decision | Where | Row that covers the same ground |
|---|---|---|
| The route of each of the 28 keys | `CM:50-62` | `card_zone_doctrine.tap` names a target per doctrine zone ("gallery", "why sheet", "county map", …) and is not read |
| The fallbacks when a door is not wired | `TC:775-796` | none |
| The zones each frame may draw | `CM:68-81` | `card_frame_zones` has rows per frame; the phone does not derive the set from them |
| The panel's titles and source words | `TC:3083-3120` | none |
| Which source block a zone shows | `TC:3207-3231` | none |
| In the grid the whole cell is one tap | `EG:347-350` | none |

### 9.7 Photo, foil and motion

| Decision | Where | Row that covers the same ground |
|---|---|---|
| A photo is never drawn larger than one point per pixel | `AG:165-172` | none |
| The art gate: window aspect 1, 480 px minimum, margin 0.06, edge guard 0.01, request width 1080, decode limit 1280, the view ranking | `AG:11-30`, `AG:121-122` | none |
| Whole photo or cover | `CD:386-401` | `card_zone_doctrine.photo_fit` (read; "fit") |
| Foil: no foil for `base` or `none`; rest light (-0.35, -0.5); 30 Hz (15 Hz warm); deadband 0.015; smoothing 0.39; stops when paused, under Low Power, or at a serious thermal state | `CF:202-250`, `CF:347-349` | The recipe's numbers come from `vehicle_card_foil` |
| Starlight: 0.4 at 72 hours or more, to 1.0 at the close | `CF:100-108` | none |
| Motion: the panel uses 180 ms `timingCurve(0.16, 1, 0.3, 1)`; the page bar 150 ms ease-out; the price button 120 ms ease-out | `ExploreGlassCard.swift:27`; `EP:923`; `EF:1553` | none |
| Haptic on every zone tap: a medium impact at 0.8 | `TC:809`, `Haptics.swift:45-48` | none |

### 9.8 Reads

| Decision | Where |
|---|---|
| Calls made within 40 ms are sent as one read of up to 200 ids; an answer is cached for an hour; a failed chunk is skipped | `TC:184-300` |
| A rule table is read once per launch; a failed or empty read is not repeated for 600 s; the built-in copy draws meanwhile | `CardSettingsRead.swift:9-41` |
| Steps and ranks are replaced together or not at all | `CD:350-354` |
| The engagement row is read only for a live lot; the cohort for every card | `TC:727-731` |
| The cohort and engagement rows that decide the slab are read only for a live lot whose face frame is tech | `EP:464-476`, `EG:362-374` |
| The print credit is read only with a copy id or an open imprint panel | `TC:586-589` |
| The identity artwork is read only for an item with a vehicle id, a year, a make and a model; in batches of 40, cached 45 s, and again every 60 s while the card is mounted | `TC:594-596`, `VA:223`, `VA:262-276` |

### 9.9 Rows the database holds that the phone does not read

| Table or column | Rows | What it says | Evidence it is unread |
|---|---|---|---|
| `card_type_roles` | 9 | Type roles: size, weight, width, digits, case, minimum scale | No match for the table's name in `Sources` |
| `card_zone_datums` | 34 | Which data each doctrine zone owns | Named only in comments (`TC:410`, `TC:1304`, `CD:8`) |
| `card_zone_requirements` | 31 | What each zone needs before it can print, with source and freshness | No match in `Sources` |
| `card_venue_marks` | 36 | Venue label to mark file | No match in `Sources` |
| `card_zone_doctrine`: tap, absence, shape, overflow, yields_to, label_role, value_role, palette_key, purpose_class, capacity_lines, capacity_figures, purpose, rule | 13 | The zone's doctrine beyond its rank | The select names three columns (`CD:331-332`) |
| `card_zone_palettes`: texture, gradient; the rows `band/hot`, `band/cold`, `cell/stock` | 14 | Texture and gradient per case; three more cases | The select names five columns (`CD:121`); no call names the three cases |
| `card_frame_layers`: the boxes, as geometry | 97 live | A box per layer | Read only by the zone map and the compact order (`ZM:24-28`, `CC:49-56`) |
| `card_frames` | 6 | Frame name, school, weight | No direct read by the phone. The server's `vehicle_card_face` reads it for the hash pick and to check the dress frame ([registry] `functions/vehicle_card_face.sql`, lines 11 to 16 and 54) |
| Face row: `frame_name`, `frame_rule`; the headline labels L, CI, CYL, YR; `photos`, `seen`, the VIN count | per car | | Decoded; the first two never used; the labels never printed; the counts shown only in the `counts` panel (`TC:175-181`, `TC:3249`) |
| Cohort row: `cohort_label`, `cohort_key`, `points_total` | per car | The set the data places the car in | Decoded (`CD:415-434`); only `cabinet`, `cabinetLabel`, `dressTier`, `points` and `asOf` are used (`PK:243`, `CS:26-48`) |

[registry, read 23:01:15 AST, for the row counts of the first four tables]
