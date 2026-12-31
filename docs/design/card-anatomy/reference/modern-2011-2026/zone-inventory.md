# Reference, 2011 to 2026: the zone inventory, what moved and what never moved

Every zone of 2011 to 2026 once, computed from the 82 sheets: where it sits, on which sheets, what moved between eras and what never did.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 7. Zone inventory, 2011 to 2026

Computed from the element boxes of the sheets above. One row per zone, with the sheets that carry at least one of its elements. The ranges are minimum to maximum of x, y, w and h over the zone's main element (the first key, or the alternative carriers where a zone has several), split by skeleton, on every upright sheet that carries it; tool-measured boxes only where there are at least three, otherwise typed ones too. The sideways BREAK card is left out of the ranges. A range covers all six eras: section 8 splits the anchors by era. A wide range in y on a row such as attack name is content, not design: those rows move with the text.

| zone | element keys | sheets that carry it | n | range on Pokemon cards (x; y; w; h) | range on Trainer cards | range on Energy cards |
|---|---|---|---|---|---|---|
| card stock | `stock` | every sheet | 82 | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (43, typed included) | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (29, typed included) | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (9, typed included) |
| border ring | `border` | every sheet | 82 | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (43, typed included) | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (29, typed included) | 0.0-0.0; 0.0-0.0; 63.0-63.0; 88.0-88.0 (9, typed included) |
| frame plate / type field | `frame_plate` | BW 01,03,06,07,08,09,10; XY 01,02,04,05,06,08,09,10,11,13; SM all Pokemon; SWSH all Pokemon; SV all Pokemon; ME all Pokemon | 49 | 2.3-2.7; 2.3-2.8; 57.5-58.2; 82.4-83.2 (12 tool) | 2.5-2.7; 2.5-3.7; 57.5-57.9; 81.8-82.8 (8 tool) | - |
| stage badge | `stage_badge` | every Pokemon sheet | 44 | 1.0-2.9; 3.0-3.8; 11.2-12.5; 2.9-4.6 (18 tool) | - | - |
| previous-stage portrait | `evo_inset` | BW 01; XY 01,04,05,06,07; SM 01,02,03,04,08; SWSH 01,05,06; SV 01,02,03,04,05,07; ME 02,03 | 22 | 1.0-2.2; 7.4-7.4; 10.6-11.8; 9.6-9.6 (7 tool) | - | - |
| name carrier (bar, band or capsule) | `name_bar` | BW all Pokemon and Trainers; XY all Pokemon and Trainers; SM all Trainers + 16; SWSH all Trainers + 02,03,04,06; SV all Trainers and Energy + 02,03,04,08,11; ME all Trainers + 02,03 | 56 | 4.5-13.5; 2.6-3.3; 35.0-41.5; 5.5-7.4 (22, typed included) | 4.6-4.6; 8.9-8.9; 53.6-54.2; 4.9-5.3 (9 tool) | 2.4-2.4; 5.8-5.8; 58.4-58.4; 5.7-5.7 (4, typed included) |
| name | `name` | BW all Pokemon and Trainers + 13; XY all Pokemon and Trainers + 15; SM all Pokemon and Trainers + 16; SWSH all Pokemon and Trainers; SV all Pokemon and Trainers and Energy; ME all Pokemon and Trainers | 79 | 9.0-15.4; 3.2-4.0; 11.1-30.0; 2.8-5.0 (30 tool) | 4.0-7.0; 6.6-10.0; 9.0-48.7; 2.5-4.6 (25 tool) | 4.3-5.2; 7.0-57.3; 21.0-39.1; 2.5-4.1 (5 tool) |
| mechanic mark beside the name | `name_suffix`, `name_prefix` | BW 03,04; XY 02,03,04,05,07; SM 02,03,04,05,08; SWSH 02,03,04,05,06; SV 02,03,04,05,06,08,11; ME 02,03 | 26 | 23.4-36.0; 3.2-4.0; 5.7-8.6; 3.9-4.8 (25, typed included) | - | - |
| HP value | `hp_value`, `hp_label` | every Pokemon sheet | 44 | 43.0-51.1; 3.2-4.6; 3.5-11.3; 2.9-5.0 (18 tool) | - | - |
| type symbol, top right | `type_icon`, `provides_icons` | BW all Pokemon and Energy; XY all Pokemon and Energy; SM all Pokemon and Energy; SWSH all Pokemon; SV all Pokemon and Energy; ME all Pokemon | 53 | 54.7-55.7; 3.2-3.8; 3.9-5.4; 4.0-5.4 (43, typed included) | - | 51.4-56.5; 2.2-6.8; 3.2-8.8; 3.3-4.7 (6, typed included) |
| evolves-from line | `evolves_from` | BW 01; XY 01,04,05,06,07; SM 01,02,03,04,08; SWSH 01,05,06; SV 01,02,03,04,05,07; ME 02,03 | 22 | 12.2-12.3; 8.4-8.7; 8.2-19.5; 0.9-1.9 (6 tool) | - | - |
| mechanic tag under the name row or over the top-right corner of the art | `tag_label`, `form_tag`, `style_tag`, `tera_label`, `era_tag`, `mega_form_ribbon`, `mega_form_icon`, `mega_form_text`, `form_ribbon` | XY 05; SM 05; SWSH 04,05; SV 03,08,09,10,11; ME 02,03 | 11 | 2.0-44.0; 8.2-13.6; 6.8-27.9; 1.4-4.2 (11, typed included) | - | - |
| art bevel | `art_frame` | BW 01,06,07,08,09,10; XY 01,08,09,10,11,13; SM 01,01b,06,07,09,10,11,12; SWSH 01,07,08,11,12,13; SV all Trainers + 01,09,10; ME 01,04 | 36 | 4.4-5.0; 7.4-8.6; 53.5-54.0; 33.0-35.4 (12 tool) | 6.0-6.1; 13.8-14.3; 50.7-50.9; 31.0-32.3 (9 tool) | - |
| art (window or bleed) | `art`, `art_spill`, `art_lettering` | every sheet | 82 | 4.4-5.4; 8.6-10.5; 52.0-53.8; 31.2-34.1 (12 tool) | 4.6-6.4; 12.4-14.3; 49.9-53.6; 30.7-33.7 (21 tool) | 2.5-2.7; 5.8-8.3; 57.5-58.0; 47.2-75.9 (4 tool) |
| species line under the art | `dex_text`, `dex_strip` | BW 01; XY 01; SM 01,01b,07; SWSH 01,07,08; SV 01,09,10; ME 01 | 12 | 8.2-17.7; 42.5-44.3; 27.3-45.8; 0.9-2.1 (10 tool) | - | - |
| rule strip across the top of the art | `trait_band`, `trait_label`, `trait_text`, `tera_rule_strip`, `tera_rule_text` | XY 05,06; SV 03,08 | 4 | 9.0-11.0; 9.9-10.3; 47.0-51.7; 3.9-4.8 (4, typed included) | - | - |
| Ability block | `ability_label`, `ability_name`, `ability_text` | BW 01; XY 01; SM 01,02,08; SWSH 01,08; SV 02,04,05,07,09; ME 02 | 13 | 4.1-7.6; 47.1-56.5; 1.6-14.4; 1.7-3.1 (11 tool) | - | - |
| attack row: cost | `atk1_cost`, `atk2_cost` | BW all Pokemon; XY all Pokemon; SM 01,01b,02,03,04,05,07; SWSH 01,02,04,05,06,07,08,09; SV 01,02,03,04,05,07,08,09,11; ME all Pokemon | 39 | 4.1-5.5; 47.6-66.4; 1.2-13.4; 1.5-4.0 (26 tool) | - | - |
| attack row: name | `atk1_name`, `atk2_name` | BW all Pokemon; XY all Pokemon; SM 01,01b,02,03,04,05,07; SWSH 01,02,04,05,06,07,08,09; SV 01,02,03,04,05,07,08,09,11; ME all Pokemon | 39 | 20.1-20.7; 47.8-66.0; 8.0-25.7; 2.4-3.4 (28 tool) | - | - |
| attack row: damage | `atk1_damage`, `atk2_damage` | BW all Pokemon; XY all Pokemon; SM 01,01b,02,03,04,05,07; SWSH 01,02,04,05,06,07,08,09; SV 01,02,03,04,05,07,08,09,11; ME all Pokemon | 39 | 52.8-55.1; 47.9-66.1; 2.8-6.2; 2.4-3.2 (23 tool) | - | - |
| attack text | `atk1_text`, `atk2_text`, `atk2_block`, `text1` | BW all Pokemon; XY all Pokemon; SM 01,03,04,05,06,07,08; SWSH 01,02,04,05,06,07,08,09; SV 01,02,03,04,05,07,08,09,10,11; ME all Pokemon | 40 | 4.7-5.6; 51.6-69.9; 33.3-53.1; 2.1-7.0 (22 tool) | - | - |
| once-per-game attack block | `gx_band`, `gx_cost`, `gx_name`, `gx_damage`, `gx_text`, `vstar_band`, `vstar_label`, `vstar_cost`, `vstar_name`, `vstar_damage`, `vstar_text` | SM 02,03,04,05,08; SWSH 06 | 6 | 2.5-2.5; 59.5-62.5; 58.0-58.0; 4.4-15.7 (6, typed included) | - | - |
| mid-card rule box | `mega_rule_box`, `mega_rule_icon`, `mega_rule_title`, `mega_rule_text`, `break_rule_title`, `break_rule_text` | XY 04,05,07 | 3 | 4.0-4.4; 52.7-54.6; 53.8-54.5; 6.6-6.9 (2, typed included) | - | - |
| stat row carrier | `wr_rule_top`, `wr_rule_mid`, `weakness_bar`, `retreat_bar`, `stat_rules` | BW all Pokemon; XY 01,02,03,04,05,06; SM all Pokemon; SWSH all Pokemon; SV all Pokemon; ME all Pokemon | 43 | 1.4-5.4; 74.4-75.6; 26.6-57.0; 0.3-3.4 (43, typed included) | - | - |
| weakness | `weakness_label`, `weakness_value` | BW all Pokemon; XY 01,02,03,04,05,06; SM all Pokemon; SWSH all Pokemon; SV all Pokemon; ME all Pokemon | 43 | 3.4-5.6; 75.3-76.7; 5.0-7.0; 0.7-1.5 (31 tool) | - | - |
| resistance | `resistance_label`, `resistance_value` | BW all Pokemon; XY 01,02,03,04,05,06; SM all Pokemon; SWSH all Pokemon; SV all Pokemon; ME all Pokemon | 43 | 16.8-20.9; 75.3-76.5; 6.0-6.2; 0.9-1.0 (31 tool) | - | - |
| retreat cost | `retreat_label`, `retreat_value` | BW all Pokemon; XY 01,02,03,04,05,06; SM all Pokemon; SWSH all Pokemon; SV all Pokemon; ME all Pokemon | 43 | 5.6-41.5; 76.0-81.5; 4.3-5.2; 0.8-2.2 (31 tool) | - | - |
| Pokedex entry | `flavor_text`, `flavor_box` | BW 01,02,05; XY 01,06; SM 01,01b,06,07; SWSH 01,07,08,09; SV 01,07,09,10; ME 01 | 18 | 24.5-31.2; 75.3-80.7; 21.7-35.0; 3.4-6.2 (13 tool) | - | - |
| prize rule box, foot right | `rule_box`, `rule_box_title`, `rule_box_text`, `ex_rule_box`, `ex_rule_title`, `ex_rule_text`, `gx_rule_box`, `gx_rule_title`, `gx_rule_text` | BW 03,04; XY 02,03,04,05; SM 02,03,04,05,08; SWSH 02,03,04,05,06; SV 02,03,04,05,06,08,11; ME 02,03 | 25 | 21.0-28.6; 74.8-79.8; 30.6-39.8; 5.4-7.8 (25, typed included) | - | - |
| illustrator credit | `illustrator` | BW all Pokemon and Trainers + 13; XY all Pokemon and Trainers + 15; SM all Pokemon and Trainers; SWSH all Pokemon and Trainers; SV all Pokemon and Trainers; ME all Pokemon and Trainers | 75 | 3.7-35.7; 79.8-83.4; 7.9-13.9; 0.9-1.8 (16 tool) | 3.9-38.5; 80.0-83.9; 7.0-19.8; 0.9-1.5 (22 tool) | 35.7-35.7; 83.8-83.8; 10.5-10.5; 1.5-1.5 (2, typed included) |
| expansion symbol | `set_mark` | BW all Pokemon and Trainers and Energy; XY all Pokemon and Trainers and Energy; SM all Pokemon and Trainers + 16; SWSH all Pokemon and Trainers | 57 | 3.2-56.9; 81.8-83.4; 1.7-4.0; 1.2-2.8 (13 tool) | 4.1-56.6; 82.0-83.4; 1.7-3.2; 1.2-2.8 (16 tool) | 4.5-56.7; 82.1-82.6; 1.7-2.1; 1.8-2.0 (5, typed included) |
| set code and language box | `set_code` | SV all Pokemon and Trainers and Energy; ME all Pokemon and Trainers | 24 | 5.8-5.8; 82.5-82.6; 4.0-4.0; 2.2-2.3 (4 tool) | 5.8-5.8; 82.6-82.6; 4.0-4.0; 2.2-2.2 (5 tool) | 5.5-5.5; 82.4-82.4; 4.4-4.4; 2.7-2.7 (3, typed included) |
| regulation mark | `regulation_mark` | SWSH all Pokemon and Trainers; SV all Pokemon and Trainers + 17,19; ME all Pokemon and Trainers | 36 | 4.0-7.9; 82.6-82.8; 1.2-1.3; 2.0-2.1 (8 tool) | 4.0-7.2; 82.7-82.8; 1.3-2.5; 2.2-2.4 (8 tool) | 3.4-3.4; 82.5-82.5; 2.1-2.1; 2.7-2.7 (2, typed included) |
| collector number | `collector_no` | BW all Pokemon and Trainers and Energy; XY all Pokemon and Trainers and Energy; SM all Pokemon and Trainers + 16; SWSH all Pokemon and Trainers; SV all Pokemon and Trainers and Energy; ME all Pokemon and Trainers | 81 | 7.4-50.3; 82.5-83.8; 3.7-6.9; 1.0-1.7 (14 tool) | 7.4-50.2; 82.5-83.8; 3.8-6.2; 1.0-1.1 (21 tool) | 7.4-10.7; 82.5-83.7; 2.7-8.2; 1.1-1.4 (3 tool) |
| rarity mark | `rarity_mark` | BW all Trainers and Energy + 01,03,04,05; XY all Pokemon and Trainers and Energy; SM all Trainers + 01,01b,02,03,04,05,06,16; SWSH all Pokemon and Trainers; SV all Pokemon and Trainers + 17,19; ME all Pokemon and Trainers | 77 | 12.3-54.3; 82.4-83.8; 0.9-2.1; 0.9-1.9 (11 tool) | 13.6-54.3; 82.6-83.8; 1.0-1.4; 0.9-1.4 (19 tool) | 13.6-54.3; 82.6-83.8; 0.9-1.6; 1.0-1.6 (7, typed included) |
| copyright line | `copyright` | every sheet | 82 | 3.0-18.7; 84.2-86.2; 7.6-26.8; 0.7-1.9 (16 tool) | 3.5-18.7; 83.9-86.3; 7.6-25.4; 0.6-1.3 (21 tool) | 4.3-18.7; 84.5-86.2; 7.6-46.0; 0.7-1.5 (5 tool) |
| class band (Trainer, Energy) | `header_band` | BW all Trainers and Energy; XY all Trainers and Energy; SM all Trainers and Energy; SWSH all Trainers; SV all Trainers and Energy; ME all Trainers | 38 | - | 1.7-2.9; 1.8-2.4; 57.4-59.3; 4.0-5.8 (29, typed included) | 1.6-2.5; 1.9-2.8; 57.9-59.4; 4.0-5.5 (4 tool) |
| class wordmark | `class_banner` | BW all Trainers and Energy; XY all Trainers and Energy; SM all Trainers and Energy; SWSH all Trainers; SV all Trainers and Energy; ME all Trainers | 38 | - | 2.7-40.3; 2.9-3.7; 19.2-23.9; 1.9-4.6 (25 tool) | 2.9-40.9; 2.8-3.1; 18.9-19.6; 2.0-2.5 (5 tool) |
| subclass label | `subclass_label` | BW all Trainers + 13; XY all Trainers + 15; SM all Trainers + 16; SWSH all Trainers; SV all Trainers and Energy; ME all Trainers | 35 | - | 4.0-53.4; 2.4-3.8; 6.4-22.9; 1.4-5.3 (23 tool) | 3.0-44.0; 3.1-8.2; 15.0-24.0; 1.5-2.5 (4 tool) |
| text panel | `text_panel` | BW 06,07,08,09,10,13; XY 08,09,10,11,13,15; SM 09,10,11,12,16; SWSH 11,12,13; SV all Trainers + 17,19; ME 04 | 28 | - | 3.6-5.8; 45.8-50.3; 51.2-55.6; 24.8-33.2 (21 tool) | 2.5-2.7; 55.5-57.6; 57.5-58.0; 24.0-27.8 (5, typed included) |
| rules text | `rules_text` | BW all Trainers + 13; XY all Trainers + 15; SM all Trainers + 16; SWSH all Trainers; SV all Trainers + 17,19; ME all Trainers | 34 | - | 6.0-8.7; 54.1-60.8; 32.8-52.0; 2.0-18.0 (25 tool) | 5.0-7.6; 62.3-68.0; 42.4-53.2; 2.1-13.8 (3 tool) |
| subclass rule strip, tab or pill | `class_rule_strip`, `class_rule_text`, `class_ticks` | every Trainer sheet | 29 | - | 5.5-6.1; 75.8-76.1; 50.8-52.0; 5.7-6.3 (9 tool) | - |
| Pokemon Tool strip | `tool_strip`, `tool_label`, `tool_rule_text` | BW 09; XY 11; SM 12; SWSH 13 | 4 | - | 4.9-5.6; 44.6-45.6; 51.8-54.0; 5.0-5.4 (4, typed included) | - |
| ACE SPEC marks | `ace_wordmark_r`, `ace_wordmark_l`, `ace_rule_capsule`, `ace_rule_text` | BW 10; SV 16,17 | 3 | - | 54.5-56.8; 7.0-20.5; 5.4-7.0; 32.5-41.9 (2, typed included) | 56.8-56.8; 20.5-20.5; 5.4-5.4; 32.5-32.5 (1, typed included) |
| large energy symbol | `energy_symbol` | BW 12; XY 14; SM 15; SV 18 | 4 | - | - | 16.4-17.2; 29.2-39.6; 28.6-30.0; 29.6-30.1 (4, typed included) |
| foot band | `foot_band` | BW all Energy; XY all Energy; SM 09,10,11,12,15; SWSH 11,12,13; SV all Energy + 12,13,14,15; ME 04 | 20 | - | 2.4-2.5; 78.3-79.3; 58.0-58.2; 6.2-7.2 (12, typed included) | 2.6-2.7; 81.0-81.7; 57.5-57.9; 3.7-4.2 (4 tool) |
| corner type symbol | `corner_type_icon` | SV all Energy | 3 | - | - | 53.8-56.0; 82.0-82.2; 4.0-6.4; 3.4-4.0 (3, typed included) |
| name underline (Special Energy 2011-2016) | `name_rule` | BW 13; XY 15 | 2 | - | - | 5.2-5.2; 60.4-60.4; 52.6-52.6; 0.5-0.5 (2, typed included) |
| stamp | `promo_stamp` | BW 12 | 1 | - | - | 48.9-48.9; 68.1-68.1; 9.1-9.1; 14.9-14.9 (1, typed included) |

