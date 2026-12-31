# The 34 zones

One sheet per zone. A zone is a part of a card with one job, and cards of different styles share it. The number is the same in every table of this set.

Each sheet has the same seven parts: what the zone is for, its properties, what it does on the reference cards, how it is made, what fills it on our card, what triggers each state, and what is missing. The measured tables are folded away under a line that says how many rows they hold.

## How to read a sheet

- Boxes are x, y, width x height in millimetres from the top left corner of a 63 x 88 mm card.
- "Counted on" gives three studies: the 29 faces of the 30th set's Classic Collection, 7 full sheets of 1996 to 2011 and 23 full sheets of 2011 to 2026. A count is where the study boxed the zone.
- "Typical box" is a median and describes no single card.
- A trigger row is copied from [the backend's table](../backend/README.md), section 12. Its last cell is the server's clock; the phone keeps its own copy for up to an hour.
- "The code" is the Swift of the app at the commit named in [our card](../ours/README.md). What the code does was read, not watched on a phone.

## The list

| # | Zone | Group | 30th set, of 29 | 1996 to 2011, of 7 | 2011 to 2026, of 23 | Our layer rows, frames of 6 | What fills it on our card |
|---|---|---|---|---|---|---|---|
| 1 | [Card and corner](01-stock.md) | Body | 0 | 3 | 23 | 6 | board; no zone key |
| 2 | [Border](02-border.md) | Body | 29 | 7 | 23 | 6 | border, metal band, frame; no zone key |
| 3 | [Frame plate](03-plate.md) | Body | 19 | 7 | 18 | 6 | field, frame, burst, name bar, panels; no zone key |
| 4 | [Stage or class line](04-class_line.md) | Identity | 29 | 7 | 23 | 4 | `state`; on arcane also `type` |
| 5 | [Lineage](05-lineage.md) | Identity | 12 | 6 | 10 | 0 | `evolves` in the rule rows; not in the app |
| 6 | [Name](06-name.md) | Identity | 29 | 7 | 21 | 6 | `name` |
| 7 | [Sub-class mark](07-subclass.md) | Identity | 14 | 0 | 9 | 0 | none |
| 8 | [Owner or faction mark](08-faction.md) | Identity | 8 | 0 | 0 | 0 | `seller` |
| 9 | [Kind marker](09-kind.md) | Identity | 27 | 7 | 18 | 1 | `make` stands in its place; the rule rows give the element to `cylinders` |
| 10 | [Headline number](10-headline.md) | Numbers | 26 | 7 | 12 | 4 | `figure`; also `combo` (torque, battle) and `pt` (horsepower and torque, arcane) |
| 11 | [Level](11-level.md) | Numbers | 6 | 4 | 0 | 1 | `level` (stages) |
| 12 | [Cost](12-cost.md) | Numbers | 1 | 7 | 12 | 4 | `move` (evidence letters, creature), `cost` (battle), `mana` (arcane), `engagement` |
| 13 | [Art window](13-art.md) | Picture | 29 | 7 | 23 | 6 | `art` |
| 14 | [Picture credit](14-credit.md) | Picture | 28 | 7 | 18 | 3 | `credit` in the rule rows; not drawn |
| 15 | [Info strip](15-info.md) | Facts and text | 8 | 6 | 4 | 1 | `info` (creature); `dex` in the rule rows |
| 16 | [Ability block](16-ability.md) | Facts and text | 13 | 3 | 6 | 1 | `analysis` |
| 17 | [Move rows](17-moves.md) | Facts and text | 27 | 7 | 20 | 5 | `move` (price), `move2` (clock) |
| 18 | [Weakness, resistance, retreat](18-matchups.md) | Facts and text | 25 | 7 | 11 | 5 | `bar`, `specs`; claims share the cells |
| 19 | [Rule box](19-rule.md) | Facts and text | 18 | 0 | 13 | 0 | none |
| 20 | [Flavour text](20-flavor.md) | Facts and text | 6 | 5 | 4 | 3 | `flavor` |
| 21 | [Publisher or series mark](21-brand.md) | Print identity | 0 | 1 | 0 | 0 | `source`, `make` |
| 22 | [Set mark](22-set_mark.md) | Print identity | 28 | 5 | 22 | 6 | `set` |
| 23 | [Collector number](23-number.md) | Print identity | 29 | 6 | 22 | 6 | `set` (the words "Catalogue #N") |
| 24 | [Rarity mark](24-rarity.md) | Print identity | 29 | 7 | 21 | 0 | `set` (the tier mark and the production line) |
| 25 | [Regulation mark](25-regulation.md) | Print identity | 5 | 0 | 9 | 0 | none |
| 26 | [Rights line](26-rights.md) | Print identity | 29 | 6 | 23 | 6 | `imprint` |
| 27 | [Machine or collection code](27-code.md) | Print identity | 5 | 3 | 0 | 0 | `imprint` on the slab (the ID line and its bars) |
| 28 | [Edition stamp](28-edition.md) | Stamps | 5 | 2 | 0 | 0 | none on the face; `card_print_editions` in the database |
| 29 | [Event or timeline stamp](29-event.md) | Stamps | 28 | 0 | 1 | 0 | none |
| 30 | [Serial number](30-serial.md) | Stamps | 0 | 0 | 0 | 0 | none on the face; `card_print_copies` in the database |
| 31 | [Foil](31-foil.md) | Finish | 7 | 7 | 0 | 6 | `art_foil` on every frame, `band_foil` on battle, `frame_foil` on tech; no zone key |
| 32 | [Texture](32-texture.md) | Finish | 8 | 0 | 0 | 0 | none; grain in the ink and brushing in the metal are the nearest |
| 33 | [Coat](33-coat.md) | Finish | 0 | 0 | 0 | 6 | `varnish` layer on every frame; no zone key |
| 34 | [Zone of one family only](34-own.md) | One family only | 0 | 0 | 0 | 2 | `counts`, `title`; `claims`, `pur` and `anger` in the rule rows |

Counts are the studies' own. For zones 1, 31, 32 and 33 a low count says what a scan can show, not what the card has.

## States that touch every zone

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Density step (full, mid, thumb) | the drawn face's width in points per mm | rule rows `card_density_steps` and `card_zone_doctrine.density_rank`, applied in Swift | on layout; rows read once per launch |
| Face removed | vehicle goes private or is deleted | trigger `card_face_fold_forget` | at once |

The other rows of the backend's table belong to no printed zone: Cabinet on the cases board; County sheet numbers.
