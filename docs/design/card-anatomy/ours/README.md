# Our card: the face

Every printed card on the Cars tab is drawn by the phone from one feed row and up to four batch reads. This folder takes that drawing apart: the layers from
back to front, each of the six frames and the slab zone by zone, every state a zone can be in with the condition that selects it, and the list of
what the Swift decides that no rule row decides. It says what the code does. It does not say what the card should do.

Read: card sources at commit `2f3c49a71`, the main branch as of 22:29 AST on 2026-12-30; live rule rows on 2026-12-30 between 23:01 and 23:35 AST.
No card source changed between that commit and `db6504820`, the main branch at 23:47 AST. Nothing was run on a phone or in a simulator.

| Section | File | Holds |
|---|---|---|
| 1 | this file | size: the unit, the three steps, which body draws |
| 2 | [layer-stack.md](layer-stack.md) | the layers back to front, for an ordinary frame and for the slab |
| 3 | [shared-parts.md](shared-parts.md) | the parts every frame draws with: taps, state, clock, marks, price, analysis, specs, activity, set line, art window, strip |
| 4 | [frames/](frames/README.md) | creature, battle, stages, tech, house, arcane, the slab and the compact body, zone by zone |
| 4.9, 4.10 | [zone-panel.md](zone-panel.md) | the panel a tap opens, and what surrounds the card |
| 5 | [type.md](type.md) | every size of type and what the floor does to it |
| 6 | [zone-states.md](zone-states.md) | every state of every zone and its condition |
| 7 | [zones.md](zones.md) | the zone keys, and which frame draws which |
| 8 | [rule-rows.md](rule-rows.md) | the rule rows and readers the face depends on |
| 9 | [decided-in-swift.md](decided-in-swift.md) | what the phone decides that no row decides |
| 10 | [face-disagreements.md](face-disagreements.md) | where code, rows and comments disagree |
| 11 | [face-not-covered.md](face-not-covered.md) | what was not covered, and what is unknown |
| vocabulary | [vocabulary.md](vocabulary.md) | every key for a zone, frame, state, tier, step and case, in every place that names it |

## 0. How to read this folder

### 0.1 How each fact is known

| Label | Meaning |
|---|---|
| `FILE:line` | Read in code at commit `2f3c49a71`. This is the default: a statement with a file and line and no other label was read in code. |
| [row] | A rule row read directly from production for this study (project `qkgaybvrernstplzjaam`, SELECT only). The table and the AST read time are given. |
| [registry] | A row or a live function body in the copy kept in [../backend/live/](../backend/live/README.md). Rows were read at 23:01 AST on 2026-12-30. |
| [computed] | Arithmetic from constants in the code. Nothing was measured on a device. |
| [counted] | A script counted it in the files at this commit. |
| [not observed] | Would need a phone, a simulator or a screenshot. None was used. |
| [from memory] | How SwiftUI behaves, not something the repository states. Used in three places, each marked: which of two nested `.font` modifiers applies (3.5), whether a fixed-size system font follows the Dynamic Type setting (5.1), and that a view's `.offset` does not move its layout frame (4.2). |

Where a value is not known it says "unknown".

### 0.2 File abbreviations

All under `apps/nuke-capture-ios/Sources/NukeCapture/`.

| Short | File | Short | File |
|---|---|---|---|
| TC | TradingCard.swift | EP | ExplorePagerCard.swift |
| CC | CardCompact.swift | EG | ExploreBrowseGrid.swift |
| CM | CardMarks.swift | ES | ExploreCardSize.swift |
| CD | CardDoctrine.swift | ED | ExploreCardDrill.swift |
| PK | CardPrintKit.swift | EF | ExploreFeed.swift |
| PI | CardPrintImprint.swift | ER | ExplorePriceRail.swift |
| CS | CardShowcase.swift | EX | ExplorePages.swift |
| CF | CardFoil.swift | MI | MakeIdentityView.swift |
| ZM | CardZoneMap.swift | MF | MarkFinish.swift |
| PE | CardProductionEvidence.swift | DS | DesignSystem.swift |
| AG | CardArtGate.swift | PF | CardPrintedFace.swift |
| VA | VehicleIdentityArtwork.swift | | |

