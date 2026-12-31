# Our card: the tech frame

Night stock, a photo on top and rows of cells under it. It is the only ordinary frame that lays itself out at every size. A scored car gets it in the
top case and the premium case (dress tiers `grail` and `premium`).

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.4 Tech (`TechFrame`, `TC:1857-2165`)

[Labelled drawing: every layer row of this frame, numbered](plates/tech.svg) · [the same, one card per kind of layer](plates/tech-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock: `CardInk.night` mixed 0.3 toward the venue's ink when the venue has one, else `CardInk.night`
(`TC:1872-1874`, `TC:325-331`). Colour scheme dark. Metal is always `CardMetal.silver` (`TC:1870`). Accents use the
make's ink `print.ink`, not the field ink. Type is white.

**Tech draws its own layout at every size** (`flowsItself`, `CC:26`). So its `prints(...)` gates and its `compact`
branch are all reachable. The three steps look like this [computed from the gates below and the live ranks in 1.3]:

| Step | What the frame prints |
|---|---|
| full | Art, state plate, figure hex (with HP), name plate with year and make mark, spec row or location, market panel (12 mm with an analysis, 7.2 mm without), engagement row or decals or spec cells, set mark and words, venue mark. |
| mid | The same less every specs block and the set words: art, state plate, figure hex, name plate with make mark, location, market panel, engagement row, set mark, venue mark. |
| thumb | Art, state plate, name plate (name and year only), the compact market panel (label, amount, bar), set mark, venue mark. |

**Decoration, in draw order.**

| # | Layer | Box (mm) | Material | Where |
|---|---|---|---|---|
| 1 | Stock | 0, 0, 63, 88 | The stock colour; field screen reversed out (contrast -0.06, centre 31.5, 70); ink grain (mottle 0.05, tooth 0.06). | `TC:1883-1885` |
| 2 | (the stack, below) | | | `TC:1886-1942` |
| 3 | Metal band | 1, 1, 61, 86 | A silver stroke 1.5 mm wide on a rectangle with 4 mm chamfered corners, brushed at 30 degrees, with the foil shader on it (`cardFoil(sheet: 98, moves: true)`). Drawn over the art. Hit testing off. | `TC:1944-1947` |
| 4 | Ink keyline | 2.55, 2.55, 57.9, 82.9 | A stroke 0.35 mm wide on a rectangle with 3.2 mm chamfered corners, in the venue's ink (else the make's) mixed 0.15 toward white. Hit testing off. | `TC:1948-1950` |

**The stack.** A vertical stack, spacing 0.8 mm, bottom padding 3.6 mm, no top or side padding (`TC:1886`,
`TC:1941-1942`). The art runs edge to edge under the metal band. Rows 2 to 4 are padded 3.4 mm left and right
(56.2 mm wide); the footer 5 mm (53 mm wide). [computed]

