# 12. Cost

What it takes to use the card or one of its lines. On the reference cards: energy circles at the left of each move. On ours three different things sit in that place, and none of them is a cost.

| | |
|---|---|
| Zone | 12, `cost`, group: Numbers |
| Job | What it costs to use the card or one of its lines. |
| Typical box (mm) | 4.7, 56.8, 6.9 x 3.6 (median of the first piece on 24 upright faces of 1999 to 2023) |
| Called, on the reference cards | attack cost, energy circles |
| Called, on our card | `move` (evidence letters, creature), `cost` (battle), `mana` (arcane), `engagement` |
| Counted on | 1 of 29 faces of the 30th set; 7 of 7 full sheets of 1996 to 2011; 12 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 4 of 6: creature, battle, arcane, tech |
| Rows of `card_frame_zones` that name it | `*/move`, `*/engagement`, `arcane/mana`, `battle/cost`, `creature/move` |

## On the reference cards

- At the left of every move that has a cost, in the order of the `cost` list ([reference triggers 6.3](../reference/anniversary-set/triggers.md)). The study of the 30th set boxed it by itself on one face and as part of the move row on the others ([presence and positions 4.1](../reference/anniversary-set/matrix.md)).
- The left edge holds at x 4.9 to 5.4 mm ([zones 2011 to 2026 11](../reference/modern-2011-2026/zone-inventory.md)). The discs are 2.3 to 3.2 mm across ([zones 1996 to 2011 12.1](../reference/early-1996-2011/zone-inventory.md)).
- It uses the type symbols of zone 9 ([zones 1996 to 2011 14](../reference/early-1996-2011/zone-inventory.md)).

<details>
<summary>Measured: 30th set: 1 of 29 faces carry it</summary>

Absent on: F02, F03, F04, F05, F06, F07, F08, F09, F10, F11, F12, F13, F14, F15a, F15b, F16, F17, F18, F19, F20, F21, F22, F23, F24, F25, F26, F27, F28.

| Face | Card measured | Element | Kind | Box (mm) | Encodes | Type: cap height; weight; case |
|---|---|---|---|---|---|---|
| F01 | Charizard, Base Set 1999 | Attack cost: 4 energy icons in a 2x2 block (each 4.2 mm) | mark | 4.3, 63.6, 8.9 x 7.4 | energy cost by type and count | - |

</details>

<details>
<summary>Measured: 1996 to 2011: 7 of 7 full sheets carry it</summary>