## 8. Which zones moved, and when

Median position of each anchor on the Pokemon sheets of each era (min to max and count in brackets). Every box of the sheets is counted, whatever its `how`: a typed box is good to about 1 mm, and an inherited box repeats the value of the sheet it came from (the XY columns are mostly inherited from BW, after the correlation of section 12 and an overlay showed the same places). Art-window rows use windowed cards only. The last column is the spread of the six era medians: a small number means the zone did not move across fifteen years.

| measure (mm) | BW | XY | SM | SWSH | SV | ME | spread of era medians |
|---|---|---|---|---|---|---|---|
| stage badge, left x | 2.9 (2.6-2.9, n=5) | 2.9 (2.6-2.9, n=6) | 1.0 (1.0-1.6, n=9) | 1.8 (1.7-2.2, n=9) | 1.3 (1.0-1.3, n=11) | 1.3 (1.0-1.3, n=3) | 1.9 |
| stage badge, top y | 3.6 (3.4-3.6, n=5) | 3.4 (3.0-3.6, n=6) | 3.0 (3.0-3.8, n=9) | 3.9 (3.6-4.2, n=9) | 2.8 (2.8-3.0, n=11) | 2.8 (2.8-3.0, n=3) | 1.1 |
| name, left x | 15.5 (15.4-15.5, n=5) | 15.4 (15.4-19.9, n=6) | 12.1 (9.0-12.9, n=9) | 11.8 (11.6-13.4, n=9) | 12.2 (12.0-12.9, n=11) | 11.9 (11.9-12.9, n=3) | 3.7 |
| name, top y | 4.0 (4.0-4.0, n=5) | 4.0 (3.9-4.3, n=6) | 3.8 (3.2-4.0, n=9) | 3.4 (3.4-3.8, n=9) | 3.7 (3.4-3.8, n=11) | 3.3 (3.3-3.8, n=3) | 0.7 |
| HP value, right edge x | 54.7 (54.7-54.7, n=5) | 54.7 (54.7-55.0, n=6) | 54.8 (54.6-55.1, n=9) | 54.7 (54.3-55.0, n=9) | 54.7 (54.4-55.0, n=11) | 54.7 (54.5-54.7, n=3) | 0.1 |
| HP value, top y | 4.4 (4.4-4.4, n=5) | 4.4 (3.9-4.4, n=6) | 3.9 (3.5-4.6, n=9) | 3.9 (3.8-4.6, n=9) | 3.9 (3.2-3.9, n=11) | 3.9 (3.6-3.9, n=3) | 0.5 |
| type symbol, centre x | 57.7 (57.7-57.7, n=5) | 57.7 (57.7-57.7, n=6) | 57.7 (57.5-57.7, n=9) | 57.3 (57.3-57.4, n=9) | 57.6 (57.4-57.6, n=11) | 57.6 (57.4-57.6, n=3) | 0.4 |
| type symbol, centre y | 5.7 (5.7-5.7, n=5) | 5.7 (5.7-5.7, n=6) | 5.9 (5.9-5.9, n=9) | 6.3 (5.8-6.3, n=9) | 6.2 (5.8-6.2, n=11) | 6.2 (5.8-6.2, n=3) | 0.6 |
| evolves-from line, top y | 8.7 (8.7-8.7, n=1) | 8.8 (8.7-8.9, n=4) | 8.6 (8.6-8.6, n=5) | 8.8 (8.7-8.9, n=3) | 8.6 (8.4-8.6, n=6) | 8.9 (8.9-8.9, n=2) | 0.3 |
| lowest edge of a tag or strip inserted at the top of the art | - | 15.7 (14.7-16.6, n=2) | 11.5 (11.5-11.5, n=1) | 12.8 (12.5-13.2, n=2) | 14.2 (13.6-16.2, n=5) | 11.9 (11.9-11.9, n=2) | 4.2 |
| art window, top y (windowed cards) | 9.8 (9.8-9.8, n=1) | 9.8 (9.8-9.8, n=1) | 9.8 (9.2-10.5, n=4) | 10.3 (9.6-10.4, n=3) | 8.6 (8.6-8.8, n=3) | 8.6 (8.6-8.6, n=1) | 1.7 |
| art window, bottom y (windowed cards) | 43.9 (43.9-43.9, n=1) | 43.9 (43.9-43.9, n=1) | 41.8 (41.5-42.0, n=4) | 41.6 (41.6-41.6, n=3) | 41.6 (41.6-41.6, n=3) | 41.6 (41.6-41.6, n=1) | 2.3 |
| species line, top y | 44.3 (44.3-44.3, n=1) | 44.3 (44.3-44.3, n=1) | 42.6 (42.6-42.6, n=3) | 42.5 (42.5-42.6, n=2) | 42.5 (42.5-42.5, n=3) | 42.5 (42.5-42.5, n=1) | 1.8 |
| first row of the text plate, top y | 49.3 (49.0-50.7, n=5) | 51.2 (49.0-54.6, n=6) | 47.6 (46.5-52.8, n=9) | 52.8 (47.4-64.7, n=8) | 47.8 (46.3-51.3, n=10) | 49.6 (47.7-54.9, n=3) | 5.2 |
| attack cost, left x | 5.4 (5.3-5.6, n=9) | 5.4 (5.4-5.5, n=9) | 5.0 (4.1-5.4, n=14) | 5.3 (5.0-5.5, n=11) | 4.9 (4.7-5.2, n=13) | 4.9 (4.8-5.0, n=4) | 0.5 |
| attack name, left x (the tab) | 17.4 (17.3-20.7, n=9) | 20.6 (17.5-20.7, n=9) | 20.3 (20.1-20.4, n=9) | 20.4 (20.3-20.5, n=10) | 20.5 (20.3-20.6, n=13) | 20.5 (20.3-20.5, n=4) | 3.2 |
| damage, right edge x | 57.3 (57.2-59.0, n=9) | 57.2 (57.2-59.0, n=9) | 57.9 (57.9-58.5, n=10) | 58.5 (57.9-59.6, n=10) | 58.0 (57.9-59.8, n=13) | 58.0 (58.0-59.6, n=3) | 1.4 |
| body text, left x | 5.5 (5.5-5.8, n=10) | 5.6 (5.0-5.8, n=10) | 4.8 (4.5-5.1, n=14) | 5.1 (4.8-5.1, n=12) | 5.1 (5.0-5.2, n=16) | 5.1 (5.1-5.2, n=5) | 0.8 |
| weakness label, left x | 5.6 (5.6-5.6, n=5) | 5.6 (5.6-5.6, n=6) | 4.0 (4.0-4.0, n=9) | 3.4 (3.3-3.4, n=9) | 3.5 (3.5-3.5, n=11) | 3.5 (3.4-3.5, n=3) | 2.2 |
| weakness label, top y | 75.3 (75.3-75.3, n=5) | 75.3 (75.3-75.3, n=6) | 76.3 (76.3-76.7, n=9) | 76.4 (76.0-76.4, n=9) | 76.5 (76.4-76.5, n=11) | 76.5 (76.5-76.5, n=3) | 1.2 |
| resistance label, left x | 16.8 (16.8-16.8, n=5) | 16.8 (16.8-16.8, n=6) | 20.9 (20.9-20.9, n=9) | 19.5 (19.0-19.6, n=9) | 19.6 (19.6-19.7, n=11) | 19.6 (19.6-19.7, n=3) | 4.1 |
| retreat label, left x | 5.6 (5.6-5.6, n=5) | 5.6 (5.6-5.6, n=6) | 41.5 (41.5-41.5, n=9) | 39.1 (38.5-39.1, n=9) | 39.1 (39.1-39.3, n=11) | 39.1 (39.1-39.3, n=3) | 35.9 |
| retreat label, top y | 81.5 (81.5-81.5, n=5) | 81.5 (81.5-81.5, n=6) | 76.5 (76.5-76.5, n=9) | 76.6 (76.0-76.6, n=9) | 76.7 (76.0-76.7, n=11) | 76.7 (76.7-76.7, n=3) | 5.0 |
| Pokedex entry, top y | 75.3 (75.3-75.3, n=3) | 75.2 (75.2-75.3, n=2) | 79.5 (79.2-79.5, n=4) | 79.4 (79.3-80.5, n=4) | 79.5 (79.3-80.6, n=4) | 80.7 (80.7-80.7, n=1) | 5.5 |
| illustrator, left x | 35.7 (35.5-38.7, n=5) | 36.0 (35.6-39.3, n=6) | 4.5 (4.5-4.5, n=8) | 3.6 (3.6-4.4, n=9) | 3.4 (3.4-3.9, n=11) | 3.4 (3.4-3.9, n=3) | 32.6 |
| illustrator, top y | 83.4 (83.3-83.5, n=5) | 83.5 (83.4-83.5, n=6) | 80.1 (79.8-80.1, n=8) | 80.3 (80.3-80.9, n=9) | 80.4 (80.4-80.9, n=11) | 80.4 (80.4-80.9, n=3) | 3.4 |
| collector number, left x | 49.9 (48.8-50.3, n=5) | 49.8 (48.8-50.4, n=6) | 8.1 (7.4-8.8, n=9) | 9.4 (9.4-10.0, n=9) | 10.3 (10.3-10.6, n=11) | 10.3 (10.3-10.6, n=3) | 41.8 |
| collector number, top y | 83.4 (83.3-83.4, n=5) | 83.4 (83.4-83.4, n=6) | 82.5 (82.0-82.5, n=9) | 82.6 (82.6-83.8, n=9) | 83.0 (83.0-83.7, n=11) | 83.0 (83.0-83.7, n=3) | 0.9 |
| copyright, left x | 3.6 (3.5-3.6, n=5) | 3.6 (3.5-3.6, n=6) | 4.2 (3.0-4.3, n=9) | 18.6 (17.3-18.7, n=9) | 18.6 (18.6-18.7, n=11) | 18.6 (18.6-18.7, n=3) | 15.0 |
| copyright, top y | 84.2 (84.0-84.2, n=5) | 84.2 (84.0-84.2, n=6) | 84.6 (84.4-84.6, n=9) | 85.9 (85.0-85.9, n=9) | 86.0 (86.0-86.2, n=11) | 86.0 (86.0-86.2, n=3) | 1.8 |