| # | Zone key | Prints | Place and size | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1a | art (not a zone here) | The photo pager, 63 mm wide, in the height the rows leave. The photo is laid into an opening inset 2.9 mm left and right and, at the top, `max(9 mm, 7 mm + 7 pt)`, or `max(11.8 mm, that)` when the figure hex prints, so it clears the band, the hex and the state plate. | Flow, first. `TC:1879-1881`, `TC:1890-1891` | none | none | Always | The pager's empty states. | The photo page opens the profile. |
| 1b | name (door) | The model line, uppercased (or the model mark, 3.5): 2 lines at 2.7, else 2 lines at 2.3, else 3 lines at 2.0, whichever fits the height. The year under it. | Flow, directly under the art (no gap): the name plate. Min height 10.4 mm, grows with the name. Padded 2.2 mm by 0.8 mm. `TC:1892-1893`, `TC:1976-1990`, `TC:2004-2010` | Name 2.7, 2.3 or 2.0 heavy condensed. Year 1.5 bold expanded | Name white; year white 0.72 | Always | No year: the name alone. | Profile |
| 1c | make | The make mark, 3 mm tall, at most 15 mm wide. | Name plate, right. `TC:1991` | Fallback text 2.55 semibold | White | `prints("make")` and a make | Not drawn. | Panel |
| 1 plate | (plate) | The name plate: 2 mm chamfered corners, night mixed 0.18 toward the make's ink at 0.94 opacity, ink grain, a stroke 0.35 mm of the make's ink mixed 0.3 toward white, a raised bevel. | Behind 1b and 1c. `TC:1996-2001` | none | Night | Always | none | none |
| 2 | specs (per spec, with `stat`) | The spec row: `print.cells(8, claims: 2)`, whole specs on one line, as many as fit, then "+n". | Flow, row 2. 3.6 mm tall, padded 1 mm more each side. `TC:1897-1898`, `TC:2119-2140` | Label 1.15 black expanded uppercase; value 1.4 bold condensed; "+n" 1.3 heavy condensed | Label the make's ink mixed 0.5 toward white; value white; "+n" white 0.7 | `prints("specs")`, a non-empty engagement row was read (`TC:1871`: not gated by `prints("engagement")`), and cells exist | Row 2 becomes the location, or is not drawn. | Panel (key `specs`, cites that field) |
| 2' | location | A map-pin icon and the location. | Flow, row 2. 3.6 mm tall. `TC:1899-1904` | 1.4 semibold condensed, 1 line | White 0.78 | Row 2 did not print, `prints("location")`, and a location | Not drawn. | County sheet |
| 3a | move (price door) | The price label over the amount. | Flow, row 3: the market panel, left. Panel 12 mm tall with an analysis, 7.2 mm without. `TC:1907-1911`, `TC:2073-2080` | Label 1.3 semibold, 1 line. Amount 2.9 heavy condensed; 2.0 when there is no positive number | Label white 0.65; amount white | Always | "No price listed" at 2.0. | Price details, else the bid sheet, else the panel |
| 3b | analysis | With an analysis: the verdict, or the lead when there is no verdict. Without: the rail's phrase, or the words "No similar-sales band yet". | Market panel, right of the price. `TC:2081-2093` | 1.4 semibold, up to 2 lines | With an analysis: the band accent. Without: white 0.6 | Always (not compact) | "No similar-sales band yet". | Price details, else the panel |
| 3c | none | The bar (1.9 mm tall), and under it three numbers: low at the left, the estimate or median in the middle, high at the right. | Market panel, bottom. `TC:2095-2111` | 1.15 semibold condensed | Bar white with the band accent at 0.8; numbers white 0.6 | An analysis exists (not compact) | Not drawn. | Not tappable: this block is outside any zone. |
| 3 compact | move (price door); bar not a zone | Compact step: label and amount on one line (or the label over the amount when one line cannot hold both), then the bar `max(1.9 mm, 6 pt)` tall. | Market panel, sized to its content. `TC:2042-2070` | Label 1.3 semibold; amount 2.4 heavy condensed | Label white 0.65; amount white | Thumb step | Bar not drawn without an analysis. | Price: as 3a. Bar: not tappable. |
| 3 plate | (plate) | The panel's cell: 1.4 mm chamfered corners, white 0.07, sunk, keyline white 0.28. Padded 1.8 mm by 1 mm. | Behind row 3. `TC:2162-2164` | none | White 0.07 | Always | none | none |
| 4 | engagement | The four engagement cells. | Flow, row 4. 8.8 mm tall. `TC:1913-1915` | Section 3.9 | Labels the make's ink mixed 0.5 toward white | `prints("engagement")` and a non-empty engagement row | Row 4 becomes the decals or the spec cells. | Panel |
| 4' | source | The decal strip. | Flow, row 4. 6 mm tall. `TC:1916-1917` | 2.1 heavy condensed | White | Row 4 did not print, `prints("specs")`, the listing has qualifiers, and (no cells, or an odometer note) | Row 4 becomes the spec cells. | Source sheet |
| 4'' | bar, seller, title, cylinders or counts (per cell) | The spec cells: `print.cells(4, claims: 2)`, each a hexagon with the label over the value. | Flow, row 4. 8.8 mm tall. `TC:1918-1919`, `TC:2143-2157` | Label 1.15 black expanded uppercase; value 1.45 bold condensed, up to 2 lines | Label the make's ink mixed 0.5 toward white; value white; hex white 0.07 with a silver stroke | Rows 4 and 4' did not print, `prints("specs")`, and cells exist | Not drawn. | Panel (cites that field) |
| 5a | set | The set mark at 2.5 mm, then `setWords` (up to 2 lines). | Flow, last row, left. Min height 3.2 mm. `TC:1926-1932` | 1.4 bold condensed | White 0.78 | Mark: always. Words: `prints("set")`. | Words: "Catalogue". Mark: an info circle. | Panel |
| 5b | source | The venue mark, 3.1 mm tall, on a dark ground. | Last row, right. `TC:1934` | 1.4 bold condensed | White 0.78 | Always | The venue's name as text. | Source sheet |

**Boxed zones over the stack.**

| Zone key | Prints | Box (mm) | Type | Ink | Prints when | Tap |
|---|---|---|---|---|---|---|
| figure | The horsepower over "HP", on a hexagon with a radial gradient of the make's ink, a silver rim 0.55 mm and a black outline. | 2.6, 2.6, 10, 8.6 | Value 2.6 black condensed, shrinks to 0.8; label 1.3 black expanded | White | `prints("figure")` and the headline's label is "HP" (`TC:1876`, `TC:1953-1968`) | Panel ("Performance") |
| state, then the clock door | The state mark (uppercased) and, while it runs, a divider and the clock, on a plate with 0.8 mm chamfered corners. | Left aligned in 13.5, 3.9, 40, 4.6 when the hex prints; in 3.6, 3.9, 40, 4.6 when it does not | 1.5 black expanded, 1 line | Fill: the state palette, where "venue_ink" or "make_ink" resolves to the venue's ink (else the make's) mixed 0.3 toward black. Mark: the palette's ink. Clock: the palette's accent. | Always (`TC:1970-1971`, `TC:2013-2033`) | State: panel. Clock: clock sheet. |

Notes:

- Tech builds its own state plate (`TC:2013-2033`) and does not use `CardStatePlate`. The plate is raised with a
  black keyline; the shared plate has no bevel.
- The state plate and the figure hex sit on the photo's top edge. They are printed over the art window, and the
  opening's top inset keeps the fitted photo below them.
- [computed] A full-step live lot with an analysis, engagement and a spec row leaves the art 43.2 mm of height
  (88 less 3.6 bottom, less rows of 3.6, 12, 8.8 and 3.2, less four gaps of 0.8, less the 10.4 mm name plate). With
  the hex printing, the photo's opening is then 57.2 mm wide and 31.4 mm tall.
- [registry] `card_frame_layers` (tech) has an `art_v2` row at 0, 0, 63, 50 and a `fade_v2` ink row at 0, 38, 63, 12:
  art running under the name plate with a fade. The Swift stacks the name plate under the art and draws no fade
  (`TC:1889-1894`). The same table has an `ink_name` type row at 40, 81.2, 18, 3.2; the Swift prints the venue mark
  there, and no frame prints the foil's ink name (`TC:498` has no caller on the face; grep).
