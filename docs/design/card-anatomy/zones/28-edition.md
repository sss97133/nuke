# 28. Edition stamp

A mark that this copy is from a named print run. Our tables have a place for it and no rows.

| | |
|---|---|
| Zone | 28, `edition`, group: Stamps |
| Job | A mark that this copy is from a named print run. |
| Typical box (mm) | 3.4, 46.6, 5.2 x 4.2 (median of the first piece on 5 upright faces of 1999 to 2023) |
| Called, on the reference cards | first-edition stamp |
| Called, on our card | none on the face; `card_print_editions` in the database |
| Counted on | 5 of 29 faces of the 30th set; 2 of 7 full sheets of 1996 to 2011; 0 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 0 of 6 |
| Rows of `card_frame_zones` that name it | none |

## On the reference cards

- On 5 of the 29 faces, all from 1999 to 2002 ([presence and positions 4.1](../reference/anniversary-set/matrix.md)). It belongs to the copy, not to the card: the same card exists with and without it ([reference triggers 6.3](../reference/anniversary-set/triggers.md)).
- The same small mark in the same place, at the left end of the strip under the picture ([zones 1996 to 2011 12.1](../reference/early-1996-2011/zone-inventory.md)).
- The 2026 reprints do not carry it ([reprints 8.4](../reference/anniversary-set/reprints.md)).

<details>
<summary>Measured: 30th set: 5 of 29 faces carry it</summary>

Absent on: F06, F07, F08, F09, F10, F11, F12, F13, F14, F15a, F15b, F16, F17, F18, F19, F20, F21, F22, F23, F24, F25, F26, F27, F28.

| Face | Card measured | Element | Kind | Box (mm) | Encodes | Type: cap height; weight; case |
|---|---|---|---|---|---|---|
| F01 | Charizard, Base Set 1999 | "EDITION 1" stamp (black) | stamp | 3.5, 46.6, 5 x 3.3 | print run: 1st Edition (the scanned copy) | - |
| F02 | Misty, Gym Heroes 2000 | "EDITION 1" stamp | stamp | 11.5, 77.9, 4.8 x 4.2 | print run: 1st Edition (the scanned copy) | - |
| F03 | Erika's Jigglypuff, Gym Challenge 2000 | "EDITION 1" stamp | stamp | 3.5, 46.7, 4.7 x 3.9 | print run: 1st Edition (the scanned copy) | - |
| F04 | Sneasel, Neo Genesis 2000 | "EDITION 1" stamp | stamp | 3.3, 46.8, 5 x 4.4 | print run: 1st Edition (the scanned copy) | - |
| F05 | Shining Celebi, Neo Destiny 2002 | "EDITION 1" stamp | stamp | 3.2, 46.9, 4.9 x 4.3 | print run: 1st Edition (the scanned copy) | - |

Spread over the 4 upright Pokémon faces that carry it (the zone's whole box on each face): centre x 5.7 to 6.0 mm, centre y 48.2 to 49.0 mm, width 4.7 to 5.0 mm, height 3.3 to 4.4 mm.

</details>

<details>
<summary>Measured: 1996 to 2011: 2 of 7 full sheets carry it</summary>

| Sheet | Family | Card image | Row | Element | Kind | Box (mm) |
|---|---|---|---|---|---|---|
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 9 | 1st Edition stamp: black disc with "1" under an arched "EDITION" | stamp | 4.5, 46.9, 4 x 3.1 |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 10 | 1st Edition stamp | stamp | 4, 46.8, 4.2 x 3.1 |

</details>

## How it is made

Black ink, on the black pass or a later one ([finishes 1.4](../reference/finishes.md)).

<details>
<summary>As drawn piece by piece: 5 pieces</summary>

| Card | Piece | Box (mm) | What it is for | Made as |
|---|---|---|---|---|
| F01, The 1999 frame | Edition stamp | 3.6, 46.6, 5.2 x 4.2 | first print run only | black ink |
| F02, The steel-plate class frame | Edition stamp | 10.4, 77.4, 5.2 x 4.2 | first print run only; not on the reprint | black ink |
| F03, The owner's-card frame | Edition stamp | 3.4, 46.5, 5.2 x 4.2 | first print run only; not on the reprint | black ink |
| F04, The late-2000 frame | Edition stamp | 3.3, 46.6, 5.2 x 4.2 | first print run only; not on the reprint | white: bare paper |
| F05, The foil-subject frame | Edition stamp | 2.7, 46.8, 4.8 x 4 | first print run only | black ink |

</details>

## On our card

- Nothing on the face. An edition would show in the panel behind the strip, for an issued copy ([zone states 6.12](../ours/zone-states.md)).

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Edition and serial | an exact, issued, non-withdrawn copy | SQL function; the print tables are empty | never today |

**When the data is missing.** Nothing is drawn. The print tables have no rows ([face fold 6.7](../backend/face-fold.md)).

## Gaps

None beyond the empty tables.
