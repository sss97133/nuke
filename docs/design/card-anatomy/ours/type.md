# Our card: the type system

Every size on the face is written in millimetres of the card, turned into points by one helper, and held to a floor of 10.5 pt. At life size any type of
1.8 mm or less draws at that floor. Look here for each call site, what the floor does at each card size, and how the price is set in each frame.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 5. The type system

### 5.1 The unit, the helper and the floor

- `u` is points per millimetre of the drawn face (section 1.1). Every type size in the frames is written in
  millimetres of the 63 x 88 card.
- One helper turns a size into a font (`TC:871-876`):
  `Font.system(size: max(size * u, 10.5), weight:, design:).width(width)`, with italic on request.
- **The floor is 10.5 pt.** Any size that would draw under 10.5 pt draws at 10.5 pt. The helper's comment says
  "never under 11 pt" (`TC:870`); the code says 10.5.
- In card millimetres the floor is `10.5 / u`: 1.805 mm at life size, 2.30 mm in the gallery, 3.74 mm at two across.
- There is no ceiling and no step between sizes. A size above the floor scales in proportion with the card.
- The face is always SF (the system font): default, rounded, serif or monospaced design; standard, condensed or
  expanded width. No custom font file is used by any frame. (grep of `Font.custom` in the card files: none found
  in the earlier full read)
