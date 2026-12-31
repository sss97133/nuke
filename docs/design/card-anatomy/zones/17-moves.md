# 17. Move rows

What the subject can do: a cost, a name, words and a value at the right. On our card the row is the price: a label and an amount, with the clock as the second row.

| | |
|---|---|
| Zone | 17, `moves`, group: Facts and text |
| Job | What the subject can do: a cost, a name, text, a value. |
| Typical box (mm) | 18.7, 54.8, 21.4 x 3.7 (median of the first piece on 26 upright faces of 1999 to 2023) |
| Called, on the reference cards | move row, attack name, damage, once-per-game band, effect text |
| Called, on our card | `move` (price), `move2` (clock) |
| Counted on | 27 of 29 faces of the 30th set; 7 of 7 full sheets of 1996 to 2011; 20 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 5 of 6: creature, battle, stages, arcane, house |
| Rows of `card_frame_zones` that name it | `*/move`, `*/move2`, `battle/move`, `creature/move`, `stages/move` |

## On the reference cards

- On 27 of the 29 faces. One row for each entry of `attacks`, in order ([reference triggers 6.3](../reference/anniversary-set/triggers.md)).
- The grammar never changed: cost at the left, name, value at the right edge, words below ([zones 1996 to 2011 13](../reference/early-1996-2011/zone-inventory.md)). Since 2017 the name starts on one tab at x 20.4 ([zones 2011 to 2026 11](../reference/modern-2011-2026/zone-inventory.md)).
- Move names stand 1.7 to 2.7 mm tall and values 2.2 to 3.5. Up to early 2003 the value was taller than the name of the card ([type sizes 5.1](../reference/anniversary-set/type-sizes.md)).
- GX and VSTAR put the once-per-game move in a coloured band ([reference triggers 6.3](../reference/anniversary-set/triggers.md)).
- On a Trainer the whole zone is the effect ([zones 2011 to 2026 10](../reference/modern-2011-2026/zone-inventory.md)).

<details>
<summary>Measured: 30th set: 27 of 29 faces carry it</summary>

Absent on: F15a, F20.