## 9. The foot line by era

Boxes on the regular Pokemon sheet of each era:

| element | BW-01 `bw1-6` | XY-01 `xy1-41` | SM-01 `sm1-20` | SWSH-01 `swsh1-58` | SV-01 `sv1-15` | ME-01 `me1-1` |
|---|---|---|---|---|---|---|
| illustrator credit (`illustrator`) | 35.7, 83.4, 10.4, 1.3 | 35.7, 83.4, 10.4, 1.3 | 4.5, 80.1, 11.5, 1.4 | 4.3, 80.9, 13.2, 1.3 | 3.9, 80.9, 13.0, 1.3 | 3.9, 80.9, 12.9, 1.0 |
| expansion symbol (`set_mark`) | 56.9, 82.5, 1.9, 1.8 | 56.8, 82.0, 2.1, 2.3 | 4.5, 82.2, 1.7, 1.7 | 4.1, 83.4, 2.1, 1.2 | none | none |
| regulation mark (`regulation_mark`) | none | none | none | 7.9, 82.8, 1.2, 2.0 | 4.0, 82.7, 1.2, 2.0 | 4.0, 82.7, 1.2, 2.0 |
| set code and language box (`set_code`) | none | none | none | none | 5.8, 82.6, 4.0, 2.2 | 5.8, 82.6, 4.0, 2.2 |
| collector number (`collector_no`) | 50.3, 83.4, 3.7, 1.0 | 49.4, 83.4, 4.6, 1.0 | 7.9, 82.5, 4.8, 1.0 | 9.9, 83.8, 6.0, 1.1 | 10.6, 83.7, 6.4, 1.1 | 10.6, 83.7, 6.3, 1.1 |
| rarity mark (`rarity_mark`) | 54.3, 83.5, 0.9, 0.9 | 54.3, 83.5, 0.9, 0.9 | 13.6, 82.6, 1.0, 0.9 | 16.4, 83.8, 1.2, 1.0 | 17.7, 83.5, 1.3, 1.3 | 17.6, 83.6, 1.2, 1.2 |
| copyright line (`copyright`) | 3.6, 84.2, 7.6, 0.8 | 3.6, 84.2, 7.6, 0.8 | 4.2, 84.6, 7.7, 0.7 | 18.7, 85.2, 25.4, 1.6 | 18.7, 86.2, 25.4, 0.8 | 18.7, 86.2, 25.4, 0.8 |