- The helper builds a fixed-size font, not a text style. [from memory: a fixed-size system font does not follow
  the user's Dynamic Type setting; not observed]
- Many texts also carry `minimumScaleFactor` (0.4 to 0.85). SwiftUI may then draw a line smaller than its font to
  make it fit, and that can take it under the 10.5 pt floor. Section 4 gives the factor where one is set.

### 5.2 The call sites

[counted]

- 115 calls pass a number for the size: 101 in TC, 11 in CC, 3 in CD.
- 27 more pass a variable or an expression: 23 in TC, 3 in CM, 1 in CC. They are the shared helpers (state plate,
  band block, analysis line, spec line, claims line, make fallback) and the amounts, whose size depends on whether
  there is a number.
- The 115 use 31 distinct sizes, from 1.1 mm to 8.2 mm.
- Weights: semibold 28, bold 27, heavy 26, black 19, regular 10, medium 5.
- Design: default 90, serif 13 (arcane), rounded 3 (creature), monospaced 1 (the slab's ID), and 8 that take the
  compact body's per-frame design.
- Width: standard 58, condensed 38, expanded 18, and 1 that takes the compact body's per-frame width.
- Italic: 10 always, 1 for the Drive decal only, 1 per the compact body's frame style.

Every literal site, by size:

| mm | Sites | Where |
|---|---|---|
| 1.1 | 3 | TC:1259, TC:1760, TC:2552 |
| 1.15 | 5 | TC:2106, TC:2126, TC:2147, TC:2726, CD:225 |
| 1.2 | 2 | TC:1709, CD:221 |
| 1.25 | 2 | TC:1820, TC:2671 |
| 1.3 | 8 | TC:1530, TC:1957, TC:2049, TC:2054, TC:2075, TC:2133, TC:2408, TC:2640 |
| 1.35 | 3 | TC:1261, TC:1652, TC:2631 |
| 1.4 | 15 | TC:1209, TC:1500, TC:1642, TC:1676, TC:1902, TC:1936, TC:2084, TC:2089, TC:2128, TC:2305, TC:2534, TC:2574, TC:2577, TC:2585, CC:451 |
| 1.45 | 5 | TC:1395, TC:1551, TC:1762, TC:1841, TC:2148 |
| 1.5 | 15 | TC:1425, TC:1432, TC:1545, TC:1747, TC:1986, TC:2027, TC:2249, CC:266, CC:272, CC:348, CC:357, CC:387, CC:394, CC:410, CC:411 |
| 1.55 | 7 | TC:1143, TC:1532, TC:1801, TC:1805, TC:1822, TC:1835, TC:2623 |
| 1.6 | 5 | TC:1187, TC:1283, TC:1473, TC:1789, TC:2477 |
| 1.65 | 4 | TC:2447, TC:2460, TC:2461, TC:2482 |
| 1.7 | 4 | TC:1118, TC:1127, TC:2235, TC:2434 |
| 1.8 | 2 | TC:1162, TC:2276 |
| 1.85 | 1 | TC:2231 |
| 1.9 | 4 | TC:2225, TC:2271, TC:2431, TC:2728 |
| 2.0 | 4 | TC:2256, TC:2373, TC:2619, CD:223 |
| 2.1 | 2 | TC:2433, TC:2903 |
| 2.4 | 6 | TC:2050, TC:2055, TC:2354, TC:2390, TC:2673, CC:273 |
| 2.6 | 4 | TC:1653, TC:1955, TC:2558, TC:2638 |
| 2.7 | 1 | TC:2701 |
| 2.9 | 1 | TC:2350 |
| 3.0 | 1 | TC:1673 |
| 3.3 | 2 | TC:2195, TC:2572 |
| 3.4 | 3 | TC:1460, TC:1462, TC:2698 |
| 3.8 | 1 | TC:1119 |
| 4.0 | 1 | CC:248 |
| 4.2 | 1 | TC:2194 |
| 4.4 | 1 | TC:2555 |
| 5.2 | 1 | TC:1433 |
| 8.2 | 1 | TC:2634 |

The 27 sites whose size is a variable or an expression:

| Site | Size | What |
|---|---|---|
| TC:844 | `valueSize` (default 1.55; house passes 1.6) | Claims line, stacked value |
| TC:854 (two calls) | `labelSize` (default 1.3; frames pass 1.25 or 1.65) | Claims line, label: serif or plain |
| TC:857 (two calls) | `valueSize` (1.55 or 1.65) | Claims line, value: serif or plain |
| TC:1220 | 0.7 x 3.4 or 0.7 x 2.6 (2.38 or 1.82) | Creature, year |
| TC:1221 | 3.4 or 2.6 | Creature, model line |
| TC:1236 | 2.4 (1.6 compact) | Creature, price label |
| TC:1238 | 3.3 (2.1 with no number) | Creature, amount |
| TC:1505 | 3.4 (2.2) | Battle, amount |
| TC:1791 | 3.2 (2.2) | Stages, amount |
| TC:2006 | 2.7, 2.3 or 2.0 | Tech, model line |
| TC:2076 | 2.9 (2.0) | Tech, amount |
| TC:2227 | 4.0 (2.4) | House, amount |
| TC:2772 | 1.4, 1.45, 1.5 or 1.55 by frame | State plate |
| TC:2835 | 1.5, 1.55 or 1.65 by frame | Band block, verdict |
| TC:2841 | the same | Band block, lead |
| TC:2846 | 0.95 x the same | Band block, range |
| TC:2855 | the same | Band block, phrase |
| TC:2920 | 0.82 x 1.4 (1.148) | Spec line, label |
| TC:2921 | 1.4 | Spec line, value |
| TC:2926 | 0.93 x 1.4 (1.302) | Spec line, "+n" |
| TC:2932 | 1.4 | Spec line, "N specs" |
| CC:359 | 4.4 (3.6) | Compact body, amount |
| CM:317 | 0.85 x the mark's height (2.21 to 2.72) | Make mark, text fallback |
| CM:344 | 1.5 or 1.6 by caller | Analysis line, lead |
| CM:350 | 0.95 x the same | Analysis line, range |

### 5.3 What the floor does at each size

[computed from the 115 literal sites]

| u (pt/mm) | Case | Sites drawn at the floor | Of 31 sizes, at the floor | Largest size at the floor (mm) | Smallest size above it (mm) | Floor in mm |
|---|---|---|---|---|---|---|
| 6.037 | The slab at life size | 78 | 13 | 1.7 | 1.8 | 1.739 |
| 5.816 | An ordinary face at life size (3x iPhone) | 80 | 14 | 1.8 | 1.85 | 1.805 |
| 5.659 | Box 370 pt (viewport 402) | 81 | 15 | 1.85 | 1.9 | 1.855 |
| 5.521 | Box 361 pt (viewport 393) | 85 | 16 | 1.9 | 2.0 | 1.902 |
| 4.6 | The full step's lower edge | 91 | 18 | 2.1 | 2.4 | 2.283 |
| 4.569 | The gallery | 91 | 18 | 2.1 | 2.4 | 2.298 |
| 3.6 | The mid step's lower edge | 103 | 22 | 2.9 | 3.0 | 2.917 |
| 2.86 | The grid's proven floor | 109 | 25 | 3.4 | 3.8 | 3.671 |
| 2.807 | Two across, viewport 402 | 109 | 25 | 3.4 | 3.8 | 3.741 |
| 2.735 | Two across, viewport 393 | 110 | 26 | 3.8 | 4.0 | 3.839 |

Read it this way: on a life-size card 80 of the 115 sites draw at exactly 10.5 pt. The fourteen sizes from 1.1 mm
to 1.8 mm are then one size on the glass. What still tells those lines apart is weight, width, case, design and
ink, not size. The counts are of call sites, and a site belongs to one frame, so no single card shows all of them.

### 5.4 The sites by role, and which roles sit at the floor at life size

[roles assigned from the code around each site; points computed at `u` 5.816, the slab at 6.037]

| Role | Literal sites | Sizes (mm) | At life size |
|---|---|---|---|
| Model name | TC:1460, TC:1462, TC:1673, TC:2195, TC:2350, TC:2701, CC:248 (and TC:1221, TC:2006) | 2.7 to 3.4; compact 4.0 | Above the floor: 15.7 to 19.8 pt. Tech's three-line fallback (2.0) is 11.6 pt. |
| Year | TC:1676, TC:1986, TC:2194, TC:2354, TC:2698, CC:266 (and TC:1220; battle's year shares TC:1473) | 1.4 to 4.2 | Mixed. Floor: stages, tech, battle. Above: house 24.4 pt, slab 20.5 pt, arcane 14.0 pt, creature 13.8 pt (10.6 pt on a two-line name). |
| Figure label ("HP") | TC:1118, TC:1432, TC:1652, TC:1957, CC:272 | 1.3 to 1.7 | Floor, every frame. |
| Figure value | TC:1119, TC:1433, TC:1653, TC:1955, TC:2390, CC:273 | 2.4 to 5.2 | Above: 14.0 to 30.2 pt. |
| Torque chip | TC:1425 | 1.5 | Floor. |
| Make as text | TC:1127, TC:1473, TC:2373 (and CM:317) | 1.6 to 2.0; fallback 2.21 to 2.72 | Battle: floor. Arcane: 11.6 pt. Mark fallback: 12.9 to 15.8 pt. TC:1127 does not reach its text (3.5). |
| Price label | TC:1500, TC:1789, TC:2049, TC:2054, TC:2075, TC:2225, TC:2431, CC:357 (and TC:1236; the slab's label shares TC:2623) | 1.3 to 2.4 | Floor: battle, stages, tech, slab. Above: creature 14.0 pt, house 11.1 pt, arcane 11.1 pt. |
| Amount | TC:2050, TC:2055, TC:2433, TC:2619 (and TC:1238, TC:1505, TC:1791, TC:2076, TC:2227, CC:359) | 2.0 to 4.0; compact 4.4 | Above, every frame: 12.1 to 23.3 pt (5.5). |
| State mark and plate | TC:2027, TC:2249, CC:348 (and TC:2772; the slab shares TC:2534 and TC:2623) | 1.4 to 1.55 | Floor, every frame. |
| Clock | TC:2256 (the plates' clocks share the plate's size) | 2.0 | House: 11.6 pt. On every plate: floor. |
| Spec label | TC:1259, TC:1530, TC:1760, TC:1820, TC:2126, TC:2147, TC:2460, TC:2726, CC:410 (and TC:854, TC:2920) | 1.1 to 1.65 | Floor, every frame. |
| Spec value | TC:1261, TC:1532, TC:1762, TC:1822, TC:2128, TC:2133, TC:2148, TC:2461, TC:2728, CC:411 (and TC:844, TC:857, TC:2921, TC:2926, TC:2932) | 1.3 to 1.9 | Floor, except the slab's 1.9 (11.5 pt). |
| Decals | TC:2903 | 2.1 | 12.2 pt. |
| Analysis words and numbers | TC:1283, TC:1709, TC:1747, TC:1801, TC:1805, TC:2084, TC:2089, TC:2106, TC:2231, TC:2235, TC:2434, CC:387 (and TC:2835, TC:2841, TC:2846, TC:2855, CM:344, CM:350) | 1.15 to 1.85 | Floor, except house's median line (1.85, 10.8 pt). |
| Engagement | CD:221, CD:223, CD:225, TC:2447, TC:2671, TC:2673 | 1.15 to 2.4 | Labels and second lines: floor. Values: 11.6 pt (14.5 pt on the slab). Arcane's sentence: floor. |
| Location | TC:1162, TC:1551, TC:1841, TC:1902, TC:2271, TC:2276, TC:2477, CC:394 | 1.4 to 1.9 | Floor, except house's line under the decals (1.9, 11.1 pt). The 1.8 sites compute to 10.47 pt and are raised 0.03 pt. |
| Flavour and info | TC:1143, TC:1187, TC:1545, TC:1835, TC:2482 | 1.5 to 1.65 | Floor. |
| Footer (set words, venue name as text) | TC:1209, TC:1395, TC:1642, TC:1936, TC:2305, TC:2408, CC:451 | 1.3 to 1.45 | Floor. |
| Slab label, small type | TC:2534, TC:2552, TC:2574, TC:2577, TC:2585, TC:2623, TC:2631, TC:2640 | 1.1 to 1.55 | Floor. |
| Slab label, "NUKE" | TC:2572 | 3.3 | 19.9 pt. |
| Grade | TC:2555, TC:2558, TC:2634, TC:2638 | 2.6 to 8.2 | "UNGRADED" 15.7 pt. A grade would be 49.5 pt; none prints today. |

So at life size these roles have collapsed to one size, 10.5 pt: the figure's label, the torque chip, the state
mark with its clock, every spec label and value, every claim, the flavour and info lines, the location, the
analysis words and range numbers, the engagement labels, the footer, and all the slab label's small type. These
keep a size of their own: the model name, the figure's value, the amount, the year on four frames, the decals, the
engagement values, and the slab's "NUKE" and grade.

### 5.5 The price's type, frame by frame

[computed at `u` 5.816; the slab at 6.037; the two small cases at 2.807]

| Frame | Label (mm, pt) | Amount (mm, pt) | Amount with no number (mm, pt) | Label sits | Where |
|---|---|---|---|---|---|
| creature | 2.4, 14.0 | 3.3, 19.2 | 2.1, 12.2 | Beside: label at the left of the line, amount at the right | `TC:1236-1238` |
| battle | 1.4, floor | 3.4, 19.8 | 2.2, 12.8 | Beside: label on a chip, then the amount | `TC:1499-1505` |
| stages | 1.6, floor | 3.2, 18.6 | 2.2, 12.8 | Over the amount | `TC:1789-1791` |
| tech | 1.3, floor | 2.9, 16.9 | 2.0, 11.6 | Over the amount | `TC:2075-2076` |
| house | 1.9, 11.1 | 4.0, 23.3 | 2.4, 14.0 | Over the amount | `TC:2225-2227` |
| arcane | 1.9, 11.1 | 2.1, 12.2 | 2.1, 12.2 | Beside: label, a dash, amount | `TC:2431-2433` |
| slab, full label | 1.55, floor | 2.0, 12.1 | 2.0, 12.1 | Beside | `TC:2617-2623` |
| slab, compact label | none | 1.4, floor | 1.4, floor | No label prints | `TC:2532-2534` |
| compact body, two across | 1.5, floor | 4.4, 12.4 | 3.6, floor | Beside; over when the line is too narrow | `CC:357-372` |
| tech, two across | 1.3, floor | 2.4, floor | 2.4, floor | Beside; over when the line is too narrow | `TC:2047-2057` |

`docs/PRODUCT_BRIEF.md` (section 2) states the rule these are measured against: a price is small and sits next to
its label, at subheadline size, which it gives as 15 pt at the default text size.

### 5.6 Type that does not go through the helper

None of these has the 10.5 pt floor.

| Text or glyph | Size | Where | At life size [computed] |
|---|---|---|---|
| Cabinet number in the set mark | 0.62 x the mark's size, in mm, black serif | `PK:244` | 9.0 to 11.5 pt for marks of 2.5 to 3.2 mm |
| Info circle in the set mark | `max(8 pt, 0.9 x the mark's size)` | `PK:255` | 13.1 to 16.7 pt |
| Production tier glyphs; the "1" on the seal | 0.8 x the mark's height; 0.53 x | `PE:26`, `PE:29` | 11.6 to 14.9 pt; 7.7 to 9.9 pt |
| The ladder's triangle | 1.4 mm | `TC:1728` | 8.1 pt |
| "NUKE" in the imprint strip | 0.71 x the die mark's height | `PI:271` | 10.1 pt (8.8 pt at two across) |
| "Digital design" / "Linked print" | `max(9 pt, 0.47 x the strip's height)` | `PI:276` | 9.1 pt (9 pt at two across) |
| "Low ask" | `.caption2` bold (a text style) | `TC:668` | The system's caption2 size |
| A make's name standing in for its vector | Bold rounded at the size `MarkFinishRule` returns | `MF:369` | By the mark's height |
| Zone-map labels (gallery only) | 7 pt bold monospaced | `ZM:69` | 7 pt |
| Symbols inside a zone (state symbol, map pin, clock) | They take the surrounding font; the state symbol at `.imageScale(.small)` | `CM:280`; `TC:1160`; `TC:2253` | By their line |
| Pager marks, action labels, the zone panel, the card's back | System text styles | 4.9, 4.10 | By the system |
