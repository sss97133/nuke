# Our card: the compact body

Below about 290 pt of face width, creature, battle, stages, house and arcane stop drawing their own layouts and share this one: four blocks in a stack on
the frame's own board.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.8 The compact body (`CardCompactBody`, `CC:112-456`)

**When it draws.** For creature, battle, stages, house and arcane whenever the step is under full (`TC:643`).
Tech and the slab never use it. With the live steps that is a face `u` under 4.6: the mid step (3.6 to 4.6) and
the thumb step (under 3.6).

**What it is.** One body shared by five frames: four blocks in a vertical stack, spacing 0.9 mm (`CC:145-157`),
on the frame's own board, padded by the frame's inset. The frame supplies only the board, the inks, the name's
type style and the two plates. The art block takes whatever height the other blocks leave, with a floor of 16 mm
(`CC:118`, `CC:315`).

**Block order** (`CC:49-56`): name, art and price are sorted by the y of the frame's own `card_frame_layers` rows
keyed `name`, `art` and `move`; the foot is always last. A frame missing any of the three rows keeps the built-in
order (`CC:60-66`).

| Frame | Order | Why |
|---|---|---|
| creature, stages, arcane | name, art, price, foot | [row, read 23:34:56 AST] Their rows place name above art above move. |
| battle | art, name, price, foot | [row] The name banner's row is at y 55.5, under the art's at y 11. |
| house | name, art, price, foot | [row] House has no row keyed `move`, so the built-in order is used. |

This is the one place where a `card_frame_layers` row changes what the face draws (`CC:49-56`).

**Per-frame style** (`CC:161-242`, `CC:288-309`, `CC:418-435`). Every ink here is the make's ink `print.ink`; the
compact body never takes the venue's ink.

| Frame | Inset (mm) | Board | Name type | Name plate | Price panel | Panel type | Foot ink |
|---|---|---|---|---|---|---|---|
| house | 3.6 | As the full frame: ink border, paper at 2, 2, 59, 84, keyline. | Default design, black | None (the paper) | A double rule at its top edge | Black; soft black 0.6 | Black 0.75 |
| creature | 4.4 | As the full frame: metal board, light field at 2.6, 2.6, 57.8, 82.8, but in the make's ink. | Rounded, black | None (the field) | Sunk parchment plate tinted 0.06 with the ink | Black; soft black 0.62 | Black 0.75 |
| battle | 4.2 | As the full frame: night, burst, foiled metal band (`CC:194`). No gem. | Condensed italic uppercase, white with a black 1 pt outline | A rectangle with the ink gradient and a metal stroke (not the slanted banner) | Sunk night plate, 2 mm chamfers | White; soft white 0.72 | The tinted metal's highlight 0.85 |
| stages | 4.2 | As the full frame: ink border, metal keyline, night field. No level badge. | Condensed italic uppercase, white | A rectangle with the ink gradient, field screen and a raised bevel | Sunk parchment plate | Black; soft black 0.6 | White 0.8 |
| arcane | 4.6 | Differs from the full frame: `CardInk.black` to the edge, then the ink gradient on a rounded rectangle (corner 1.2 mm) at 3, 3, 57, 82 with a raised bevel (`CC:203-212`). The full frame has no black ring. | Serif, black | A raised plate, corner 2.2 mm, the ink mixed 0.72 toward white | Sunk parchment plate | Black serif; soft black 0.6 | White 0.85 |

**The blocks.**

