# Our card: the house frame

Paper stock and one column with a fixed box for every zone. It is the frame of the commons (dress tier `plain`), one of the two on the open shelf, and
the one every card wears until its face row has been read.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.5 House (`HouseFrame`, `TC:2172-2318`), named "Nuke" in the app

[Labelled drawing: every layer row of this frame, numbered](plates/house.svg) · [the same, one card per kind of layer](plates/house-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock `CardInk.paper`. Colour scheme light. No metal. Border ink is the make's ink `print.ink`, not the
field ink: this frame never takes the venue's colour. Type is `CardInk.black`. This is the fallback frame
(`TC:360`) and the only frame where every zone has a fixed box in mm.

**One shift.** `dy` is 10.4 mm when the lower row has nothing to print, else 0 (`TC:2213`). It moves the analysis
line, the price row and the second rule down, and the art window grows by the same amount. The lower row and the
footer do not move.

**Decoration and zones, in draw order.** `+dy` marks a box that shifts.

| # | Zone key | Prints | Box (mm) | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1 | (border) | The border: the make's ink mixed 0.1 toward black; field screen (contrast 0.1, centre 31.5, 88); ink grain. | 0, 0, 63, 88 `TC:2180-2182` | none | Make's ink | Always | Grey (0.75, 0.78, 0.8) when the car has no foil row (`TC:497`). | none |
| 2 | (paper) | `CardInk.paper` with fine ink grain and a sunk bevel. | 2, 2, 59, 84 `TC:2183-2185` | none | Paper | Always | none | none |
| 3 | (keyline) | A hairline `max(0.5 pt, 0.14 mm)` in the make's ink mixed 0.2 toward black, 0.85. | 2.8, 2.8, 57.4, 82.4 `TC:2187-2189` | none | Make's ink | Always | none | none |
| 4 | name (door) | The year, then the model line (or the model mark, 3.5), pressed type, one line. | 3.6, 3.2, 43.8, 6.4 when the make prints; 3.6, 3.2, 55.8, 6.4 when it does not. Left aligned. `TC:2191-2201` | Year 4.2 heavy. Model 3.3 semibold, shrinks to 0.55 | `CardInk.black` | Always | No year: the model line alone. | Profile |
| 5 | make | The make mark, 3.2 mm tall, at most 12 mm wide. | 47.4, 4.6, 12, 3.4, right aligned `TC:2202-2205` | Fallback text 2.72 semibold | Black 0.88 | `prints("make")` and a make | Not drawn. | Panel |
| 6 | (rule) | A double rule in the make's ink mixed 0.25 toward black, 0.85. | 3.6, 9.5, 55.8, 0.6 `TC:2206` | none | Make's ink | Always | none | none |
| 7 | art (not a zone here) | The photo pager with the hairline window edge. | 3.6, 10.6, 55.8, 47.4 + dy with no analysis; 3.6, 10.6, 55.8, 43.6 + dy with one `TC:2216` | none | none | Always | The pager's empty states. | The photo page opens the profile. |
| 8 | analysis | The analysis line at size 1.6: lead, bar, range. | 3.6, 54.7 + dy, 55.8, 3.9, left aligned `TC:2217-2220` | Lead 1.6 semibold; range 1.52 | Lead black; range black 0.6; band the make's ink mixed 0.2 toward black, 0.6 | An analysis exists | Not drawn; the art window is 3.8 mm taller. | Price details, else the panel |
| 9a | move (price door) | The price label, and under it the amount. | 3.6, 59 + dy, 36, 9.4, left aligned `TC:2222-2244` | Label 1.9 semibold, 1 line. Amount 4.0 bold, shrinks to 0.6; 2.4 when there is no positive number | Label black 0.58; amount black | Always | "No price listed" at 2.4. | Price details, else the bid sheet, else the panel |
| 9b | move (inside the price door) | Beside the amount: "$X median" over "N asks" when `comparableAsks` holds; else the phrase. | Inside box 9a, after the amount `TC:2229-2237` | Median 1.85 semibold, 2 lines; phrase 1.7 regular, 1 line, shrinks to 0.7 | Median black 0.78; phrase black 0.62 | Not compact, and comparable asks or a phrase exist | Not drawn. | The same door as the price |
| 10a | state | The state mark as plain type, no plate. | Top of box 40, 59 + dy, 19.4, 9.4, right aligned `TC:2247-2249` | 1.5 semibold | Black 0.62. The state palette is not used. | Always | "Live" or "For sale". | Panel |
| 10b | move2 (clock door) | A clock glyph and the clock text. | Box 10, under the state mark `TC:2250-2258` | 2.0 semibold | `CardInk.clockRed` | The item has an end time (`hasClock`), running or not | Box 10c prints. | Clock sheet |
| 10c | seller, title, cylinders | Up to two listing claims the lower row did not print, stacked, value only, in the corner wording. | Box 10, under the state mark `TC:2259-2262` | 1.6 semibold condensed (2 lines for a title status) | Black | No end time, and claims exist | Not drawn. | Panel |
| 11 | (rule) | A double rule, black 0.3. | 3.6, 68.8 + dy, 55.8, 0.6 `TC:2266` | none | Black | Always | none | none |
| 12 | source, location | The decal strip, and under it the location as plain text. | 3.6, 70, 55.8, 9, left aligned `TC:2267-2273` | Decals 2.1 heavy condensed; location 1.9 medium, 1 line | Black | `prints("specs")`, the listing has qualifiers, and (no cells, or an odometer note). Location also needs `prints("location")`. | Box 12' or 12'' prints. | Decals: source sheet. Location: county sheet. |
| 12' | location | A map-pin icon and the location, up to 2 lines. | 3.6, 70, 55.8, 9, left aligned `TC:2274-2277` | 1.8 regular | Black 0.68 | No decals, no cells, `prints("location")`, and a location | Not drawn. | County sheet |
| 12'' | bar and others (per spec) | The spec line: `print.stats` (all of them, as many as fit, with "+n"). | 3.6, 70, 55.8, 9, left aligned `TC:2279-2282` | Label 1.15 black expanded; value 1.4 bold condensed | Label black 0.65; value black | No decals and cells exist (`prints("specs")` and at least one stat, or the HP) | Not drawn; `dy` is 10.4. | Panel (cites that field) |
| 13a | source | The venue mark, 4.2 mm tall, on a light ground. | 3.6, 80.4, 55.8, 4.2, left `TC:2286-2287` | 1.4 medium when it is text | Black 0.6 | Always | The venue's name as text. | Source sheet |
| 13b | source (door) | "Posted <age>" when the listing gives a posted date; else "First seen <age>". | Footer, after the mark `TC:2288-2295` | 1.4 medium, 1 line | Black 0.6 | A classified with a posted date or a first-seen date not in the future | Not drawn. | Source sheet |
| 13c | set | `setWords` (up to 2 lines, right aligned), then the set mark at 2.6 mm. | Footer, right `TC:2297-2303` | 1.4 medium | Black 0.6 | Words: `prints("set")`. Mark: always. | Words: "Catalogue". Mark: an info circle. | Panel |

Notes:

- The cells that decide the lower row are `specs(p)` (`TC:2313-2317`): the first three stats, or the horsepower as
  a stat when there are none. The line then prints every stat, not just three (`TC:2280`).
- House draws no figure zone, no engagement, no flavour text and no info strip. It declares `flavor`
  (`CM:70`, `CM:77`) and never calls `zone("flavor")`.
- The price label sits over the amount, and the amount is the largest price type on any frame: 4.0 mm, which is
  23.3 pt at life size (`u` 5.816) and 22.1 pt in a 361 pt box (`u` 5.521). [computed]
- The art window is 55.8 x 47.4 mm (1.18 to 1) with no analysis and 55.8 x 43.6 mm (1.28 to 1) with one. The
  struct's comment calls it "a 6:5 photo window" (`TC:2170`). [computed]
- [registry] `card_frame_layers` (house) differs from the Swift in four places: the price row is 40 mm wide where
  the Swift's box is 36 mm; the `counts` plate is described as three counts in sunk cells where the Swift prints a
  spec line, decals or the location; a `credit` type row sits where the Swift prints the venue mark and "Posted";
  and the wordmark row is keyed `name` where the Swift taps it as `make`.