Reading (seen on the same scans):

- **2011 to 2016 (BW, XY).** One line along the bottom of the plate. Copyright at the far left. At the right, as a right-aligned group: the word Illus. and the artist, the collector number as number/total without leading zeros, the rarity mark, the expansion symbol. No regulation mark, no set code, no language code.
- **2017 to 2019 (SM).** Three short lines stacked in the bottom-left corner: illustrator; expansion symbol, number, rarity mark; copyright. The right half of the foot goes to the Pokedex entry or the rule box.
- **2020 to 2022 (SWSH).** The middle line gains the regulation mark between symbol and number; the number is zero-padded to three digits (058/202 on swsh1-58); the copyright line leaves the plate for the centre of the bottom border and names four rights holders.
- **2023 to 2026 (SV, ME).** The middle line reads: regulation mark, set-code box, number, rarity mark. The set-code box is black, with a three-letter code in white capitals and the language code in smaller capitals beside it (SVI EN on sv1-15, TEF EN on sv5-153, MEG EN on me1-1). The pictogram expansion symbol is gone. Language is printed nowhere else on the face, and before 2023 it is not printed at all on the English scans looked at. Non-English prints were not looked at.
- **Ink follows the ground.** Black on plates; black with a white keyline, or white with a dark outline, on art; white on the black ring of V cards (swsh1-1).
- **Numbering above the total.** bw11-114 (114/113), sm1-153 (153/149), sv1-245 (245/198), me1-187 (187/132). Subset prefixes: SV (sma-SV1, swsh45sv-SV001), TG (swsh9tg-TG05).
- **Basic Energy of 2023 (sve-10).** Set code and a bare number: no total, no rarity mark, no regulation mark (API row: rarity none, regulationMark none).