### 0.3 What was counted, and how

- Type: a script parsed every `font(` call that goes through `CardKit.font`: 115 call sites with a number for the size, 27 more whose size is a
  variable, 31 distinct literal sizes from 1.1 to 8.2 mm. Section 5.
- Zones: a script listed every literal key passed to `zone(` and `prints(`. Section 7.
- Readers: a search of `Sources` for every rule table name and reader name found seven tables read directly and eleven readers. Section 8.1.
- Rule rows: the rows read directly and the copies in `backend/live/rows/` were compared by script and are equal for `card_zone_palettes` (14),
  `card_state_marks` (5), `card_venue_inks` (14) and `card_density_steps` (3).
- The slab's guard: 38 clauses at the top level, then a switch. Section 6.6.

## 1. Size: the unit, the steps and which body draws

Everything on the face is sized in millimetres times one number, `u` (points per millimetre). `u` decides the type
floor, which zones print and which of two bodies draws. So size comes first.

### 1.1 The container and the unit

- The card sits in a clear box held to 63:88 (`TC:607-608`).
- For the six ordinary frames the box is split in two: the face above and a publisher strip below
  (`TC:640-676`). `CardImprintLayout` (`PI:63-81`) does the split:
  - `stripHeight = min(h, min(24, max(17, w * 0.051)))` in points (`PI:65`).
  - `faceWidth = max(0, min(w, (h - stripHeight) * 63 / 88))` (`PI:66`).
  - `labelWidth = min(faceWidth, max(118, faceWidth * 0.60))` (`PI:67`). This is the strip's tappable imprint label.
  - `corner = faceWidth * 3.2 / 63` (`PI:68`).
- `u = faceWidth / 63` for the six ordinary frames, and `u = min(w / 63, h / 88)` for the slab (`TC:614`). The slab
  has no strip under it.
- The face is drawn `faceWidth` wide and `88 u` tall (`TC:657`), the strip `faceWidth` wide and `stripHeight` tall
  (`TC:673`), and the pair is centred in the box (`TC:680`).

So the face is narrower than its box. [computed] For a box `W` wide, `faceWidth = W - stripHeight * 63/88`, and
`u = W/63 - stripHeight/88`. The comment at `ES:9` still says "TradingCard's `u = width / 63`". That is true only
for the slab.

### 1.2 Sizes that occur [computed; not observed]

Life size comes from `ES:15-26`: 460 ppi for a 3x iPhone, 326 ppi for a 2x iPhone, 264 ppi for an iPad, divided by the
screen scale and by 25.4. A 3x iPhone gives 6.037 pt per mm, so a life-size box is 380.3 pt wide.

| Where | Box width W (pt) | Strip (pt) | Face width (pt) | u (pt/mm) | Step | Body for creature, battle, stages, house, arcane |
|---|---|---|---|---|---|---|
| Life size, 3x iPhone, room for it | 380.3 | 19.4 | 366.4 | 5.816 | full | the frame's own layout |
| One across, viewport 402 pt wide | 370 at most | 18.9 | 356.5 | 5.659 | full | the frame's own layout |
| One across, viewport 393 pt wide | 361 at most | 18.4 | 347.8 | 5.521 | full | the frame's own layout |
| "Every card frame" gallery (`TC:2965`) | 300 | 17 | 287.8 | 4.569 | mid | compact body |
| Two across, viewport 402 pt wide | 189 | 17 | 176.8 | 2.807 | thumb | compact body |
| Two across, viewport 393 pt wide | 184.5 | 17 | 172.3 | 2.735 | thumb | compact body |
| Slab at life size, 3x iPhone | 380.3 | none | 380.3 | 6.037 | full | slab, full label |
| Slab, viewport 393 pt wide | 361 | none | 361 | 5.730 | full | slab, full label |

- One-across width is `min(life, box.width, box.height * 63/88)` (`ES:37-41`). The box is the viewport less
  `2 * NukeSpace.lg` (16 pt each side) wide, and the viewport height less the header height, `NukeSpace.sm` and
  `NukeSpace.lg` tall (`EF:760-763`). When the actions cannot sit beside the card, the box loses 52 pt of height
  first (`EP:495-502`, `ES:31`). The header height was not established, so the true one-across width on a given
  phone is unknown; the table gives the ceiling.
