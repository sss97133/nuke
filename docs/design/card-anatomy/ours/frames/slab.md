# Our card: the slab

A graded case drawn around a small printed card. The phone decides which lot gets it ([`../zone-states.md`](../zone-states.md), 6.6), and no grade exists
yet, so every slab prints UNGRADED.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md); how to read the tables is in [README.md](README.md).

### 4.7 The slab (`GradedFrame`, `TC:2497-2737`), named "Slab preview" in the app

[Labelled drawing: every part of the slab, numbered](plates/slab.svg). The boxes are worked out from the Swift's own sizes; no rule row holds them.

**Identity.** The whole 63 x 88 box is an acrylic holder (section 2.2 has its layers and geometry). It holds two
things: a paper label across the top and a small printed card in a well. The slab ignores the frame the server
gave, the foil recipe's inks, the venue's ink and the state palette. All its colours are constants
(`PI:155-186`): ivory label paper, near-black label ink, a fixed red for the state (`liveRed`), a fixed gold
gradient for the card's border, a near-black card face.

**How a card gets here.** `TradingCardChoice.frame` returns `.graded` when the pin is "By rule" and the print has a
showcase (`TC:359`), or when the menu pins "Slab preview" (`TC:358`). Section 6.6 lists the showcase conditions.
`card_frames` and `card_frame_layers` have no graded row [row, read 23:34:56 AST; registry].

**The label has two forms** (`TC:2513-2515`): the full label when `k.printsEveryZone` (the full step, `u` at or
above 4.6, a box 289.8 pt wide or more), else the compact label. For the slab `u` is the box width over 63, so the
gallery's 300 pt slab (`u` 4.762) draws the full label while its five neighbours draw the compact body. [computed]

**Full label** (`TC:2566-2606`). Paper 59.4 x 11.5 mm (section 2.2). Text column padded 1.25 mm by 0.9 mm; three
lines spread over its height.

| # | Zone key | Prints | Place | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| L0 | none | The holographic strip: a fixed six-stop gradient, 1.6 mm wide, full height. | Left edge. `TC:2569`, `PI:165-169` | none | Fixed | Always | none | none |
| L1a | none | "NUKE". | Line 1, left. `TC:2572` | 3.3 black expanded | Label ink | Always | none | Not tappable |
| L1b | none | The showcase's cabinet label, uppercased. | Line 1, after "NUKE". `TC:2573-2575` | 1.4 heavy condensed, tracking 0.12 mm, shrinks to 0.65 | Label muted | Always | "FRAME PREVIEW" when there is no showcase (a pinned slab). | Not tappable |
| L1c | source | The venue mark, 2.4 mm tall, on a light ground, uppercased when text. | Line 1, right. `TC:2577-2578` | 1.4 bold, shrinks to 0.5 | Label ink | Always | The venue's name as text. | Source sheet |
| L2a | state | The state mark, uppercased. | Line 2, left. `TC:2612` | 1.55 bold condensed; the line shrinks to 0.55 | `liveRed`, whatever the state | Always | "Live" or "For sale". | Panel |
| L2b | move2 (clock door) | The clock text. | Line 2, after the state. `TC:2613-2615` | 1.55 bold condensed | `liveRed` | The item has an end time, running or not | Not drawn. | Clock sheet |
| L2c | move (price door) | The price label, then the amount, right aligned in 20.8 mm. | Line 2, right. `TC:2617-2621` | Label 1.55 bold condensed. Amount 2.0 heavy condensed | Label muted; amount label ink | Always | "No price listed". | Price details, else the bid sheet, else the panel |
| L3 | imprint | "ID" and the first eight characters of the vehicle id, uppercased; then a Code 128 barcode of the same characters, at most 17 mm wide and 2 mm tall. | Line 3. `TC:2583-2594`, `PI:216-234` | 1.4 medium monospaced, tracking 0.1 mm | Label ink | The item has a vehicle id | Not drawn. | Panel ("Card design") |
| L4 | (rule) | A 0.5 pt vertical rule. | Before the grade box. `TC:2599` | none | Label rule | Always | none | none |
| L5 | set | The grade box, 17 mm wide: "NUKE GRADE" over the grade. | Right end. `TC:2600`, `TC:2629-2647` | Caption 1.35 semibold condensed, tracking 0.15 mm. Grade 8.2 heavy condensed, shrinks to 0.5 | Caption muted; grade label ink | Always | "UNGRADED" (2.6 heavy condensed, tracking 0.12 mm) over "Why this frame" (1.3 semibold, muted), on a diagonal hatch. This is the only state that occurs: `TradingCardPrint.grade` is never set (`TC:379`). [corrections S11] | Panel: "Why this frame", the showcase's explanation or "This is a frame preview.", and "Ungraded. The holder does not certify identity, originality or condition." (`TC:3327-3365`) |

