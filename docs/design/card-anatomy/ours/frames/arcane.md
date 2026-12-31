# Our card: the arcane frame

A field of ink with serif bars and a parchment rules box. No car reaches it by its data today: its weight in the hash pick is 0 and no dress tier names
it. It is reached from the menu and the gallery.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.6 Arcane (`ArcaneFrame`, `TC:2329-2491`)

[Labelled drawing: every layer row of this frame, numbered](plates/arcane.svg) · [the same, one card per kind of layer](plates/arcane-layers.svg). The boxes are the rule rows'; the Swift lays the face out itself ([README.md](README.md)).

**Identity.** Stock `CardInk.night`. Colour scheme dark. No metal. Border ink is `k.fieldInk`. The bars are tones of
the ink (`bar` = the field ink mixed 0.62 toward white). Type is serif throughout: black on the bars and the
parchment, white on the border. `card_frames` gives this frame weight 0 [registry, read 23:01:15 AST], so the
server's hash pick never chooses it ([registry] `functions/vehicle_card_face.sql`). It is reached through the menu's
pin, the gallery, or a cohort row that names it. No dress tier names arcane ([registry]
`rows/card_dress_tiers.json`, read 23:01:25 AST; 8.8), so with today's rows that leaves the pin and the gallery.

**Decoration, in draw order.**

| # | Layer | Box (mm) | Material | Where |
|---|---|---|---|---|
| 1 | Border | 0, 0, 63, 88 | A top-to-bottom gradient: the field ink mixed 0.2 toward white, the ink, the ink mixed 0.4 toward black; field screen (contrast 0.16, centre 31.5, 30); heavy ink grain (mottle 0.09, tooth 0.08, seed 2). No inner frame. | `TC:2340-2344` |

**The stack.** A vertical stack, spacing 0.9 mm, padded 4.2 mm left and right, 3.8 mm top, 3.2 mm bottom
(`TC:2346`, `TC:2413-2414`). The column is 54.6 mm wide; the two bars are 57 mm wide (1.2 mm past it each side).
[computed]

| # | Zone key | Prints | Place and size | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| 1a | name (door) | The model line (or the model mark, 3.5). | Flow, first: the title bar. Min height 5.6 mm, padded 1.8 mm by 0.4 mm. `TC:2348-2352`, `TC:2359-2363` | 2.9 bold serif, 1 line, shrinks to 0.55 | `CardInk.black` on the bar tone | Always | none | Profile |
| 1b | mana | The model year as an apostrophe and two digits, such as '87 (`shortYear`, `TC:407`). | Title bar, right. `TC:2353-2357` | 2.4 bold serif, shrinks to 0.6 | `CardInk.black` | A year exists. Not gated by `prints`. | Not drawn. | Panel ("Model year") |
| 2 | art (not a zone here) | The photo pager with the hairline window edge. | Flow, row 2, `layoutPriority(-1)`. 54.6 mm wide. `TC:2366-2367` | none | none | Always | The pager's empty states. | The photo page opens the profile. |
| 3a | type | "Vehicle — " and the make's name. | Flow, row 3: the type line. Min height 5 mm. `TC:2371-2374` | 2.0 bold serif, 1 line, shrinks to 0.6 | `CardInk.black` on the bar tone | `prints("make")` | "Vehicle — make not recorded". | Panel ("Vehicle identity") |
| 3b | state, then the clock door | The state mark and running clock as coloured type, no plate. | Type line, right of a spacer. `TC:2376-2377` | 1.55 black serif, standard width, not uppercased | The state palette's fill colour as the type colour; the clock in the palette's accent | Always | "Live" or "For sale". | State: panel. Clock: clock sheet. |
| 3c | set | The set mark at 3.2 mm (the largest on any frame). | Type line, last. `TC:2378` | none | Section 3.10 | Always | An info circle. | Panel |
| 4a | move (price door) | One line: the price label, a dash, the amount, and the phrase with a full stop. | Flow, row 4: the rules box, first line. `TC:2429-2438` | Label 1.9 bold serif; amount 2.1 bold serif; phrase 1.7 serif; the line shrinks to 0.7 | `CardInk.black` | Always. The phrase: not compact, no analysis, and a phrase exists. | "No price listed". | Price details, else the bid sheet, else the panel |
| 4b | analysis | The band block at size 1.65 in serif italic, the verdict ending in a full stop. No phrase here. | Rules box. `TC:2439-2444` | Verdict 1.65 semibold serif italic; range 1.57 | Verdict the band accent darkened; lead black 0.85; range black 0.6 | An analysis exists | Not drawn. | Price details, else the panel |
| 4c | engagement | The engagement as one sentence: "14 bids · 9 bidders · 38 comments · 322 watching". A count the reader did not see is left out. | Rules box. `TC:2446-2450`, `TC:2888-2890` | 1.65 semibold serif, up to 2 lines | Black 0.85 | `k.printedEngagement` and at least one count | Not drawn. | Panel |
| 4d | bar and others (per spec) | The specs as rules text, label then value: 2 with engagement, else 6 with no analysis, else 4. One column up to three specs, two columns above. | Rules box. `TC:2423`, `TC:2427`, `TC:2451-2471` | Label 1.65 semibold serif; value 1.65 serif, up to 2 lines | Black 0.82 | `prints("specs")` and stats exist | Not drawn. | Panel (cites that field) |
| 4e | seller, title, cylinders | The claims line in serif. | Rules box. `TC:2472-2473` | 1.65 serif semibold label; 1.65 serif value | Black 0.82 | `prints("flavor")` and claims exist | Not drawn. | Panel |
| 4f | location | A map-pin icon and the location. | Rules box. `TC:2474-2479` | 1.6 serif, 1 line | Black 0.75 | `prints("location")` and a location | Not drawn. | County sheet |
| 4g | flavor | A short centred rule, then what the listing says. | Rules box, last. `TC:2480-2484` | 1.65 serif italic, up to 2 lines | Black 0.72 | `prints("flavor")` and a note | Not drawn, rule included. | Panel |
| 4 plate | (tone) | The rules box: parchment with tooth and no edge, padded 1.8 mm by 1.3 mm. | Behind 4a to 4g. `TC:2486-2489` | none | `CardInk.parchment` | Always | none | none |
| 4h | pt | Horsepower, a slash, torque, on a small bar-tone tablet. | Over the rules box's bottom right corner, pushed 1.2 mm right and 2.2 mm down, so it overlaps the set line. `TC:2387-2397` | 2.4 bold serif | `CardInk.black` | `prints("figure")`, the drivetrain is not absent, and both horsepower and torque exist | Not drawn. | Panel ("Performance") |
| 5a | source | The venue mark, 2.6 mm tall, on a dark ground. | Flow, last row, on the border. Min height 3.2 mm. `TC:2401-2402` | 1.3 semibold | White 0.85 | Always | The venue's name as text. | Source sheet |
| 5b | set | The set words, left aligned. | Last row, after the mark. The row gives up 13 mm on the right when the P/T tablet prints. `TC:2403-2411` | 1.3 semibold | White 0.85 | `prints("set")` | "Catalogue". | Panel |

Notes:

- Arcane prints the make as words in the type line and draws no make mark. [`TC:2372`]
- The specs here are `print.stats`, not `print.cells`; claims print on their own line (4e).
- The P/T tablet's condition reads `face.horsepower` and `face.torque` directly (`TC:2388`). The other frames'
  figure reads `print.headline`, which needs the reader's label to be "HP" (`TC:411-414`).
