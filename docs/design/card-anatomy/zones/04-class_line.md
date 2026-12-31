# 4. Stage or class line

The words that say what kind of card this is. On the reference cards: Basic, Stage 1, VMAX, Trainer. On ours it says how the car is being offered: Live, No reserve, Ended, For sale, Status unknown.

| | |
|---|---|
| Zone | 4, `class_line`, group: Identity |
| Job | Words that say what kind of card this is: a stage, a card class, a type line. |
| Typical box (mm) | 2.4, 3.5, 15 x 3.1 (median of the first piece on 26 upright faces of 1999 to 2023) |
| Called, on the reference cards | stage tab, stage word, class badge, class band, class wordmark, sub-class label |
| Called, on our card | `state`; on arcane also `type` |
| Counted on | 29 of 29 faces of the 30th set; 7 of 7 full sheets of 1996 to 2011; 23 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 4 of 6: creature, battle, arcane, tech |
| Rows of `card_frame_zones` that name it | `*/state`, `arcane/type`, `creature/state` |

## On the reference cards

- On all 29 faces. The words are the first entry of `subtypes`, or the class that replaces it, or the supertype: 29 of 29 ([reference triggers 6.3](../reference/anniversary-set/triggers.md)).
- It stood in four places before 2011 ([zones 1996 to 2011 12.1](../reference/early-1996-2011/zone-inventory.md)). Since then it is in the top left corner, on or over the border ([zones 2011 to 2026 11](../reference/modern-2011-2026/zone-inventory.md)).
- Small on a creature, large on a class card, where it becomes a band across the top ([type sizes 5.2](../reference/anniversary-set/type-sizes.md), [zones 2011 to 2026 10](../reference/modern-2011-2026/zone-inventory.md)).
- A Trainer's band takes the colour of its sub-class: Item blue, Supporter orange, Stadium green, and Tool purple from 2023 ([zones 2011 to 2026 10](../reference/modern-2011-2026/zone-inventory.md)).

<details>
<summary>Measured: 30th set: 29 of 29 faces carry it</summary>

Absent on: none.

