# Reference: the Mega Evolution series, 2025 to 2026

The 2023 frame kept unchanged from 2025. What is new sits beside the name and in the rarity list.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 6. Mega Evolution series, 2025 to 2026

Sets (API row, /v2/sets, read 2026-12-31): `me1` Mega Evolution 2025-09-26 (code MEG, 132 printed, 188 total), `me2` Phantasmal Flames 2025-11-14 (PFL), `me2pt5` Ascended Heroes 2026-01-30 (ASC, 217 printed, 295 total), `me3` Perfect Order 2026-03-27 (POR), `me4` Chaos Rising 2026-05-22 (CRI), `me5` Pitch Black 2026-07-17 (PBL), `me55` 30th Celebration 2026-09-16 (30C; see [../anniversary-set.md](../anniversary-set.md)), `me55c` 30th Celebration Classic Collection, `me6` Delta Reign 2026-11-06 (DLR, 103 printed, 141 total).

The frame is the 2023 one: the stat labels, illustrator line and copyright line of me1-1, me1-3 and me1-187 sit within 0.1 mm of sv1-15 (correlation, section 12). What the series adds is on the Mega Evolution Pokemon ex and in the rarity list:

- **API rows, me1 (188 rows).** `MEGA` and `ex` occur together on 28 rows: 10 Double Rare, 10 Ultra Rare, 6 Special Illustration Rare and 2 of a new rarity, `Mega Hyper Rare`. Items, a Tool and a Stadium appear as Ultra Rare (full art). There is no ACE SPEC and no Hyper Rare.
- **Regulation mark.** I on 186 of 188 me1 rows and 128 of 130 me2 rows. J first appears in me2pt5 (62 of the first 250 rows, beside 146 I and 42 H: a special set that mixes reprints) and is the mark of 118 of 124 me3 rows, 116 of 122 me4 rows and 117 of 120 me5 rows.

### ME-01  Regular Pokemon, Mega Evolution series (2025)

[Labelled drawing: every measured box of this card, numbered](plates/ME-01.svg)

- Specimen: scan `me1-1_hires.png` (733 x 1024 px), looked at and measured. API row `me1-1` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Common; regulationMark I.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on the flat type plate.
- Changed from SV-01: Nothing structural: SV-01 frame with regulation mark I and set code MEG.