| Block | Zone key | Prints | Type | Prints when | If the value is missing | Tap (pager doors) |
|---|---|---|---|---|---|---|
| name | name (door) | The model line, whole, on as many lines as it needs. Plain text: the model mark (3.5) is not used here. | 4.0 heavy, in the frame's name style (`CC:248`) | Always | none | Profile |
| name | name (door) | The year, under the name, left. | 1.5 bold at 0.72 opacity (`CC:266`) | A year exists | Not drawn. | Profile |
| name | figure (creature, battle) or level (stages) | "HP" and the horsepower, right of the year. | Label 1.5 heavy; value 2.4 heavy (`CC:270-278`) | `prints("figure")` (mid step), the frame has a figure zone (not house or arcane, `CC:30-36`), and a headline | Not drawn. | Panel |
| name | make | The make mark, 2.8 mm tall, at most 16 mm wide. Battle and arcane get a mark here; their full layouts print the make as words. | Fallback text 2.38 semibold (`CC:279`) | `prints("make")` (mid step) and a make | Not drawn. | Panel |
| art | art (not a zone) | The art slot, min height 16 mm, a window shade and a black 0.8 outline. | none (`CC:313-321`) | Always | The slot's empty states. | Grid: the cell's own tap. Pager: the photo page opens the profile. |
| art | state, then the clock door | The state plate in the art's top left corner, 0.8 mm in: the mark and, while the clock runs, a divider and the clock. On two lines when one line is wider than the art. 0.8 mm chamfers, raised, black keyline. | 1.5 heavy, uppercased (`CC:325-352`) | Always | "Live" or "For sale". | State: panel. Clock: clock sheet. |
| price | move (price door) | The price label beside the amount; the label over the amount when one line is too narrow. | Label 1.5 semibold, soft ink. Amount 4.4 heavy; 3.6 when there is no positive number (`CC:357-374`) | Always | "No price listed" at 3.6. | Price door |
| price | analysis | Thumb step: the bar alone, `max(1.9 mm, 6 pt)` tall, full width. | none (`CC:376-383`) | `prints("analysis")`, `compact_analysis`, and an analysis | Not drawn. | Price details, else the panel |
| price | analysis | Mid step with an analysis: the analysis line at size 1.5 (lead, bar, range). | 1.5 semibold; range 1.425 (`CC:384-385`) | `prints("analysis")`, not `compact_analysis`, and an analysis | The phrase below. | Price details, else the panel |
| price | analysis | Mid step with no analysis: the phrase. Here the phrase is a zone. | 1.5 medium, soft ink, wraps (`CC:386-388`) | `prints("analysis")`, not `compact_analysis`, no analysis, and a phrase | Not drawn. | Price details, else the panel |
| price | move2 | A map-pin icon and the location, wrapping. The key is `move2`, not `location`. | 1.5 semibold, soft ink (`CC:391-396`) | `prints("location")` (mid step) and a location | Not drawn. | With pager doors: the panel. The key's route is the clock (`CM:55`), and the clock door needs an end time (`TC:785-787`). Only a classified's feed row carries a location (`EF:210`; a live lot's is built with `location: nil`, `EF:188`) and a classified has no end time (`EF:208`), so the route always falls to the panel, titled "Auction timing". The county sheet, which the `location` key opens (`CM:57`), is not reached from here. [corrections S12; re-read] |
| price | bar and others | Up to three specs, one a line (`print.cells(3, claims: 1)`). | Label 1.5 semibold; value 1.5 regular (`CC:406-416`) | `prints("specs")`. No live step ranks specs in while still under full, so this never prints today (`CC:404-405`). | Not drawn. | Panel |
| foot | source | The venue mark, `max(2.6 mm, 10 pt)` tall. | 1.4 bold when text (`CC:441`) | `prints("source")` (every step) | The venue's name as text. | Source sheet |
| foot | set | The card number "n/t" joined with the built line. | 1.4 bold (`CC:444-447`) | `prints("set")`. Never under the full step with the live ranks. | Not drawn. | Panel |
| foot | set | The set mark, `max(2.6 mm, 9 pt)` across. | none (`CC:448`) | Always | An info circle. | Panel |

**What each step prints** [computed from the gates and the live ranks in 1.3]:

- Mid: name, year, figure (creature, battle, stages), make mark, art, state plate, price label and amount, the
  analysis line or the phrase, the location, venue mark, set mark.
- Thumb: name, year, art, state plate, price label and amount, the bar, venue mark, set mark.

Notes:

- The compact body prints no engagement, no flavour text, no info strip, no claims and no torque (`CC:71`).
- The bar's band colour here is the style's fixed tone of the make's ink (`CC:221`, `CC:230`), not the band
  palette's accent. The compact body never reads the `band` rows of `card_zone_palettes`.
- The state plate's "venue_ink" fill resolves here to the make's ink mixed 0.3 toward black (`CC:329`). In the full
  frames it resolves to the venue's ink first (`TC:2801`). So a "For sale" plate is the venue's colour at full size
  and the make's colour in the grid.
- The compact set line would print "58/102" where the full frames print "Catalogue #58" (`CC:444`, `TC:121-124`,
  `TC:2872`).
- The style's `clock` ink (`CC:102`) has no reader in this file; the clock takes the state palette's accent
  (`CC:338`). (grep)
- [computed] At two across (`u` about 2.8) the name is 11.2 pt and the amount 12.3 pt (10.1 pt when it is words,
  which the floor raises to 10.5). Every other line of type on the cell is at the 10.5 pt floor: the year, the state
  plate, the price label and the foot. In card millimetres the floor is 3.75 mm there.