## 10. Trainer and Energy skeletons by era

| element | BW-06 `bw1-101` | XY-08 `xy1-122` | SM-09 `sm1-123` | SWSH-11 `swsh1-183` | SV-12 `sv1-181` | ME-04 `me1-113` |
|---|---|---|---|---|---|---|
| class band (`header_band`) | 2.9, 2.4, 57.4, 5.8 | 2.9, 2.4, 57.4, 5.8 | 1.7, 1.8, 59.3, 4.0 | 1.7, 1.8, 59.3, 4.0 | 1.7, 1.8, 59.3, 4.0 | 1.7, 1.8, 59.3, 4.0 |
| class wordmark (`class_banner`) | 4.5, 3.7, 19.2, 3.5 | 4.5, 3.7, 19.2, 3.5 | 2.7, 3.0, 20.1, 1.9 | 3.2, 3.0, 20.1, 2.0 | 40.3, 3.1, 20.3, 2.5 | 40.3, 3.1, 20.2, 2.5 |
| subclass label (`subclass_label`) | 41.2, 3.8, 19.5, 4.4 | 41.2, 3.8, 19.5, 4.4 | 53.4, 3.2, 6.4, 1.5 | 53.4, 3.2, 6.4, 1.5 | 4.0, 3.3, 6.4, 1.5 | 4.0, 3.3, 15.7, 1.9 |
| name carrier (`name_bar`) | 4.6, 8.9, 53.6, 4.9 | 4.6, 8.9, 53.6, 5.1 | 2.4, 5.8, 58.4, 5.7 | 2.4, 5.8, 58.4, 5.7 | 2.4, 5.8, 58.4, 5.7 | 2.4, 5.8, 58.4, 5.7 |
| name (`name`) | 7.0, 10.0, 24.8, 3.3 | 7.0, 10.0, 28.9, 3.2 | 4.5, 7.3, 15.8, 2.8 | 4.1, 7.0, 11.5, 2.9 | 4.2, 7.3, 15.9, 2.9 | 4.0, 7.3, 32.1, 2.9 |
| art window (`art`) | 6.4, 13.8, 50.0, 31.1 | 6.1, 14.0, 50.3, 30.9 | 4.7, 12.5, 53.1, 33.0 | 4.9, 12.5, 53.6, 33.5 | 5.0, 12.4, 53.3, 33.7 | 4.9, 12.4, 53.5, 33.7 |
| text panel (`text_panel`) | 5.4, 46.1, 52.0, 29.0 | 5.4, 46.1, 52.0, 29.0 | 5.1, 45.8, 52.5, 32.5 | 4.4, 46.3, 53.1, 33.0 | 3.6, 45.8, 55.6, 33.2 | 3.6, 45.8, 55.6, 33.2 |
| rules text (this specimen) (`rules_text`) | 8.7, 60.8, 32.8, 2.0 | 8.7, 60.2, 32.8, 2.0 | 7.4, 59.0, 48.3, 5.0 | 7.4, 57.7, 48.2, 4.5 | 6.0, 57.6, 51.0, 5.1 | 6.0, 54.1, 51.0, 17.1 |
| subclass rule strip, tab or pill (`class_rule_strip`) | 6.0, 76.1, 50.9, 5.8 | 6.0, 76.1, 50.9, 5.8 | 20.2, 75.9, 41.3, 9.0 | 22.5, 77.6, 38.8, 6.9 | 21.0, 78.3, 39.5, 6.7 | 21.0, 78.3, 39.5, 6.7 |
| subclass rule text (`class_rule_text`) | 8.0, 76.8, 43.9, 3.5 | 8.0, 76.8, 43.9, 3.5 | 21.0, 76.8, 36.8, 4.8 | 24.5, 79.3, 30.0, 3.8 | 23.5, 79.1, 35.1, 5.3 | 23.4, 79.1, 35.3, 5.3 |
| foot band (`foot_band`) | none | none | 2.5, 78.3, 58.0, 7.2 | 2.5, 79.3, 58.0, 6.2 | 2.4, 79.0, 58.2, 6.5 | 2.4, 79.0, 58.2, 6.5 |
| illustrator (`illustrator`) | 36.5, 83.9, 9.7, 1.3 | 35.2, 83.9, 11.0, 1.0 | 4.5, 80.1, 9.7, 1.3 | 4.3, 80.9, 11.5, 0.9 | 3.9, 80.9, 10.5, 1.3 | 3.9, 80.9, 10.1, 1.0 |
| collector number (`collector_no`) | 48.8, 83.8, 5.1, 1.0 | 48.7, 83.8, 5.3, 1.0 | 7.4, 82.5, 5.3, 1.1 | 10.1, 83.8, 5.7, 1.1 | 10.7, 83.7, 6.2, 1.1 | 10.7, 83.7, 6.1, 1.1 |
| copyright (`copyright`) | 3.5, 83.9, 7.6, 1.3 | 3.5, 83.9, 7.6, 1.3 | 4.3, 84.6, 7.6, 0.7 | 18.7, 86.3, 25.4, 0.6 | 18.7, 86.2, 25.4, 0.8 | 18.7, 86.2, 25.4, 0.8 |

