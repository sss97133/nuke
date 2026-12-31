# Reference: the Sun & Moon series, 2017 to 2019

The one large move of the period. Retreat cost, illustrator, number, rarity mark and Pokédex entry changed places in 2017, and the three stat cells became one row.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 3. Sun & Moon series, 2017 to 2019

Sets (API row): `sm1` Sun & Moon 2017-02-03 to `sm12` Cosmic Eclipse 2019-11-01; `sma` Hidden Fates Shiny Vault 2019-08-23. First full redesign of the period, measured on sm1-20:

- **Border.** Still yellow, 2.5 mm on all four sides.
- **Name row.** No name bar: name, HP and type symbol sit on the plate. Stage tab and previous-stage portrait are silver shapes that hang over the left border.
- **Text plate.** One name tab for every block: x 20.1 to 20.4 on all nine attack rows measured in this era, and the same tab holds through 2026 (x 20.3 to 20.6 on 25 more attack rows in the SWSH, SV and ME sheets). Text margin x 5.1, right margin about x 57.9.
- **Stat row.** Two silver bars at y 75.5 to 78.4: weakness and resistance on one (x 2.2 to 38.5), retreat on the other (x 40.2 to 61.2). The three cells are now side by side.
- **Foot.** Bottom-left block of three lines: illustrator (y 80.1), then expansion symbol, number, rarity (y 82.2), then copyright (y 84.6). Bottom-right the Pokedex entry without a box, or the rule box of the mechanic.
- **GX.** The once-per-game attack sits on a dark band at y 62.5 to 66.9 on four of five Pokemon-GX measured (sm1-12, sm1-141, sm1-153, sma-SV49) and at y 60.0 on the TAG TEAM card sm9-33. Inside the band the name is not on the tab: it is centred in the space to the right of the cost (starts at x 20.5 after one symbol on sm1-12 and at x 23.9 after three on sma-SV49; seen on a ruler strip of both).

### SM-01  Regular Pokemon, Sun & Moon frame (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-01.svg)