| Face | Card measured | Element | Kind | Box (mm) | Encodes | Type: cap height; weight; case |
|---|---|---|---|---|---|---|
| F01 | Charizard, Base Set 1999 | Rule line above attack | ink | 4.8, 62.5, 53.6 x 0.4 | separator | - |
| F01 | Charizard, Base Set 1999 | Attack name + text | type | 13.2, 65, 38.6 x 5.6 | attack name (bold) then effect text (regular) | 1.79 name, 1.45 text;bold/regular;mixed |
| F01 | Charizard, Base Set 1999 | Damage "100" | type | 52.5, 65.6, 6.2 x 3.4 | base damage | 3.55;regular light;numerals |
| F02 | Misty, Gym Heroes 2000 | Effect text, 8 lines | type | 9.6, 57.9, 44.7 x 17.9 | what the card does when played (stands where attacks sit on a Pokemon) | 1.89;bold;sentence, italic aside |
| F03 | Erika's Jigglypuff, Gym Challenge 2000 | Attack 1: one cost icon, name + 3 lines of text, no damage | type | 6.7, 51.4, 50.1 x 8 | cost, name, effect | 2.27 name, 1.72 text;bold/regular;mixed |
| F03 | Erika's Jigglypuff, Gym Challenge 2000 | Rule line | ink | 4.7, 60.8, 54.1 x 0.3 | separator | - |
| F03 | Erika's Jigglypuff, Gym Challenge 2000 | Attack 2: two cost icons, name + text, damage "40-" | type | 4.6, 61.7, 52.7 x 8.1 | cost, name, effect, damage with modifier sign (damage box 51.2 64.8 57.7 68.0) | 1.87 name, 3.20 damage;bold/regular;mixed |
| F04 | Sneasel, Neo Genesis 2000 | Attack 1: one cost icon, name + text, damage "10x" | type | 7.2, 51.1, 50.3 x 8 | cost, name, effect, damage with multiplier (damage box 52.0 52.1 58.0 55.6) | 2.27 name, 1.75 text, 3.52 damage;bold/regular;mixed |
| F04 | Sneasel, Neo Genesis 2000 | Rule line (white) | ink | 4.4, 60, 54.3 x 0.4 | separator | - |
| F04 | Sneasel, Neo Genesis 2000 | Attack 2: two cost icons, name + text, damage "20x" | type | 4.6, 61.6, 53.2 x 8.8 | cost, name, effect, damage | 2.27 name, 3.57 damage;bold/regular;mixed |
| F05 | Shining Celebi, Neo Destiny 2002 | Attack 1: one cost icon, name + 4 lines of text, no damage | type | 6.8, 51.4, 47.4 x 8.4 | cost, name, effect (inline energy icon in text) | 1.76 name, 1.25 text;bold/regular;mixed |
| F05 | Shining Celebi, Neo Destiny 2002 | Rule line | ink | 4.7, 60.4, 54 x 0.3 | separator | - |
| F05 | Shining Celebi, Neo Destiny 2002 | Attack 2: two cost icons of different types, name + 5 lines, damage "10" | type | 4.4, 61.8, 51.9 x 9 | cost, name, effect, damage (damage box 53.6 64.6 57.0 68.1) | 1.76 name, 3.49 damage;bold/regular;mixed |
| F06 | Lugia, Aquapolis 2003 | Rule line | ink | 10.2, 57, 48.6 x 0.3 | separator | - |
| F06 | Lugia, Aquapolis 2003 | Attack 1: two cost icons of different types, name + text, damage "10x" | type | 10.7, 57.5, 47.4 x 6.4 | cost, name, effect, damage (damage box 52.2 59.5 58.8 63.0) | 1.84 name, 1.39 text, 3.52 damage;bold/regular;mixed |
| F06 | Lugia, Aquapolis 2003 | Rule line | ink | 10.2, 64.4, 48.6 x 0.3 | separator | - |
| F06 | Lugia, Aquapolis 2003 | Attack 2: four cost icons in a 2x2 block, name + text, damage "50" | type | 10.5, 65.1, 47.6 x 8.4 | cost, name, effect, damage (damage box 54.0 67.7 58.8 71.2) | 1.79 name, 3.49 damage;bold/regular;mixed |
| F07 | Delcatty, EX Ruby & Sapphire 2003 | Attack: one cost icon in the left gutter, name, damage "10x", 2 lines of text | type | 7.7, 63.5, 50.9 x 7.9 | cost (icon 6.3 64.2 9.4 67.3), name, damage (54.0 64.2 59.5 67.5), effect | ~2.7 name, ~1.5 text;bold/regular;mixed |
| F08 | Dark Tyranitar, EX Team Rocket Returns 2004 | Attack 1: one cost icon, name, damage "10+", 2 lines of text | type | 8.3, 48.8, 49.8 x 8.1 | cost, name, damage with modifier, effect (damage box 54.4 49.0 58.5 51.7) | 2.74 name, 1.5 text;bold/regular;mixed |
| F08 | Dark Tyranitar, EX Team Rocket Returns 2004 | Attack 2: three cost icons, name, 2 lines of text (second italic) | type | 4.9, 57.8, 53.2 x 9 | cost, name, effect | 2.74 name;bold/regular;mixed |
| F08 | Dark Tyranitar, EX Team Rocket Returns 2004 | Attack 3: five cost icons, name pushed right, damage "70+", 2 lines | type | 4.9, 67.8, 53.7 x 8.6 | cost (the icon run pushes the name to x 23.5), name, damage, effect | 2.74 name;bold/regular;mixed |
| F09 | Scizor ex, EX Unseen Forces 2005 | Attack 1: two cost icons, name, damage "40", 2 lines of text | type | 5.4, 59.7, 51.4 x 6.8 | cost (icons 4.5 60.3 11.8 63.6), name, damage (53.9 60.1 57.4 62.8), effect | 2.77 name, 2.69 damage, 1.30 text;bold/regular;mixed |
| F09 | Scizor ex, EX Unseen Forces 2005 | Attack 2: three cost icons, name, damage "50+", 2 lines of text | type | 5.4, 69, 52.5 x 7.2 | cost, name, damage with modifier, effect | 2.77 name;bold/regular;mixed |
| F10 | Metagross (delta), EX Delta Species 2005 | Attack: two cost icons (one of each type), name, damage "30+", 4 lines of text | type | 5.2, 65.3, 53.7 x 11.6 | cost, name, damage with modifier (54.5 66.0 59.5 68.7), effect | 2.72 name, 2.59 damage;bold/regular;mixed |
| F11 | Uxie, Legends Awakened 2008 | Attack: one cost icon, name, damage "20", 2 lines of text | type | 5.6, 60.9, 52.3 x 8.6 | cost (icon 5.0 62.0 8.4 65.4), name, damage (54.7 61.6 58.3 64.2), effect | 2.72 name, 2.59 damage, 1.6 text;bold/regular;mixed |
| F12 | Palkia LV.X, Great Encounters 2008 | Attack: three cost icons, name, damage "60", 3 lines of text | type | 5.7, 61.1, 52.5 x 10.3 | cost (icons 4.8 61.8 15.5 65.4), name, damage (54.5 61.8 58.5 64.6), effect | ~2.7 name;bold/regular;mixed |
| F13 | Crobat G, Platinum 2009 | Attack: two cost icons, name, no damage, 3 lines of text | type | 5.7, 62.7, 52.3 x 10.8 | cost (icons 5.0 63.3 12.5 66.8), name, effect | 2.69 name;bold/regular;mixed |
| F14 | Gengar, HS-Triumphant 2010 | Attack 1: one cost icon, name, no damage, 3 lines of text | type | 5, 61, 53 x 8.9 | cost (icon 6.4 61.0 9.6 64.2), name, effect with inline energy icon | 2.41 name;bold/regular;mixed |
| F14 | Gengar, HS-Triumphant 2010 | Attack 2: two cost icons, name, 1 line of text | type | 5, 70.6, 51.5 x 5.4 | cost, name, effect | 2.41 name;bold/regular;mixed |
| F15b | Darkrai & Cresselia LEGEND (bottom), HS-Triumphant 2010 | Attack 1, rotated: four cost icons in a column, name + damage "100", 5 lines of text | type | 30.4, 37, 17.2 x 46.5 | cost (two types), name, damage, effect | ~2.6 name;bold/regular;mixed |
| F15b | Darkrai & Cresselia LEGEND (bottom), HS-Triumphant 2010 | Attack 2, rotated: one cost icon, name, 3 lines of text | type | 46.5, 37, 9.5 x 46 | cost, name, effect | ~2.6 name;bold/regular;mixed |
| F16 | N, Noble Victories 2011 | Effect text, 3 lines, white with dark outline, directly on the art | type | 8.5, 57.2, 47.5 x 8.2 | what the card does when played | ~1.9;regular;sentence |
| F17 | Rayquaza-EX, Dragons Exalted 2012 | Attack 1: one cost icon, name, no damage, 2 lines of text (white) | type | 5.5, 50.7, 51.9 x 8.2 | cost (icon 6.3 50.7 9.6 54.0), name, effect | 2.43 name, 1.65 text;bold/regular;mixed |
| F17 | Rayquaza-EX, Dragons Exalted 2012 | Attack 2: two cost icons of different types, name, damage "60x", 3 lines | type | 5.5, 61.5, 53 x 10 | cost, name, damage with multiplier (52.5 62.2 58.5 64.4), effect with inline energy icons | 2.43 name, 2.19 damage;bold/regular;mixed |
| F18 | Genesect-EX, Plasma Blast 2013 | Attack: three cost icons, name, damage "100", 3 lines of text | type | 5.5, 61.3, 52.5 x 10 | cost (icons 5.6 61.4 16.5 64.7), name, damage (52.0 61.8 58.0 64.5), effect | ~2.5 name;bold/regular;mixed |
| F19 | M Gardevoir-EX, Primal Clash 2015 | Attack: three cost icons, name, damage "30x", 2 lines of text | type | 5.5, 61.3, 53 x 8.5 | cost (icons 5.8 61.3 16.5 64.6), name, damage with multiplier (52.0 61.5 58.5 64.2), effect | 2.43 name;bold/regular;mixed |
| F21 | Solgaleo-GX, Sun & Moon 2017 | Attack: three cost icons, name, damage "230", 1 line of text | type | 4.4, 54.6, 53.6 x 6.2 | cost (icons 6.3 54.8 16.5 58.0), name, damage (52.5 54.7 58.0 58.0), effect | ~2.5 name, ~2.6 damage;bold/regular;mixed |
| F21 | Solgaleo-GX, Sun & Moon 2017 | GX attack: angular blue-black band with one cost icon and the name in white italic | type | 3.3, 62.2, 58.7 x 5.2 | the once-per-game attack: cost, name (21.0 63.6 39.5 66.5) | 2.30;bold italic;mixed |
| F21 | Solgaleo-GX, Sun & Moon 2017 | GX attack text, 3 lines (blue, white outline) + italic reminder | type | 4.9, 68, 53 x 6.7 | effect + reminder that only one GX attack may be used per game | ~1.7;regular;sentence |
| F22 | Buzzwole-GX, Crimson Invasion 2017 | Attack 1: one cost icon, name, damage "30", 3 lines of text (white, dark outline) | type | 4.7, 41.8, 53.6 x 11.1 | cost, name, damage (54.0 42.0 58.5 45.3), effect | ~2.5 name;bold/regular;mixed |
| F22 | Buzzwole-GX, Crimson Invasion 2017 | Attack 2: three cost icons, name, damage "160", 1 line of text | type | 4.5, 55, 54 x 6.3 | cost, name, damage, effect | ~2.5 name;bold/regular;mixed |
| F22 | Buzzwole-GX, Crimson Invasion 2017 | GX attack band (red/black) with three cost icons, name and damage "40x" | type | 3.5, 62.2, 58.5 x 5.1 | the once-per-game attack: cost, name, damage inside the band (53.5 63.3 59.5 66.2) | ~2.3;bold italic;mixed |
| F22 | Buzzwole-GX, Crimson Invasion 2017 | GX attack text, 2 lines (red, white outline) + italic reminder | type | 5, 67.9, 53.2 x 4.7 | effect + one-per-game reminder | ~1.7;regular;sentence |
| F23 | Pikachu & Zekrom-GX, Team Up 2019 | Attack: three cost icons, name, damage "150", 2 lines of text | type | 4.4, 50.3, 53.9 x 8.9 | cost, name, damage (52.5 51.2 58.5 54.5), effect | ~2.5 name;bold/regular;mixed |
| F23 | Pikachu & Zekrom-GX, Team Up 2019 | GX attack band (blue): three cost icons, "+", name, damage "200" | type | 3, 60, 59 x 4.9 | once-per-game attack: cost, optional extra cost marker, name, damage | ~2.3;bold italic;mixed |
| F23 | Pikachu & Zekrom-GX, Team Up 2019 | GX attack text, 4 lines (blue, white outline) + italic reminder | type | 5, 65.2, 53 x 8.6 | effect incl. the bonus for the extra cost + one-per-game reminder | ~1.6;regular;sentence |
| F24 | Zacian V, Sword & Shield 2020 | Attack: three cost icons, name, damage "230", 1 line of text | type | 4.7, 67.2, 53.3 x 6.2 | cost (icons 6.3 67.3 17.0 70.6), name, damage (52.9 67.2 58.0 70.1), effect | 2.43 name, 2.92 damage;bold/regular;mixed |
| F25 | Raikou, Vivid Voltage 2020 | Attack: three cost icons of three types, name, damage "120", 3 lines of text | type | 4.7, 55, 53.3 x 10.6 | cost (icons 6.5 55.0 17.0 58.3), name, damage (53.3 55.3 58.0 57.7), effect | 2.45 name, 2.41 damage, 1.59 text;bold/regular;mixed |
| F26 | Mew VMAX, Fusion Strike 2021 | Attack 1: two cost icons, name, no damage, 2 lines of text (white, dark outline) | type | 4.8, 53.6, 53.1 x 8.7 | cost, name, effect | ~2.5 name;bold/regular;mixed |
| F26 | Mew VMAX, Fusion Strike 2021 | Attack 2: two cost icons, name, damage "130", 2 lines of text | type | 4.8, 64.5, 53.4 x 8.9 | cost, name, damage (52.5 63.4 58.5 66.5), effect | ~2.5 name;bold/regular;mixed |
| F27 | Arceus VSTAR, Brilliant Stars 2022 | Attack: three cost icons, name, damage "200", 3 lines of text | type | 4.7, 45.5, 53.8 x 10.8 | cost, name, damage (52.5 45.5 58.5 48.6), effect | ~2.5 name;bold/regular;mixed |
| F27 | Arceus VSTAR, Brilliant Stars 2022 | VSTAR Power header (winged gold band, gold italic words) | type | 1.5, 57.6, 60 x 2.9 | the once-per-game slot | ~1.5;bold italic;mixed |
| F27 | Arceus VSTAR, Brilliant Stars 2022 | VSTAR Power panel (black): "Ability" pill + name + 3 lines (white) + italic reminder | type | 3.2, 60.5, 57.2 x 14.7 | the once-per-game Ability: label (5.5 61.5 19.5 64.6), name (21.0 61.3 32.4 64.8), text, reminder | ~2.6 name, ~1.7 text;bold/regular;mixed |
| F28 | Magikarp, Paldea Evolved 2023 | Attack: one cost icon, name, damage "10+", 2 lines of text (white, outlined) | type | 4.8, 54.5, 55.2 x 8.7 | cost (icon 6.5 54.7 9.8 58.0), name, damage with modifier (55.0 54.5 60.0 57.5), effect | ~2.6 name;bold/regular;mixed |