**Compact label** (`TC:2521-2564`), under the full step.

| # | Zone key | Prints | Place | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| C0 | none | The holographic strip, 1.6 mm. | Left edge. `TC:2523` | none | Fixed | Always | none | none |
| C1a | state | The state mark, uppercased. | Line 1, left. `TC:2527` | 1.4 bold | `liveRed` | Always | "Live" or "For sale". | Panel |
| C1b | source | The venue mark, 3.2 mm tall. | Line 1, after the state. `TC:2528` | 1.4 bold | Label ink | `prints("source")` and the pair fits the line; else the state mark prints alone (`TC:2525-2531`) | Left off. | Source sheet |
| C2 | move (price door) | The amount alone. There is no price label on this form. | Line 2. `TC:2532` | 1.4 bold, never shrunk or cut | Label ink | Always | "No price listed". | Price door |
| C3 | set | The grade box, 17 mm wide: "NUKE" over the grade. | Right end. `TC:2538-2541`, `TC:2550-2564` | "NUKE" 1.1 heavy expanded; grade 4.4 heavy condensed | Muted; label ink | `prints("analysis")` (true at every step with the live ranks) | "UNGRADED" at 2.6 heavy condensed on the hatch. | Panel |

**The printed card in the well** (`TC:2650-2736`). The card is 58.4 mm wide with a 1.3 mm gold border and a
55.8 mm wide black face.

| # | Zone key | Prints | Place | Type | Ink | Prints when | If the value is missing | Tap |
|---|---|---|---|---|---|---|---|---|
| W1a | make | The make mark, 2.8 mm tall, at most 10 mm wide. | Name line, left. The line is 4.6 mm tall, padded 1.7 mm. `TC:2695` | Fallback text 2.38 semibold | White | A make exists. Not gated by `prints("make")`. | Not drawn. | Panel |
| W1b | name (door) | The year, then the model line (or the model mark, 3.5), one line. | Name line. `TC:2696-2704` | Year 3.4 heavy condensed. Model 2.7 heavy condensed, shrinks to 0.65 | Year `goldHi`; model white | Always | No year: the model alone. | Profile |
| W2 | (rule) | A 0.5 pt gold rule. | Under the name line. `TC:2661` | none | `goldLine` | Always | none | none |
| W3 | art | The art slot, held square, the photo fitted whole. This is the only frame where the art is a zone. | 55.8 x 55.8 mm. `TC:2711-2716` | none | none | Always | The pager's empty states. | Profile |
| W4 | (rule) | A 0.5 pt gold rule. | Under the art. `TC:2663` | none | `goldLine` | Always | none | none |
| W5 | engagement | Four cells in a row: Bids, Bidders, Comments, Watching. Label over value; no second line. | Stat row, 6.2 mm tall. `TC:2664-2678` | Label 1.25 bold condensed uppercase; value 2.4 bold; both shrink to 0.65 | Label `goldInk`; value white | An engagement row exists for this vehicle, the lot is live, its status is known, and the row is not empty. Not gated by `prints("engagement")`. | Row W5' prints. | Panel |
| W5' | bar, seller, title, cylinders or counts (per cell) | Up to three specs, in the order Miles, Trans, Engine, Color, leaving out one whose first word the name already prints (`PI:198-208`). Label over value, with 0.5 pt gold dividers. | Stat row, 6.2 mm tall. `TC:2719-2736` | Label 1.15 heavy expanded uppercase, tracking 0.18 mm; value 1.9 bold condensed, shrinks to 0.6 | Label `goldInk`; value white | W5 did not print and `prints("specs")` | The row keeps its height, empty. | Panel (cites that field) |

Notes:

- The slab prints no analysis, no location, no flavour text, no figure, no set words, no set mark and no imprint
  strip. Its `imprint` zone is the ID line; its `set` zone is the grade box.
- The state mark is red for every state, including "For sale" and "Ended". The slab does not read
  `card_zone_palettes`.
- The gold border is a fixed gradient (`GradedSlab.foil`, `PI:179-183`), not the foil shader and not the metal of
  the production tier. The photo inside still takes the car's own foil (layer 7c in section 2.1).
- Three line widths are in points and do not scale: the two gold rules and the label rule (0.5 pt each), the stat
  dividers (0.5 pt) and the card's outline (0.5 pt) (`TC:2539`, `TC:2599`, `TC:2661`, `TC:2663`, `TC:2688`,
  `TC:2724`).