| Face | Card measured | Element | Kind | Box (mm) | Encodes | Type: cap height; weight; case |
|---|---|---|---|---|---|---|
| F01 | Charizard, Base Set 1999 | "STAGE 2" label above the inset | type | 6.4, 6.4, 5.9 x 1.4 | evolution stage | ~1.0;bold;upper |
| F02 | Misty, Gym Heroes 2000 | TRAINER banner: gold bar with heavy black word | type | 5.5, 6.2, 52.3 x 8.2 | card class label (word box 17.9 7.2 45.5 11.9) | 4.69;heavy extended;upper |
| F03 | Erika's Jigglypuff, Gym Challenge 2000 | "Basic Pokemon" label | type | 6.7, 4.7, 11.1 x 1.3 | evolution stage | 1.28;bold;mixed |
| F04 | Sneasel, Neo Genesis 2000 | "Basic Pokemon" on a gold tab at the art frame's top-right corner | type | 43.4, 9.1, 14.1 x 2 | evolution stage | 1.47;bold italic;mixed |
| F05 | Shining Celebi, Neo Destiny 2002 | "Basic Pokemon" on a gold tab at the art frame's top-right corner | type | 45.6, 9.4, 10.4 x 1.4 | evolution stage | 1.41;bold italic;mixed |
| F06 | Lugia, Aquapolis 2003 | "Basic Pokemon" on a gold tab at the art frame's top-right | type | 47.6, 9.8, 12.6 x 1.8 | evolution stage | ~1.0;bold italic;mixed |
| F07 | Delcatty, EX Ruby & Sapphire 2003 | "STAGE 1" on a silver tab | type | 12.1, 41.9, 6.5 x 1.7 | evolution stage | ~1.7;bold;upper |
| F08 | Dark Tyranitar, EX Team Rocket Returns 2004 | "STAGE 2" on a silver tab | type | 12, 42.2, 8 x 2.1 | evolution stage | ~1.7;bold;upper |
| F09 | Scizor ex, EX Unseen Forces 2005 | "STAGE 1" on a silver tab | type | 12.3, 41.9, 6.3 x 1.6 | evolution stage | 1.68;bold;upper |
| F10 | Metagross (delta), EX Delta Species 2005 | "STAGE 2" on a silver tab | type | 12.2, 41.8, 7.8 x 1.8 | evolution stage | 1.76;bold;upper |
| F11 | Uxie, Legends Awakened 2008 | "BASIC" on a silver tab, art frame's top-left corner | type | 4.2, 8.6, 10 x 2.6 | evolution stage | ~1.6;bold embossed;upper |
| F12 | Palkia LV.X, Great Encounters 2008 | LEVEL-UP tab (gold) | type | 4.2, 8.6, 15.8 x 2.6 | stage slot: this card is put on top of the same Pokemon | 1.63;bold italic extended;upper |
| F13 | Crobat G, Platinum 2009 | "BASIC" on a silver tab, art frame's top-left corner | type | 4.3, 8.5, 10 x 2.6 | evolution stage | ~1.6;bold embossed;upper |
| F14 | Gengar, HS-Triumphant 2010 | "STAGE 2" embossed | type | 9.5, 8.6, 9 x 1.4 | evolution stage | 1.38;bold embossed;upper |
| F15a | Darkrai & Cresselia LEGEND (top), HS-Triumphant 2010 | "LEGEND" small tab, rotated | type | 8.7, 73.5, 1.9 x 9.1 | stage slot (neither Basic nor Stage) | ~1.5;bold embossed;upper |
| F15b | Darkrai & Cresselia LEGEND (bottom), HS-Triumphant 2010 | "LEGEND" tab under the name bar | type | 5.9, 8.7, 8.6 x 1.8 | stage slot | ~1.5;bold embossed;upper |
| F16 | N, Noble Victories 2011 | Header bar (silver): outlined "TRAINER" + red italic "SUPPORTER" | type | 2.5, 2.3, 57.7 x 6.1 | card class (TRAINER 4.6 3.5 29.2 7.6, cap 4.1) and subclass (SUPPORTER 41.3 3.6 59.0 5.8, cap 2.26) | 4.10;light extended outline;upper |
| F17 | Rayquaza-EX, Dragons Exalted 2012 | "BASIC" embossed tab | type | 2.8, 3.1, 7.6 x 2 | evolution stage | ~1.6;bold embossed extended;upper |
| F18 | Genesect-EX, Plasma Blast 2013 | "BASIC" embossed tab | type | 2.9, 3.1, 7.4 x 2 | evolution stage | ~1.6;bold embossed extended;upper |
| F19 | M Gardevoir-EX, Primal Clash 2015 | "MEGA" metallic caps | type | 2.8, 3, 8.9 x 2.4 | stage slot: Mega Evolution | ~2.0;heavy italic;upper |
| F20 | Greninja BREAK, BREAKpoint 2016 | "BREAK" small tab rotated, bottom-left | type | 2.2, 74.5, 4 x 10.5 | stage slot: BREAK Evolution | ~2.0;heavy italic;upper |
| F21 | Solgaleo-GX, Sun & Moon 2017 | "STAGE 2" silver italic tab | type | 2, 4.3, 7.9 x 1.8 | evolution stage | ~1.3;bold italic extended;upper |
| F22 | Buzzwole-GX, Crimson Invasion 2017 | "BASIC" silver italic tab | type | 2.3, 4.5, 7.6 x 1.8 | evolution stage | ~1.3;bold italic extended;upper |
| F23 | Pikachu & Zekrom-GX, Team Up 2019 | "BASIC" silver italic tab | type | 2.3, 4.4, 7.6 x 2 | evolution stage | ~1.3;bold italic extended;upper |
| F24 | Zacian V, Sword & Shield 2020 | "BASIC" silver italic pill | type | 2.1, 4.2, 7.7 x 2 | evolution stage | ~1.3;bold italic extended;upper |
| F25 | Raikou, Vivid Voltage 2020 | "BASIC" silver italic pill | type | 1.7, 4.1, 8 x 2 | evolution stage | ~1.3;bold italic extended;upper |
| F26 | Mew VMAX, Fusion Strike 2021 | "VMAX" pill | type | 2.1, 4.1, 7.7 x 2 | stage slot: VMAX | ~1.3;heavy italic extended;upper |
| F27 | Arceus VSTAR, Brilliant Stars 2022 | "VSTAR" gold pill | type | 1.7, 4, 8.2 x 2.2 | stage slot: VSTAR | ~1.3;heavy italic extended;upper |
| F28 | Magikarp, Paldea Evolved 2023 | "BASIC" silver italic pill | type | 2.1, 2.9, 7.7 x 2.1 | evolution stage | ~1.3;bold italic extended;upper |