Difference sheet against SV-01 (`sv1-15`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | HP label (`hp_label`) | text | 47.4 | 5.9 | 2.2 | 1.3 | labels the number that follows | tiny bold caps | ink |
| 2 | row | Attack 1 cost (`atk1_cost`) | icon | 5.0 | 54.9 | 2.4 | 2.7 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 3 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 54.9 | 13.8 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 4 | row | Attack 1 damage (`atk1_damage`) | text | 55.1 | 54.9 | 2.9 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 5 | row | Attack effect text (`atk1_text`) | text | 5.1 | 58.6 | 52.8 | 4.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 6 | row | Pokedex entry (`flavor_text`) | text | 24.5 | 80.7 | 34.5 | 3.4 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |

- Same place as on SV-01 (within 0.5 mm, same meaning), 24 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `hp_value`, `type_icon`, `name`, `art_frame`, `art`, `dex_strip`, `dex_text`, `stat_rules`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-01 but not on this card: `evo_inset`, `evolves_from`, `atk2_cost`, `atk2_name`, `atk2_damage`.

### ME-02  Mega Evolution Pokemon ex, double rare (2025)

[Labelled drawing: every measured box of this card, numbered](plates/ME-02.svg)

- Specimen: scan `me1-3_hires.png` (733 x 1024 px), looked at and measured. API row `me1-3` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/MEGA/ex; rarity Double Rare; regulationMark I.
- Art and frame: Bleed behind the frame inside the silver ring.
- Legibility: Black text on a translucent tint; the name is yellow display lettering with a black outline.
- Changed from SV-02: Name in display lettering; a ribbon under the HP names the base Pokemon; yellow rule box (three Prize cards).

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | silver-grey from 2023, about 2.4 mm; the yellow ring is gone | - | typed |
| 3 | Type tint under the text (`frame_plate`) | frame plate | 2.4 | 2.3 | 58.0 | 83.2 | what is left of the type plate: name bar in the type colour and a translucent tint behind the text | - | typed |
| 4 | Illustration behind the frame (`art`) | full-bleed art | 2.4 | 2.3 | 58.0 | 73.0 | 3D-rendered Mega Pokemon with graphic colour slashes, over the whole upper card | - | typed |
| 5 | Type-coloured name bar with silver swoosh (`name_bar`) | frame plate | 4.5 | 2.6 | 41.5 | 7.4 | the name sits on a type-colour bar that ends in a silver swoosh before the HP | - | typed |
| 6 | Stage label tab (`stage_badge`) | text | 1.3 | 2.8 | 9.0 | 2.6 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | typed |
| 7 | ex logo (`name_suffix`) | icon | 32.8 | 3.2 | 6.7 | 4.2 | mechanic mark: Pokemon ex (part of the card name) | lower-case italic letters, yellow with a heavy black outline, matching the name lettering | typed |
| 8 | Card name (`name`) | text | 11.9 | 3.3 | 20.8 | 3.7 | the Pokemon's name, beginning with the word Mega | heavy rounded display lettering, yellow with a black outline: the first modern family whose name is not set in the black text face | typed |
| 9 | Type symbol (`type_icon`) | icon | 55.1 | 3.7 | 4.9 | 4.9 | the Pokemon's energy type | - | typed |
| 10 | HP value (`hp_value`) | text | 47.1 | 3.9 | 7.6 | 3.9 | hit points | bold condensed numerals, right-aligned against the type symbol | typed |
| 11 | HP label (`hp_label`) | text | 44.6 | 5.9 | 2.4 | 1.5 | labels the number that follows | tiny bold caps | typed |
| 12 | Previous-stage portrait (`evo_inset`) | art window | 2.0 | 6.2 | 8.5 | 8.5 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | typed |
| 13 | Mega-Evolved-form ribbon (`mega_form_ribbon`) | frame plate | 35.1 | 8.2 | 27.9 | 3.7 | pearl rainbow ribbon under the HP that runs off the right edge; says which Pokemon this is the Mega-Evolved form of | - | typed |
| 14 | Mega Evolution symbol (`mega_form_icon`) | icon | 36.0 | 8.6 | 2.6 | 3.0 | mechanic mark: Mega Evolution | the DNA-helix Mega symbol, white | typed |
| 15 | Evolves-from line (`evolves_from`) | text | 12.1 | 8.9 | 13.7 | 1.3 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | typed |
| 16 | Mega-Evolved-form text (`mega_form_text`) | text | 39.5 | 8.9 | 19.0 | 2.6 | names the base Pokemon | small bold italic sans, white with a pink-to-blue keyline, two lines | typed |
| 17 | Ability label plate (`ability_label`) | icon | 5.2 | 47.7 | 13.9 | 2.3 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 18 | Ability name (`ability_name`) | text | 20.5 | 47.8 | 17.8 | 2.4 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 19 | Ability effect text (`ability_text`) | text | 5.1 | 51.7 | 52.8 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 20 | Attack 1 name (`atk1_name`) | text | 20.3 | 63.6 | 16.8 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 21 | Attack 1 damage (`atk1_damage`) | text | 52.8 | 63.6 | 5.2 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 22 | Attack 1 cost (`atk1_cost`) | icon | 5.0 | 63.7 | 2.4 | 2.7 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 23 | Attack effect text (`atk1_text`) | text | 5.2 | 67.4 | 33.3 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 24 | Pair of silver rules around the stat row (`stat_rules`) | frame plate | 3.3 | 75.2 | 57.0 | 3.4 | two thin silver rules above and below weakness, resistance and retreat, with a slanted step between resistance and retreat; replaces the chrome pills of 2020-2022 | - | typed |
| 25 | Weakness value (`weakness_value`) | icon | 10.6 | 75.8 | 5.2 | 2.4 | type symbol and multiplier | type disc plus bold numerals | ink |
| 26 | Resistance value (`resistance_value`) | icon | 27.2 | 76.0 | 7.6 | 2.2 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 27 | Retreat cost (`retreat_value`) | icon | 45.0 | 76.0 | 13.5 | 2.3 | retreat cost as Colorless symbols | row of type discs | ink |
| 28 | Weakness label (`weakness_label`) | text | 3.5 | 76.5 | 7.0 | 1.2 | labels the weakness | small bold lowercase sans | matched |
| 29 | Resistance label (`resistance_label`) | text | 19.6 | 76.5 | 6.2 | 1.0 | labels the resistance | small bold lowercase sans | matched |
| 30 | Retreat label (`retreat_label`) | text | 39.1 | 76.7 | 4.4 | 0.9 | labels the retreat cost | small bold lowercase sans | matched |
| 31 | Rule box (yellow capsule) (`rule_box`) | frame plate | 21.4 | 78.7 | 39.4 | 6.4 | holds the prize rule; replaces the Pokedex entry; capsule (silver on Pokemon ex, yellow on Mega Evolution ex) that hangs over the right border | - | typed |
| 32 | Rule box title (`rule_box_title`) | text | 25.0 | 79.3 | 14.0 | 1.8 | names the rule (Mega Evolution ex rule) | small bold italic sans, yellow on a black tab | typed |
| 33 | Rule box text (`rule_box_text`) | text | 24.0 | 80.2 | 34.4 | 3.7 | the rule: the opponent takes 3 Prize cards | tiny bold sans, black on a yellow capsule, two lines wrapped around the title tab | typed |
| 34 | Illustrator credit (`illustrator`) | text | 3.4 | 80.4 | 17.6 | 2.0 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | typed |
| 35 | Regulation mark (`regulation_mark`) | icon | 3.8 | 82.8 | 1.5 | 2.2 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (G 2023, H 2024, I 2025) in a white rounded box; now the first item of the line | bold sans capital, black in a white box with a black keyline | typed |
| 36 | Set code and language box (`set_code`) | text | 5.8 | 82.8 | 3.8 | 2.2 | three-letter expansion code (SVI, TEF, MEG ...) followed by a two-letter language code (EN) in smaller letters; replaces the pictogram expansion symbol | condensed bold caps, white reversed out of a black rounded box | typed |
| 37 | Rarity mark (`rarity_mark`) | icon | 17.4 | 82.9 | 3.2 | 2.2 | rarity: two black stars double rare; two silver stars ultra rare; one gold star illustration rare; two gold stars special illustration rare; three gold stars hyper rare | small glyphs after the number | typed |
| 38 | Collector number (`collector_no`) | text | 10.3 | 83.0 | 6.6 | 1.8 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | typed |
| 39 | Copyright line (`copyright`) | text | 18.6 | 86.0 | 25.4 | 1.0 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | typed |

### ME-03  Mega Hyper Rare, gold (2025)

[Labelled drawing: every measured box of this card, numbered](plates/ME-03.svg)

- Specimen: scan `me1-187_hires.png` (733 x 1024 px), looked at and measured. API row `me1-187` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/MEGA/ex; rarity Mega Hyper Rare; regulationMark I.
- Art and frame: Full field, no illustration: a flat gold field with a large tone-on-tone emblem.
- Legibility: Black text straight on gold.
- Changed from SV-06: The gold card drops the drawing altogether; new rarity mark.

Difference sheet against ME-02 (`me1-3`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Gold border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Mega Hyper Rare treatment: ring, frame, rule box and field are all gold | - | typed |
| 2 | moved | Gold field with an embossed emblem (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | no illustration: a flat gold field carrying a large tone-on-tone emblem of the Pokemon; the gold of earlier eras kept a drawing, this one removes it | - | typed |
| 3 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 49.6 | 25.7 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 4 | row | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 49.9 | 2.7 | 2.0 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 5 | row | Attack effect text (`atk1_text`) | text | 5.1 | 53.5 | 52.9 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 6 | new | Attack 2 name (`atk2_name`) | text | 20.5 | 62.7 | 21.9 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | new | Attack 2 damage (`atk2_damage`) | text | 54.7 | 62.7 | 4.9 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | new | Attack 2 cost (`atk2_cost`) | icon | 4.8 | 63.2 | 2.7 | 1.9 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | new | Attack effect text (`atk2_text`) | text | 5.1 | 66.5 | 52.8 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 10 | restyled | Rarity mark (`rarity_mark`) | icon | 17.6 | 82.9 | 1.9 | 2.0 | rarity: the Mega Hyper Rare mark, a gold four-point star in a diamond outline (new in 2025) | small glyphs after the number | typed |

- Same place as on ME-02 (within 0.5 mm, same meaning), 29 elements: `stock`, `frame_plate`, `name_bar`, `stage_badge`, `name_suffix`, `name`, `type_icon`, `hp_value`, `hp_label`, `evo_inset`, `mega_form_ribbon`, `mega_form_icon`, `evolves_from`, `mega_form_text`, `stat_rules`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `collector_no`, `copyright`.
- On ME-02 but not on this card: `ability_label`, `ability_name`, `ability_text`, `atk1_damage`.

### ME-04  Trainer: Supporter (2025)

[Labelled drawing: every measured box of this card, numbered](plates/ME-04.svg)

- Specimen: scan `me1-113_hires.png` (733 x 1024 px), looked at and measured. API row `me1-113` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Uncommon; regulationMark I.
- Art and frame: Window, as SV-13.
- Legibility: As SV-12.
- Changed from SV-13: Nothing structural.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 6.0 | 54.1 | 51.0 | 17.1 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SV-12 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `foot_band`, `class_rule_text`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-12 but not on this card: none.

### ME-05  Ultra rare Item, full art (2025)

[Labelled drawing: every measured box of this card, numbered](plates/ME-05.svg)

- Specimen: scan `me1-167_hires.png` (733 x 1024 px), looked at and measured. API row `me1-167` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Ultra Rare; regulationMark H.
- Art and frame: Full bleed under the name band: the item is drawn large and the text floats on it.
- Legibility: Black text with a white keyline.
- Changed from SV-12: An Item printed as a full-art ultra rare; regulation mark H on this reprint.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed illustration under the name band (`art`) | full-bleed art | 2.4 | 11.5 | 58.0 | 74.0 | the item drawn large on a patterned field from the name band to the foot; rules text and rule pill float on it | - | typed |
| 2 | row | Rules text (`rules_text`) | text | 6.0 | 57.6 | 52.0 | 4.9 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 3 | restyled | Rarity mark (`rarity_mark`) | icon | 17.4 | 82.9 | 3.2 | 2.2 | rarity: two silver stars (ultra rare) | small glyphs after the number | typed |
| 4 | moved | Collector number (`collector_no`) | text | 10.3 | 83.0 | 6.6 | 1.8 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | typed |

- Same place as on SV-12 (within 0.5 mm, same meaning), 13 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `class_rule_strip`, `class_rule_text`, `illustrator`, `regulation_mark`, `set_code`, `copyright`.
- On SV-12 but not on this card: `art_frame`, `text_panel`, `foot_band`.

**Mega Evolution series, seen but not tabulated**: ultra rare Mega ex me1-155 and special illustration rare me1-177 (zones of ME-02 on full-bleed art; the special illustration rare has a wider dark ring); illustration rare me1-133 (as SV-07). Downloaded but not looked at: me1-86, me1-184, me1-117, me1-115, me2-124, me2-130.

**What 2026 added.**
- Seen on `serebii-perfectorder-1.jpg` (me3, code POR), `serebii-pitchblack-1.jpg` (me5, PBL) and `serebii-deltareign-1.jpg` (me6, DLR): the regular frame is the ME-01 frame; the regulation letter is J, the copyright year 2026, the set code new. Nothing else differs at the size of those images (733 x 1024 or 744 x 1040 px JPEG).
- Seen on `serebii-perfectorder-124.jpg` (330 x 460 px; API row me3-124: Basic/MEGA/ex, Mega Hyper Rare, number 124 against a printed total of 88): a gold card of the ME-03 kind with a geometric emblem pattern in place of an illustration.
- API rows: me3, me4 and me5 have the same subtype and rarity names as me1 and me2 (each has one Mega Hyper Rare). me2pt5 brings `Tera` back beside `MEGA` (6 and 13 of its first 250 rows). me55 (30th Celebration, [../anniversary-set.md](../anniversary-set.md)) has two rarity names not seen before: `Pikachu Rare` (30 rows) and `Futuristic Rare` (2 rows). me6 and the last 45 rows of me2pt5 were not cached (the API answered 5xx), so their rarity names are unknown.
- No 2026 card was measured: the high-resolution source has no scans after me2.