- **Three Trainer skeletons in fifteen years.** 2011 (kept through 2016), 2017 (kept through 2022), 2023 (the 2017 one with the class band mirrored). me1-113 sits within 0.1 mm of sv1-181 on class wordmark, rule text, illustrator and copyright; so do the ACE SPEC sv5-153 and the full-art Item me1-167 (correlation, section 12).
- **The picture and text split** sits at y 45.8 to 46.3 on every Trainer sheet from 2011 to 2025.
- **Subclass colour** is the same in all three skeletons: Item blue, Supporter orange, Stadium green (seen on bw1-100, bw1-101, bw4-91; sm1-123, sm1-128, sm5-130; sv1-181, sv1-166, sv1-178). Pokemon Tool gets purple when it becomes a printed subclass in 2023 (sv1-169). Until then a Tool is printed as an Item with a strip between art and text (bw4-87, xy1-121, sm1-118, swsh1-156).
- **The subclass rule** moves from a strip across the foot (2011) to the bottom-right corner (2017): the slot that holds the Pokedex entry or the prize rule box on a Pokemon card.
- **Full-bleed Trainers** exist from 2012 (bw7-149): the panel is removed, the bands float, and the text takes a keyline.
- **ACE SPEC** is one device in 2012 and in 2024: a rotated wordmark on the upper right edge, the same wordmark on the lower left edge, a rotated rule capsule on the lower right edge. Chrome on dark grey in 2012 (bw7-137), cyan on magenta in 2024 (sv5-153, sv5-162).

