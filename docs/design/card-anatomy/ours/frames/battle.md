# Our card: the battle frame

Night stock, a tinted metal ring and a slanted foot printed over the photo. A scored car gets it in the foil case (dress tier `foil`), where a hash of the make
and the model's first word chooses between this frame and stages.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.2 Battle (`BattleFrame`, `TC:1336-1561`)

[Labelled drawing: every layer row of this frame, numbered](plates/battle.svg) · [the same, one card per kind of layer](plates/battle-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock `CardInk.night`. Colour scheme dark. Metal is `CardMetal.tinted(fieldInk)`: the field ink mixed
0.7 toward white (highlight), 0.25 toward white (mid) and 0.5 toward black (low) (`PK:43-45`). Type is white, with
labels in the metal's highlight.

**One switch changes the top of the frame.** `crowned = k.prints("figure")` (`TC:1345`). Because the frame's own
layout draws only at the full step, `crowned` is true whenever this layout is reached through `TradingCard`. The
uncrowned branch (the state plate in the art's corner, top padding 3.4 mm) is listed for completeness.

**Decoration, in draw order.**

| # | Layer | Box (mm) | Material | Where |
|---|---|---|---|---|
| 1 | Board | 0, 0, 63, 88 | `CardInk.night`; field screen reversed out (contrast -0.07, centre 31.5, 34); ink grain (mottle 0.05, tooth 0.06). | `TC:1353-1355` |
| 2 | Burst | 0, 0, 63, 88 | `BurstShape`: 36 rays from a point at the middle of the width and 0.62 of the height, filled with the field ink at 0.2 opacity, with ink grain (seed 2). | `TC:1356`; `TC:1021-1037` |
| 3 | Metal band | 0.8, 0.8, 61.4, 86.4 | A stroke 1.8 mm wide on a rectangle with 5 mm chamfered corners, brushed at 45 degrees, with the foil shader on it (`cardFoil(sheet: 97, moves: true)`). | `TC:1358-1360` |
| 4 | Gem (decoration and the `cost` zone) | 2.6, 2.4, 10, 10 | A circle with a radial gradient of the field ink, a white highlight ellipse 3.4 x 1.6 mm, a metal rim 0.7 mm, a raised bevel. | `TC:1406-1418` |

**The stack.** A vertical stack, spacing 0.8 mm, padded 3.4 mm left and right, 11 mm top when crowned (3.4 mm when
not), 2.4 mm bottom (`TC:1362`, `TC:1400-1401`). The column is 56.2 mm wide. [computed]

| # | Zone key | Prints | Place and size | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1 | art (not a zone here) | The photo pager. Its foot is cut on a slant that rises 4.5 mm to the right. The photo is laid into an opening inset 1.9 mm top, 1.1 mm left, 5 mm bottom, 0.2 mm right, so it stays clear of the slant and the tab. | Flow, first, `layoutPriority(-1)`: the height the other rows leave. 56.2 mm wide. `TC:1366-1381` | none | A window shade; the foot stroked 0.7 mm in the metal's highlight; a black outline `max(0.6 pt, 0.15 mm)` | Always | The pager's empty states. | The photo page opens the profile. |
| 1a | state, then the clock door | The phase tab: the state plate turned 90 degrees to read up the art's left edge. | Over the art, centred on its left edge, shifted 2.8 mm left. 3.6 mm wide, 22 mm tall. `TC:1375`, `TC:1446-1451` | 1.45 black expanded uppercase; the words shrink to fit (to 0.5) | State palette | Crowned | "Live" or "For sale". | State: panel. Clock: clock sheet. |
| 1a' | state, then the clock door | The state plate on a slant (lean 0.8 mm), in the art's top left corner, padded 1 mm. | Over the art. `TC:1377-1378` | 1.5 black expanded uppercase | State palette | Not crowned | "Live" or "For sale". | The same. |
| 2a | name (door) | The model line, uppercased, with a hard outline (eight offset copies, `TC:1040-1059`). With a model mark (3.5), the mark instead. | Flow, row 2: the name banner. Min height 8.4 mm, 57 mm wide (0.4 mm past the column each side), padded 3 mm by 0.6 mm. `TC:1454-1468` | 3.4 black condensed italic, 1 line, shrinks to 0.5 | White with a `CardInk.black` outline 1.2 pt | Always | none | Profile |
| 2b | name (door), second line | The year. | Banner, second line, left. `TC:1470` | 1.6 heavy expanded | The metal's highlight | A year exists | Not drawn. | Profile |
| 2c | make | The make as text, uppercased. No make mark is drawn. | Banner, second line, after the year. `TC:1471` | 1.6 heavy expanded, 1 line, shrinks to 0.7 | The metal's highlight | `prints("make")` and a make | Not drawn. | Panel |
| 2 plate | (plate) | The banner: a parallelogram (lean 2.4 mm) with a left-to-right gradient of the field ink mixed 0.1 then 0.6 toward black, ink grain, a metal stroke 0.45 mm. | Behind 2a to 2c. `TC:1478-1485` | none | Field ink | Always | none | none |
| 3a | move (price door) | The price label on a metal chip (a parallelogram, lean 0.8 mm), then the amount. | Flow, row 3: the skill panel, first line. `TC:1496-1509` | Label 1.4 black expanded uppercase, shrinks to 0.6. Amount 3.4 black condensed italic; 2.2 when there is no positive number | Label `CardInk.black` on the metal's sheen; amount white | Always | "No price listed" at 2.2. | Price details, else the bid sheet, else the panel |
| 3b | analysis | The band block at size 1.55, or the phrase. Compact: the bar alone. | Skill panel, under the price. `TC:1510-1514` | Verdict 1.55 semibold; range 1.47; phrase 1.55 medium | Verdict in the band accent; lead white 0.92; range white 0.65 | An analysis or a phrase exists | Nothing printed. | Price details (the phrase alone is not tappable) |
| 3c | engagement | A hairline rule, then the four engagement cells. | Skill panel. 8.8 mm tall. `TC:1515-1518` | Section 3.9 | Labels in the metal's highlight 0.85 | `k.printedEngagement` | Row 3c becomes the specs grid below. | Panel |
| 3c' | bar, seller, title, cylinders or counts (per cell) | A hairline rule, then the specs in a grid two wide: label beside value. `print.cells(4, claims: 2)` with no analysis, `cells(2, claims: 2)` with one. | Skill panel. `TC:1519-1543` | Label 1.3 black expanded uppercase; value 1.55 semibold condensed, up to 2 lines | Label the metal's highlight 0.85; value white 0.9 | No engagement prints, `prints("specs")`, and specs exist | Not drawn. | Panel (cites that field) |
| 3d | flavor | What the listing says. | Skill panel. `TC:1544-1547` | 1.5 regular italic, 1 line, shrinks to 0.85 | White 0.65 | `prints("flavor")` and a note | Not drawn. | Panel |
| 3e | location | A map-pin icon and the location. | Skill panel, last line. `TC:1548-1553` | 1.45 semibold condensed, 1 line | White 0.75 | `prints("location")` and a location | Not drawn. | County sheet |
| 3 plate | (plate) | The skill panel: a sunk plate with 2 mm chamfered corners, night mixed 0.12 toward the field ink, keyline the metal's mid at 0.7. Padded 2.2 mm by 1.3 mm; 55 mm wide. | Behind 3a to 3e. `TC:1555-1559` | none | Night | Always | none | none |
| 4a | set | The set mark at 2.6 mm, then the set words, left aligned. | Flow, last row, left. Min height 3.2 mm; padded 1.6 mm left and right. `TC:1385-1391` | 1.45 bold expanded | The metal's highlight 0.85 | Mark: always. Words: `prints("set")`. | Words: "Catalogue". Mark: an info circle. | Panel |
| 4b | source | The venue mark, 2.6 mm tall, on a dark ground, uppercased when it is text. | Last row, right. `TC:1393` | 1.45 bold expanded | The metal's highlight 0.85 | Always | The venue's name as text. | Source sheet |

**Boxed zones over the stack** (only when crowned, `TC:1403-1440`):

| Zone key | Prints | Box (mm) | Type | Ink | Prints when | Tap |
|---|---|---|---|---|---|---|
| cost | Nothing. The zone is `Color.clear` laid over the gem. The gem carries no figure, and the whole gem is hidden from VoiceOver (`TC:1417-1418`). | 2.6, 2.4, 10, 10 (the overlay is boxed a second time inside the boxed gem; it lands on the gem because an offset does not move a view's layout frame [from memory; not observed]) | none | none | Crowned | Panel ("Model year") |
| combo | "TQ" and the torque, on a metal chip (lean 0.8 mm). | Inside 24, 2.9, 34.4, 9, right aligned, left of the figure | 1.5 black condensed italic | `CardInk.black` on the metal's sheen | Crowned, a headline, and `face.torque` | Panel ("Torque") |
| figure | "HP" over the horsepower, outlined. | Inside 24, 2.9, 34.4, 9, right aligned | "HP" 1.5 heavy expanded; value 5.2 black condensed italic | "HP" the metal's highlight; value white with an outline of the ink mixed 0.6 toward black, 1.4 pt | Crowned and `print.headline` | Panel ("Performance") |

Notes:

- The value 5.2 mm is the largest type on any ordinary frame. Only the slab's grade (8.2 mm) is larger.
- The outline widths (1.2 pt and 1.4 pt) are in points and do not scale with the card (`TC:1045`, `TC:1434`,
  `TC:1463`).
- With no headline the top right of the frame is empty: 11 mm of top padding holds only the gem.
