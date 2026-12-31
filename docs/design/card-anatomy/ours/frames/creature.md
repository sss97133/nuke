# Our card: the creature frame

Paper stock, a metal board and a ruled text box: the layout of a creature card. A scored car gets it on the open shelf (dress tier `standard`), where
a hash of the make and the model's first word chooses between this frame and house.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.1 Creature (`CreatureFrame`, `TC:1068-1313`)

[Labelled drawing: every layer row of this frame, numbered](plates/creature.svg) · [the same, one card per kind of layer](plates/creature-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock `CardInk.paper`. Colour scheme light. Metal is `CardMetal.forTier(foil)`: gold when the foil's
`gold` is above 0.3 or its tier is grail or one_off, else silver (`PK:47-50`). Field ink is `k.fieldInk` (the venue's
ink, else the make's). Type ink is `CardInk.black`.

**Decoration, in draw order.**

| # | Layer | Box (mm) | Material | Where |
|---|---|---|---|---|
| 1 | Board and border | 0, 0, 63, 88 | The metal's sheen, brushed at 90 degrees (`printMetal`). | `TC:1086-1087` |
| 2 | Field | 2.6, 2.6, 57.8, 82.8, corner 1.6 | A top-to-bottom gradient of the field ink mixed toward white by 0.74, 0.5 and 0.38; field screen (contrast 0.075, centre 31.5, 26); ink grain; a sunk bevel 0.35 mm deep with a keyline of the ink mixed 0.55 toward black. | `TC:1089-1097` |

**The stack.** A vertical stack, spacing 0.7 mm, padded 4.4 mm left and right, 3.3 mm top, 3.4 mm bottom, in a 63 x 88
frame aligned to the top (`TC:1099`, `TC:1213-1214`). The column is 54.2 mm wide and 81.3 mm tall. [computed]

| # | Zone key | Prints | Place and size | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1 | state, then the clock door | The state mark, and the running clock after a divider. `CardStatePlate` on a tab whose right end is cut on a 1.6 mm slant. | Flow, first. As wide as its words. `TC:1101-1102` | 1.5 black italic, standard width, not uppercased | State palette (fill, ink, accent) | Always. The clock only while it runs. | No state row: "Live" or "For sale". | State: panel. Clock: clock sheet. |
| 2a | name (door) | The year, then the model line (or the model mark, 3.5), pressed type. One line at 3.4; if that does not fit, two lines at 2.6. | Flow, row 2, min height 5 mm; takes the width the figure and make leave. `TC:1104-1115`, `TC:1218-1224` | Year: size x 0.7 heavy rounded (2.38 or 1.82). Model: 3.4 or 2.6 heavy rounded | `CardInk.black` | Always | No year: the model line alone. | Profile |
| 2b | figure | "HP" and the horsepower value. | Row 2, after the name. Fixed to its text. `TC:1116-1124` | Label 1.7 heavy; value 3.8 heavy rounded | `CardInk.clockRed` | `prints("figure")` and `print.headline` (label "HP", drivetrain not absent, `TC:411-414`) | Not drawn. | Panel |
| 2c | make | The make mark, 3.2 mm tall, at most 12 mm wide. | Row 2, last. `TC:1125-1129` | Fallback text 2.72 semibold (`CM:317`). The frame's own 1.7 bold rounded at `TC:1127` is applied outside the mark and does not reach its text (section 3.5). | `CardInk.black` | `prints("make")` and a make | Not drawn. | Panel |
| 3 | art (not a zone here) | The photo pager in a metal band 0.85 mm wide. | Flow, row 3, `layoutPriority(-1)`: it gets the height the other rows leave. Band 50.6 mm wide, window 48.9 mm wide. [computed] `TC:1134-1138` | none | Metal band | Always | The pager's own empty states (section 2.1, 7b). | The photo page opens the profile (`EP:799-800`). |
| 4 | info | The trim and body in words, and the weight ("Sport · SUV · 3,200 lb" style, joined). | Flow, row 4. 43.0 mm wide (5.6 mm inset each side). [computed] On a slanted metal strip (lean 1.2 mm). `TC:1141-1153`, `TC:1305-1307`, `TC:2939-2942` | 1.55 semibold italic, 1 line, shrinks to 0.7 | Black 0.82 on the metal's sheen | `prints("info")` (full step only: the zone has no rank) and a trim, a body or a Weight stat | Not drawn. | Panel |
| 5a | move (forced panel) | The evidence letters: "C" (the rail is a cohort band) or "E" (the rail is a projection). One circle 3.2 mm across per letter. | Flow, row 5, left of the price. `TC:1232`, `TC:1276-1301` | 1.6 black rounded | White on a radial gradient of the make's ink (`print.ink`, not the field ink) | Not compact, and the rail has basis cohort with a band, or projected | No circle and no gap. | Panel (never the price door) |
| 5b | move (price door) | The price label, a spacer, the amount. | Row 5. Padded 1.2 mm left and right. `TC:1234-1241` | Label 2.4 heavy (1.6 when compact). Amount 3.3 heavy rounded; 2.1 when there is no positive number | `CardInk.black` | Always | "No price listed" at 2.1. | Price details, else the bid sheet, else the panel |
| 5c | analysis | The band block at size 1.5 (verdict, bar, range), or the phrase. Compact: the bar alone. | Row 5, under the price. `TC:1242-1246` | 1.5 semibold verdict; 1.5 lead; 1.425 range; phrase 1.5 medium | Verdict in the band accent darkened for a light stock; lead black; range black 0.62 | An analysis exists, or a phrase exists | Nothing printed. | Price details (the phrase alone is not tappable) |
| 6 | location | A hairline rule, then a map-pin icon and the location. | Flow, row 6. Full width. `TC:1158-1165` | 1.8 semibold, 1 line, shrinks to 0.8 | Black 0.78 | `prints("location")` and a location. A live lot has none (`EF:188`). | Not drawn, rule included. | County sheet |
| 7 | engagement | The four engagement cells on a sunk plate of night mixed 0.22 toward the field ink. | Flow, row 7. 8.8 mm tall. `TC:1168-1173` | Section 3.9 | Labels in the field ink mixed 0.55 toward white | `k.printedEngagement` (live lot, `prints("engagement")`, row not empty) | Row 7 becomes the stat band below. | Panel |
| 7' | bar, seller, title, cylinders or counts (per cell) | The stat band: up to three cells, each a label over a value, on a metal plate. | Flow, row 7. Min height 6.4 mm. `TC:1174-1175`, `TC:1254-1272` | Label 1.1 heavy lowercase; value 1.35 bold, up to 2 lines, centred | Label black 0.55; value black; plate is the metal's highlight mixed 0.1 toward the ink | No engagement prints, `prints("specs")`, and at least one of the stats Engine, Trans, Drive, Miles, Title, Color, Cond (first three, `TC:1310-1312`) | Not drawn. | Panel (cites that field) |
| 8a | bar and others (per spec) | The spec line: `print.cells(6, claims: 2)` on one line with "+n". | Flow, row 8, in the flavour box. `TC:1181-1183` | Label 1.15 black expanded; value 1.4 bold condensed | Label: ink mixed 0.4 toward black; value black | Engagement prints and `prints("specs")` | Not drawn. | Panel |
| 8b | seller, title, cylinders | The claims line: the listing claims the stat band did not print. | Row 8. `TC:1184` | Label 1.25 black expanded; value 1.55 semibold condensed | Label black 0.55; value black | `prints("flavor")` (full step only), the spec line is empty, and claims exist | Not drawn. | Panel |
| 8c | flavor | What the listing says (`print.note`, `TC:482-491`). | Row 8. Two lines when alone, else one. `TC:1185-1190` | 1.6 serif italic, shrinks to 0.85 | Black 0.8 | `prints("flavor")` and a note. A live no-reserve lot has no note. | Not drawn. | Panel |
| 8 box | (plate) | The flavour box: a sunk parchment plate (parchment mixed 0.06 toward the ink), padded 1.6 mm by 0.9 mm. | Around 8a to 8c. `TC:1192-1195` | none | Parchment | Any of 8a, 8b, 8c prints | No box. | none |
| 9a | source | The venue mark, 2.6 mm tall, on a light ground. | Flow, last row, left. Min height 3.2 mm. `TC:1199-1200` | 1.4 bold when it is text | Black 0.7 | Always | The venue's name as text. | Source sheet |
| 9b | set | The set words, right aligned, then the set mark at 2.7 mm. | Last row, right. `TC:1202-1207` | 1.4 bold | Black 0.7 | Words: `prints("set")` (full step only). Mark: always. | Words: "Catalogue". Mark: an info circle when there is no cohort and no tier. | Panel |

Declared and not drawn: the frame declares `credit` (`CM:73`), and `card_frame_layers` holds a credit row for it
[registry], but no code calls `zone("credit")` anywhere. (grep)