| element | BW-12 `bw1-106` | SM-15 `sm1-165` | SV-18 `sve-10` | BW-13 `bw4-92` | SM-16 `sm1-136` | SV-19 `sv5-161` |
|---|---|---|---|---|---|---|
| class band (`header_band`) | 2.5, 2.8, 57.9, 5.4 | 1.6, 1.9, 59.4, 4.0 | 1.7, 1.8, 59.3, 4.0 | 2.5, 2.8, 57.9, 5.5 | 1.7, 1.8, 59.3, 4.0 | 1.7, 1.8, 59.3, 4.0 |
| class wordmark (`class_banner`) | 4.6, 3.8, 21.5, 3.4 | 2.9, 2.8, 19.4, 2.0 | 40.9, 3.1, 19.6, 2.5 | 4.6, 3.7, 21.9, 3.5 | 2.9, 2.8, 19.4, 2.0 | 40.9, 3.1, 19.0, 2.5 |
| subclass label (`subclass_label`) | none | none | 3.6, 3.1, 23.4, 2.5 | 4.2, 10.6, 22.5, 3.8 | 44.0, 8.2, 15.0, 1.5 | 3.7, 3.1, 23.3, 2.5 |
| name (`name`) | none | none | 4.3, 7.0, 27.5, 4.1 | 5.2, 57.3, 30.1, 2.5 | 4.5, 7.5, 39.1, 3.5 | 4.5, 7.5, 21.0, 3.7 |
| type symbol in the header (`type_icon`) | 55.4, 3.6, 4.3, 4.2 | 56.5, 2.2, 3.2, 3.3 | 55.6, 6.8, 4.7, 4.7 | none | none | 55.6, 6.8, 4.7, 4.7 |
| provided-energy symbols (`provides_icons`) | none | none | none | 50.4, 3.6, 8.2, 4.0 | 53.5, 2.7, 6.2, 2.8 | none |
| art or type field (`art`) | 2.7, 8.2, 57.5, 73.0 | 2.5, 5.8, 58.0, 75.9 | 2.5, 11.5, 58.0, 69.5 | 2.7, 8.3, 57.5, 47.2 | 2.5, 11.5, 58.0, 46.1 | 2.5, 11.5, 58.0, 45.5 |
| large symbol (`energy_symbol`) | 17.2, 39.6, 28.6, 29.8 | 16.8, 29.2, 29.3, 29.6 | 16.4, 31.2, 30.0, 30.1 | none | none | none |
| text panel (`text_panel`) | none | none | none | 2.7, 55.5, 57.5, 25.5 | 2.5, 57.6, 58.0, 27.8 | 2.5, 57.0, 58.0, 24.0 |
| rules text (`rules_text`) | none | none | none | 5.4, 62.1, 41.2, 2.1 | 5.7, 68.0, 42.4, 2.1 | 5.0, 62.3, 53.2, 13.8 |
| foot band (`foot_band`) | 2.7, 81.3, 57.5, 4.0 | 2.6, 81.7, 57.9, 3.7 | 2.5, 81.0, 58.0, 4.5 | 2.7, 81.0, 57.5, 4.2 | none | 2.5, 81.0, 58.0, 4.5 |
| corner type symbol (`corner_type_icon`) | none | none | 56.0, 82.0, 4.0, 4.0 | none | none | 56.0, 82.0, 4.0, 4.0 |
| collector number (`collector_no`) | 48.7, 83.8, 5.3, 1.0 | none | 10.5, 83.7, 2.7, 1.1 | 48.7, 83.8, 5.3, 1.0 | 7.4, 82.5, 5.3, 1.1 | 10.7, 83.4, 8.2, 1.4 |
| copyright (`copyright`) | 3.6, 84.2, 7.6, 0.9 | 4.3, 84.5, 7.7, 0.8 | 18.7, 86.2, 25.4, 0.8 | 3.6, 84.2, 7.6, 0.9 | 4.3, 84.6, 7.6, 0.7 | 18.7, 86.1, 25.4, 0.9 |

