# 30. Serial number

This copy's own number within a counted run. The reference game prints none; sports cards do. Ours has a place for it in the database and no rows.

| | |
|---|---|
| Zone | 30, `serial`, group: Stamps |
| Job | This copy's own number within a counted run. |
| Called, on the reference cards | serial number, print run stamp |
| Called, on our card | none on the face; `card_print_copies` in the database |
| Counted on | 0 of 29 faces of the 30th set; 0 of 7 full sheets of 1996 to 2011; 0 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 0 of 6 |
| Rows of `card_frame_zones` that name it | none |

## On the reference cards

- On none of the reference faces or sheets ([presence and positions 4.1](../reference/anniversary-set/matrix.md)).
- On sports cards: copy number, slash, size of the run, in foil digits on the front or the back ([parallels 5.4](../reference/parallels.md)).
- Each parallel has its own colour and its own run. The smaller the run, the higher it stands on the ladder ([parallels 5.3](../reference/parallels.md)).

## How it is made

A finishing step done after the card is printed ([parallels 5.4](../reference/parallels.md)).

## On our card

- Nothing on the face. A serial would show in the panel behind the strip, for an issued copy ([zone states 6.12](../ours/zone-states.md)).

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Edition and serial | an exact, issued, non-withdrawn copy | SQL function; the print tables are empty | never today |

**When the data is missing.** Nothing is drawn. The print tables have no rows ([face fold 6.7](../backend/face-fold.md)).

## Gaps

None beyond the empty tables.