| Sheet | Family | Card image | Row | Element | Kind | Box (mm) |
|---|---|---|---|---|---|---|
| E1-1 | Japanese first print, 1996 | alt-pokellector_jp-exp-21_charizard.png | 14 | (in the sheet's table; no single box) | - | - |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 11 | (in the sheet's table; no single box) | - | - |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 13 | (in the sheet's table; no single box) | - | - |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 13 | (in the sheet's table; no single box) | - | - |
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 14 | (in the sheet's table; no single box) | - | - |
| E7-2 | EX series, 2003 to 2007 | ex8-48_starmie.png | 13 | (in the sheet's table; no single box) | - | - |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 11 | (in the sheet's table; no single box) | - | - |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 13 | (in the sheet's table; no single box) | - | - |

</details>

<details>
<summary>Measured: 2011 to 2026: 38 of 82 sheets carry it (12 of the 23 full sheets)</summary>

A difference sheet lists only what was measured on that card, so a text row can be missing from it while it is on the card. The full sheets are the count to trust.

| Sheet | Card | Element | Key | Kind | Box (mm) | How the box is known |
|---|---|---|---|---|---|---|
| BW-01 | bw1-6 | Attack 1 cost | `atk1_cost` | mark | 5.4, 58.9, 5.7 x 2.8 | text rows found by projection |
| BW-03 | bw4-54 | Attack 1 cost | `atk1_cost` | mark | 5.6, 50.7, 5.6 x 2.8 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 2 cost | `atk2_cost` | mark | 5.3, 61.7, 9.2 x 2.8 | typed around the element on a ruled view, good to about 1 mm |
| XY-04 | xy1-2 | Attack 1 cost | `atk1_cost` | mark | 5.4, 61.3, 12.6 x 2.8 | typed around the element on a ruled view, good to about 1 mm |
| XY-07 | xy8-50 | Attack cost | `atk1_cost` | mark | 44.4, 59.5, 3.2 x 10.3 | typed around the element on a ruled view, good to about 1 mm |
| SM-01 | sm1-20 | Attack 1 cost | `atk1_cost` | mark | 5, 61, 5.7 x 2.8 | text rows found by projection |
| SM-02 | sm1-12 | Attack 1 cost | `atk1_cost` | mark | 5.4, 58.6, 5.2 x 3.1 | text rows found by projection |
| SM-02 | sm1-12 | GX attack cost | `gx_cost` | mark | 5, 63, 2.2 x 2.3 | ink bounds found by threshold |
| SWSH-01 | swsh1-58 | Attack 1 cost | `atk1_cost` | mark | 5.1, 63.5, 2 x 2.2 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack 1 cost | `atk1_cost` | mark | 5.3, 54.3, 1.2 x 1.5 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack 2 cost | `atk2_cost` | mark | 5.3, 65.3, 1.3 x 1.1 | text rows found by projection |
| SWSH-06 | swsh9-18 | Attack 1 cost | `atk1_cost` | mark | 5.5, 47.6, 1.9 x 2.3 | text rows found by projection |
| SWSH-06 | swsh9-18 | VSTAR attack cost | `vstar_cost` | mark | 5.3, 61.6, 13.5 x 3 | typed around the element on a ruled view, good to about 1 mm |
| SV-01 | sv1-15 | Attack 1 cost | `atk1_cost` | mark | 5.1, 51.5, 2.1 x 2.4 | text rows found by projection |
| SV-01 | sv1-15 | Attack 2 cost | `atk2_cost` | mark | 5, 64.5, 2.4 x 2.7 | text rows found by projection |
| SV-02 | sv1-86 | Attack 1 cost | `atk1_cost` | mark | 4.8, 66.4, 6.4 x 2 | text rows found by projection |
| ME-02 | me1-3 | Attack 1 cost | `atk1_cost` | mark | 5, 63.7, 2.4 x 2.7 | text rows found by projection |

Rows above are the 23 full sheets. On the 26 difference sheets that carry it: BW-02, BW-04, BW-05, XY-01, XY-02, XY-03, XY-05, XY-06, SM-01b, SM-03, SM-04, SM-05, SM-07, SM-08, SWSH-04, SWSH-05, SWSH-07, SWSH-08, SWSH-09, SV-03, SV-07, SV-08, SV-09, SV-11, ME-01, ME-03.

</details>

## How it is made

Printed discs with a lit edge, one symbol each, smooth on a textured card ([fabrication 1.2](../reference/fabrication.md)).

<details>
<summary>As drawn piece by piece: 50 pieces</summary>

| Card | Piece | Box (mm) | What it is for | Made as |
|---|---|---|---|---|
| F01, The 1999 frame | Cost marks | 4.1, 62.9, 8.2 x 8.2 | what the move costs: one mark for each unit | the same printed bead |
| F03, The owner's-card frame | First cost | 6.4, 53.8, 3.8 x 3.8 | one mark for each unit | the same printed pearl |
| F03, The owner's-card frame | Second cost | 4.2, 64.4, 8.1 x 3.8 | two marks: it costs more | the same printed pearl |
| F04, The late-2000 frame | First cost | 6.5, 53.5, 3.7 x 3.7 | one mark for each unit | printed pearl |
| F04, The late-2000 frame | Second cost | 4.4, 64, 7.8 x 3.8 | two marks: it costs more | the same printed steel rings |
| F05, The foil-subject frame | Cost mark, first move | 6.5, 53.8, 3.7 x 3.7 | what the move costs | the same printed bead |
| F05, The foil-subject frame | Cost marks, second move | 4.4, 64.5, 7.9 x 3.7 | one mark for each unit | the same printed bead |
| F06, The 2003 reader frame | Cost marks, first move | 9.8, 59, 8 x 3.7 | what the move costs | the same printed bead |
| F06, The 2003 reader frame | Cost marks, second move | 9.8, 65.3, 8 x 7.8 | four marks stand in a square | the same printed bead |
| F07, The 2003 silver-header frame | Cost mark | 7.4, 63, 3.4 x 3.5 | what the move costs; it sits across the edge of the panel | the same printed bead |
| F08, The 2004 dark frame | Cost, first move | 7.4, 48.8, 3.2 x 3.2 | one bead for each unit; it hangs off the panel | printed glass bead with a shadow |
| F08, The 2004 dark frame | Cost, second move | 3.9, 58.5, 10.3 x 3.2 | three beads | printed glass beads |
| F08, The 2004 dark frame | Cost, third move | 3.9, 68.4, 17.6 x 3.2 | five beads push the name to the right | printed glass beads |
| F09, The 2005 class frame | Cost, first move | 3.9, 59.3, 6.7 x 3.2 | one bead for each unit | printed glass beads |
| F09, The 2005 class frame | Cost, second move | 3.9, 68, 10.3 x 3.2 | three beads | printed glass beads |
| F10, The 2005 two-type frame | Cost marks | 3.9, 64.8, 6.7 x 3.3 | one bead of each type | printed glass beads |
| F11, The 2008 frame | Cost mark | 5.6, 60.8, 3.1 x 3.1 | one bead for each unit | the same bead in pearl |
| F12, The raised-level frame | Cost marks | 5.5, 61, 9.9 x 3.2 | one bead for each unit | the same bead, three times |
| F13, The owner's frame | Cost marks | 5.5, 62.3, 6.6 x 3.1 | one bead for each unit | the same bead, smaller |
| F14, The spiked frame | Cost marks | 4.4, 60.4, 7 x 13.4 | what each move costs: one bead for each unit | printed glass beads with one window of light |
| F15b, The paired frame, lower card | Move cost | 30.7, 69.4, 22.4 x 13.8 | four in a falling row, one for the second move | printed glass beads |
| F17, The 2012 class frame | First move cost | 4.9, 50.5, 3.4 x 3.4 | one bead for each unit | - |
| F17, The 2012 class frame | Second move cost | 4.9, 61.5, 6.9 x 3.4 | two beads side by side | - |
| F18, The 2013 faction frame | Move cost | 4.9, 60.9, 10.4 x 3.5 | three beads side by side | - |
| F19, The 2015 second-form class frame | Move cost | 4.9, 60.9, 10.4 x 3.5 | three beads side by side | - |
| F21, The cut-corner class frame | Move cost | 4.2, 54.6, 10.7 x 3.6 | one bead for each unit, edged white | - |
| F21, The cut-corner class frame | Band cost | 4.4, 63, 3.4 x 3.5 | sits on the band without a white edge | - |
| F22, The cut-corner frame in red | Move cost | 4.2, 41.4, 3.7 x 3.6 | one bead for each unit, edged white | - |
| F22, The cut-corner frame in red | Move cost | 4.2, 55, 10.8 x 3.6 | one bead for each unit, edged white | - |
| F22, The cut-corner frame in red | Band cost | 4.4, 63, 10.4 x 3.5 | sits on the band without a white edge | - |
| F23, The twin-class frame | Move cost | 4, 49.9, 11.2 x 4 | one mark for each unit, white-edged | rings 0.40 mm apart round a flat sign |
| F23, The twin-class frame | Band cost | 4.3, 60.4, 13.7 x 3.7 | the cost, then a plus for an extra one | - |
| F24, The V-class frame | Move cost | 4.5, 67, 11.3 x 3.6 | one bead for each unit | rings 0.40 mm apart round a flat mark |
| F25, The torn-paint frame | Move cost | 4.4, 54.5, 11.3 x 3.7 | one mark for each unit; here three different ones | printed glass beads in white rims |
| F26, The second-step class frame | First move cost | 4.4, 53.5, 7.4 x 3.6 | one bead for each unit | grey bead, white rim |
| F26, The second-step class frame | Second move cost | 4.4, 64.5, 7.4 x 3.6 | one bead for each unit | clear violet bead, white rim |
| F27, The white-and-gold class frame | Move cost | 4.4, 45.1, 11.2 x 3.6 | one bead for each unit | grey beads, white rim |
| F28, The full scratched picture | Move cost | 4.2, 54.4, 3.8 x 3.8 | one mark for each unit | printed disc in a white rim |
| F29, The regular frame, 2026 | Move cost | 4.4, 54.5, 3.6 x 3.4 | one mark for each unit it needs | printed discs |
| F30, The subset card, 2026 | Move cost | 4.4, 54.5, 7.2 x 3.6 | one mark for each unit it needs | printed discs |
| F31, The twin class, 2026 | Move cost | 4.4, 49.3, 7 x 3.4 | one mark for each unit it needs | printed discs |
| F31, The twin class, 2026 | Second move cost | 4.4, 62.5, 10.7 x 3.4 | one mark for each unit it needs | printed discs |
| F34, The full-picture twin class, 2026 | Move cost | 4.4, 51.5, 7.2 x 3.6 | one mark for each unit it needs | printed discs |
| F34, The full-picture twin class, 2026 | Second move cost | 4.4, 63.7, 10.8 x 3.6 | one mark for each unit it needs | printed discs |
| F35, The pearl full picture, 2026 | Move cost | 4.4, 62.3, 3.7 x 3.6 | one mark for each unit it needs | printed discs |
| F36, The painted full picture, 2026 | Move cost | 4.4, 49.7, 3.7 x 3.6 | one mark for each unit it needs | printed discs |
| F36, The painted full picture, 2026 | Second move cost | 4.4, 60.4, 10.8 x 3.6 | one mark for each unit it needs | printed discs |
| F37, The three-colour card, 2026 | Cost | 4.1, 53.9, 7.7 x 3.8 | one disc for each unit | - |
| F38, The dark metal full picture, 2026 | Move cost | 4.4, 51, 7.2 x 3.6 | one mark for each unit it needs | printed discs |
| F38, The dark metal full picture, 2026 | Second move cost | 4.4, 64.2, 10.8 x 3.6 | one mark for each unit it needs | printed discs |

</details>

## On our card

- Creature: one circle with the letter C or E for what the range rests on, similar sales or an estimate ([creature 4.1](../ours/frames/creature.md)).
- Battle: an empty gem in the corner. A tap on it shows the model year; the gem prints nothing ([battle 4.2](../ours/frames/battle.md), [disagreements 10.2](../ours/face-disagreements.md)).
- Arcane: the model year as two digits ([arcane 4.6](../ours/frames/arcane.md)).
- The row that names the energy row of the reference is `engagement`: bids, bidders, comments and watching, in four hexagonal cells ([shared parts 3.9](../ours/shared-parts.md)).

<details>
<summary>The layer rows: 4 of 6 frames have one</summary>

Rows of `card_frame_layers` (live, read 2026-12-30 23:01 AST). A layer with frame `*` is on every frame.

| Frame | Layer key | Zone key | Material | Box (mm) | Driven by (the row's text) | Zone known from |
|---|---|---|---|---|---|---|
| creature | `cost` | `move` | mark | 5.6, 48.5, 3.2 x 3.2 | ExplorePriceRail.basis (C similar sales, E estimate) | this layer of the zone |
| battle | `cost_gem` | `cost` | mark | 2.6, 2.4, 10 x 10 | vehicles.year (short); the make's initial when the year is the headline | the zone's row in `card_frame_zones` |
| arcane | `year_pip` | `mana` | mark | 52.6, 4.8, 4.4 x 4.4 | vehicles.year (short) | the zone's row in `card_frame_zones` |
| tech | `engagement_row` | `engagement` | plate | 3.4, 71.6, 56.2 x 8.8 | card_lot_engagement | the zone's row in `card_frame_zones` |

</details>

<details>
<summary>The zone rows: 5 of 43 rows of <code>card_frame_zones</code></summary>

Each row of `card_frame_zones` (live, read 2026-12-30 23:01 AST) names, in `school_element`, the reference-card element its zone stands for. These are the rows whose element is this zone. Frame `*` is the rule for every frame; a named frame overrides it.

| Frame | Zone key | `school_element` | `conversion` (what our card prints there) | `reader` |
|---|---|---|---|---|
| * | `move` | Attack: energy cost, name, damage | The market move: the price against the median of similar sales, as a multiple ("1.2× the $130,000 median of 11 sold"), cost circles are the evidence it rests on (C cohort, B bid, S sold). No range: the price and its label only. | classified_ask_board ask position (ratio, p50, sales); live_finish_estimates |
| * | `engagement` | Attack energy row | Bids (and how many in the last 24 hours), bidders, comments (and how many are questions), watching (and the share of the page's views that watch). Thread counts are as of the thread's last read; views and watchers as of the venue page's last read. | card_lot_engagement (auction_comments, the lot's own listing slug; vehicles.bat_views, bat_watchers) |
| arcane | `mana` | Mana cost, top right | The year pip. | vehicles.year |
| battle | `cost` | Energy cost gem, top left | The model year, short ("'77"); the make's initial when the headline is already the year. | vehicles.year |
| creature | `move` | Attack row with energy circles and damage | Market move; circles are evidence letters; damage is the multiple. | * |

</details>

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Analysis source: estimate, band, sold slice, none | first available, in that order; asks use the sold slice | Swift (`CardAnalysis.make`) | on render |
| Engagement cells | the open (or just-closed) lot's thread and page counts | SQL function `card_lot_engagement_read` | on each read |
| Engagement row empty | no thread read, no watchers, no views | Swift (`isEmpty`) | on render |

**When the data is missing.** Creature: no circle and no gap ([creature 4.1](../ours/frames/creature.md)). Engagement: a count that was not read is a dash, never a zero; with nothing read the row is not drawn ([shared parts 3.9](../ours/shared-parts.md)).

## Gaps

- Both rows for battle's gem say it prints the short model year. It prints nothing ([disagreements 10.2](../ours/face-disagreements.md)).
- The rule row for the circles names C, B and S. The code prints C and E ([rule rows 8.9](../ours/rule-rows.md), [creature 4.1](../ours/frames/creature.md)).