Spread over the 24 upright Pokémon faces that carry it (the zone's whole box on each face): centre x 5.7 to 53.9 mm, centre y 4.0 to 43.2 mm, width 5.9 to 15.8 mm, height 1.3 to 2.6 mm.

</details>

<details>
<summary>Measured: 1996 to 2011: 7 of 7 full sheets carry it</summary>

| Sheet | Family | Card image | Row | Element | Kind | Box (mm) |
|---|---|---|---|---|---|---|
| E1-1 | Japanese first print, 1996 | alt-pokellector_jp-exp-21_charizard.png | 4 | Stage label (kanji, "2 evolution") | type | 4, 2, 7 x 2.5 |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 4 | Stage label "Basic Pokémon" | type | 6.6, 4.8, 10.8 x 1.2 |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 6 | Stage tab under HP: "Basic Pokémon", "Stage 2 Pokémon", "Baby Pokémon" | plate | 40.7, 9.6, 15.7 x 1.5 |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 6 | Stage tab under HP: "Basic Pokémon", "Stage 2 Pokémon", "Baby Pokémon" | plate | 45, 9.7, 10.5 x 1.2 |
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 10 | Stage tab "Basic Pokémon" or "Stage 2 Pokémon" | plate | 49, 10.4, 10.5 x 1 |
| E7-2 | EX series, 2003 to 2007 | ex8-48_starmie.png | 8 | Stage bar under the art: "STAGE 1" or "BASIC" | plate | 12.1, 41.8, 6.4 x 1.6 |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 7 | Stage: "BASIC" on a silver tab over the art's top-left corner | plate | 3.7, 8.3, 13.2 x 2.9 |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 7 | Stage: "BASIC" on a silver tab over the art's top-left corner: text | plate | 5.7, 9.2, 4.8 x 1.4 |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 9 | (in the sheet's table; no single box) | - | - |

</details>

<details>
<summary>Measured: 2011 to 2026: 82 of 82 sheets carry it (23 of the 23 full sheets)</summary>

A difference sheet lists only what was measured on that card, so a text row can be missing from it while it is on the card. The full sheets are the count to trust.

| Sheet | Card | Element | Key | Kind | Box (mm) | How the box is known |
|---|---|---|---|---|---|---|
| BW-01 | bw1-6 | Stage label on the silver corner tab | `stage_badge` | type | 2.9, 3.4, 11.2 x 3.2 | ink bounds found by threshold |
| BW-03 | bw4-54 | Stage label on the silver corner tab | `stage_badge` | type | 2.6, 3.6, 9.5 x 3.2 | carried over from BW-01, not measured on this card |
| BW-06 | bw1-101 | TRAINER wordmark | `class_banner` | type | 4.5, 3.7, 19.2 x 3.5 | ink bounds found by threshold |
| BW-06 | bw1-101 | Header band | `header_band` | plate | 2.9, 2.4, 57.4 x 5.8 | typed around the element on a ruled view, good to about 1 mm |
| BW-06 | bw1-101 | Subclass tab (ITEM / SUPPORTER / ST… | `subclass_label` | type | 41.2, 3.8, 19.5 x 4.4 | ink bounds found by threshold |
| BW-06 | bw1-101 | Tick row under the strip | `class_ticks` | plate | 8.6, 82.5, 16.1 x 2 | ink bounds found by threshold |
| BW-10 | bw7-137 | TRAINER wordmark | `class_banner` | type | 4.5, 3.7, 19.2 x 3.5 | typed around the element on a ruled view, good to about 1 mm |
| BW-10 | bw7-137 | Header band | `header_band` | plate | 2.9, 2.4, 57.4 x 5.8 | typed around the element on a ruled view, good to about 1 mm |
| BW-10 | bw7-137 | Subclass tab (ITEM / SUPPORTER / ST… | `subclass_label` | type | 49.2, 3.8, 11.5 x 4.4 | typed around the element on a ruled view, good to about 1 mm |
| BW-10 | bw7-137 | Tick row under the strip | `class_ticks` | plate | 8.2, 82.4, 16.6 x 2.2 | typed around the element on a ruled view, good to about 1 mm |
| BW-12 | bw1-106 | Header band | `header_band` | plate | 2.5, 2.8, 57.9 x 5.4 | strongest straight edges |
| BW-12 | bw1-106 | ENERGY wordmark | `class_banner` | type | 4.6, 3.8, 21.5 x 3.4 | typed around the element on a ruled view, good to about 1 mm |
| BW-13 | bw4-92 | Header band | `header_band` | plate | 2.5, 2.8, 57.9 x 5.5 | strongest straight edges |
| BW-13 | bw4-92 | ENERGY wordmark | `class_banner` | type | 4.6, 3.7, 21.9 x 3.5 | typed around the element on a ruled view, good to about 1 mm |
| BW-13 | bw4-92 | Special Energy tab | `subclass_label` | type | 4.2, 10.6, 22.5 x 3.8 | typed around the element on a ruled view, good to about 1 mm |
| XY-04 | xy1-2 | MEGA stage label | `stage_badge` | type | 2.9, 3, 10.6 x 3.2 | carried over from XY-02, not measured on this card |
| XY-07 | xy8-50 | BREAK stage tab | `stage_badge` | type | 3.2, 74.2, 4.3 x 10.4 | typed around the element on a ruled view, good to about 1 mm |
| SM-01 | sm1-20 | Stage label tab | `stage_badge` | type | 1.6, 3.8, 11.8 x 3.8 | ink bounds found by threshold |
| SM-02 | sm1-12 | Stage label tab | `stage_badge` | type | 1, 3, 12.4 x 4.6 | ink bounds found by threshold |
| SM-09 | sm1-123 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SM-09 | sm1-123 | TRAINER wordmark | `class_banner` | type | 2.7, 3, 20.1 x 1.9 | ink bounds found by threshold |
| SM-09 | sm1-123 | Subclass label | `subclass_label` | type | 53.4, 3.2, 6.4 x 1.5 | ink bounds found by threshold |
| SM-15 | sm1-165 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SM-15 | sm1-165 | ENERGY wordmark | `class_banner` | type | 2.6, 2.4, 24 x 3 | ink bounds found by threshold |
| SM-16 | sm1-136 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SM-16 | sm1-136 | ENERGY wordmark | `class_banner` | type | 2.9, 2.8, 19.4 x 2 | ink bounds found by threshold |
| SM-16 | sm1-136 | Special Energy label | `subclass_label` | type | 44, 8.2, 15 x 1.5 | ink bounds found by threshold |
| SWSH-01 | swsh1-58 | Stage label tab | `stage_badge` | type | 1.8, 3.8, 11.8 x 3.8 | ink bounds found by threshold |
| SWSH-02 | swsh1-1 | Stage label tab | `stage_badge` | type | 1.7, 4.2, 9 x 3 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-06 | swsh9-18 | Stage label tab | `stage_badge` | type | 2.2, 3.9, 8.4 x 2.5 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-11 | swsh1-183 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-11 | swsh1-183 | TRAINER wordmark | `class_banner` | type | 3.2, 3, 20.1 x 2 | ink bounds found by threshold |
| SWSH-11 | swsh1-183 | Subclass label | `subclass_label` | type | 53.4, 3.2, 6.4 x 1.5 | ink bounds found by threshold |
| SV-01 | sv1-15 | Stage label tab | `stage_badge` | type | 1, 3, 12.5 x 4.6 | ink bounds found by threshold |
| SV-02 | sv1-86 | Stage label tab | `stage_badge` | type | 1.3, 2.8, 9 x 2.6 | typed around the element on a ruled view, good to about 1 mm |
| SV-12 | sv1-181 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SV-12 | sv1-181 | TRAINER wordmark | `class_banner` | type | 40.3, 3.1, 20.3 x 2.5 | ink bounds found by threshold |
| SV-12 | sv1-181 | Subclass label | `subclass_label` | type | 4, 3.3, 6.4 x 1.5 | ink bounds found by threshold |
| SV-18 | sve-10 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SV-18 | sve-10 | Basic Energy label | `subclass_label` | type | 3.6, 3.1, 23.4 x 2.5 | ink bounds found by threshold |
| SV-18 | sve-10 | ENERGY wordmark | `class_banner` | type | 40.9, 3.1, 19.6 x 2.5 | ink bounds found by threshold |
| SV-19 | sv5-161 | Silver class band | `header_band` | plate | 1.7, 1.8, 59.3 x 4 | typed around the element on a ruled view, good to about 1 mm |
| SV-19 | sv5-161 | Special Energy label | `subclass_label` | type | 3.7, 3.1, 23.3 x 2.5 | ink bounds found by threshold |
| SV-19 | sv5-161 | ENERGY wordmark | `class_banner` | type | 40.9, 3.1, 19 x 2.5 | ink bounds found by threshold |
| ME-02 | me1-3 | Stage label tab | `stage_badge` | type | 1.3, 2.8, 9 x 2.6 | typed around the element on a ruled view, good to about 1 mm |

Rows above are the 23 full sheets. On the 59 difference sheets that carry it: BW-02, BW-04, BW-05, BW-07, BW-08, BW-09, BW-11, XY-01, XY-02, XY-03, XY-05, XY-06, XY-08, XY-09, XY-10, XY-11, XY-12, XY-13, XY-14, XY-15, SM-01b, SM-03, SM-04, SM-05, SM-06, SM-07, SM-08, SM-10, SM-11, SM-12, SM-13, SM-14, SWSH-03, SWSH-04, SWSH-05, SWSH-07, SWSH-08, SWSH-09, SWSH-12, SWSH-13, SWSH-14, SV-03, SV-04, SV-05, SV-06, SV-07, SV-08, SV-09, SV-10, SV-11, SV-13, SV-14, SV-15, SV-16, SV-17, ME-01, ME-03, ME-04, ME-05.

</details>

## How it is made

A small printed tab with its own edge, opaque over the film ([fabrication 2](../reference/fabrication.md)). Drawn piece by piece it is a tab, a word and, on a class card, a band.

<details>
<summary>As drawn piece by piece: 93 pieces</summary>

| Card | Piece | Box (mm) | What it is for | Made as |
|---|---|---|---|---|
| F01, The 1999 frame | Stage label | 6.2, 5.5, 6.5 x 1.7 | the step in the line: Basic, Stage 1, Stage 2 | - |
| F02, The steel-plate class frame | Class banner | 5.2, 6, 52.7 x 8.9 | a raised gold bar: this card is not a creature | printed gold: white upper and left edge, dark lower and right edge, brushed face |
| F02, The steel-plate class frame | Class word | 22.9, 8.1, 17.8 x 5 | says what kind of card it is | black ink with a brown printed shadow at right and below |
| F03, The owner's-card frame | Stage label | 6.6, 4.8, 11.4 x 1.6 | the step in the line, set over the name | - |
| F04, The late-2000 frame | Stage tab | 40.8, 9.2, 16.7 x 2.5 | a gold tab that grows out of the picture frame | printed gold with a lit left cheek and a right end that turns down into the frame |
| F04, The late-2000 frame | Stage word | 44.2, 9.4, 12 x 1.6 | the step in the line | - |
| F05, The foil-subject frame | Stage tab | 40.6, 9.3, 16.9 x 2.5 | a raised strip mitred into the frame | printed gold strip, lighter lip on the left |
| F05, The foil-subject frame | Stage words | 45.3, 9.6, 11.1 x 1.7 | the step in the line: Basic, Stage 1, Stage 2 | - |
| F06, The 2003 reader frame | Stage tab | 46.2, 9.7, 15.1 x 1.9 | a slanted gold strip on the corner of the frame | printed gold strip with a light left facet |
| F06, The 2003 reader frame | Stage words | 48.9, 9.9, 11.5 x 1.6 | the step in the line | - |
| F07, The 2003 silver-header frame | Stage tab | 8.9, 41, 15.8 x 3.8 | the rail drops down to make room for the stage word, then curves back | printed silver with a white edge on its curve |
| F07, The 2003 silver-header frame | Stage word | 12, 41.8, 6.8 x 2.1 | the step in the line | - |
| F08, The 2004 dark frame | Header | 2.5, 2.3, 43.2 x 7.2 | runs from black to silver behind the name | printed fade from black to silver, with a row of shaded discs in it |
| F08, The 2004 dark frame | Header ribbon | 31.4, 2.3, 16 x 5.7 | two folds of silver that close the header | two printed silver folds with a white edge line |
| F08, The 2004 dark frame | Stage tab | 8, 41, 20.3 x 3.8 | silver tab that slides out from under the seal | printed silver with its own shadow on the rail |
| F08, The 2004 dark frame | Stage word | 12.1, 41.9, 7.3 x 1.8 | the step in the line | - |
| F09, The 2005 class frame | Header | 2.4, 2.3, 42.2 x 7.5 | pale metal behind the name, the hatch ruled faintly | the hatch printed faintly; three pale discs |
| F09, The 2005 class frame | Header fold | 30.6, 2.3, 17.6 x 5.9 | one pale fold of the plate closes the header | a printed fold, pale on both edges |
| F09, The 2005 class frame | Header double line | 2.4, 2.3, 45.7 x 7.7 | a dark line with a pale one riding on it, drawn on up the fold | dark ink with a pale line left beside it |
| F09, The 2005 class frame | Stage tab | 8, 41, 20.3 x 3.8 | silver tab that slides out from under the seal | printed silver with its own shadow |
| F09, The 2005 class frame | Stage word | 12.1, 41.9, 6.8 x 1.8 | the step in the line | - |
| F10, The 2005 two-type frame | Header | 2.4, 2.3, 41.3 x 7.2 | pearl metal behind the name, a row of lit coins struck into it | printed pearl grey with a row of shaded coins |
| F10, The 2005 two-type frame | Header ribbon | 31.9, 2.3, 16.4 x 5.5 | a white fold, then a cream one, where silver meets gold | a printed fold, white into cream |
| F10, The 2005 two-type frame | Stage tab | 8, 41, 20.3 x 3.8 | silver tab that slides out from under the seal | printed silver with its own shadow |
| F10, The 2005 two-type frame | Stage word | 12.1, 41.9, 7.3 x 1.8 | the step in the line | - |
| F11, The 2008 frame | Stage tab | 3.5, 8.3, 14.3 x 2.9 | a silver tab laid over the corner of the picture | printed silver, brightest across its middle, with a shadow |
| F11, The 2008 frame | Stage word | 5.6, 8.9, 5.2 x 1.8 | where it stands in its line | - |
| F12, The raised-level frame | Long stage tab | 3.5, 8.3, 35.4 x 2.9 | the silver tab, drawn out to hold a sentence | printed silver, brightest across its middle |
| F12, The raised-level frame | Gold stage tab | 3.4, 8.3, 19.1 x 2.6 | a second tab in gold, lying on the silver one | clear gold over foil |
| F12, The raised-level frame | Stage word | 5, 8.8, 14.6 x 2 | wide white letters with a cast shadow | white letters with a printed shadow |
| F13, The owner's frame | Stage tab | 3.5, 8.3, 14.3 x 2.9 | a silver tab laid over the corner of the picture | printed silver, brightest across its middle |
| F13, The owner's frame | Stage word | 5.6, 8.9, 5.2 x 1.8 | where it stands in its line | - |
| F14, The spiked frame | Stage strip | 2.5, 7.9, 21 x 2.7 | yellowed roll under the inset | - |
| F14, The spiked frame | Stage label | 9.3, 8.1, 9.2 x 1.9 | cut in grey steel, lit from above | - |
| F15a, The paired frame, upper card | Class strip | 8, 65.6, 3 x 19.8 | stands where other cards print a stage | parchment ink over foil, a pale worn edge |
| F15a, The paired frame, upper card | Class word | 8.6, 73.8, 1.9 x 8.9 | gold letters with a hard dark edge | gold ink with a printed dark edge |
| F15b, The paired frame, lower card | Class strip | 2.6, 8, 19.8 x 3 | stands where other cards print a stage | parchment ink over foil, a pale worn edge |
| F15b, The paired frame, lower card | Class word | 5.3, 8.6, 8.9 x 1.9 | gold letters with a hard dark edge | gold ink with a printed dark edge |
| F16, The full-picture class frame | Class plate | 2, 2.2, 59.4 x 5.9 | rolled steel; its ends lean in | grey inks over foil, light along the middle |
| F16, The full-picture class frame | Sub-class plate | 35, 2.2, 26.4 x 5.9 | darker steel behind a black curve | darker grey inks over foil, a black curve |
| F16, The full-picture class frame | Class word | 4.2, 3.2, 25.1 x 4.1 | square letters cut through to dark steel, white round each | dark steel letters, white edge |
| F16, The full-picture class frame | Sub-class word | 41.3, 3.1, 18.3 x 2.8 | red, heavy, leaning, white edge | red on printed white |
| F17, The 2012 class frame | Stage tab | 1.8, 2, 15 x 7.7 | a pressed silver tab whose tail runs down into the window side | grey ink over foil in seven bands, smooth; a white line on the lower edge |
| F17, The 2012 class frame | Stage word | 2.6, 2.9, 8 x 2.1 | square block letters, white-edged, with a thin shade | grey ink on printed white |
| F18, The 2013 faction frame | Stage tab | 1.8, 2, 15 x 7.7 | a pressed silver tab whose tail runs down into the window side | blue steel ink over foil, smooth |
| F18, The 2013 faction frame | Stage word | 2.6, 2.9, 8 x 2.1 | square block letters, white-edged, with a thin shade | grey ink on printed white |
| F19, The 2015 second-form class frame | Stage tab | 1.1, 1.9, 15.9 x 15.4 | a pressed metal tab with a wavy left edge and a claw at the foot; it carries the medallion | grey ink over foil in seven bands, smooth; a white line on the lower edge |
| F19, The 2015 second-form class frame | Medallion | 1.7, 5.1, 10.4 x 9.2 | a gold disc in a metal ring; the earlier form is drawn small in it | gold ink in a grey ring over foil |
| F19, The 2015 second-form class frame | Earlier form | 3, 6.2, 8 x 7 | our own small drawing in the medallion | clear inks, printed small |
| F19, The 2015 second-form class frame | Stage word | 2.4, 2.9, 9.8 x 2.9 | heavy letters with feet, white-edged; the first drops a leg over the medallion | grey ink on printed white |
| F20, The sideways gold frame | Scroll | 1.7, 71.5, 15.4 x 14.8 | a gold scroll that holds the class and the seal | gold ink; one band of light across it |
| F20, The sideways gold frame | Class word | 3, 74.2, 2.5 x 11.2 | stands where a stage is printed; silver | silver: grey ink over foil |
| F21, The cut-corner class frame | Stage plate | 1.5, 3.5, 9.2 x 3.1 | a cut-cornered silver plate laid over the frame | grey inks over foil, so it reads as silver, smooth |
| F21, The cut-corner class frame | Stage word | 2, 4.2, 8.2 x 1.7 | where it stands in its line | - |
| F22, The cut-corner frame in red | Stage plate | 1.5, 3.5, 9.2 x 3.1 | a cut-cornered silver plate laid over the frame | grey inks over foil, so it reads as silver, smooth |
| F22, The cut-corner frame in red | Stage word | 2, 4.3, 8.2 x 1.6 | where it stands in its line | - |
| F23, The twin-class frame | Stage plate | 1.4, 3.5, 9.4 x 3.4 | silver, eight-sided, with a bevelled rim | pale grey over foil: this is the silver |
| F23, The twin-class frame | Stage word | 2.4, 4.3, 7.4 x 1.7 | where it stands in its line | - |
| F24, The V-class frame | Stage pill | 1.5, 3.3, 9.4 x 3.1 | a silver capsule | bare foil, smooth |
| F24, The V-class frame | Stage word | 2.2, 4, 7.9 x 1.7 | where it stands in its line | - |
| F25, The torn-paint frame | Stage capsule | 1.5, 3.4, 9.5 x 3.1 | a silver leaf: the top left and bottom right corners are cut on a curve | printed silver over white |
| F25, The torn-paint frame | Stage word | 2.2, 4, 7.6 x 1.7 | where it stands in its line | - |
| F26, The second-step class frame | Class pill | 1.5, 3.4, 9.4 x 2.9 | frosted, slanted at its right end | white ink at two thirds over the picture, a solid white rim |
| F26, The second-step class frame | Class word | 2.8, 3.8, 7 x 2.1 | grey, darker to the left | - |
| F27, The white-and-gold class frame | Class pill | 1.5, 3.4, 9.4 x 3 | a gold bar, slanted at its right end | clear gold ink over smooth foil |
| F27, The white-and-gold class frame | Class word | 2.8, 3.8, 7 x 2 | grey with a white edge | - |
| F28, The full scratched picture | Stage capsule | 1.2, 2.1, 10.9 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over white |
| F28, The full scratched picture | Stage word | 2.3, 3, 7.3 x 1.4 | where it stands in its line | - |
| F29, The regular frame, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over white: light, white, dark lower edge |
| F29, The regular frame, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F29, The regular frame, 2026 | Earlier-form seal (loose variant) | 1.6, 4.6, 9.2 x 9.2 | on evolved cards: a silver ring with the picture of the form before it, under the stage tab | - |
| F30, The subset card, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over white: light, white, dark lower edge |
| F30, The subset card, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F31, The twin class, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over white: light, white, dark lower edge |
| F31, The twin class, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F32, The class card, 2026 | Header bar | 1.2, 1.9, 60.8 x 4.3 | two silver tubes with an S-shaped split between them; they run out over the border | printed silver over white: light, white, grey, dark lower edge |
| F32, The class card, 2026 | Kind word | 3.7, 3, 6.9 x 2.1 | which kind of card this is, in its own colour with a white edge | coloured ink on a white edge |
| F32, The class card, 2026 | Class word | 40.2, 2.8, 19.6 x 2.7 | the family of the card, wide and slanted, grey with a white edge | grey ink on a white edge |
| F32, The class card, 2026 | Kind word, second kind (loose variant) | 3.7, 3, 7 x 2.1 | orange | - |
| F32, The class card, 2026 | Kind word, third kind (loose variant) | 3.7, 3, 7 x 2.1 | green | - |
| F33, The resource card, 2026 | Header bar | 1.2, 1.9, 60.8 x 4.3 | two silver tubes with an S-shaped split between them; they run out over the border | printed silver over white: light, white, grey, dark lower edge |
| F33, The resource card, 2026 | Kind word | 3.7, 3, 19.3 x 2.2 | which kind of card this is, in its own colour with a white edge | - |
| F33, The resource card, 2026 | Class word | 40.2, 2.9, 19.6 x 2.6 | the family of the card, wide and slanted, grey with a white edge | - |
| F34, The full-picture twin class, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over white: light, white, dark lower edge |
| F34, The full-picture twin class, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F35, The pearl full picture, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | pale blue clear ink over film |
| F35, The pearl full picture, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F36, The painted full picture, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a silver tongue out of the border; its right end sweeps in like a wing | printed silver over film, pressed smooth |
| F36, The painted full picture, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |
| F37, The three-colour card, 2026 | Stage tab | 2.2, 1.8, 8 x 7.2 | the thick end of the frame line | flat colour, worn away in dots at the left |
| F37, The three-colour card, 2026 | Stage word | 2.4, 2.8, 7.4 x 1.6 | where it stands in its line | - |
| F38, The dark metal full picture, 2026 | Stage tab | 1.3, 2.3, 11 x 3.1 | a tongue of the same metal out of the border; its right end sweeps in like a wing | orange to purple as clear ink over film |
| F38, The dark metal full picture, 2026 | Stage word | 2.4, 3.1, 7.4 x 1.5 | where it stands in its line | - |

</details>

## On our card

- Five marks in `card_state_marks`, tried in this order: status unknown, for sale, ended, no reserve, live. The first whose condition holds prints its symbol and its word ([zone states 6.1](../ours/zone-states.md)).
- The last day changes the colours and not the word ([zone states 6.1](../ours/zone-states.md)).
- Seven forms: an italic tab (creature), a tab turned to read up the photo's edge (battle), a rectangle (stages), a plate with cut corners (tech), plain words (house), coloured serif words (arcane), fixed red words (slab) ([creature 4.1](../ours/frames/creature.md), [battle 4.2](../ours/frames/battle.md), [stages 4.3](../ours/frames/stages.md), [tech 4.4](../ours/frames/tech.md), [house 4.5](../ours/frames/house.md), [arcane 4.6](../ours/frames/arcane.md), [slab 4.7](../ours/frames/slab.md)).
- While a lot runs the clock stands on the same plate ([shared parts 3.2](../ours/shared-parts.md)); house and the slab print it on a line of its own ([shared parts 3.3](../ours/shared-parts.md)). Arcane also prints a type line, "Vehicle — " and the make ([arcane 4.6](../ours/frames/arcane.md)).

<details>
<summary>The layer rows: 4 of 6 frames have one</summary>

Rows of `card_frame_layers` (live, read 2026-12-30 23:01 AST). A layer with frame `*` is on every frame.

| Frame | Layer key | Zone key | Material | Box (mm) | Driven by (the row's text) | Zone known from |
|---|---|---|---|---|---|---|
| creature | `stage_tab` | `state` | plate | 4.4, 3.3, 30 x 2.5 | vehicles.trim, vehicles.canonical_body_style; else the set name | the zone's row in `card_frame_zones` |
| battle | `phase_tab` | `state` | metal | 0.6, 30, 3.4 x 16 | the feed state (Live, For sale) | the zone's row in `card_frame_zones` |
| arcane | `type_line` | `type` | plate | 4.2, 50.5, 54.6 x 5 | "Vehicle — " make, year | the zone's row in `card_frame_zones` |
| tech | `state_plate` | `state` | plate | 13.5, 3.9, 34 x 4.6 | card_state_marks; the feed clock; card_zone_palettes state | the zone's row in `card_frame_zones` |

</details>

<details>
<summary>The zone rows: 3 of 43 rows of <code>card_frame_zones</code></summary>

Each row of `card_frame_zones` (live, read 2026-12-30 23:01 AST) names, in `school_element`, the reference-card element its zone stands for. These are the rows whose element is this zone. Frame `*` is the rule for every frame; a named frame overrides it.

| Frame | Zone key | `school_element` | `conversion` (what our card prints there) | `reader` |
|---|---|---|---|---|
| * | `state` | Stage tag / card-type tab | The state mark: the SF Symbol and word of the first card_state_marks row (in ord) whose rule holds for the row: status unknown, no reserve, live, ended or for sale. A tap opens the mark's rule, its reader and why it changes how the card reads. | card_state_marks (label, symbol, rule, reader, reasoning); the feed row's live status, no_reserve and ends_at |
| arcane | `type` | Type line ("Creature — Elf Warrior") | "Vehicle — <Make> <year>", the set mark coloured by tier. | vehicles.make/year; card_foil tier |
| creature | `state` | "Basic" stage tag above the name | The state line in the stage-tag slot, italic. | * |

</details>

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Live | row from a live board; held end time in the future; no-reserve flag false | Swift (`CardStatePick.key`). Words and symbol: rule row `card_state_marks`. Colours: rule row `card_zone_palettes` state/live | each clock tick on the phone (1 s in the last hour, else 30 s). Inputs: every 15 min (BaT page and snapshot); other houses every 5 min (PCarMarket), 10 (Collecting Cars) or 15 (Bonhams, Broad Arrow, Gooding, Hagerty); eBay Motors every 15 min for the 200 lots that end soonest and every 6 h for the rest; Purple Wave every 2 h |
| No reserve | the same, with slot 9 true (`vehicles.origin_metadata->>'no_reserve'`) | Swift. Flag: SQL functions `market_pulse_live_build` (BaT snapshot), `market_pulse_live` (native rows) and `market_pulse_live_houses` (other houses) | same |
| Final day | live or no reserve with under 24 h left | Swift (`stateCase`). Colours: rule row state/final_day | each tick |
| Ended | held end time has passed on the server clock | Swift. No reader returns it | each tick; lasts until the closing watch's next successful read (every 20 s for 15 min after the end), else until the feed loads again |
| Status unknown | the closing watch's read succeeded and did not return a held lot (or its whole house was off the board), or returned it without a usable cover, title, make or subject | Swift (`reconcileLive`, called only by the closing watch) | every 20 s, only while a lot on the feed has under 180 s left or ended less than 900 s ago |
| For sale | row from the ask board | Swift (the row's kind). Membership: SQL function `classified_ask_finds` over the fold `classified_asks_live` | asks fold every 15 min |
| Clock words (m:ss, Nh Nm, Nd Nh, "Closing", "Status unknown", and "Status unavailable" when the status is unknown) | time left; status unknown | Swift (`ExploreClock.text`, `CardClockText`) | each tick |
| Clock hidden | end passed, or status unknown, or no end time | Swift (`clockRuns`, and the same test on tech and the small body). House at full size and the slab's full label hide the clock only when there is no end time: past the end they print "Closing" beside "Ended" for 15 minutes, then "Status unknown"; with the status unknown they print "Status unavailable" | each tick |

**When the data is missing.** With no matching mark the phone prints "Live" or "For sale" from the kind of row ([shared parts 3.2](../ours/shared-parts.md)).

## Gaps

- No mark says sold, withdrawn or relisted ([zone states 6.1](../ours/zone-states.md)). A lot whose clock has run out reads "Ended" until the closing watch reads the board again, and then "Status unknown" ([listing state 1.3](../backend/listing-state.md)).
- The layer row for creature's tab says it holds the trim and body style. The code prints the state there ([rule rows 8.10](../ours/rule-rows.md), [creature 4.1](../ours/frames/creature.md)).
- House and the slab do not use the state's colours ([disagreements 10.3](../ours/face-disagreements.md)).
- On house at full size and on the slab's full label the clock is printed without asking whether the lot has ended, so "Closing" stands beside "Ended" for the fifteen minutes after the close ([listing state 1.4](../backend/listing-state.md)). Read in the code, not seen on a phone.