- **Basic Energy.** A type-colour field with one large symbol, a class band and a foot band. Through 2022 it has no printed name (bw1-106, sm1-165, swsh12pt5-153 seen); from 2023 it has a name with the type symbol set inside it, a subclass label, and the type symbol repeated in the bottom-right corner (sve-10).
- **Special Energy.** Picture above, text below, split at y 55.5 to 57.6. The name sits under the picture on an underline rule in 2011 to 2016 and moves to a name band above it in 2017.

## 11. Zones that never moved

From the anchor table (section 8) and from correlation of the same glyphs between scans (section 12).

1. **HP value.** Right edge at x 54.7 in every era (era medians 54.7 to 54.8; all 43 values between 54.3 and 55.1). The small HP label floats left of the number.
2. **Type symbol.** Top-right corner, centre x 57.3 to 57.7, y 5.7 to 6.3.
3. **Stage badge.** Top-left corner, on or over the border (x 1.0 to 2.9, y 2.8 to 3.9).
4. **Name.** First thing after the badge, top y 3.3 to 4.0. Its left edge moved once: 15.4 until 2016, 11.8 to 12.2 since.
5. **Evolves-from line.** y 8.6 to 8.9 in all six eras.
6. **The picture band.** On the 43 upright Pokemon sheets no text or icon box touches y 17.0 to 41.5 (computed from the tables; the drawn lettering that is part of the picture on the 2014 Mega cards is not counted). Tags and strips inserted at the top end by y 16.6; the text plate starts no higher than y 46.3; the window of a regular card ends at y 41.6 to 43.9.
7. **The text column.** Cost first at x 4.9 to 5.4, then the name on a tab, then damage right-aligned at x 57.2 to 58.5; body text from x 5.1 to 5.6.
8. **Weakness.** The first stat cell, at the left, top y 75.3 to 76.3 in every era.
9. **The identity line.** Number and rarity mark sit at y 82.5 to 83.4 in every era, although the line moved 42 mm sideways in 2017.
10. **The Trainer split** at y 46 (section 10).

Moved once, then held:

- **2017.** Retreat cost (from under weakness at x 5.6, y 81.5 to the right end of one stat row at y 76). Illustrator, number and rarity (bottom right to bottom left). Pokedex entry (y 75.3 to 79.5, and it loses its box). Name bar removed on regular cards. One name tab at x 20.4 instead of two (17.4 or 20.7).
- **2020.** Copyright to the border. Regulation mark added. Resistance and retreat labels 1.5 and 2.3 mm to the left (correlation sm1-20 to swsh1-58).
- **2023.** Set code replaces the expansion symbol. Border colour and stat carrier change. The three stat labels stay within 0.1 mm of their 2020 positions (correlation swsh1-58 to sv1-15).
- **2025.** Nothing moves (correlation sv1-15 to me1-1: 0.1 mm on every label).