- A "life-size" card is therefore drawn with a face 366.4 pt wide, not 380.3 pt. The 63 mm face measures about
  60.7 mm on the glass. [computed]
- Two-across cell width is `(width - 3 * 8) / 2` (`EG:17-89`, gap 8).
- The grid's smallest allowed size (`ExploreBrowseFloor`, `EG:94-109`, 2.86 built in) is compared with cell width
  divided by 63, not with the face's `u`. At two across on a 393 pt viewport the cell is 2.93 pt/mm wide and the
  face's `u` is 2.735. [computed]
- The gallery draws every frame at a fixed 300 pt box. That gives `u` 4.569, just under the full step's 4.6, so
  five of the seven frames in the gallery draw the compact body, not their own layout. [computed]
- For the full step the box must be at least 302.0 pt wide (face 289.8 pt). For the mid step, at least 239.0 pt
  (face 226.8 pt). [computed]

### 1.3 The steps (which zones print)

- `CardKit.densityStep` picks the step with the largest `min_pt_per_mm` that `u` meets (`CD:357-361`, `CD:377`).
- `CardKit.prints(zone)` is true when the zone's rank is at or under the step's `max_density_rank`. A zone with no
  rank counts as rank 9, so it prints only at the full step (`CD:379`).
- `CardKit.printsEveryZone` is true when the step's `max_density_rank` is at or above the highest rank in the
  doctrine (`CC:20`).
- The phone starts from a built-in copy (`CD:364-372`) and replaces it only when both tables answer (`CD:343-354`).

[row: `card_density_steps`, all 3 rows, read 23:34:44 AST 2026-12-30]

| step_key | min_pt_per_mm | max_density_rank | compact_analysis | proven_min_pt_per_mm |
|---|---|---|---|---|
| full | 4.6 | 9 | false | null |
| mid | 3.6 | 5 | false | null |
| thumb | 0 | 2 | true | 2.86 |

[row: `card_zone_doctrine`, all 13 rows, none retired, read 23:34:44 AST 2026-12-30]. The phone reads only
`zone_key`, `density_rank` and `photo_fit` (`CD:325-334`).

| zone_key | density_rank | Prints at | tap (row text; the phone does not read it) | absence (row text; the phone does not read it) |
|---|---|---|---|---|
| art (photo_fit "fit") | 1 | thumb, mid, full | gallery | print_unknown |
| name | 1 | thumb, mid, full | profile | print_unknown |
| price | 1 | thumb, mid, full | price sheet | print_unknown |
| source | 1 | thumb, mid, full | source sheet | print_unknown |
| state | 1 | thumb, mid, full | state panel | print_unknown |
| analysis | 2 | thumb, mid, full | why sheet | print_unknown |
| engagement | 3 | mid, full | activity panel | yield |
| figure | 3 | mid, full | field panel | omit |
| make | 4 | mid, full | make panel | omit |
| location | 5 | mid, full | county map | omit |
| specs | 6 | full | specs panel | omit |
| set | 7 | full | set panel | omit |
| imprint | 8 | full | imprint panel | omit |

- The built-in copy has 12 ranks and no `imprint` (`CD:370-371`). With either copy only the full step prints every
  zone.
- The Swift also calls `prints("flavor")` and `prints("info")`. Neither has a row, so both print only at the full
  step (`CD:379`).
- The Swift never calls `prints("price")`, `prints("art")`, `prints("state")`, `prints("name")` or
  `prints("imprint")`. Those five zones are drawn without asking. (grep)

### 1.4 Which body draws

`TC:643-655`:

- If `!kit.printsEveryZone && !frame.flowsItself`, the face is `CardCompactBody` (section 4.8).
- Otherwise the frame's own struct draws.
- `flowsItself` is true for tech and graded only (`CC:26`). Tech draws its own layout at every size and gates its
  zones itself. Graded draws the slab at every size and swaps its label (section 4.7).

So the frame's own full layout appears for creature, battle, stages, house and arcane only at the full step.
