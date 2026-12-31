# Our card: the stages frame

Night stock, a parchment text panel and a price ladder beside the photo. A scored car gets it in the foil case (dress tier `foil`), where a hash of the
make and the model's first word chooses between this frame and battle.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.3 Stages (`StagesFrame`, `TC:1592-1850`)

[Labelled drawing: every layer row of this frame, numbered](plates/stages.svg) · [the same, one card per kind of layer](plates/stages-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock `CardInk.night`. Colour scheme dark. Metal is `CardMetal.forTier(foil)` (gold or silver, as
creature). Border ink is `k.fieldInk`. The text panel is parchment with black type; everything else is white on night.

**Three switches** (`TC:1600-1604`):

- `banded = print.analysis != nil && !compact`. Banded: the ladder beside the art shows the price range.
- `ladderSpecs`: when not banded and `prints("specs")`, the first four stats take the ladder's place.
- `figured = prints("figure") && print.headline != nil`. Figured: the level badge prints and the name bar makes room.

**Decoration, in draw order.**

| # | Layer | Box (mm) | Material | Where |
|---|---|---|---|---|
| 1 | Border | 0, 0, 63, 88 | The field ink mixed 0.2 toward black; field screen (contrast 0.12, centre 31.5, 44); ink grain. | `TC:1607-1609` |
| 2 | Metal keyline | 2.4, 2.4, 58.2, 83.2 | A metal band 0.8 mm wide. | `TC:1610` |
| 3 | Night field | 3.2, 3.2, 56.6, 81.6 | `CardInk.night` with ink grain (seed 2). | `TC:1611` |

**The stack.** A vertical stack, spacing 0.8 mm, padded 4.2 mm left and right, 3.6 mm top and bottom (`TC:1613`,
`TC:1646-1647`). The column is 54.6 mm wide. [computed]

| # | Zone key | Prints | Place and size | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1a | name (door) | The model line, uppercased (or the model mark, 3.5), and the year under it. | Flow, first: the name bar, 56.6 mm wide (1 mm past the column each side). Min height 7.8 mm when figured, else 6.4 mm. Left padding 10 mm when figured, else 2 mm. `TC:1614-1615`, `TC:1668-1681`, `TC:1684-1687` | Name 3.0 heavy condensed italic, 1 line, shrinks to 0.55. Year 1.4 bold expanded | Name white; year white 0.72 | Always | No year: the name alone. | Profile |
| 1b | make | The make mark, 2.6 mm tall, at most 14 mm wide. | Name bar, right. `TC:1682` | Fallback text 2.21 semibold (`CM:317`) | White | `prints("make")` and a make | Not drawn. | Panel |
| 1 plate | (plate) | The name bar: a left-to-right gradient of the field ink mixed 0.05 then 0.6 toward black, field screen, ink grain, a raised bevel. | Behind 1a and 1b. `TC:1688-1694` | none | Field ink | Always | none | none |
| 2a | art (not a zone here) | The photo pager, with the hairline window edge. | Flow, row 2, left, `layoutPriority(-1)`. 43.4 mm wide beside a ladder, 54.6 mm without one. [computed] `TC:1617-1618` | none | none | Always | The pager's empty states. | The photo page opens the profile. |
| 2b | analysis | The stage ladder, top to bottom: a label ("EST" for an estimate, "SALES" for a sold band, "SOLD" for a classified's sold bracket); the high number on a rung; a vertical scale with the range as a bar 2.2 mm wide, the median as a tick 4 mm wide, the price as a triangle and a ringed dot 2.2 mm across; the low number on a rung. | Row 2, right. 10.6 mm wide, as tall as the art. `TC:1619-1620`, `TC:1700-1753` | Label 1.2 black expanded; rungs 1.5 bold condensed; triangle a system font 1.4 mm with no floor (`TC:1728`) | Label the metal's highlight; numbers white; bar the band accent at 0.75 | Banded | Row 2b becomes the spec ladder, or the art takes the full width. | Price details (`onWhy`), else the panel |
| 2b' | bar, seller, title, cylinders or counts (per cell) | The spec ladder: up to four stats stacked, label over value, each on a sunk cell. | Row 2, right. 10.6 mm wide. `TC:1621-1622`, `TC:1756-1773` | Label 1.1 black expanded uppercase; value 1.45 bold condensed, up to 3 lines, centred; both shrink to 0.6 | Label the metal's highlight 0.85; value white | Not banded, `prints("specs")`, and stats exist | Not drawn. | Panel (cites that field) |
| 3 | engagement | The four engagement cells. | Flow, row 3. 8.8 mm tall. `TC:1626-1629` | Section 3.9 | Labels the metal's highlight 0.85 | `k.printedEngagement` | Not drawn; the art takes the height. | Panel |
| 4a | move (price door) | The price label over the amount. | Flow, row 4: the text panel, first line, left. `TC:1787-1794` | Label 1.6 bold condensed, 1 line. Amount 3.2 heavy condensed; 2.2 when there is no positive number | Label black 0.6; amount black | Always | "No price listed" at 2.2. | Price details, else the bid sheet, else the panel |
| 4b | state, then the clock door | The state plate, a plain rectangle. | Text panel, first line, right. `TC:1796` | 1.4 black expanded uppercase | State palette | Always | "Live" or "For sale". | State: panel. Clock: clock sheet. |
| 4c | analysis | Banded with a verdict: the verdict sentence. | Text panel, second line. `TC:1800-1802` | 1.55 semibold, up to 2 lines | The band accent darkened for a light stock | Banded and the analysis has a verdict | Banded with no verdict: nothing prints here (the ladder still shows the range). | Price details, else the panel |
| 4c' | none | Not banded: the phrase. | Text panel, second line. `TC:1803-1806` | 1.55 medium, 1 line | Black 0.65 | Not banded and a phrase exists | Not drawn. | Not tappable |
| 4d | (rule) | A double rule. | Text panel. `TC:1809-1811` | none | The field ink mixed 0.4 toward black, 0.7 | Any of 4e to 4h prints | Not drawn. | none |
| 4e | bar and others (per cell) | The stats the ladder did not print, in a grid two wide: up to 4, or up to 2 when the engagement row prints. | Text panel. `TC:1780`, `TC:1812-1832` | Label 1.25 black expanded uppercase; value 1.55 semibold condensed, up to 2 lines | Label the field ink mixed 0.35 toward black; value black | `prints("specs")` and stats remain | Not drawn. | Panel (cites that field) |
| 4f | seller, title, cylinders | The claims line. | Text panel. `TC:1781`, `TC:1833` | Label 1.25 black expanded; value 1.55 semibold condensed | Label the field ink mixed 0.35 toward black; value black | `prints("flavor")` and claims exist | Not drawn. | Panel |
| 4g | flavor | What the listing says. | Text panel. `TC:1834-1837` | 1.55 regular italic, 1 line | Black 0.72 | `prints("flavor")` and a note | Not drawn. | Panel |
| 4h | location | A map-pin icon and the location. | Text panel, last line. `TC:1838-1843` | 1.45 semibold condensed, 1 line | Black 0.68 | `prints("location")` and a location | Not drawn. | County sheet |
| 4 plate | (plate) | The text panel: a sunk parchment plate, keyline black 0.8, padded 1.8 mm by 1.2 mm. | Behind 4a to 4h. `TC:1845-1848` | none | `CardInk.parchment` | Always | none | none |
| 5a | source | The venue mark, 3.1 mm tall, on a dark ground. | Flow, last row, left. Min height 3 mm. `TC:1632-1633` | 1.4 bold condensed | White 0.8 | Always | The venue's name as text. | Source sheet |
| 5b | set | The set words, right aligned, then the set mark at 2.5 mm. | Last row, right. `TC:1635-1640` | 1.4 bold condensed | White 0.8 | Words: `prints("set")`. Mark: always. | Words: "Catalogue". Mark: an info circle. | Panel |

**Boxed zone over the stack.**

| Zone key | Prints | Box (mm) | Type | Ink | Prints when | Tap |
|---|---|---|---|---|---|---|
| level | "HP" over the horsepower, on a metal hexagon brushed at 30 degrees, with a black outline and an inner white line. | 1.6, 1.8, 10, 10 | Label 1.35 black expanded; value 2.6 black condensed, shrinks to 0.6 | `CardInk.black` on the metal's sheen | Figured (`TC:1650-1663`) | Panel ("Performance") |

Notes:

- The gate for the `level` zone is `prints("figure")` (`TC:1604`). There is no `level` row in `card_zone_doctrine`;
  the frame borrows the figure's rank.
- `k.analysis(...)` at `TC:1807` cannot print. It sits in the `!banded` branch, reached only when `compact` is false;
  there `!banded` means there is no analysis, and the helper prints nothing without one (`CM:330-340`).
  [computed from the conditions at `TC:1601` and `TC:1798-1808`]
- The stats in the ladder and the panel are `print.stats`, not `print.cells`: listing claims do not replace stats
  here. They print on the claims line (4f).