Spread over the 24 upright Pokémon faces that carry it (the zone's whole box on each face): centre x 31.4 to 34.5 mm, centre y 57.2 to 71.1 mm, width 48.6 to 60.0 mm, height 6.2 to 30.8 mm.

</details>

<details>
<summary>Measured: 1996 to 2011: 7 of 7 full sheets carry it</summary>

| Sheet | Family | Card image | Row | Element | Kind | Box (mm) |
|---|---|---|---|---|---|---|
| E1-1 | Japanese first print, 1996 | alt-pokellector_jp-exp-21_charizard.png | 14 | (in the sheet's table; no single box) | - | - |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 11 | Attack row 1: cost icon, name, damage | mark | 27.6, 54.6, 7.8 x 2.5 |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 11 | Attack row 1: cost icon, name, damage: damage | mark | 52.2, 54.4, 3.6 x 3.4 |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 13 | Attack row 2 | mark | 5.6, 64, 42.2 x 5.3 |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 13 | Attack row 2: damage | mark | 51.6, 65, 4.3 x 3.3 |
| E2-1 | Wizards classic frame, 1999 to 2000 | base1-58_pikachu.png | 12 | (in the sheet's table; no single box) | - | - |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 13 | Attack row | mark | 4.9, 57.1, 7.5 x 6.6 |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 13 | Attack row: name and text | mark | 14.3, 52.7, 34.1 x 15.3 |
| E5-1 | Neo series, 2000 to 2002 | neo1-9_lugia.png | 13 | Attack row: damage | mark | 51.5, 58.5, 4.6 x 3.4 |
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 14 | Attack rows | mark | 10.5, 65.8, 6 x 2.2 |
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 14 | Attack rows: name | mark | 29.9, 65.3, 8.9 x 2.4 |
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 14 | Attack rows: damage | mark | 52.8, 64.6, 4.6 x 3.3 |
| E7-2 | EX series, 2003 to 2007 | ex8-48_starmie.png | 13 | (in the sheet's table; no single box) | - | - |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 11 | Attack rows | mark | 17.2, 52.4, 10.2 x 2.6 |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 11 | Attack rows: damage | mark | 54.3, 52.4, 2.9 x 2.5 |
| E8-1 | Diamond & Pearl and Platinum, 2007 to 2009 | dp1-76_chimchar.png | 11 | Attack rows: effect text under the name | mark | 5.7, 63.7, 48.4 x 2.3 |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 13 | Attack rows | mark | 5.2, 52.6, 2.3 x 2.7 |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 13 | Attack rows: name | mark | 17.3, 52.7, 10.6 x 3.2 |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 13 | Attack rows: damage | mark | 54.7, 52.7, 3.1 x 2.4 |
| E9-1 | HeartGold & SoulSilver and Call of Legends, 2010 to 2011 | hgss1-78_pikachu.png | 13 | Attack rows: effect text | mark | 5.2, 65, 52.6 x 4.7 |

</details>

<details>
<summary>Measured: 2011 to 2026: 74 of 82 sheets carry it (20 of the 23 full sheets)</summary>

A difference sheet lists only what was measured on that card, so a text row can be missing from it while it is on the card. The full sheets are the count to trust.

| Sheet | Card | Element | Key | Kind | Box (mm) | How the box is known |
|---|---|---|---|---|---|---|
| BW-01 | bw1-6 | Attack 1 name | `atk1_name` | type | 20.7, 59, 16.9 x 2.4 | text rows found by projection |
| BW-01 | bw1-6 | Attack 1 damage | `atk1_damage` | type | 53.9, 59, 3.3 x 2.4 | text rows found by projection |
| BW-01 | bw1-6 | Attack effect text | `atk1_text` | type | 5.6, 62.6, 51.8 x 4.7 | text rows found by projection |
| BW-03 | bw4-54 | Attack 1 name | `atk1_name` | type | 17.3, 51, 7.6 x 2.3 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 1 damage | `atk1_damage` | type | 54, 51, 4.9 x 2.3 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 1 effect text | `atk1_text` | type | 5.5, 54.6, 51.8 x 4.7 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 2 name | `atk2_name` | type | 17.5, 62, 10.8 x 3.2 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 2 damage | `atk2_damage` | type | 52.8, 62, 4.5 x 2.3 | typed around the element on a ruled view, good to about 1 mm |
| BW-03 | bw4-54 | Attack 2 effect text | `atk2_text` | type | 5.8, 65.7, 44.6 x 2.1 | typed around the element on a ruled view, good to about 1 mm |
| BW-06 | bw1-101 | Rules text panel | `text_panel` | plate | 5.4, 46.1, 52 x 29 | strongest straight edges |
| BW-06 | bw1-101 | Rules text | `rules_text` | type | 8.7, 60.8, 32.8 x 2 | ink bounds found by threshold |
| BW-10 | bw7-137 | Rules text panel | `text_panel` | plate | 5.8, 46, 51.2 x 29 | strongest straight edges |
| BW-10 | bw7-137 | Rules text | `rules_text` | type | 8.5, 56.2, 44.5 x 10.6 | typed around the element on a ruled view, good to about 1 mm |
| BW-13 | bw4-92 | Text panel | `text_panel` | plate | 2.7, 55.5, 57.5 x 25.5 | strongest straight edges |
| BW-13 | bw4-92 | Rules text | `rules_text` | type | 5.4, 62.1, 41.2 x 2.1 | typed around the element on a ruled view, good to about 1 mm |
| XY-04 | xy1-2 | Attack 1 name | `atk1_name` | type | 20.6, 61.5, 13.5 x 2.4 | typed around the element on a ruled view, good to about 1 mm |
| XY-04 | xy1-2 | Attack 1 damage | `atk1_damage` | type | 52.8, 61.5, 4.5 x 2.4 | typed around the element on a ruled view, good to about 1 mm |
| XY-04 | xy1-2 | Attack 1 effect text | `atk1_text` | type | 5.6, 65.5, 53.4 x 4.2 | typed around the element on a ruled view, good to about 1 mm |
| XY-07 | xy8-50 | Attack name | `atk1_name` | type | 45.1, 43.7, 3.3 x 15.7 | typed around the element on a ruled view, good to about 1 mm |
| XY-07 | xy8-50 | Attack damage | `atk1_damage` | type | 45, 18.1, 2.6 x 4.4 | typed around the element on a ruled view, good to about 1 mm |
| XY-07 | xy8-50 | Attack effect text | `atk1_text` | type | 48.6, 25.2, 2.4 x 44.6 | typed around the element on a ruled view, good to about 1 mm |
| SM-01 | sm1-20 | Attack 1 name | `atk1_name` | type | 20.3, 61.1, 12.4 x 3.3 | text rows found by projection |
| SM-01 | sm1-20 | Attack 1 damage | `atk1_damage` | type | 54.6, 61.2, 3.3 x 2.4 | text rows found by projection |
| SM-01 | sm1-20 | Attack effect text | `atk1_text` | type | 5.1, 65, 52.7 x 4 | text rows found by projection |
| SM-02 | sm1-12 | Attack 1 name | `atk1_name` | type | 20.4, 58.4, 19.2 x 3.1 | text rows found by projection |
| SM-02 | sm1-12 | Attack 1 damage | `atk1_damage` | type | 54.6, 58.8, 3.3 x 2.7 | text rows found by projection |
| SM-02 | sm1-12 | GX attack band | `gx_band` | plate | 2.5, 62.5, 58 x 4.4 | typed around the element on a ruled view, good to about 1 mm |
| SM-02 | sm1-12 | GX attack name with GX logo | `gx_name` | type | 20.5, 63.5, 24 x 2.4 | ink bounds found by threshold |
| SM-02 | sm1-12 | GX attack damage | `gx_damage` | type | 50, 63.1, 8.5 x 3.2 | the zone is empty on this card; box typed |
| SM-02 | sm1-12 | GX attack text | `gx_text` | type | 4.5, 67.4, 54 x 7.4 | typed around the element on a ruled view, good to about 1 mm |
| SM-09 | sm1-123 | Brushed-silver text panel | `text_panel` | plate | 5, 46.1, 52.9 x 32.7 | typed around the element on a ruled view, good to about 1 mm |
| SM-09 | sm1-123 | Rules text | `rules_text` | type | 7.4, 59, 48.3 x 5 | ink bounds found by threshold |
| SM-16 | sm1-136 | Brushed-silver text panel | `text_panel` | plate | 2.5, 57.6, 58 x 27.8 | typed around the element on a ruled view, good to about 1 mm |
| SM-16 | sm1-136 | Rules text | `rules_text` | type | 5.7, 68, 42.4 x 2.1 | ink bounds found by threshold |
| SWSH-01 | swsh1-58 | Attack 1 name | `atk1_name` | type | 20.3, 63.4, 15.2 x 3.3 | text rows found by projection |
| SWSH-01 | swsh1-58 | Attack 1 damage | `atk1_damage` | type | 53.4, 63.5, 4.6 x 2.4 | text rows found by projection |
| SWSH-01 | swsh1-58 | Attack effect text | `atk1_text` | type | 5.1, 67.3, 52.8 x 7 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack 1 name | `atk1_name` | type | 20.4, 54.2, 16.9 x 2.5 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack effect text | `atk1_text` | type | 5.1, 58.1, 52.6 x 4.5 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack 2 name | `atk2_name` | type | 20.4, 65.1, 13 x 2.5 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack 2 damage | `atk2_damage` | type | 54.7, 65.2, 4.9 x 2.4 | text rows found by projection |
| SWSH-02 | swsh1-1 | Attack effect text | `atk2_text` | type | 5.1, 69, 52.8 x 4 | text rows found by projection |
| SWSH-06 | swsh9-18 | Attack 1 name | `atk1_name` | type | 20.5, 47.9, 17.8 x 3.1 | text rows found by projection |
| SWSH-06 | swsh9-18 | Attack 1 damage | `atk1_damage` | type | 53.3, 47.9, 6.2 x 2.4 | text rows found by projection |
| SWSH-06 | swsh9-18 | Attack effect text | `atk1_text` | type | 5.1, 51.6, 52.6 x 4.6 | text rows found by projection |
| SWSH-06 | swsh9-18 | VSTAR Power block | `vstar_band` | plate | 2.5, 59.5, 58 x 15.7 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-06 | swsh9-18 | VSTAR Power label | `vstar_label` | type | 23.5, 58, 16.5 x 2.5 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-06 | swsh9-18 | VSTAR attack name | `vstar_name` | type | 20.4, 61.7, 13 x 3 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-06 | swsh9-18 | VSTAR attack damage | `vstar_damage` | type | 52.8, 61.8, 6 x 2.8 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-06 | swsh9-18 | VSTAR Power text | `vstar_text` | type | 5, 65.6, 53.5 x 5.2 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-11 | swsh1-183 | Brushed-silver text panel | `text_panel` | plate | 5, 46.1, 52.9 x 32.7 | typed around the element on a ruled view, good to about 1 mm |
| SWSH-11 | swsh1-183 | Rules text | `rules_text` | type | 7.4, 57.7, 48.2 x 4.5 | ink bounds found by threshold |
| SV-01 | sv1-15 | Attack 1 name | `atk1_name` | type | 20.3, 51.3, 13.5 x 3.2 | text rows found by projection |
| SV-01 | sv1-15 | Attack 1 damage | `atk1_damage` | type | 54.4, 51.4, 3.5 x 2.4 | text rows found by projection |
| SV-01 | sv1-15 | Attack effect text | `atk1_text` | type | 5.1, 55.2, 52.8 x 4 | text rows found by projection |
| SV-01 | sv1-15 | Attack 2 name | `atk2_name` | type | 20.5, 64.5, 15.9 x 2.4 | text rows found by projection |
| SV-01 | sv1-15 | Attack 2 damage | `atk2_damage` | type | 53.3, 64.5, 4.6 x 2.4 | text rows found by projection |
| SV-02 | sv1-86 | Attack 1 name | `atk1_name` | type | 20.5, 66, 17.1 x 2.5 | text rows found by projection |
| SV-02 | sv1-86 | Attack 1 damage | `atk1_damage` | type | 53.3, 66.1, 4.6 x 2.4 | text rows found by projection |
| SV-02 | sv1-86 | Attack effect text | `atk1_text` | type | 5.1, 69.9, 47.6 x 2.1 | text rows found by projection |
| SV-12 | sv1-181 | Brushed-silver text panel | `text_panel` | plate | 5, 46.1, 52.9 x 32.7 | typed around the element on a ruled view, good to about 1 mm |
| SV-12 | sv1-181 | Rules text | `rules_text` | type | 6, 57.6, 51 x 5.1 | ink bounds found by threshold |
| SV-19 | sv5-161 | Brushed-silver text panel | `text_panel` | plate | 2.5, 57, 58 x 24 | typed around the element on a ruled view, good to about 1 mm |
| SV-19 | sv5-161 | Rules text | `rules_text` | type | 5, 62.3, 53.2 x 13.8 | ink bounds found by threshold |
| ME-02 | me1-3 | Attack 1 name | `atk1_name` | type | 20.3, 63.6, 16.8 x 3.2 | text rows found by projection |
| ME-02 | me1-3 | Attack 1 damage | `atk1_damage` | type | 52.8, 63.6, 5.2 x 2.4 | text rows found by projection |
| ME-02 | me1-3 | Attack effect text | `atk1_text` | type | 5.2, 67.4, 33.3 x 2.1 | text rows found by projection |

Rows above are the 23 full sheets. On the 54 difference sheets that carry it: BW-02, BW-04, BW-05, BW-07, BW-08, BW-09, BW-11, XY-01, XY-02, XY-03, XY-05, XY-06, XY-08, XY-09, XY-10, XY-11, XY-12, XY-13, XY-15, SM-01b, SM-03, SM-04, SM-05, SM-06, SM-07, SM-08, SM-10, SM-11, SM-12, SM-13, SM-14, SWSH-04, SWSH-05, SWSH-07, SWSH-08, SWSH-09, SWSH-12, SWSH-13, SWSH-14, SV-03, SV-07, SV-08, SV-09, SV-10, SV-11, SV-13, SV-14, SV-15, SV-16, SV-17, ME-01, ME-03, ME-04, ME-05.

</details>

## How it is made

Ink on the plate. On a full picture the plate goes and the words take a keyline ([zones 2011 to 2026 10](../reference/modern-2011-2026/zone-inventory.md)). No ridges under the lettering ([fabrication 1.2](../reference/fabrication.md)).

<details>
<summary>As drawn piece by piece: 154 pieces</summary>

| Card | Piece | Box (mm) | What it is for | Made as |
|---|---|---|---|---|
| F01, The 1999 frame | Dividing rule | 4.3, 62, 54.4 x 0.5 | one above each move | - |
| F01, The 1999 frame | Move text | 13.1, 62.8, 37.2 x 8.6 | the move's name, then its effect | - |
| F01, The 1999 frame | Move number | 50.8, 64.2, 7.2 x 4.4 | light, so it never fights the hit points | - |
| F01, The 1999 frame | Dividing rule | 4.3, 71.6, 54.4 x 0.5 | closes the moves | - |
| F02, The steel-plate class frame | Effect text | 9.5, 55.1, 44.8 x 21.2 | what happens when the card is played | - |
| F03, The owner's-card frame | First move | 13.2, 50.9, 43.8 x 8.8 | the move's name, then its effect, full width | - |
| F03, The owner's-card frame | Dividing rule | 4.5, 60.7, 54.4 x 0.5 | between the moves | - |
| F03, The owner's-card frame | Second move | 13.1, 61.5, 35.1 x 9.6 | four lines, tighter, short of the number | - |
| F03, The owner's-card frame | Move number | 50.8, 63.9, 6.8 x 3.9 | a trailing sign says it can be less | - |
| F03, The owner's-card frame | Dividing rule | 4.5, 71.7, 54.4 x 0.5 | closes the moves | - |
| F04, The late-2000 frame | First move | 13.3, 51.2, 34.5 x 8.4 | the move's name, then its effect | - |
| F04, The late-2000 frame | First number | 51, 52.3, 7.1 x 3.9 | a trailing sign says it multiplies | - |
| F04, The late-2000 frame | Dividing rule | 4.5, 60, 54.4 x 0.5 | white, between the moves | - |
| F04, The late-2000 frame | Second move | 13.3, 61, 32 x 9.6 | smaller words, up to four lines | - |
| F04, The late-2000 frame | Second number | 50.6, 64, 7.5 x 3.9 | same right edge as the one above | - |
| F04, The late-2000 frame | Dividing rule | 4.5, 71.7, 54.4 x 0.5 | closes the moves | - |
| F05, The foil-subject frame | First move | 13.2, 51.3, 41.8 x 8.9 | its name, then its effect on the same line | - |
| F05, The foil-subject frame | Dividing rule | 4.4, 60.4, 54.3 x 0.4 | one between the moves | - |
| F05, The foil-subject frame | Second move | 13.2, 60.9, 37.6 x 11 | its name, then its effect | - |
| F05, The foil-subject frame | Move number | 52.8, 64.1, 3.9 x 3.7 | light, so it never fights the hit points | - |
| F05, The foil-subject frame | Dividing rule | 4.4, 71.7, 54.3 x 0.4 | closes the moves; a little heavier | - |
| F06, The 2003 reader frame | Dividing rule | 9, 56.3, 49.7 x 0.3 | closes the power | - |
| F06, The 2003 reader frame | First move | 19, 57.2, 33.6 x 7 | its name, then its effect | - |
| F06, The 2003 reader frame | First number | 52.1, 58.6, 7.1 x 3.6 | light; the sign says it is multiplied | - |
| F06, The 2003 reader frame | Dividing rule | 9, 64.5, 49.7 x 0.3 | one between the moves | - |
| F06, The 2003 reader frame | Second move | 19, 66.3, 29.6 x 5.2 | its name, then its effect | - |
| F06, The 2003 reader frame | Second number | 54.2, 66.3, 5.1 x 3.7 | light, so it never fights the hit points | - |
| F06, The 2003 reader frame | Gold rule | 8.7, 73.4, 50.8 x 0.9 | a rounded gold bar, cut on the slant, closes the moves | printed gold bar with a lit upper edge |
| F07, The 2003 silver-header frame | Move name | 15.9, 63.4, 18 x 3.7 | large, set in from the margin | - |
| F07, The 2003 silver-header frame | Move number | 53.7, 63.3, 5.1 x 3.2 | light, with a small sign after it | - |
| F07, The 2003 silver-header frame | Move text | 10.9, 67.2, 46.1 x 5.1 | under its name, to the same margins | - |
| F08, The 2004 dark frame | Text panel | 8.9, 42.3, 50.2 x 35.4 | smoked glass: pale at its edges, dark where the words sit | the same marble, printed paler toward the edges so it reads as glass |
| F08, The 2004 dark frame | First move name | 16.2, 49, 15.8 x 3.4 | bold and narrow | - |
| F08, The 2004 dark frame | First move number | 52.8, 49, 5.5 x 3 | light, with a small plus when it can grow | - |
| F08, The 2004 dark frame | First move effect | 10.9, 52.9, 46.2 x 4.3 | two lines, set to the width of the panel | - |
| F08, The 2004 dark frame | Second move name | 16.2, 58.7, 15.6 x 3.4 | starts on the same line as the first | - |
| F08, The 2004 dark frame | Second move effect | 10.9, 62.7, 46.2 x 4.2 | an aside is set in italic | - |
| F08, The 2004 dark frame | Third move name | 23.8, 68.6, 18.2 x 3.4 | moved over by its long cost | - |
| F08, The 2004 dark frame | Third move number | 52.8, 68.6, 5.4 x 3 | light, with a small plus | - |
| F08, The 2004 dark frame | Third move effect | 10.9, 72.5, 46.2 x 4.2 | two lines | - |
| F09, The 2005 class frame | Text panel | 8.9, 42.3, 50.1 x 35.3 | the same hatch under a pale veil, so black words read on it | the same hatch printed at half strength |
| F09, The 2005 class frame | First move name | 16, 59.5, 15.4 x 3.1 | bold and narrow | - |
| F09, The 2005 class frame | First move number | 52.9, 59.6, 4.2 x 2.9 | light, on the right edge | - |
| F09, The 2005 class frame | First move effect | 10.9, 63.3, 46.1 x 3.7 | two lines | - |
| F09, The 2005 class frame | Second move name | 16, 68.2, 15.2 x 3.1 | starts on the same line as the first | - |
| F09, The 2005 class frame | Second move number | 52.9, 68.3, 5.4 x 2.9 | light, with a small plus when it can grow | - |
| F09, The 2005 class frame | Second move effect | 10.9, 72, 46.1 x 3.6 | two lines | - |
| F10, The 2005 two-type frame | Text panel | 8.9, 42.3, 50.1 x 35.3 | the plate again under a pale veil: metal at the top left, cream below | the same ground under a pale printed veil |
| F10, The 2005 two-type frame | Move name | 16, 65, 18.7 x 3.3 | bold and narrow | - |
| F10, The 2005 two-type frame | Move number | 52.8, 65.1, 5.5 x 3 | light, with a small plus when it can grow | - |
| F10, The 2005 two-type frame | Move effect | 10.9, 69, 46.1 x 8.2 | four lines; the last ends just above the panel edge | - |
| F11, The 2008 frame | Move name | 21.2, 60.7, 22.9 x 3.8 | starts under the ability name | - |
| F11, The 2008 frame | Move number | 54.2, 60.9, 3.8 x 2.9 | right edge, on the same line | - |
| F11, The 2008 frame | Move effect | 5.5, 64.5, 52.4 x 5 | what the move does beyond the number | - |
| F11, The 2008 frame | Dividing line | 4.9, 70.1, 47.1 x 0.7 | silver, dark above and below, cut on a slant | printed silver line with dark edges |
| F12, The raised-level frame | Move name | 21.2, 61.1, 19.9 x 3.7 | starts under the ability name | - |
| F12, The raised-level frame | Move number | 54, 61.2, 4 x 2.9 | right edge, on the same line | - |
| F12, The raised-level frame | Move effect | 5.5, 64.7, 52.4 x 6.6 | three lines, both edges | - |
| F13, The owner's frame | Move name | 21.2, 62.6, 15.4 x 3.6 | starts under the ability name; no number on this card | - |
| F13, The owner's frame | Move effect | 5.5, 66.3, 52.4 x 7.5 | three lines, both edges, last one short | - |
| F14, The spiked frame | Move names | 20.3, 60.9, 24.8 x 13.2 | large, on the same left edge as the power name | - |
| F14, The spiked frame | Move text | 4.9, 64.3, 53.5 x 12.2 | what the move does; a type mark can sit in the line | - |
| F15b, The paired frame, lower card | Move names | 30.9, 49.2, 21.4 x 29.4 | the first rises, then falls round the subject | white |
| F15b, The paired frame, lower card | First move text | 34, 42.7, 14.5 x 42.4 | five lines, each bent once | white |
| F15b, The paired frame, lower card | Second move text | 47.5, 37.7, 8 x 44.3 | four lines, each begun further in | white |
| F16, The full-picture class frame | Effect text | 8.3, 56.8, 46.7 x 8.5 | three lines, laid straight on the picture | black on printed white |
| F17, The 2012 class frame | First move name | 17.3, 51, 18.6 x 3.3 | bold and narrow, white | - |
| F17, The 2012 class frame | First move effect | 5.3, 54.7, 52.7 x 4.8 | set to both edges, white on the ground | - |
| F17, The 2012 class frame | Second move name | 17.3, 62, 20.5 x 3.3 | bold and narrow, white | - |
| F17, The 2012 class frame | Move number | 54, 62, 5.7 x 2.8 | the number holds the text edge; the sign hangs outside it | - |
| F17, The 2012 class frame | Second move effect | 5.3, 65.7, 52.7 x 7.1 | three lines; a type sign may stand in a line | - |
| F17, The 2012 class frame | Dividing line, upper | 5.2, 74.7, 26.5 x 0.4 | closes the moves; runs in under the rule box | - |
| F18, The 2013 faction frame | Move name | 20.4, 61.3, 15.5 x 3.2 | bold and narrow, black | - |
| F18, The 2013 faction frame | Move number | 52.6, 61.3, 5.4 x 2.9 | right edge of the text | - |
| F18, The 2013 faction frame | Move effect | 5.3, 65.2, 52.7 x 7.2 | an aside in slant letters closes it | - |
| F18, The 2013 faction frame | Dividing line, upper | 5.2, 74.7, 26.5 x 0.4 | closes the moves; runs in under the rule box | - |
| F19, The 2015 second-form class frame | Raised lettering | 6, 31, 54.5 x 23 | the move is shouted across the picture: solid letters, small to large, red at the head and gold at the foot | clear red, orange and yellow inks over a white veil; cream edges; ridges on the faces, smooth sides |
| F19, The 2015 second-form class frame | Move name | 17.3, 61.3, 15.4 x 3.2 | bold and narrow, near black | - |
| F19, The 2015 second-form class frame | Move number | 53.9, 61.3, 5.9 x 2.9 | the number holds the text edge; the sign hangs outside it | - |
| F19, The 2015 second-form class frame | Move effect | 5.3, 65.2, 52.7 x 5 | set to both edges; a type sign may open a line | - |
| F19, The 2015 second-form class frame | Dividing line, upper | 5.2, 74.7, 26.5 x 0.4 | closes the moves; runs in under the rule box | - |
| F21, The cut-corner class frame | Move name | 20.1, 55, 17 x 3.5 | starts on the same line as every other name | - |
| F21, The cut-corner class frame | Move number | 52.6, 55.1, 6.2 x 3.1 | right margin, on the name's line | - |
| F21, The cut-corner class frame | Move effect | 4.6, 58.9, 54 x 3 | what the move does beyond the number | - |
| F21, The cut-corner class frame | Once-per-game band | 3.5, 62.2, 59.3 x 5.1 | pointed like a blade, over the border at the right | clear blue ink over foil in a white line; slow-wave ridges |
| F21, The cut-corner class frame | Once-per-game name | 20.3, 63.3, 23.6 x 3.6 | white italic, with the class sign set as part of it | - |
| F21, The cut-corner class frame | Once-per-game text | 4.6, 67.9, 54 x 7.5 | in the colour of the band; the reminder is smaller and slanted | - |
| F22, The cut-corner frame in red | Move name | 20.1, 41.9, 17 x 3.5 | starts on the same line as every other name | - |
| F22, The cut-corner frame in red | Move number | 52.6, 42, 6.2 x 3.1 | right margin, on the name's line | - |
| F22, The cut-corner frame in red | Move effect | 4.6, 45.7, 54 x 8 | what the move does beyond the number | - |
| F22, The cut-corner frame in red | Move name | 20.1, 55.5, 17 x 3.5 | starts on the same line as every other name | - |
| F22, The cut-corner frame in red | Move number | 52.6, 55.6, 6.2 x 3.1 | right margin, on the name's line | - |
| F22, The cut-corner frame in red | Move effect | 4.6, 59.3, 54 x 3 | what the move does beyond the number | - |
| F22, The cut-corner frame in red | Once-per-game band | 3.5, 62.2, 59.3 x 5.1 | pointed like a blade, over the border at the right | red and black ink over foil in a white line; slow-wave ridges |
| F22, The cut-corner frame in red | Once-per-game name | 20.3, 63.3, 23.6 x 3.6 | white italic, with the class sign set as part of it | - |
| F22, The cut-corner frame in red | Band number | 54.8, 63.4, 5.4 x 2.8 | inside the band, ahead of its point | - |
| F22, The cut-corner frame in red | Once-per-game text | 4.6, 67.8, 54 x 7.4 | in the colour of the band; the reminder is smaller and slanted | - |
| F23, The twin-class frame | Move name | 20.2, 50.4, 12.4 x 3.1 | same height as the number opposite | - |
| F23, The twin-class frame | Move number | 53.4, 50.4, 5.4 x 3 | right edge, on the same line | - |
| F23, The twin-class frame | Move effect | 4.7, 54.5, 54 x 4.9 | two lines, white-edged, set to both edges | black ink on printed white, a smooth pad under it |
| F23, The twin-class frame | Once-per-game band | 3.4, 59.7, 59.4 x 5.2 | the one full-width bar: navy, a flash of cyan, navy | navy to cyan ink over foil, slow-wave ridges, bare white rim |
| F23, The twin-class frame | Band name | 20.6, 60.9, 10.9 x 3.5 | white italic | - |
| F23, The twin-class frame | Band number | 53.1, 60.9, 5.5 x 2.8 | white, right edge | - |
| F23, The twin-class frame | Band text | 4.6, 65.2, 54.1 x 8.8 | blue, white-edged; the asides and the limit are in italic | blue ink on printed white |
| F24, The V-class frame | Move name | 20.3, 67.2, 17.5 x 3.6 | same weight as the number opposite | black ink on printed white |
| F24, The V-class frame | Move number | 52.7, 67.2, 6 x 3.3 | right edge, on the same line | - |
| F24, The V-class frame | Move effect | 4.7, 71.4, 50 x 2.3 | what the move does beyond the number | - |
| F25, The torn-paint frame | Move name | 20.3, 55.1, 18.4 x 3.4 | black, no edge | - |
| F25, The torn-paint frame | Move number | 53.5, 55.1, 5.1 x 2.8 | right edge, on the same line | - |
| F25, The torn-paint frame | Move effect | 4.8, 59.1, 53.7 x 7.3 | set to both edges; the aside is in italic | - |
| F26, The second-step class frame | First move name | 20.3, 54, 17.5 x 3.4 | left edge a third of the way in | - |
| F26, The second-step class frame | First move effect | 4.7, 58, 53.9 x 4.8 | white-edged; two lines | - |
| F26, The second-step class frame | Second move name | 20.3, 65, 17.5 x 3.4 | same column as the first | - |
| F26, The second-step class frame | Move number | 53.4, 65, 5.4 x 3.1 | right edge, on the same line | - |
| F26, The second-step class frame | Second move effect | 4.7, 69, 53.9 x 5 | white-edged; two lines | - |
| F27, The white-and-gold class frame | Move name | 20.3, 45.6, 17.5 x 3.4 | left edge a third of the way in | - |
| F27, The white-and-gold class frame | Move number | 52.9, 45.6, 5.9 x 3.1 | right edge, on the same line | - |
| F27, The white-and-gold class frame | Move effect | 4.7, 49.5, 53.9 x 7.3 | white-edged; three lines | - |
| F28, The full scratched picture | Move name | 20.2, 54.6, 18.6 x 3.7 | the same black and white edge | - |
| F28, The full scratched picture | Move number | 55, 54.7, 5.3 x 3 | right edge; the plus says it can grow | - |
| F28, The full scratched picture | Move effect | 4.7, 58.6, 53.9 x 4.9 | text straight on the picture; the white edge carries it over dark and light | - |
| F29, The regular frame, 2026 | Move name | 20.3, 54.7, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F29, The regular frame, 2026 | Move number | 52.5, 54.7, 5.9 x 2.9 | right edge | - |
| F29, The regular frame, 2026 | Move effect | 4.9, 58.5, 53.6 x 4.4 | one column, ragged right | - |
| F30, The subset card, 2026 | Move name | 20.3, 54.8, 13.9 x 3.3 | set in a condensed face, on the middle line | black ink on a white edge |
| F30, The subset card, 2026 | Move number | 52.5, 54.6, 5.9 x 3 | right edge | - |
| F30, The subset card, 2026 | Move effect | 4.9, 58.5, 53.6 x 5 | one column, ragged right | black ink on a white edge |
| F31, The twin class, 2026 | Move name | 20.3, 49.5, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F31, The twin class, 2026 | Move effect | 4.9, 53.3, 53.6 x 4.8 | one column, ragged right | - |
| F31, The twin class, 2026 | Second move name | 20.3, 62.7, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F31, The twin class, 2026 | Second move number | 52.5, 62.7, 5.9 x 2.9 | right edge | - |
| F31, The twin class, 2026 | Second move effect | 4.9, 66.5, 53.6 x 2.4 | one column, ragged right | - |
| F32, The class card, 2026 | Effect text | 4.9, 57.5, 53.6 x 11.4 | one column of plain words; it starts lower when it is short | - |
| F34, The full-picture twin class, 2026 | Move name | 20.3, 51.8, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F34, The full-picture twin class, 2026 | Move effect | 4.9, 55.5, 53.6 x 5 | one column, ragged right | - |
| F34, The full-picture twin class, 2026 | Second move name | 20.3, 64, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F34, The full-picture twin class, 2026 | Second move number | 52.5, 63.9, 5.9 x 3 | right edge | - |
| F34, The full-picture twin class, 2026 | Second move effect | 4.9, 67.7, 53.6 x 2.5 | one column, ragged right | - |
| F35, The pearl full picture, 2026 | Move name | 20.3, 62.6, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F35, The pearl full picture, 2026 | Move number | 52.5, 62.5, 5.9 x 3 | right edge | - |
| F35, The pearl full picture, 2026 | Move effect | 4.9, 66.3, 53.6 x 5 | one column, ragged right | - |
| F36, The painted full picture, 2026 | Move name | 20.3, 50, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F36, The painted full picture, 2026 | Move effect | 4.9, 53.7, 53.6 x 5 | one column, ragged right | - |
| F36, The painted full picture, 2026 | Second move name | 20.3, 60.7, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F36, The painted full picture, 2026 | Second move number | 52.5, 60.6, 5.9 x 3 | right edge | - |
| F36, The painted full picture, 2026 | Second move effect | 4.9, 64.4, 53.6 x 5 | one column, ragged right | - |
| F37, The three-colour card, 2026 | Move name | 20.2, 54, 14.6 x 3.6 | the largest words in the box | - |
| F37, The three-colour card, 2026 | Move number | 54.8, 54, 5.6 x 3.4 | what the move counts for | - |
| F37, The three-colour card, 2026 | Move effect | 4.8, 57.9, 54.2 x 5.2 | two lines at most | - |
| F38, The dark metal full picture, 2026 | Move name | 20.3, 51.2, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F38, The dark metal full picture, 2026 | Move effect | 4.9, 55, 53.6 x 7 | one column, ragged right | - |
| F38, The dark metal full picture, 2026 | Second move name | 20.3, 64.5, 13.9 x 3.3 | set in a condensed face, on the middle line | - |
| F38, The dark metal full picture, 2026 | Second move number | 52.9, 64.3, 5.9 x 3 | right edge | - |
| F38, The dark metal full picture, 2026 | Second move effect | 4.9, 68.2, 53.6 x 2.5 | one column, ragged right | - |

</details>

## On our card

- The label says what the amount is: Current bid, Opens at, Asking, or Bid on record with its age ([zone states 6.2](../ours/zone-states.md)).
- Amount by frame: 4.0 mm on house, 3.4 on battle, 3.3 on creature, 3.2 on stages, 2.9 on tech, 2.1 on arcane, 2.0 on the slab's label ([type system 5.5](../ours/type.md)).
- A tap opens the price's evidence ([shared parts 3.1](../ours/shared-parts.md)).
- The clock stands on the state plate. House and the slab print it on its own line ([shared parts 3.3](../ours/shared-parts.md)), and there it goes on after the end: "Closing" stands beside "Ended" ([listing state 1.2](../backend/listing-state.md)).

<details>
<summary>The layer rows: 5 of 6 frames have one</summary>

Rows of `card_frame_layers` (live, read 2026-12-30 23:01 AST). A layer with frame `*` is on every frame.

| Frame | Layer key | Zone key | Material | Box (mm) | Driven by (the row's text) | Zone known from |
|---|---|---|---|---|---|---|
| creature | `move` | `move` | type | 5.6, 46.6, 51.8 x 8.6 | feed price + ExplorePriceRail.phrase | the zone's row in `card_frame_zones` |
| creature | `move_rule` | - | ink | 6.4, 55.6, 50.2 x 0.2 | fixed | assigned here: the row has no zone key |
| creature | `move2` | `move2` | type | 5.6, 56, 51.8 x 7.6 | the feed clock; else the venue and location | the zone's row in `card_frame_zones` |
| battle | `skill_panel` | `move` | plate | 4, 64.6, 55 x 17.6 | feed price, clock; ExplorePriceRail.phrase | the zone's row in `card_frame_zones` |
| stages | `ladder` | `move` | plate | 48.6, 11, 10.6 x 47 | ExplorePriceRail.high/low + feed price; else the first four specs | the zone's row in `card_frame_zones` |
| stages | `price` | - | type | 6, 60.7, 51.4 x 6.2 | feed price + clock | assigned here: the row has no zone key |
| arcane | `rules_box` | `move` | plate | 5.4, 56.2, 52.2 x 23.4 | feed price, clock; ExplorePriceRail.phrase | the zone's row in `card_frame_zones` |
| house | `price` | - | type | 3.6, 59, 40 x 9.4 | feed price + ExplorePriceRail.phrase | assigned here: the row has no zone key |
| house | `clock` | `move2` | type | 40, 59, 19.4 x 9.4 | the feed clock | the zone's row in `card_frame_zones` |

</details>

<details>
<summary>The zone rows: 5 of 43 rows of <code>card_frame_zones</code></summary>

Each row of `card_frame_zones` (live, read 2026-12-30 23:01 AST) names, in `school_element`, the reference-card element its zone stands for. These are the rows whose element is this zone. Frame `*` is the rule for every frame; a named frame overrides it.

| Frame | Zone key | `school_element` | `conversion` (what our card prints there) | `reader` |
|---|---|---|---|---|
| * | `move` | Attack: energy cost, name, damage | The market move: the price against the median of similar sales, as a multiple ("1.2× the $130,000 median of 11 sold"), cost circles are the evidence it rests on (C cohort, B bid, S sold). No range: the price and its label only. | classified_ask_board ask position (ratio, p50, sales); live_finish_estimates |
| * | `move2` | Second attack | The clock on a live lot; otherwise what the listing says. The bid count joins when anon has a reader for it. | the feed clock |
| battle | `move` | Skill panel | Market move and the clock in the skill panel. | * |
| creature | `move` | Attack row with energy circles and damage | Market move; circles are evidence letters; damage is the multiple. | * |
| stages | `move` | Power-stage ladder down the right edge | The range's real rungs (high, the price, low), else the specs. | * |

</details>

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Amount (bid) | slot 4 of the board | SQL functions: `market_pulse_live_build` with the native overlay in `market_pulse_live` (BaT); `market_pulse_live_houses` (other houses) | BaT 15 min, overlay admits readings up to 30 min old; other houses on each call, over their own sync |
| Amount withheld (house lot) | the lot's read is older than the house's `bid_max_age`; the card then prints "No price listed" | SQL function `market_pulse_live_houses` with rule row `live_board_houses` | on each call |
| Amount (ask) | `classified_asks_live.current_price` | SQL function | 15 min |
| Label "Current bid", "Opens at", "Asking" | kind; "Opens at" when there are no bids and an opening price; every other live lot reads "Current bid", with or without a bid | Swift | on render |
| Label "Bid on record · age" | the board did not say "no bids", and either the status is unknown, or under 1 h is left and the record's time is known | Swift (`priceLabel`) | each tick |
| "No bids yet", "Amount unavailable", "No price listed" | "No bids yet": the board says no bids and there is no opening price. "No price listed": the row has no amount (a withheld or missing bid, an ask of zero or less). "Amount unavailable": a live lot's amount of zero or less that the board did not call "no bids" | Swift | on render |
| Clock words (m:ss, Nh Nm, Nd Nh, "Closing", "Status unknown", and "Status unavailable" when the status is unknown) | time left; status unknown | Swift (`ExploreClock.text`, `CardClockText`) | each tick |
| Clock hidden | end passed, or status unknown, or no end time | Swift (`clockRuns`, and the same test on tech and the small body). House at full size and the slab's full label hide the clock only when there is no end time: past the end they print "Closing" beside "Ended" for 15 minutes, then "Status unknown"; with the status unknown they print "Status unavailable" | each tick |

**When the data is missing.** Words in place of the number, in a smaller size: "No bids yet", or "No price listed" when the bid is missing or withheld ([zone states 6.2](../ours/zone-states.md), [price 2.3](../backend/price.md)).

## Gaps

- The brief's rule is a small price next to its label. Every frame that prints a label prints the amount larger than it; stages, tech and house print the label over it; the slab's small label prints the amount with no label ([disagreements 10.6](../ours/face-disagreements.md)).
- A lot with no bids and a known opening price prints "Opens at" twice where a frame shows label and amount ([disagreements 10.7](../ours/face-disagreements.md)): 990 of 1,265 eBay lots at 05:42 AST on 2026-12-31 ([price 2.3](../backend/price.md)). Read in the code, not seen on a phone.