- Specimen: scan `sm1-20_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-20` (read 2026-12-31): supertype Pokémon; subtypes Stage 2; rarity Rare Holo; regulationMark none.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window. The evolves-from line sits on a silver strip along the top of the window.
- Legibility: Black text on the flat type plate.
- Changed from XY-01: The name bar is gone (name printed on the plate); HP numerals larger; stat row turned into two silver bars at y 75.5 to 78.4 that hang over the border; the foot is regrouped at the bottom left in three lines (illustrator; symbol, number, rarity; copyright) and the Pokedex entry moves to the bottom right without a box. Basic cards (scan sm1-9) drop the portrait and the evolves-from line and keep everything else.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | the international border, 2.5 mm on all four sides on this scan | - | typed |
| 3 | Type-coloured frame plate (`frame_plate`) | frame plate | 2.5 | 2.4 | 57.9 | 83.0 | the Pokemon's type by colour and texture; a flat field with no name bar, every other element sits on it | - | edge |
| 4 | Stage label tab (`stage_badge`) | text | 1.6 | 3.8 | 11.8 | 3.8 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver hexagonal tab that hangs over the left border | ink |
| 5 | Card name (`name`) | text | 12.9 | 3.8 | 15.2 | 2.9 | the Pokemon's name | bold humanist sans, black, set directly on the type plate (no name bar); the largest text on the card | ink |
| 6 | Type symbol (`type_icon`) | icon | 55.4 | 3.8 | 4.2 | 4.2 | the Pokemon's energy type | - | typed |
| 7 | HP value (`hp_value`) | text | 49.1 | 4.6 | 5.5 | 2.9 | hit points | bold condensed numerals, larger than in 2011-2016, right-aligned against the type symbol | ink |
| 8 | HP label (`hp_label`) | text | 46.9 | 6.3 | 1.7 | 1.1 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 9 | Previous-stage portrait in a silver octagon (`evo_inset`) | art window | 2.2 | 7.4 | 10.6 | 9.6 | the Pokemon this card evolves from (absent on Basic) | - | ink |
| 10 | Silver bevel around the art window (`art_frame`) | frame plate | 4.5 | 8.0 | 53.5 | 33.5 | frames the illustration; its top edge carries the evolves-from strip | - | edge |
| 11 | Evolves-from line (`evolves_from`) | text | 12.2 | 8.6 | 11.5 | 0.9 | the name of the previous stage | small bold italic sans on a silver strip that runs out of the portrait frame along the top of the art | ink |
| 12 | Art window (`art`) | art window | 4.5 | 10.0 | 53.5 | 31.5 | the illustration, landscape, clipped by the window | - | edge |
| 13 | Species strip (`dex_strip`) | frame plate | 4.7 | 42.0 | 53.4 | 2.3 | silver strip closing the art window | - | typed |
| 14 | Species line (`dex_text`) | text | 17.7 | 42.6 | 27.3 | 0.9 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 15 | Ability label plate (`ability_label`) | icon | 4.7 | 47.6 | 13.6 | 2.6 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 16 | Ability name (`ability_name`) | text | 20.4 | 47.6 | 21.3 | 3.2 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 17 | Ability effect text (`ability_text`) | text | 5.0 | 51.4 | 53.0 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 18 | Attack 1 cost (`atk1_cost`) | icon | 5.0 | 61.0 | 5.7 | 2.8 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 19 | Attack 1 name (`atk1_name`) | text | 20.3 | 61.1 | 12.4 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 20 | Attack 1 damage (`atk1_damage`) | text | 54.6 | 61.2 | 3.3 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 21 | Attack effect text (`atk1_text`) | text | 5.1 | 65.0 | 52.7 | 4.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 22 | Silver bar for weakness and resistance (`weakness_bar`) | frame plate | 2.2 | 75.5 | 36.3 | 2.9 | carrier for the two stats; replaces the 2011-2016 hairline rules | - | typed |
| 23 | Silver bar for retreat (`retreat_bar`) | frame plate | 40.2 | 75.5 | 21.0 | 2.9 | carrier for the retreat cost; hangs over the right border | - | typed |
| 24 | Resistance value (`resistance_value`) | icon | 28.2 | 75.8 | 8.5 | 2.4 | type symbol and reduction of the resistance (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 25 | Weakness value (`weakness_value`) | icon | 11.2 | 75.9 | 5.1 | 2.2 | type symbol and multiplier of the weakness | type disc plus bold numerals | ink |
| 26 | Retreat cost (`retreat_value`) | icon | 47.0 | 76.0 | 4.7 | 2.1 | retreat cost as a row of Colorless symbols | row of type discs | ink |
| 27 | Resistance label (`resistance_label`) | text | 20.9 | 76.3 | 6.1 | 1.0 | labels the resistance | small bold lowercase sans, after a short vertical divider | ink |
| 28 | Retreat label (`retreat_label`) | text | 41.5 | 76.5 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | ink |
| 29 | Weakness label (`weakness_label`) | text | 4.0 | 76.7 | 7.0 | 0.7 | labels the weakness | small bold lowercase sans | ink |
| 30 | Pokedex entry (`flavor_text`) | text | 28.7 | 79.5 | 30.0 | 5.2 | the Pokedex entry, a sentence or two of flavour text | small regular serif-less text, ragged right, right half of the foot, no box around it | ink |
| 31 | Illustrator credit (`illustrator`) | text | 4.5 | 80.1 | 11.5 | 1.4 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | ink |
| 32 | Expansion symbol (`set_mark`) | icon | 4.5 | 82.2 | 1.7 | 1.7 | which expansion the card belongs to (a pictogram in a white disc; no letter code yet) | pictogram, now at the left of the number instead of the right end of the foot | ink |
| 33 | Collector number (`collector_no`) | text | 7.9 | 82.5 | 4.8 | 1.0 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | ink |
| 34 | Rarity mark (`rarity_mark`) | icon | 13.6 | 82.6 | 1.0 | 0.9 | rarity: circle common, diamond uncommon, star rare (black on regular cards) | small glyph after the number | ink |
| 35 | Copyright line (`copyright`) | text | 4.2 | 84.6 | 7.7 | 0.7 | copyright year and owner | tiny regular sans on the very bottom edge of the frame plate | ink |

### SM-01b  Regular Basic Pokemon (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-01b.svg)

- Specimen: scan `sm1-9_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-9` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Common; regulationMark none.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on the flat type plate.
- Changed from SM-01: A Basic card: no previous-stage portrait and no evolves-from line; the stage tab reads BASIC; everything else stays where SM-01 has it.

Difference sheet against SM-01 (`sm1-20`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | HP label (`hp_label`) | text | 48.5 | 5.3 | 2.6 | 2.1 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 2 | moved | Art window (`art`) | art window | 4.5 | 9.2 | 53.5 | 32.3 | the illustration, landscape, clipped by the window | - | edge |
| 3 | row | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 52.8 | 2.1 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 4 | row | Attack 1 name (`atk1_name`) | text | 20.3 | 52.8 | 8.0 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 5 | row | Attack 1 damage (`atk1_damage`) | text | 55.1 | 52.8 | 2.8 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 6 | new | Attack 2 cost (`atk2_cost`) | icon | 5.0 | 62.0 | 5.7 | 2.8 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 7 | new | Attack 2 name (`atk2_name`) | text | 20.4 | 62.1 | 9.7 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 8 | new | Attack 2 damage (`atk2_damage`) | text | 54.6 | 62.1 | 3.3 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 9 | row | Pokedex entry (`flavor_text`) | text | 28.7 | 79.5 | 30.3 | 5.2 | the Pokedex entry, a sentence or two of flavour text | small regular serif-less text, ragged right, right half of the foot, no box around it | ink |

- Same place as on SM-01 (within 0.5 mm, same meaning), 23 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `name`, `type_icon`, `hp_value`, `art_frame`, `dex_strip`, `dex_text`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `resistance_label`, `retreat_label`, `weakness_label`, `illustrator`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SM-01 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`, `atk1_text`.

### SM-02  Pokemon-GX, regular (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-02.svg)

- Specimen: scan `sm1-12_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-12` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/GX; rarity Rare Holo GX; regulationMark none.
- Art and frame: Bleed behind the frame inside a silver ring; the figure covers the upper card and the plate survives as a tint behind the text.
- Legibility: Black text with a white keyline; the GX attack is white on a dark band; its text is blue with a white keyline.
- Changed from SM-01 and XY-02: GX logo after the name; a GX attack band at y 62.5 to 66.9; a rule box at the foot right replaces the Pokedex entry; white star.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver border ring with a dark keyline (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ultra-rare treatment: the yellow ring is replaced by a silver ring about 2.5 mm, closed by a thin dark line; art runs under the frame | - | typed |
| 3 | Type tint under the text (`frame_plate`) | frame plate | 2.5 | 2.4 | 58.0 | 83.0 | what is left of the type plate: a translucent type-colour tint over the art, inside the silver ring | - | typed |
| 4 | Illustration behind the frame (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 73.0 | 3D-rendered Pokemon over the whole upper card; the type plate survives only as a translucent tint behind the text | - | typed |
| 5 | Stage label tab (`stage_badge`) | text | 1.0 | 3.0 | 12.4 | 4.6 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver hexagonal tab that hangs over the left border | ink |
| 6 | Type symbol (`type_icon`) | icon | 55.0 | 3.2 | 5.4 | 5.4 | the Pokemon's energy type | - | typed |
| 7 | GX logo (`name_suffix`) | icon | 31.0 | 3.6 | 7.6 | 4.3 | mechanic mark: Pokemon-GX (part of the card name) | chrome italic display letters with a blue edge, set tight against the name | typed |
| 8 | Card name (`name`) | text | 12.1 | 3.8 | 18.4 | 3.9 | the Pokemon's name | bold humanist sans, black, set directly on the type plate (no name bar); the largest text on the card | ink |
| 9 | HP value (`hp_value`) | text | 46.8 | 3.9 | 8.0 | 3.9 | hit points | bold condensed numerals, larger than in 2011-2016, right-aligned against the type symbol | ink |
| 10 | HP label (`hp_label`) | text | 44.0 | 6.1 | 2.3 | 1.5 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 11 | Previous-stage portrait in a silver octagon (`evo_inset`) | art window | 1.0 | 7.4 | 11.8 | 9.6 | the Pokemon this card evolves from (absent on Basic) | - | ink |
| 12 | Evolves-from line (`evolves_from`) | text | 12.2 | 8.6 | 8.2 | 0.9 | the name of the previous stage | small bold italic sans on a silver strip that runs out of the portrait frame along the top of the art | ink |
| 13 | Ability label plate (`ability_label`) | icon | 4.4 | 47.1 | 13.6 | 3.1 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 14 | Ability name (`ability_name`) | text | 20.1 | 47.3 | 18.7 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 15 | Ability effect text (`ability_text`) | text | 4.7 | 51.0 | 53.6 | 5.2 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 16 | Attack 1 name (`atk1_name`) | text | 20.4 | 58.4 | 19.2 | 3.1 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 17 | Attack 1 cost (`atk1_cost`) | icon | 5.4 | 58.6 | 5.2 | 3.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 18 | Attack 1 damage (`atk1_damage`) | text | 54.6 | 58.8 | 3.3 | 2.7 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 19 | GX attack band (`gx_band`) | frame plate | 2.5 | 62.5 | 58.0 | 4.4 | dark blue-black parallelogram band that marks the once-per-game GX attack; same y on every Pokemon-GX measured except TAG TEAM | - | typed |
| 20 | GX attack cost (`gx_cost`) | icon | 5.0 | 63.0 | 2.2 | 2.3 | energy cost of the GX attack | row of type discs on the band | ink |
| 21 | GX attack damage (`gx_damage`) | text | 50.0 | 63.1 | 8.5 | 3.2 | damage of the GX attack (zone empty when the attack does none) | bold condensed numerals, white | empty |
| 22 | GX attack name with GX logo (`gx_name`) | text | 20.5 | 63.5 | 24.0 | 2.4 | name of the GX attack, ending in the GX logo | bold italic sans, white reversed out of the band, centred-left | ink |
| 23 | GX attack text (`gx_text`) | text | 4.5 | 67.4 | 54.0 | 7.4 | rules text of the GX attack with the one-per-game reminder | regular sans in blue with a white keyline, last sentence smaller in brackets | typed |
| 24 | Silver bar for weakness and resistance (`weakness_bar`) | frame plate | 2.2 | 75.5 | 36.3 | 2.9 | carrier for the two stats; replaces the 2011-2016 hairline rules | - | typed |
| 25 | Silver bar for retreat (`retreat_bar`) | frame plate | 40.2 | 75.5 | 21.0 | 2.9 | carrier for the retreat cost; hangs over the right border | - | typed |
| 26 | Resistance value (`resistance_value`) | icon | 28.2 | 75.8 | 8.5 | 2.4 | type symbol and reduction of the resistance (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 27 | Weakness value (`weakness_value`) | icon | 11.2 | 75.9 | 5.1 | 2.2 | type symbol and multiplier of the weakness | type disc plus bold numerals | ink |
| 28 | Retreat cost (`retreat_value`) | icon | 47.0 | 76.0 | 13.0 | 2.3 | retreat cost as a row of Colorless symbols | row of type discs | ink |
| 29 | Weakness label (`weakness_label`) | text | 4.0 | 76.3 | 7.0 | 1.0 | labels the weakness | small bold lowercase sans | ink |
| 30 | Resistance label (`resistance_label`) | text | 20.9 | 76.3 | 6.1 | 1.0 | labels the resistance | small bold lowercase sans, after a short vertical divider | ink |
| 31 | Retreat label (`retreat_label`) | text | 41.5 | 76.5 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | ink |
| 32 | Rule box (`gx_rule_box`) | frame plate | 21.0 | 79.4 | 39.5 | 6.4 | holds the prize rule of the mechanic; replaces the Pokedex entry | - | typed |
| 33 | Illustrator credit (`illustrator`) | text | 3.6 | 79.6 | 15.9 | 2.2 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | empty |
| 34 | Rule box title (`gx_rule_title`) | text | 23.5 | 79.6 | 12.0 | 1.9 | names the rule (Pokemon-GX rule) | tiny bold italic sans, dark on a silver tab | typed |
| 35 | Rule box text (`gx_rule_text`) | text | 33.8 | 81.2 | 25.7 | 4.2 | the rule: the opponent takes extra Prize cards | tiny bold sans, white on a dark blue-black field | ink |
| 36 | Expansion symbol (`set_mark`) | icon | 4.5 | 82.2 | 1.7 | 1.7 | which expansion the card belongs to (a pictogram in a white disc; no letter code yet) | pictogram, now at the left of the number instead of the right end of the foot | ink |
| 37 | Rarity mark (`rarity_mark`) | icon | 13.4 | 82.4 | 1.4 | 1.4 | rarity: white star (ultra rare and above), printed to the right of the number (white star; the tool found only its centre, box typed around it) | small glyph after the number | typed |
| 38 | Collector number (`collector_no`) | text | 8.2 | 82.5 | 4.5 | 1.0 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | ink |
| 39 | Copyright line (`copyright`) | text | 3.0 | 84.6 | 8.9 | 1.0 | copyright year and owner | tiny regular sans on the very bottom edge of the frame plate | ink |

### SM-03  Pokemon-GX, Full Art (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-03.svg)

- Specimen: scan `sm1-141_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-141` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/GX; rarity Rare Ultra; regulationMark none.
- Art and frame: Full bleed with floating text inside a silver ring.
- Legibility: As SM-02.
- Changed from SM-02: Row positions taken from the rainbow twin (sm1-153, same text) and confirmed on this scan's overlay.

Difference sheet against SM-02 (`sm1-12`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed etched illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | line-art Pokemon on a flat type-colour field with an etched texture, edge to edge inside the silver ring | - | inh sm1-153 |
| 2 | moved | GX logo (`name_suffix`) | icon | 24.5 | 3.6 | 8.0 | 4.3 | mechanic mark: Pokemon-GX (part of the card name) | chrome italic display letters with a blue edge, set tight against the name | inh sm1-153 |
| 3 | moved | Previous-stage portrait in a silver octagon (`evo_inset`) | art window | 1.8 | 7.4 | 11.0 | 9.6 | the Pokemon this card evolves from (absent on Basic) | - | inh sm1-153 |
| 4 | new | Attack effect text (`text1`) | text | 5.0 | 46.5 | 53.0 | 5.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sm1-153 |
| 5 | row | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 53.9 | 13.4 | 2.7 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | inh sm1-153 |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.4 | 53.9 | 21.4 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | inh sm1-153 |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 53.4 | 53.9 | 4.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh sm1-153 |
| 8 | new | Attack effect text (`atk1_text`) | text | 5.1 | 57.6 | 52.7 | 3.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sm1-153 |
| 9 | row | GX attack cost (`gx_cost`) | icon | 5.0 | 63.0 | 9.0 | 2.3 | energy cost of the GX attack | row of type discs on the band | inh sm1-153 |
| 10 | row | GX attack damage (`gx_damage`) | text | 50.0 | 63.1 | 8.5 | 3.2 | damage of the GX attack (zone empty when the attack does none) | bold condensed numerals, white | inh sm1-153 |
| 11 | row | GX attack name with GX logo (`gx_name`) | text | 20.5 | 63.5 | 20.4 | 2.4 | name of the GX attack, ending in the GX logo | bold italic sans, white reversed out of the band, centred-left | inh sm1-153 |
| 12 | row | GX attack text (`gx_text`) | text | 4.5 | 67.4 | 54.0 | 7.4 | rules text of the GX attack with the one-per-game reminder | regular sans in blue with a white keyline, last sentence smaller in brackets | inh sm1-153 |
| 13 | moved | Illustrator credit (`illustrator`) | text | 4.5 | 80.1 | 10.8 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | inh sm1-153 |
| 14 | restyled | Rarity mark (`rarity_mark`) | icon | 12.3 | 82.4 | 2.1 | 1.2 | rarity: white star (ultra rare and above), printed to the right of the number | small glyph after the number | inh sm1-153 |

- Same place as on SM-02 (within 0.5 mm, same meaning), 24 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `name`, `hp_value`, `hp_label`, `evolves_from`, `gx_band`, `weakness_bar`, `retreat_bar`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `gx_rule_box`, `gx_rule_title`, `gx_rule_text`, `set_mark`, `collector_no`, `copyright`.
- On SM-02 but not on this card: `ability_label`, `ability_name`, `ability_text`.

### SM-04  Pokemon-GX, Rainbow Rare (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-04.svg)

- Specimen: scan `sm1-153_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-153` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/GX; rarity Rare Rainbow; regulationMark none.
- Art and frame: Full bleed with floating text; the Full Art drawing recoloured as a pastel rainbow.
- Legibility: Black text with a white keyline on a pale ground.
- Changed from SM-03: Colouring only; zones as SM-03; number above the set total.

Difference sheet against SM-02 (`sm1-12`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed illustration in rainbow colouring (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the Full Art drawing recoloured as a pastel rainbow gradient; same plate positions | - | typed |
| 2 | moved | GX logo (`name_suffix`) | icon | 24.5 | 3.6 | 8.0 | 4.3 | mechanic mark: Pokemon-GX (part of the card name) | chrome italic display letters with a blue edge, set tight against the name | typed |
| 3 | moved | Previous-stage portrait in a silver octagon (`evo_inset`) | art window | 1.8 | 7.4 | 11.0 | 9.6 | the Pokemon this card evolves from (absent on Basic) | - | ink |
| 4 | new | Attack effect text (`text1`) | text | 5.0 | 46.5 | 53.0 | 5.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 5 | row | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 53.9 | 13.4 | 2.7 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.4 | 53.9 | 21.4 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 53.4 | 53.9 | 4.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | new | Attack effect text (`atk1_text`) | text | 5.1 | 57.6 | 52.7 | 3.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 9 | row | GX attack cost (`gx_cost`) | icon | 5.0 | 63.0 | 9.0 | 2.3 | energy cost of the GX attack | row of type discs on the band | ink |
| 10 | row | GX attack damage (`gx_damage`) | text | 50.0 | 63.1 | 8.5 | 3.2 | damage of the GX attack (zone empty when the attack does none) | bold condensed numerals, white | empty |
| 11 | row | GX attack name with GX logo (`gx_name`) | text | 20.5 | 63.5 | 20.4 | 2.4 | name of the GX attack, ending in the GX logo | bold italic sans, white reversed out of the band, centred-left | ink |
| 12 | row | GX attack text (`gx_text`) | text | 4.5 | 67.4 | 54.0 | 7.4 | rules text of the GX attack with the one-per-game reminder | regular sans in blue with a white keyline, last sentence smaller in brackets | typed |
| 13 | moved | Illustrator credit (`illustrator`) | text | 4.5 | 80.1 | 10.8 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | ink |
| 14 | restyled | Rarity mark (`rarity_mark`) | icon | 12.3 | 82.4 | 2.1 | 1.2 | rarity: white star (ultra rare and above), printed to the right of the number | small glyph after the number | ink |

- Same place as on SM-02 (within 0.5 mm, same meaning), 24 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `name`, `hp_value`, `hp_label`, `evolves_from`, `gx_band`, `weakness_bar`, `retreat_bar`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `gx_rule_box`, `gx_rule_title`, `gx_rule_text`, `set_mark`, `collector_no`, `copyright`.
- On SM-02 but not on this card: `ability_label`, `ability_name`, `ability_text`.

### SM-05  TAG TEAM Pokemon-GX (2019)

[Labelled drawing: every measured box of this card, numbered](plates/SM-05.svg)

- Specimen: scan `sm9-33_hires.png` (734 x 1024 px), looked at and measured. API row `sm9-33` (read 2026-12-31): supertype Pokémon; subtypes Basic/TAG TEAM/GX; rarity Rare Holo GX; regulationMark none.
- Art and frame: Bleed behind and over the frame: parts of the two figures are printed over the silver ring.
- Legibility: As SM-02.
- Changed from SM-02: TAG TEAM label under the name; no portrait; the GX band sits 2.5 mm higher (y 60.0) to make room for a longer GX text; rule box titled for TAG TEAM.

Difference sheet against SM-02 (`sm1-12`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Illustration behind and over the frame (`art`) | full-bleed art | 0.0 | 0.0 | 63.0 | 75.0 | two Pokemon; parts of the figures are printed over the silver ring, so the art breaks the border | - | typed |
| 2 | moved | GX logo (`name_suffix`) | icon | 35.2 | 3.4 | 8.3 | 4.6 | mechanic mark: Pokemon-GX (part of the card name) | chrome italic display letters with a blue edge, set tight against the name | typed |
| 3 | moved | HP label (`hp_label`) | text | 44.0 | 4.8 | 2.8 | 2.8 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 4 | new | TAG TEAM label (`tag_label`) | text | 3.0 | 9.5 | 22.0 | 2.0 | mechanic mark: two Pokemon on one card | black italic wide caps on a yellow parallelogram under the name | typed |
| 5 | row | Attack 1 cost (`atk1_cost`) | icon | 4.1 | 49.8 | 11.0 | 4.0 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.1 | 50.4 | 12.1 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 53.4 | 50.8 | 4.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | new | Attack effect text (`atk1_text`) | text | 4.7 | 54.2 | 53.0 | 5.4 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 9 | moved | GX attack band (`gx_band`) | frame plate | 2.5 | 60.0 | 58.0 | 4.4 | dark blue-black parallelogram band that marks the once-per-game GX attack; same y on every Pokemon-GX measured except TAG TEAM | - | typed |
| 10 | row | GX attack cost (`gx_cost`) | icon | 5.0 | 60.5 | 12.8 | 3.1 | energy cost of the GX attack | row of type discs on the band | ink |
| 11 | row | GX attack name with GX logo (`gx_name`) | text | 20.8 | 60.9 | 18.1 | 3.1 | name of the GX attack, ending in the GX logo | bold italic sans, white reversed out of the band, centred-left | ink |
| 12 | row | GX attack damage (`gx_damage`) | text | 52.7 | 61.0 | 5.2 | 2.4 | damage of the GX attack (zone empty when the attack does none) | bold condensed numerals, white | ink |
| 13 | row | GX attack text (`gx_text`) | text | 4.5 | 64.9 | 54.0 | 7.4 | rules text of the GX attack with the one-per-game reminder | regular sans in blue with a white keyline, last sentence smaller in brackets | typed |
| 14 | restyled | Rule box title (`gx_rule_title`) | text | 23.5 | 79.6 | 12.0 | 1.9 | names the rule (TAG TEAM rule) | tiny bold italic sans, dark on a silver tab | typed |
| 15 | moved | Illustrator credit (`illustrator`) | text | 4.5 | 80.1 | 11.5 | 1.4 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | matched |

- Same place as on SM-02 (within 0.5 mm, same meaning), 21 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `hp_value`, `name`, `weakness_bar`, `retreat_bar`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `gx_rule_box`, `gx_rule_text`, `set_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SM-02 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`.

### SM-06  Prism Star Pokemon (2018)

[Labelled drawing: every measured box of this card, numbered](plates/SM-06.svg)

- Specimen: scan `sm5-58_hires.png` (734 x 1024 px), looked at and measured. API row `sm5-58` (read 2026-12-31): supertype Pokémon; subtypes Basic/Prism Star; rarity Rare Prism Star; regulationMark none.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on the plate.
- Changed from SM-01: Black ring; a prism symbol after the name; a rule strip replaces the species line under the art; a large prism graphic is printed on the plate under the text.

Difference sheet against SM-01 (`sm1-20`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Black border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Prism Star treatment: black ring about 2.5 mm instead of yellow | - | typed |
| 2 | moved | Stage label tab (`stage_badge`) | text | 1.0 | 3.0 | 12.4 | 4.6 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver hexagonal tab that hangs over the left border | ink |
| 3 | moved | Card name (`name`) | text | 9.0 | 3.2 | 20.7 | 4.0 | the Pokemon's name | bold humanist sans, black, set directly on the type plate (no name bar); the largest text on the card | ink |
| 4 | moved | Silver bevel around the art window (`art_frame`) | frame plate | 4.6 | 7.4 | 53.7 | 34.6 | frames the illustration; its top edge carries the evolves-from strip | - | edge |
| 5 | moved | Art window (`art`) | art window | 4.6 | 9.6 | 53.7 | 32.4 | the illustration, landscape, clipped by the window | - | edge |
| 6 | new | Attack effect text (`text1`) | text | 4.7 | 47.0 | 53.2 | 28.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 7 | row | Pokedex entry (`flavor_text`) | text | 27.0 | 79.2 | 32.4 | 6.2 | the Pokedex entry, a sentence or two of flavour text | small regular serif-less text, ragged right, right half of the foot, no box around it | ink |

- Same place as on SM-01 (within 0.5 mm, same meaning), 18 elements: `stock`, `frame_plate`, `type_icon`, `hp_value`, `hp_label`, `weakness_bar`, `retreat_bar`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SM-01 but not on this card: `evo_inset`, `evolves_from`, `dex_strip`, `ability_label`, `ability_name`, `ability_text`, `atk1_cost`, `atk1_name`, `atk1_damage`, `atk1_text`, `dex_text`.

### SM-07  Shiny Vault regular Pokemon (2019)

[Labelled drawing: every measured box of this card, numbered](plates/SM-07.svg)

- Specimen: scan `sma-SV1_hires.png` (734 x 1024 px), looked at and measured. API row `sma-SV1` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Rare Shiny; regulationMark none.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window. The art's background is replaced by a white field with pale sparkle marks.
- Legibility: As SM-01.
- Changed from SM-01: Subset numbering with an SV prefix (SV1/SV94); frame unchanged.

Difference sheet against SM-01 (`sm1-20`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | HP label (`hp_label`) | text | 48.7 | 6.3 | 1.6 | 1.1 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 2 | row | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 47.8 | 2.1 | 2.2 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 3 | row | Attack 1 name (`atk1_name`) | text | 20.3 | 47.8 | 12.3 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 4 | row | Attack effect text (`atk1_text`) | text | 5.1 | 51.6 | 52.8 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 5 | new | Attack 2 cost (`atk2_cost`) | icon | 5.1 | 58.9 | 2.1 | 2.2 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 6 | new | Attack 2 name (`atk2_name`) | text | 20.3 | 58.9 | 8.2 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | new | Attack 2 damage (`atk2_damage`) | text | 54.6 | 59.0 | 3.3 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | new | Attack effect text (`atk2_text`) | text | 5.1 | 62.7 | 52.8 | 6.5 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 9 | row | Pokedex entry (`flavor_text`) | text | 28.6 | 79.5 | 29.3 | 5.2 | the Pokedex entry, a sentence or two of flavour text | small regular serif-less text, ragged right, right half of the foot, no box around it | ink |
| 10 | restyled | Collector number (`collector_no`) | text | 8.1 | 82.0 | 10.6 | 2.0 | subset number with SV prefix, and the rarity mark after it (the tool did not split the two on the white field) | tiny bold italic numerals, left-aligned after the expansion symbol | typed |

- Same place as on SM-01 (within 0.5 mm, same meaning), 22 elements: `stock`, `border`, `frame_plate`, `name`, `stage_badge`, `type_icon`, `hp_value`, `art_frame`, `art`, `dex_strip`, `dex_text`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `set_mark`, `copyright`.
- On SM-01 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`, `atk1_damage`, `rarity_mark`.

### SM-08  Shiny Vault Pokemon-GX (2019)

[Labelled drawing: every measured box of this card, numbered](plates/SM-08.svg)

- Specimen: scan `sma-SV49_hires.png` (734 x 1024 px), looked at and measured. API row `sma-SV49` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/GX; rarity Rare Shiny GX; regulationMark none.
- Art and frame: Full bleed with floating text on a white field.
- Legibility: As SM-02.
- Changed from SM-03: As SM-03 with the shiny colouring and SV-prefixed number.

Difference sheet against SM-02 (`sm1-12`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed shiny illustration on a white field (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the alternate-colour (shiny) Pokemon on a white field with pale sparkle marks | - | typed |
| 2 | new | Attack effect text (`text1`) | text | 5.1 | 49.4 | 52.9 | 3.4 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 3 | row | Ability name (`ability_name`) | text | 19.1 | 55.3 | 38.9 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 4 | row | Ability label plate (`ability_label`) | icon | 6.5 | 56.5 | 1.6 | 1.7 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 5 | row | Ability effect text (`ability_text`) | text | 5.1 | 59.5 | 36.6 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 6 | row | GX attack cost (`gx_cost`) | icon | 5.0 | 63.0 | 9.5 | 2.9 | energy cost of the GX attack | row of type discs on the band | ink |
| 7 | row | GX attack damage (`gx_damage`) | text | 50.0 | 63.1 | 8.5 | 3.2 | damage of the GX attack (zone empty when the attack does none) | bold condensed numerals, white | empty |
| 8 | row | GX attack name with GX logo (`gx_name`) | text | 23.9 | 63.4 | 22.1 | 3.1 | name of the GX attack, ending in the GX logo | bold italic sans, white reversed out of the band, centred-left | ink |
| 9 | row | GX attack text (`gx_text`) | text | 4.5 | 67.4 | 54.0 | 7.4 | rules text of the GX attack with the one-per-game reminder | regular sans in blue with a white keyline, last sentence smaller in brackets | typed |
| 10 | moved | Illustrator credit (`illustrator`) | text | 4.5 | 79.8 | 11.1 | 1.5 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | ink |
| 11 | restyled | Collector number (`collector_no`) | text | 8.0 | 82.0 | 11.4 | 2.0 | subset number with SV prefix, and the rarity mark after it (the tool did not split the two on the white field) | tiny bold italic numerals, left-aligned after the expansion symbol | typed |

- Same place as on SM-02 (within 0.5 mm, same meaning), 25 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `name_suffix`, `name`, `hp_value`, `hp_label`, `evo_inset`, `evolves_from`, `gx_band`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `gx_rule_box`, `gx_rule_title`, `gx_rule_text`, `set_mark`, `copyright`.
- On SM-02 but not on this card: `rarity_mark`, `atk1_cost`, `atk1_name`, `atk1_damage`.

### SM-09  Trainer: Item (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-09.svg)

- Specimen: scan `sm1-123_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-123` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Uncommon; regulationMark none.
- Art and frame: Window between a name band and a brushed text panel; pinstripe margins left and right of the art carry the subclass colour.
- Legibility: Black text on brushed silver, centred vertically.
- Changed from XY-09: Class band with TRAINER at the left and the subclass word at the right; full-width name band instead of a lozenge; the subclass rule moves into a coloured tab in the bottom-right corner; edge ticks gone; foot regrouped bottom-left.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | 2.5 mm left, right and bottom; only 1.9 mm shows at the top because the header band overlaps it | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for the card class; wider than the frame plate, it hangs over the border left and right | - | typed |
| 4 | TRAINER wordmark (`class_banner`) | text | 2.7 | 3.0 | 20.1 | 1.9 | card class: Trainer | italic wide caps, grey with a white edge, left end of the band | ink |
| 5 | Subclass label (`subclass_label`) | text | 53.4 | 3.2 | 6.4 | 1.5 | Item (blue), Supporter (orange), Stadium (green); a Pokemon Tool is printed as Item | small italic sans in the subclass colour on a white tab at the right end, after a short vertical divider | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name, full width of the frame | - | typed |
| 7 | Card name (`name`) | text | 4.5 | 7.3 | 15.8 | 2.8 | the card's name | bold humanist sans, black, left-aligned | ink |
| 8 | Art frame (`art_frame`) | frame plate | 2.7 | 11.9 | 57.9 | 34.2 | white-and-colour pinstripe margins left and right of the art carry the subclass colour | - | typed |
| 9 | Art window (`art`) | art window | 4.7 | 12.5 | 53.1 | 33.0 | the illustration, landscape, clipped by the window | - | edge |
| 10 | Brushed-silver text panel (`text_panel`) | frame plate | 5.1 | 45.8 | 52.5 | 32.5 | carrier for the rules text; its bottom edge steps up at x 20 where the rule tab sits | - | profile+typed |
| 11 | Rules text (`rules_text`) | text | 7.4 | 59.0 | 48.3 | 5.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 12 | Subclass rule strip (`class_rule_strip`) | frame plate | 20.2 | 75.9 | 41.3 | 9.0 | coloured tab in the bottom-right corner in the subclass colour, hanging over the right border | - | typed |
| 13 | Subclass rule text (`class_rule_text`) | text | 21.0 | 76.8 | 36.8 | 4.8 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | ink |
| 14 | Brushed-silver foot band under the panel (`foot_band`) | frame plate | 2.5 | 78.3 | 58.0 | 7.2 | carrier for the foot block and the rule tab | - | typed |
| 15 | Illustrator credit (`illustrator`) | text | 4.5 | 80.1 | 9.7 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | ink |
| 16 | Expansion symbol (`set_mark`) | icon | 4.5 | 82.1 | 1.7 | 1.8 | which expansion the card belongs to (a pictogram in a white disc; no letter code yet) | pictogram, now at the left of the number instead of the right end of the foot | ink |
| 17 | Collector number (`collector_no`) | text | 7.4 | 82.5 | 5.3 | 1.1 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | ink |
| 18 | Rarity mark (`rarity_mark`) | icon | 13.6 | 82.6 | 1.0 | 1.0 | rarity: circle common, diamond uncommon, star rare (black on regular cards) | small glyph after the number | ink |
| 19 | Copyright line (`copyright`) | text | 4.3 | 84.6 | 7.6 | 0.7 | copyright year and owner | tiny regular sans on the very bottom edge of the frame plate | ink |

### SM-10  Trainer: Supporter (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-10.svg)

- Specimen: scan `sm1-128_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-128` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Uncommon; regulationMark none.
- Art and frame: As SM-09.
- Legibility: As SM-09.
- Changed from SM-09: Subclass colour orange.

Difference sheet against SM-09 (`sm1-123`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 7.3 | 57.5 | 48.3 | 8.1 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SM-09 (within 0.5 mm, same meaning), 18 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `class_rule_text`, `foot_band`, `illustrator`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SM-09 but not on this card: none.

### SM-11  Trainer: Stadium (2018)

[Labelled drawing: every measured box of this card, numbered](plates/SM-11.svg)

- Specimen: scan `sm5-130_hires.png` (734 x 1024 px), looked at and measured. API row `sm5-130` (read 2026-12-31): supertype Trainer; subtypes Stadium; rarity Uncommon; regulationMark none.
- Art and frame: As SM-09.
- Legibility: As SM-09.
- Changed from SM-09: Subclass colour green.

Difference sheet against SM-09 (`sm1-123`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 7.4 | 57.6 | 48.3 | 7.5 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 2 | moved | Subclass rule text (`class_rule_text`) | text | 21.3 | 77.6 | 37.3 | 5.4 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | ink |

- Same place as on SM-09 (within 0.5 mm, same meaning), 17 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `foot_band`, `illustrator`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SM-09 but not on this card: none.

### SM-12  Trainer: Item with Pokemon Tool strip (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-12.svg)

- Specimen: scan `sm1-118_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-118` (read 2026-12-31): supertype Trainer; subtypes Pokémon Tool; rarity Uncommon; regulationMark none.
- Art and frame: Window; the Tool strip overlaps the foot of the art.
- Legibility: As SM-09.
- Changed from SM-09: Tool strip at y 45.0 to 50.0; the class label still reads Item.

Difference sheet against SM-09 (`sm1-123`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Card name (`name`) | text | 4.5 | 7.2 | 18.9 | 3.9 | the card's name | bold humanist sans, black, left-aligned | ink |
| 2 | new | Pokemon Tool strip (`tool_strip`) | frame plate | 4.9 | 45.0 | 53.0 | 5.0 | marks the Item as a Pokemon Tool and carries the attach rule; overlaps the foot of the art | - | typed |
| 3 | new | Pokemon Tool label (`tool_label`) | text | 5.2 | 45.9 | 12.4 | 1.2 | subclass: Pokemon Tool | small bold italic sans, blue on a white tab | ink |
| 4 | new | Attach rule (`tool_rule_text`) | text | 6.0 | 46.3 | 48.4 | 3.4 | how a Tool is attached | tiny regular sans, two lines | ink |
| 5 | row | Rules text (`rules_text`) | text | 7.4 | 57.8 | 48.2 | 10.6 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SM-09 (within 0.5 mm, same meaning), 17 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `class_rule_text`, `foot_band`, `illustrator`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SM-09 but not on this card: none.

### SM-13  Full Art Supporter (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-13.svg)

- Specimen: scan `sm1-147_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-147` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Rare Ultra; regulationMark none.
- Art and frame: Full bleed with floating text inside a silver ring.
- Legibility: Black text with a white keyline.
- Changed from SM-10: No text panel; class band, name band and rule tab float on the portrait.

Difference sheet against SM-09 (`sm1-123`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Silver border ring with a dark keyline (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ultra-rare treatment: the yellow ring is replaced by a silver ring about 2.5 mm, closed by a thin dark line; art runs under the frame | - | typed |
| 2 | moved | Full-bleed portrait (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the character, portrait format, edge to edge inside the silver ring; header band, name band and rule tab float on it | - | typed |
| 3 | moved | Card name (`name`) | text | 4.5 | 6.6 | 48.7 | 4.6 | the card's name (the ink box includes the edge of the name carrier; the letters are about 3 mm high) | bold humanist sans, black, left-aligned | ink |
| 4 | row | Rules text (`rules_text`) | text | 6.2 | 55.0 | 49.7 | 18.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 5 | moved | Subclass rule text (`class_rule_text`) | text | 21.0 | 75.5 | 38.5 | 7.5 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | typed |
| 6 | moved | Collector number (`collector_no`) | text | 8.0 | 81.8 | 12.5 | 2.6 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | typed |

- Same place as on SM-09 (within 0.5 mm, same meaning), 10 elements: `stock`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `class_rule_strip`, `illustrator`, `set_mark`, `rarity_mark`, `copyright`.
- On SM-09 but not on this card: `art_frame`, `text_panel`, `foot_band`.

### SM-14  Gold secret-rare Trainer (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-14.svg)

- Specimen: scan `sm1-158_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-158` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Rare Secret; regulationMark none.
- Art and frame: Full bleed under the name band: the gold illustration runs under the text and the rule tab.
- Legibility: Black text with a white keyline on gold.
- Changed from SM-09: Frame, bands and ring in gold.

Difference sheet against SM-09 (`sm1-123`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Gold border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | secret-rare treatment: the whole frame, header band and name band are gold; art runs to the ring | - | typed |
| 2 | moved | Subclass label (`subclass_label`) | text | 44.0 | 2.4 | 16.5 | 3.0 | Item (blue), Supporter (orange), Stadium (green); a Pokemon Tool is printed as Item | small italic sans in the subclass colour on a white tab at the right end, after a short vertical divider | ink |
| 3 | moved | Full-bleed gold illustration (`art`) | full-bleed art | 2.5 | 11.5 | 58.0 | 74.0 | the item on a gold starburst, running under the text and the rule tab | - | typed |
| 4 | row | Rules text (`rules_text`) | text | 7.4 | 59.0 | 49.1 | 7.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 5 | moved | Subclass rule text (`class_rule_text`) | text | 21.0 | 75.5 | 38.5 | 6.1 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | ink |
| 6 | moved | Illustrator credit (`illustrator`) | text | 3.6 | 79.6 | 22.0 | 2.2 | the artist, prefixed Illus. | tiny bold italic sans, now bottom-left, first line of the foot block | typed |
| 7 | moved | Collector number (`collector_no`) | text | 8.0 | 81.8 | 12.5 | 2.6 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | typed |

- Same place as on SM-09 (within 0.5 mm, same meaning), 9 elements: `stock`, `header_band`, `class_banner`, `name_bar`, `name`, `class_rule_strip`, `set_mark`, `rarity_mark`, `copyright`.
- On SM-09 but not on this card: `art_frame`, `text_panel`, `foot_band`.

### SM-15  Basic Energy (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-15.svg)

- Specimen: scan `sm1-165_hires.png` (700 x 990 px), looked at and measured. API row `sm1-165` (read 2026-12-31): supertype Energy; subtypes Basic; rarity Common; regulationMark none.
- Art and frame: Full field in the type colour with one large symbol.
- Legibility: No text but the wordmark and the copyright line.
- Changed from XY-14: Class band as on Trainers; the large symbol is centred on the card (centre x 31.5, y 44.0); the foot band carries only the copyright line (no number, expansion symbol or rarity mark on this scan). The scan is a 700 x 990 px crop of the standard image: 17 px are cut from each side, found by matching its wordmark and copyright line to SM-16 (score 1.00 on both). The boxes were measured on a copy padded back to 734 x 1024 px, so they are on the same 63 x 88 mm card as every other sheet.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | the international border | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.6 | 1.9 | 59.4 | 4.0 | carrier for the card class | - | edge |
| 4 | Type symbol (`type_icon`) | icon | 56.5 | 2.2 | 3.2 | 3.3 | the energy type, small disc at the right end of the class band | - | ink |
| 5 | ENERGY wordmark (`class_banner`) | text | 2.9 | 2.8 | 19.4 | 2.0 | card class: Energy | italic wide caps, grey with a white edge | matched |
| 6 | Type-colour field (`art`) | full-bleed art | 2.5 | 5.8 | 58.0 | 75.9 | flat textured field in the type colour with a soft glow behind the symbol | - | edge |
| 7 | Large energy symbol (`energy_symbol`) | icon | 16.8 | 29.2 | 29.3 | 29.6 | the energy type, as one large glossy disc; there is no name and no rules text | - | edge |
| 8 | Silver foot band (`foot_band`) | frame plate | 2.6 | 81.7 | 57.9 | 3.7 | carrier for the copyright line | - | edge |
| 9 | Copyright line (`copyright`) | text | 4.3 | 84.5 | 7.7 | 0.8 | copyright year and owner | tiny regular sans | ink |

### SM-16  Special Energy (2017)

[Labelled drawing: every measured box of this card, numbered](plates/SM-16.svg)

- Specimen: scan `sm1-136_hires.png` (734 x 1024 px), looked at and measured. API row `sm1-136` (read 2026-12-31): supertype Energy; subtypes Special; rarity Uncommon; regulationMark none.
- Art and frame: Window: full-width art above a brushed panel.
- Legibility: Black text on brushed silver.
- Changed from XY-15: Name moves up into a name band under the class band, with the Special Energy label at its right end.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | the international border | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for the card class | - | typed |
| 4 | Provided-energy symbols (`provides_icons`) | icon | 53.5 | 2.7 | 6.2 | 2.8 | what the card provides, as type discs at the right end of the class band | - | ink |
| 5 | ENERGY wordmark (`class_banner`) | text | 2.9 | 2.8 | 19.4 | 2.0 | card class: Energy | italic wide caps, grey with a white edge | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name and the subclass | - | typed |
| 7 | Card name (`name`) | text | 4.5 | 7.5 | 39.1 | 3.5 | the card's name | bold humanist sans, black | ink |
| 8 | Special Energy label (`subclass_label`) | text | 44.0 | 8.2 | 15.0 | 1.5 | subclass: Special Energy | small bold italic sans at the right end of the name band | ink |
| 9 | Art window (`art`) | art window | 2.5 | 11.5 | 58.0 | 46.1 | the illustration, full frame width | - | typed |
| 10 | Brushed-silver text panel (`text_panel`) | frame plate | 2.5 | 57.6 | 58.0 | 27.8 | carrier for the rules text and the foot line | - | typed |
| 11 | Rules text (`rules_text`) | text | 5.7 | 68.0 | 42.4 | 2.1 | what the energy provides and its conditions | regular humanist sans, black | ink |
| 12 | Expansion symbol (`set_mark`) | icon | 4.5 | 82.1 | 1.7 | 1.8 | which expansion the card belongs to (a pictogram in a white disc; no letter code yet) | pictogram, now at the left of the number instead of the right end of the foot | ink |
| 13 | Collector number (`collector_no`) | text | 7.4 | 82.5 | 5.3 | 1.1 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, left-aligned after the expansion symbol | ink |
| 14 | Rarity mark (`rarity_mark`) | icon | 13.6 | 82.6 | 1.0 | 1.0 | rarity: circle common, diamond uncommon, star rare (black on regular cards) | small glyph after the number | ink |
| 15 | Copyright line (`copyright`) | text | 4.3 | 84.6 | 7.6 | 0.7 | copyright year and owner | tiny regular sans on the very bottom edge of the frame plate | ink |

**Sun & Moon variants seen but not tabulated**: none beyond the sheets. Downloaded but not looked at, so not covered: Ultra Beast GX (sm5-90), Prism Star Supporter and Energy (sm5-120, sm5-136), gold secret GX (sm5-173), TAG TEAM full art (sm9-162), sm12-241, sm5-122, sm5-167.
