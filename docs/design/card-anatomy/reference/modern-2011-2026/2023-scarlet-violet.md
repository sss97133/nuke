# Reference: the Scarlet & Violet series, 2023 to 2025

The 2023 frame: silver border, thin stat rails, a printed set code in place of the set symbol, and the picture-led rarities.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 5. Scarlet & Violet series, 2023 to 2025

Sets (API row): `sv1` Scarlet & Violet 2023-03-31 to `sv10` Destined Rivals 2025-05-30, with `zsv10pt5` Black Bolt and `rsv10pt5` White Flare 2025-07-18. Measured on sv1-15:

- **Border.** Silver-grey ring, about 2.4 mm (left 2.4, top 2.4, right 2.6 on the scan). Every family of this era and the next carries it unless a treatment replaces it (gold, magenta, or art over the trim).
- **Stat row.** Two thin silver rules at y 75.2 and 78.4 with a slanted step before the retreat cell; no pills.
- **Foot.** Illustrator (y 80.9); then on one line at y 82.6 to 84.8 the regulation mark (letter at x 4.0 to 5.2 in a white box), a black set-code box with a small language code (x 5.8 to 9.8), the number (x 10.6 to 17.0) and the rarity mark (x 17.7); copyright centred on the border. The pictogram expansion symbol is not printed.
- **Rarity marks seen.** One black star (sv1-15), two black stars (double rare, sv1-86), two silver stars (ultra rare, sv1-228), one gold star (illustration rare, sv1-209), two gold stars (special illustration rare, sv1-245), three gold stars (hyper rare, sv1-253), pink star (ACE SPEC, sv5-153). More on these: [../rarity-and-marks.md](../rarity-and-marks.md).
- **Trainers.** Class band mirrored: subclass at the left, TRAINER at the right. Pokemon Tool is a subclass of its own.

### SV-01  Regular Pokemon, Scarlet & Violet frame (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-01.svg)

- Specimen: scan `sv1-15_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-15` (read 2026-12-31): supertype Pokémon; subtypes Stage 2; rarity Rare; regulationMark G.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on the flat type plate.
- Changed from SWSH-01: Border silver-grey instead of yellow; the stat row loses its chrome pills and sits between two thin silver rules; the foot line now starts with the regulation mark, then a black box with a three-letter set code and a two-letter language code, then number and rarity; the pictogram expansion symbol is gone.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | silver-grey from 2023, about 2.4 mm; the yellow ring is gone | - | typed |
| 3 | Type-coloured frame plate (`frame_plate`) | frame plate | 2.4 | 2.3 | 57.9 | 83.2 | the Pokemon's type by colour and texture; flat field, every other element sits on it | - | edge |
| 4 | Stage label tab (`stage_badge`) | text | 1.0 | 3.0 | 12.5 | 4.6 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | ink |
| 5 | HP value (`hp_value`) | text | 47.6 | 3.5 | 6.9 | 3.8 | hit points | bold condensed numerals, right-aligned against the type symbol | ink |
| 6 | Type symbol (`type_icon`) | icon | 55.3 | 3.7 | 4.3 | 4.3 | the Pokemon's energy type | - | typed |
| 7 | Card name (`name`) | text | 12.9 | 3.8 | 23.6 | 2.9 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 8 | HP label (`hp_label`) | text | 43.2 | 5.9 | 3.5 | 1.3 | labels the number that follows | tiny bold caps | ink |
| 9 | Previous-stage portrait (`evo_inset`) | art window | 1.0 | 7.4 | 11.8 | 9.6 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | ink |
| 10 | Silver bevel around the art window (`art_frame`) | frame plate | 4.9 | 8.1 | 53.7 | 33.5 | frames the illustration | - | edge |
| 11 | Evolves-from line (`evolves_from`) | text | 12.3 | 8.4 | 19.5 | 1.9 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | ink |
| 12 | Art window (`art`) | art window | 4.9 | 8.8 | 53.4 | 32.8 | the illustration, landscape, clipped by the window | - | edge |
| 13 | Species strip (`dex_strip`) | frame plate | 4.9 | 41.8 | 53.8 | 2.5 | silver strip closing the art window | - | typed |
| 14 | Species line (`dex_text`) | text | 15.4 | 42.5 | 31.7 | 1.8 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 15 | Attack 1 name (`atk1_name`) | text | 20.3 | 51.3 | 13.5 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 16 | Attack 1 damage (`atk1_damage`) | text | 54.4 | 51.4 | 3.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 17 | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 51.5 | 2.1 | 2.4 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 18 | Attack effect text (`atk1_text`) | text | 5.1 | 55.2 | 52.8 | 4.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 19 | Attack 2 cost (`atk2_cost`) | icon | 5.0 | 64.5 | 2.4 | 2.7 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 20 | Attack 2 name (`atk2_name`) | text | 20.5 | 64.5 | 15.9 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 21 | Attack 2 damage (`atk2_damage`) | text | 53.3 | 64.5 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 22 | Pair of silver rules around the stat row (`stat_rules`) | frame plate | 3.3 | 75.2 | 57.0 | 3.4 | two thin silver rules above and below weakness, resistance and retreat, with a slanted step between resistance and retreat; replaces the chrome pills of 2020-2022 | - | typed |
| 23 | Resistance value (`resistance_value`) | icon | 30.1 | 75.8 | 4.5 | 2.4 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 24 | Weakness value (`weakness_value`) | icon | 10.6 | 75.9 | 4.8 | 2.2 | type symbol and multiplier | type disc plus bold numerals | ink |
| 25 | Retreat cost (`retreat_value`) | icon | 45.3 | 76.0 | 2.1 | 2.1 | retreat cost as Colorless symbols | row of type discs | ink |
| 26 | Weakness label (`weakness_label`) | text | 3.5 | 76.5 | 7.0 | 1.2 | labels the weakness | small bold lowercase sans | ink |
| 27 | Resistance label (`resistance_label`) | text | 19.6 | 76.5 | 6.2 | 1.0 | labels the resistance | small bold lowercase sans | ink |
| 28 | Retreat label (`retreat_label`) | text | 39.1 | 76.7 | 4.4 | 0.9 | labels the retreat cost | small bold lowercase sans | ink |
| 29 | Pokedex entry (`flavor_text`) | text | 28.2 | 79.8 | 30.7 | 5.2 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 30 | Illustrator credit (`illustrator`) | text | 3.9 | 80.9 | 13.0 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | ink |
| 31 | Set code and language box (`set_code`) | text | 5.8 | 82.6 | 4.0 | 2.2 | three-letter expansion code (SVI, TEF, MEG ...) followed by a two-letter language code (EN) in smaller letters; replaces the pictogram expansion symbol | condensed bold caps, white reversed out of a black rounded box | ink |
| 32 | Regulation mark (`regulation_mark`) | icon | 4.0 | 82.7 | 1.2 | 2.0 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (G 2023, H 2024, I 2025) in a white rounded box; now the first item of the line | bold sans capital, black in a white box with a black keyline | ink |
| 33 | Rarity mark (`rarity_mark`) | icon | 17.7 | 83.5 | 1.3 | 1.3 | rarity: circle, diamond, one star; two stars double rare; gold or silver stars on the special rarities | small glyphs after the number | ink |
| 34 | Collector number (`collector_no`) | text | 10.6 | 83.7 | 6.4 | 1.1 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | ink |
| 35 | Copyright line (`copyright`) | text | 18.7 | 86.2 | 25.4 | 0.8 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | ink |

### SV-02  Pokemon ex, double rare (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-02.svg)

- Specimen: scan `sv1-86_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-86` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/ex; rarity Double Rare; regulationMark G.
- Art and frame: Bleed behind the frame inside the silver ring.
- Legibility: Black text on a translucent type tint (no keyline on this print); rule box black on silver.
- Changed from SWSH-02: Lower-case ex logo; name on a type-colour bar that ends in a silver swoosh; rule box capsule at the foot right; two black stars.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | silver-grey from 2023, about 2.4 mm; the yellow ring is gone | - | typed |
| 3 | Type tint under the text (`frame_plate`) | frame plate | 2.4 | 2.3 | 58.0 | 83.2 | what is left of the type plate: name bar in the type colour and a translucent tint behind the text | - | typed |
| 4 | Illustration behind the frame (`art`) | full-bleed art | 2.4 | 2.3 | 58.0 | 73.0 | 3D-rendered Pokemon that breaks out over the whole upper card | - | typed |
| 5 | Type-coloured name bar with silver swoosh (`name_bar`) | frame plate | 4.5 | 2.6 | 41.5 | 7.4 | the name sits on a type-colour bar that ends in a silver swoosh before the HP | - | typed |
| 6 | Stage label tab (`stage_badge`) | text | 1.3 | 2.8 | 9.0 | 2.6 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | typed |
| 7 | ex logo (`name_suffix`) | icon | 30.0 | 3.5 | 6.6 | 3.9 | mechanic mark: Pokemon ex (part of the card name) | lower-case italic chrome letters with a teal edge, set tight against the name | typed |
| 8 | Card name (`name`) | text | 12.2 | 3.7 | 17.9 | 3.0 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 9 | Type symbol (`type_icon`) | icon | 55.1 | 3.7 | 4.9 | 4.9 | the Pokemon's energy type | - | typed |
| 10 | HP value (`hp_value`) | text | 47.1 | 3.9 | 7.6 | 3.9 | hit points | bold condensed numerals, right-aligned against the type symbol | typed |
| 11 | HP label (`hp_label`) | text | 44.6 | 5.9 | 2.4 | 1.5 | labels the number that follows | tiny bold caps | typed |
| 12 | Previous-stage portrait (`evo_inset`) | art window | 2.0 | 6.2 | 8.5 | 8.5 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | typed |
| 13 | Evolves-from line (`evolves_from`) | text | 12.1 | 8.6 | 13.0 | 1.4 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | typed |
| 14 | Ability label plate (`ability_label`) | icon | 5.1 | 47.7 | 13.9 | 2.3 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 15 | Ability name (`ability_name`) | text | 20.5 | 47.8 | 21.6 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 16 | Ability effect text (`ability_text`) | text | 5.1 | 51.7 | 52.8 | 12.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 17 | Attack 1 name (`atk1_name`) | text | 20.5 | 66.0 | 17.1 | 2.5 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 18 | Attack 1 damage (`atk1_damage`) | text | 53.3 | 66.1 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 19 | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 66.4 | 6.4 | 2.0 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 20 | Attack effect text (`atk1_text`) | text | 5.1 | 69.9 | 47.6 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 21 | Pair of silver rules around the stat row (`stat_rules`) | frame plate | 3.3 | 75.2 | 57.0 | 3.4 | two thin silver rules above and below weakness, resistance and retreat, with a slanted step between resistance and retreat; replaces the chrome pills of 2020-2022 | - | typed |
| 22 | Retreat cost (`retreat_value`) | icon | 45.4 | 75.8 | 10.7 | 2.5 | retreat cost as Colorless symbols | row of type discs | ink |
| 23 | Weakness value (`weakness_value`) | icon | 10.6 | 76.0 | 4.8 | 2.1 | type symbol and multiplier | type disc plus bold numerals | ink |
| 24 | Resistance value (`resistance_value`) | icon | 27.2 | 76.0 | 7.5 | 2.2 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | ink |
| 25 | Weakness label (`weakness_label`) | text | 3.5 | 76.5 | 7.0 | 1.2 | labels the weakness | small bold lowercase sans | matched |
| 26 | Resistance label (`resistance_label`) | text | 19.6 | 76.5 | 6.2 | 1.0 | labels the resistance | small bold lowercase sans | matched |
| 27 | Retreat label (`retreat_label`) | text | 39.1 | 76.7 | 4.4 | 0.9 | labels the retreat cost | small bold lowercase sans | matched |
| 28 | Rule box (`rule_box`) | frame plate | 21.4 | 78.7 | 39.4 | 6.4 | holds the prize rule; replaces the Pokedex entry; silver capsule that hangs over the right border | - | typed |
| 29 | Rule box title (`rule_box_title`) | text | 25.2 | 79.4 | 13.4 | 1.8 | names the rule (Pokemon ex rule) | small bold italic sans, white on a black tab with a teal stripe | typed |
| 30 | Rule box text (`rule_box_text`) | text | 24.0 | 80.2 | 34.4 | 3.7 | the rule: the opponent takes 2 Prize cards (3 for a Mega Evolution ex) | tiny bold sans, black on silver, two lines wrapped around the title tab | typed |
| 31 | Illustrator credit (`illustrator`) | text | 3.4 | 80.4 | 17.6 | 2.0 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | typed |
| 32 | Regulation mark (`regulation_mark`) | icon | 3.8 | 82.8 | 1.5 | 2.2 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (G 2023, H 2024, I 2025) in a white rounded box; now the first item of the line | bold sans capital, black in a white box with a black keyline | typed |
| 33 | Set code and language box (`set_code`) | text | 5.8 | 82.8 | 3.8 | 2.2 | three-letter expansion code (SVI, TEF, MEG ...) followed by a two-letter language code (EN) in smaller letters; replaces the pictogram expansion symbol | condensed bold caps, white reversed out of a black rounded box | typed |
| 34 | Rarity mark (`rarity_mark`) | icon | 17.4 | 82.9 | 3.2 | 2.2 | rarity: two black stars double rare; two silver stars ultra rare; one gold star illustration rare; two gold stars special illustration rare; three gold stars hyper rare | small glyphs after the number | typed |
| 35 | Collector number (`collector_no`) | text | 10.3 | 83.0 | 6.6 | 1.8 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | typed |
| 36 | Copyright line (`copyright`) | text | 18.6 | 86.0 | 25.4 | 1.0 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | typed |

### SV-03  Tera Pokemon ex (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-03.svg)

- Specimen: scan `sv1-32_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-32` (read 2026-12-31): supertype Pokémon; subtypes Stage 1/Tera/ex; rarity Double Rare; regulationMark G.
- Art and frame: Bleed over the frame: the crystal figure and sparkles cross the ring.
- Legibility: As SV-02.
- Changed from SV-02: Tera label under the HP and a rule capsule across the top of the art (y 10.3 to 14.2).

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Crystallised illustration behind the frame (`art`) | full-bleed art | 0.0 | 0.0 | 63.0 | 75.0 | the Pokemon rendered as faceted crystal wearing its Tera crown; sparkles run over the border | - | typed |
| 2 | moved | ex logo (`name_suffix`) | icon | 28.3 | 3.5 | 6.9 | 3.9 | mechanic mark: Pokemon ex (part of the card name) | lower-case italic chrome letters with a teal edge, set tight against the name | typed |
| 3 | new | Tera label (`tera_label`) | text | 44.0 | 8.7 | 6.8 | 1.5 | mechanic mark: Terastal Pokemon | blue italic caps with a white keyline, under the HP | typed |
| 4 | new | Tera rule strip (`tera_rule_strip`) | frame plate | 11.0 | 10.3 | 47.0 | 3.9 | pearl capsule across the top of the art that carries the bench-protection rule | - | typed |
| 5 | new | Tera rule text (`tera_rule_text`) | text | 13.0 | 10.9 | 39.5 | 2.9 | the rule every Tera Pokemon ex has | tiny bold sans, black, two lines | typed |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 51.3 | 16.7 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 cost (`atk1_cost`) | icon | 4.7 | 51.4 | 2.7 | 2.6 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 8 | row | Attack 1 damage (`atk1_damage`) | text | 54.5 | 51.4 | 5.0 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 9 | row | Attack effect text (`atk1_text`) | text | 5.1 | 55.2 | 52.8 | 4.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 10 | new | Attack 2 cost (`atk2_cost`) | icon | 5.0 | 62.0 | 2.5 | 2.6 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 11 | new | Attack 2 name (`atk2_name`) | text | 20.5 | 62.0 | 16.7 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 12 | new | Attack 2 damage (`atk2_damage`) | text | 52.8 | 62.0 | 5.1 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 13 | new | Attack effect text (`atk2_text`) | text | 5.2 | 65.7 | 37.1 | 2.2 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |

- Same place as on SV-02 (within 0.5 mm, same meaning), 27 elements: `stock`, `border`, `frame_plate`, `name_bar`, `stage_badge`, `name`, `type_icon`, `hp_value`, `hp_label`, `evo_inset`, `evolves_from`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: `ability_label`, `ability_name`, `ability_text`.

### SV-04  Ultra rare Pokemon ex, full art (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-04.svg)

- Specimen: scan `sv1-228_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-228` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/ex; rarity Ultra Rare; regulationMark G.
- Art and frame: Full bleed with floating text inside the silver ring.
- Legibility: Black text with a white keyline.
- Changed from SV-02: Same card text as SV-02: the Ability name and the attack name correlate at 0.0 mm with sv1-86 (section 12), and the rows listed are carried from that sheet. Two silver stars.

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed etched illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | line-art Pokemon on a patterned type-colour field with etched texture, edge to edge inside the silver ring | - | typed |
| 2 | row | Ability label plate (`ability_label`) | icon | 5.1 | 47.7 | 13.9 | 2.3 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | inh sv1-86 |
| 3 | row | Ability name (`ability_name`) | text | 20.5 | 47.8 | 21.6 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | matched |
| 4 | row | Ability effect text (`ability_text`) | text | 5.1 | 51.7 | 52.8 | 12.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sv1-86 |
| 5 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 66.0 | 17.1 | 2.5 | attack name | bold condensed sans, black; left edge on a fixed tab | matched |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 53.3 | 66.1 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh sv1-86 |
| 7 | row | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 66.4 | 6.4 | 2.0 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | inh sv1-86 |
| 8 | row | Attack effect text (`atk1_text`) | text | 5.1 | 69.9 | 47.6 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sv1-86 |

- Same place as on SV-02 (within 0.5 mm, same meaning), 28 elements: `stock`, `border`, `frame_plate`, `name_bar`, `stage_badge`, `name_suffix`, `name`, `type_icon`, `hp_value`, `hp_label`, `evo_inset`, `evolves_from`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: none.

### SV-05  Special illustration rare Pokemon ex (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-05.svg)

- Specimen: scan `sv1-245_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-245` (read 2026-12-31): supertype Pokémon; subtypes Stage 2/ex; rarity Special Illustration Rare; regulationMark G.
- Art and frame: Full bleed with floating text; a painted scene.
- Legibility: Black text with a white keyline; name bar and stat rules reduced to thin translucent overlays.
- Changed from SV-04: Art direction and two gold stars. Same card text as SV-02: rows carried from that sheet after the Ability name and the attack name correlated at 0.0 mm.

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Full-bleed scene illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | a painted scene by a named artist; all text floats with a white keyline; the name bar and stat rules are thin translucent overlays | - | typed |
| 2 | row | Ability label plate (`ability_label`) | icon | 5.1 | 47.7 | 13.9 | 2.3 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | inh sv1-86 |
| 3 | row | Ability name (`ability_name`) | text | 20.5 | 47.8 | 21.6 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | matched |
| 4 | row | Ability effect text (`ability_text`) | text | 5.1 | 51.7 | 52.8 | 12.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sv1-86 |
| 5 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 66.0 | 17.1 | 2.5 | attack name | bold condensed sans, black; left edge on a fixed tab | matched |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 53.3 | 66.1 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh sv1-86 |
| 7 | row | Attack 1 cost (`atk1_cost`) | icon | 4.8 | 66.4 | 6.4 | 2.0 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | inh sv1-86 |
| 8 | row | Attack effect text (`atk1_text`) | text | 5.1 | 69.9 | 47.6 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | inh sv1-86 |

- Same place as on SV-02 (within 0.5 mm, same meaning), 27 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `name`, `name_suffix`, `type_icon`, `hp_value`, `hp_label`, `evo_inset`, `evolves_from`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: `name_bar`.

### SV-06  Hyper rare Pokemon ex, gold (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-06.svg)

- Specimen: scan `sv1-253_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-253` (read 2026-12-31): supertype Pokémon; subtypes Basic/ex; rarity Hyper Rare; regulationMark G.
- Art and frame: Full bleed with floating text; gold field.
- Legibility: Black text with a white keyline.
- Changed from SV-04: Ring, frame lines and rule box in gold; three gold stars. Attack rows not separated by the tool.

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Gold border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | hyper rare treatment: ring, frame lines and rule box are gold | - | typed |
| 2 | moved | Full-bleed gold illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the Pokemon in full colour line art on an etched gold field | - | typed |
| 3 | moved | ex logo (`name_suffix`) | icon | 29.2 | 3.5 | 6.6 | 3.9 | mechanic mark: Pokemon ex (part of the card name) | lower-case italic chrome letters with a teal edge, set tight against the name | typed |

- Same place as on SV-02 (within 0.5 mm, same meaning), 23 elements: `stock`, `frame_plate`, `stage_badge`, `name`, `type_icon`, `hp_value`, `hp_label`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: `name_bar`, `evo_inset`, `evolves_from`. The Ability and attack rows exist on this card, but the tool could not separate them on its textured art; they are not listed.

### SV-07  Illustration rare (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-07.svg)

- Specimen: scan `sv1-209_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-209` (read 2026-12-31): supertype Pokémon; subtypes Stage 2; rarity Illustration Rare; regulationMark G.
- Art and frame: Full bleed with floating text inside the silver ring, on a card that is not an ex.
- Legibility: Black text with a white keyline.
- Changed from SV-01: No plate, no window, no species strip; keeps the Pokedex entry (there is no rule box to displace it); one gold star.

Difference sheet against SV-01 (`sv1-15`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | No plate: art fills the frame (`frame_plate`) | frame plate | 2.4 | 2.3 | 58.0 | 83.2 | the type plate is gone; only the silver ring, the name-row swoosh and the stat rules remain | - | typed |
| 2 | moved | Full-bleed scene illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | a painted scene inside the silver ring; a regular (non-ex) card, so it keeps the Pokedex entry | - | typed |
| 3 | new | Ability name (`ability_name`) | text | 20.5 | 47.8 | 24.1 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 4 | new | Ability label plate (`ability_label`) | icon | 7.6 | 48.1 | 8.8 | 1.9 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 5 | new | Ability effect text (`ability_text`) | text | 5.1 | 51.2 | 52.7 | 7.4 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 63.6 | 16.5 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 52.9 | 63.6 | 5.1 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | row | Attack 1 cost (`atk1_cost`) | icon | 5.2 | 64.0 | 5.5 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | row | Attack effect text (`atk1_text`) | text | 5.2 | 67.5 | 35.1 | 4.8 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 10 | restyled | Retreat cost (`retreat_value`) | icon | 45.0 | 76.0 | 13.5 | 2.3 | retreat cost as Colorless symbols (the tool found no symbol on this art: a retreat cost of zero or a miss; the box is the slot of SV-02) | row of type discs | typed |
| 11 | row | Pokedex entry (`flavor_text`) | text | 27.0 | 80.6 | 32.2 | 3.4 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 12 | moved | Collector number (`collector_no`) | text | 10.3 | 83.0 | 6.6 | 1.8 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | typed |
| 13 | restyled | Rarity mark (`rarity_mark`) | icon | 17.4 | 83.0 | 1.5 | 1.5 | rarity: one gold star (illustration rare) | small glyphs after the number | typed |

- Same place as on SV-01 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `stage_badge`, `hp_value`, `type_icon`, `name`, `hp_label`, `evo_inset`, `evolves_from`, `stat_rules`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `regulation_mark`, `set_code`, `copyright`.
- On SV-01 but not on this card: `art_frame`, `dex_strip`, `atk2_cost`, `atk2_name`, `atk2_damage`, `dex_text`.

### SV-08  Stellar Tera Pokemon ex (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-08.svg)

- Specimen: scan `sv7-128_hires.png` (1423 x 1984 px), looked at and measured. API row `sv7-128` (read 2026-12-31): supertype Pokémon; subtypes Basic/Tera/ex; rarity Double Rare; regulationMark H.
- Art and frame: Bleed over the frame; the ring area is filled with multicolour crystal.
- Legibility: Black text on a pale tint.
- Changed from SV-03: As SV-03 with rainbow crystal; scan is 1423 x 1984 px.

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | No flat ring: rainbow crystal field to the trim (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Stellar treatment: the border area is filled with multicolour crystal facets | - | typed |
| 2 | moved | Crystallised illustration behind the frame (`art`) | full-bleed art | 0.0 | 0.0 | 63.0 | 75.0 | the Pokemon as rainbow crystal; attacks may need three different energy types | - | typed |
| 3 | new | Tera label (`tera_label`) | text | 44.0 | 8.7 | 6.8 | 1.5 | mechanic mark: Terastal Pokemon | blue italic caps with a white keyline, under the HP | typed |
| 4 | new | Tera rule strip (`tera_rule_strip`) | frame plate | 11.0 | 10.3 | 47.0 | 3.9 | pearl capsule across the top of the art that carries the bench-protection rule | - | typed |
| 5 | new | Tera rule text (`tera_rule_text`) | text | 13.0 | 10.9 | 39.5 | 2.9 | the rule every Tera Pokemon ex has | tiny bold sans, black, two lines | typed |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 49.7 | 23.4 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 54.8 | 49.7 | 5.0 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | row | Attack 1 cost (`atk1_cost`) | icon | 5.0 | 49.9 | 2.0 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | row | Attack effect text (`atk1_text`) | text | 5.0 | 53.5 | 53.1 | 6.5 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 10 | new | Attack 2 name (`atk2_name`) | text | 20.4 | 62.9 | 14.9 | 3.2 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 11 | new | Attack 2 damage (`atk2_damage`) | text | 53.5 | 62.9 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 12 | new | Attack 2 cost (`atk2_cost`) | icon | 4.9 | 63.0 | 2.4 | 2.6 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 13 | new | Attack effect text (`atk2_text`) | text | 5.0 | 66.8 | 53.0 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |

- Same place as on SV-02 (within 0.5 mm, same meaning), 25 elements: `stock`, `frame_plate`, `name_bar`, `stage_badge`, `name_suffix`, `name`, `type_icon`, `hp_value`, `hp_label`, `stat_rules`, `resistance_value`, `retreat_value`, `weakness_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`.

### SV-09  Ancient Pokemon, regular (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-09.svg)

- Specimen: scan `sv5-78_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-78` (read 2026-12-31): supertype Pokémon; subtypes Basic/Ancient; rarity Rare; regulationMark H.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window. A plaque with the word Ancient hangs over the top-right corner of the window.
- Legibility: Black text on a rough parchment-textured plate.
- Changed from SV-01: Tag plaque and plate texture.

Difference sheet against SV-01 (`sv1-15`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | new | Ancient tag (`era_tag`) | icon | 42.0 | 12.0 | 18.0 | 4.2 | Paradox group: Ancient or Future; cards and Trainers refer to it by name | sculpted lettering (stone for Ancient, chrome techno for Future) on a plaque hanging over the top-right of the art | typed |
| 2 | moved | Species line (`dex_text`) | text | 16.6 | 42.5 | 37.4 | 2.1 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 3 | new | Ability name (`ability_name`) | text | 20.5 | 47.7 | 25.6 | 3.2 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 4 | new | Ability label plate (`ability_label`) | icon | 5.3 | 47.8 | 13.8 | 2.2 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 5 | new | Ability effect text (`ability_text`) | text | 5.1 | 51.7 | 52.9 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 61.1 | 11.1 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | row | Attack 1 damage (`atk1_damage`) | text | 54.6 | 61.1 | 3.4 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 8 | row | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 61.3 | 2.1 | 2.3 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | row | Attack effect text (`atk1_text`) | text | 5.2 | 64.9 | 52.7 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 10 | row | Pokedex entry (`flavor_text`) | text | 24.5 | 79.3 | 34.6 | 5.6 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |

- Same place as on SV-01 (within 0.5 mm, same meaning), 24 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `hp_value`, `type_icon`, `name`, `hp_label`, `art_frame`, `art`, `dex_strip`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-01 but not on this card: `evo_inset`, `evolves_from`, `atk2_cost`, `atk2_name`, `atk2_damage`.

### SV-10  Future Pokemon, regular (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-10.svg)

- Specimen: scan `sv5-62_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-62` (read 2026-12-31): supertype Pokémon; subtypes Basic/Future; rarity Rare; regulationMark H.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window. A plaque with the word Future hangs over the top-right corner.
- Legibility: Black text on the plate; the right part of the plate is a black dot-matrix field, where text switches to white.
- Changed from SV-01: Tag plaque and plate texture. The tool merged the attack rows into one block on this plate, and the dark dot-matrix field inflates the ink boxes of HP and retreat by up to 1.5 mm.

Difference sheet against SV-01 (`sv1-15`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | HP value (`hp_value`) | text | 45.9 | 3.2 | 9.1 | 5.0 | hit points | bold condensed numerals, right-aligned against the type symbol | ink |
| 2 | moved | Card name (`name`) | text | 12.9 | 3.8 | 30.0 | 4.2 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 3 | moved | HP label (`hp_label`) | text | 43.0 | 4.5 | 2.9 | 3.7 | labels the number that follows | tiny bold caps | ink |
| 4 | new | Future tag (`era_tag`) | icon | 43.0 | 12.0 | 17.5 | 4.2 | Paradox group: Ancient or Future; cards and Trainers refer to it by name | sculpted lettering (stone for Ancient, chrome techno for Future) on a plaque hanging over the top-right of the art | typed |
| 5 | moved | Species line (`dex_text`) | text | 16.4 | 42.5 | 37.6 | 2.1 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 6 | new | Attack effect text (`text1`) | text | 5.2 | 46.3 | 48.8 | 28.4 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 7 | moved | Retreat label (`retreat_label`) | text | 39.3 | 76.0 | 5.2 | 2.2 | labels the retreat cost | small bold lowercase sans | ink |
| 8 | row | Pokedex entry (`flavor_text`) | text | 24.5 | 79.3 | 35.0 | 5.6 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | typed |

- Same place as on SV-01 (within 0.5 mm, same meaning), 20 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `art_frame`, `art`, `dex_strip`, `stat_rules`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-01 but not on this card: `evo_inset`, `evolves_from`, `atk1_cost`, `atk1_name`, `atk1_damage`, `atk1_text`, `atk2_cost`, `atk2_name`, `atk2_damage`.

### SV-11  Ancient Pokemon ex (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-11.svg)

- Specimen: scan `sv5-38_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-38` (read 2026-12-31): supertype Pokémon; subtypes Basic/ex/Ancient; rarity Double Rare; regulationMark H.
- Art and frame: Bleed behind the frame, as SV-02.
- Legibility: As SV-02.
- Changed from SV-02: Ancient plaque under the HP.

Difference sheet against SV-02 (`sv1-86`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Illustration behind the frame (`art`) | full-bleed art | 2.4 | 2.3 | 58.0 | 73.0 | as Pokemon ex | - | typed |
| 2 | moved | ex logo (`name_suffix`) | icon | 33.2 | 3.5 | 6.6 | 3.9 | mechanic mark: Pokemon ex (part of the card name) | lower-case italic chrome letters with a teal edge, set tight against the name | typed |
| 3 | new | Ancient tag (`era_tag`) | icon | 42.0 | 9.7 | 17.5 | 3.9 | Paradox group: Ancient or Future; cards and Trainers refer to it by name | sculpted lettering (stone for Ancient, chrome techno for Future) on a plaque hanging over the top-right of the art | typed |
| 4 | row | Attack 1 cost (`atk1_cost`) | icon | 4.9 | 51.3 | 6.0 | 2.9 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 5 | row | Attack 1 name (`atk1_name`) | text | 20.6 | 51.4 | 13.2 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 54.7 | 51.4 | 3.4 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 7 | new | Attack 2 cost (`atk2_cost`) | icon | 4.9 | 59.5 | 6.4 | 2.9 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 8 | new | Attack 2 name (`atk2_name`) | text | 20.5 | 59.6 | 13.7 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 9 | new | Attack 2 damage (`atk2_damage`) | text | 52.9 | 59.6 | 5.1 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 10 | new | Attack effect text (`atk2_text`) | text | 5.1 | 63.3 | 52.9 | 4.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |

- Same place as on SV-02 (within 0.5 mm, same meaning), 25 elements: `stock`, `border`, `frame_plate`, `name_bar`, `stage_badge`, `type_icon`, `name`, `hp_value`, `hp_label`, `stat_rules`, `retreat_value`, `weakness_value`, `resistance_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `rule_box_title`, `rule_box_text`, `illustrator`, `regulation_mark`, `set_code`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-02 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`, `atk1_text`.

### SV-12  Trainer: Item (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-12.svg)

- Specimen: scan `sv1-181_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-181` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Uncommon; regulationMark G.
- Art and frame: Window, as SWSH-11.
- Legibility: Black text on brushed silver.
- Changed from SWSH-11: The class band is mirrored: subclass word at the left, TRAINER at the right. Foot as on SV Pokemon.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | about 2.4 mm; the header band overlaps the top of it | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for the card class; wider than the frame plate, it hangs over the border left and right | - | typed |
| 4 | TRAINER wordmark (`class_banner`) | text | 40.3 | 3.1 | 20.3 | 2.5 | card class: Trainer | italic wide caps, grey with a white edge, now at the right end of the band | ink |
| 5 | Subclass label (`subclass_label`) | text | 4.0 | 3.3 | 6.4 | 1.5 | Item (blue), Supporter (orange), Stadium (green), Pokemon Tool (purple): the Tool is its own subclass from 2023 | small italic sans in the subclass colour, now at the left end of the band | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name, full width of the frame | - | typed |
| 7 | Card name (`name`) | text | 4.2 | 7.3 | 15.9 | 2.9 | the card's name | bold humanist sans, black, left-aligned | ink |
| 8 | Art frame (`art_frame`) | frame plate | 2.7 | 11.9 | 57.9 | 34.2 | white-and-colour pinstripe margins left and right of the art carry the subclass colour | - | typed |
| 9 | Art window (`art`) | art window | 5.0 | 12.4 | 53.3 | 33.7 | the illustration, landscape, clipped by the window | - | edge |
| 10 | Brushed-silver text panel (`text_panel`) | frame plate | 3.6 | 45.8 | 55.6 | 33.2 | carrier for the rules text; its bottom edge steps up at x 20 where the rule tab sits | - | profile+typed |
| 11 | Rules text (`rules_text`) | text | 6.0 | 57.6 | 51.0 | 5.1 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 12 | Subclass rule pill (`class_rule_strip`) | frame plate | 21.0 | 78.3 | 39.5 | 6.7 | rounded pill in the subclass colour at the bottom right, hanging over the right border | - | typed |
| 13 | Brushed-silver foot band under the panel (`foot_band`) | frame plate | 2.4 | 79.0 | 58.2 | 6.5 | carrier for the foot block and the rule tab | - | typed |
| 14 | Subclass rule text (`class_rule_text`) | text | 23.5 | 79.1 | 35.1 | 5.3 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | ink |
| 15 | Illustrator credit (`illustrator`) | text | 3.9 | 80.9 | 10.5 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | ink |
| 16 | Set code and language box (`set_code`) | text | 5.8 | 82.6 | 4.0 | 2.2 | three-letter expansion code (SVI, TEF, MEG ...) followed by a two-letter language code (EN) in smaller letters; replaces the pictogram expansion symbol | condensed bold caps, white reversed out of a black rounded box | ink |
| 17 | Regulation mark (`regulation_mark`) | icon | 4.0 | 82.7 | 1.3 | 2.2 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (G 2023, H 2024, I 2025) in a white rounded box; now the first item of the line | bold sans capital, black in a white box with a black keyline | ink |
| 18 | Rarity mark (`rarity_mark`) | icon | 17.7 | 83.4 | 1.4 | 1.4 | rarity: circle, diamond, one star; two stars double rare; gold or silver stars on the special rarities | small glyphs after the number | ink |
| 19 | Collector number (`collector_no`) | text | 10.7 | 83.7 | 6.2 | 1.1 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | ink |
| 20 | Copyright line (`copyright`) | text | 18.7 | 86.2 | 25.4 | 0.8 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | ink |

### SV-13  Trainer: Supporter (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-13.svg)

- Specimen: scan `sv1-166_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-166` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Uncommon; regulationMark G.
- Art and frame: As SV-12.
- Legibility: As SV-12.
- Changed from SV-12: Subclass colour orange.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 6.0 | 57.6 | 51.0 | 8.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SV-12 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `foot_band`, `class_rule_text`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-12 but not on this card: none.

### SV-14  Trainer: Stadium (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-14.svg)

- Specimen: scan `sv1-178_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-178` (read 2026-12-31): supertype Trainer; subtypes Stadium; rarity Uncommon; regulationMark G.
- Art and frame: As SV-12.
- Legibility: As SV-12.
- Changed from SV-12: Subclass colour green; three-line rule in the pill.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 6.0 | 55.8 | 51.0 | 10.6 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SV-12 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `class_rule_text`, `foot_band`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-12 but not on this card: none.

### SV-15  Trainer: Pokemon Tool (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-15.svg)

- Specimen: scan `sv1-169_hires.png` (734 x 1024 px), looked at and measured. API row `sv1-169` (read 2026-12-31): supertype Trainer; subtypes Pokémon Tool; rarity Uncommon; regulationMark G.
- Art and frame: As SV-12.
- Legibility: As SV-12.
- Changed from SV-12: Pokemon Tool is printed as its own subclass (purple) and the Tool strip under the art is gone; the attach rule moves into the pill.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Subclass label (`subclass_label`) | text | 10.9 | 3.4 | 11.7 | 1.4 | Item (blue), Supporter (orange), Stadium (green), Pokemon Tool (purple): the Tool is its own subclass from 2023 | small italic sans in the subclass colour, now at the left end of the band | ink |
| 2 | moved | Art window (`art`) | art window | 5.0 | 12.4 | 52.9 | 33.0 | the illustration, landscape, clipped by the window | - | edge |
| 3 | row | Rules text (`rules_text`) | text | 6.0 | 55.9 | 51.0 | 11.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SV-12 (within 0.5 mm, same meaning), 17 elements: `stock`, `border`, `header_band`, `class_banner`, `name_bar`, `name`, `art_frame`, `text_panel`, `class_rule_strip`, `class_rule_text`, `foot_band`, `illustrator`, `set_code`, `regulation_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SV-12 but not on this card: none.

### SV-16  ACE SPEC Trainer (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-16.svg)

- Specimen: scan `sv5-153_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-153` (read 2026-12-31): supertype Trainer; subtypes Item/ACE SPEC; rarity ACE SPEC Rare; regulationMark H.
- Art and frame: Window, as SV-12.
- Legibility: White name and white rules text on magenta.
- Changed from SV-12 and BW-10: Magenta ring and text field; rotated ACE SPEC wordmarks (upper right, lower left) and a cyan rule capsule on the right edge: the 2012 device with new colours; pink star.

Difference sheet against SV-12 (`sv1-181`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Magenta border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ACE SPEC treatment (2024): the ring and the text field are hot magenta instead of silver | - | typed |
| 2 | moved | Art window (`art`) | art window | 5.0 | 12.5 | 52.3 | 33.4 | the illustration, landscape, clipped by the window | - | edge |
| 3 | new | ACE SPEC wordmark, right edge (`ace_wordmark_r`) | icon | 56.8 | 20.5 | 5.4 | 32.5 | class restriction: ACE SPEC (one per deck) | outlined italic block caps in cyan on magenta, rotated to read bottom-to-top, upper right edge | typed |
| 4 | new | ACE SPEC wordmark, left edge (`ace_wordmark_l`) | icon | 0.8 | 36.8 | 5.4 | 39.5 | same mark repeated on the lower left edge | as the right one | typed |
| 5 | moved | Magenta text field (`text_panel`) | frame plate | 5.0 | 46.1 | 52.9 | 32.7 | carrier for the rules text; magenta instead of brushed silver | - | typed |
| 6 | new | ACE SPEC rule capsule (`ace_rule_capsule`) | frame plate | 57.3 | 51.0 | 4.2 | 28.0 | cyan capsule on the lower right edge | - | typed |
| 7 | new | ACE SPEC rule text (`ace_rule_text`) | text | 57.8 | 53.0 | 3.2 | 22.0 | the one-per-deck rule | tiny sans, dark on cyan, rotated to read top-to-bottom | typed |
| 8 | row | Rules text (`rules_text`) | text | 7.6 | 57.5 | 47.4 | 5.1 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 9 | moved | Collector number (`collector_no`) | text | 10.3 | 83.0 | 6.6 | 1.8 | card number / printed set total, zero-padded to three digits | tiny bold italic numerals | typed |
| 10 | restyled | Rarity mark (`rarity_mark`) | icon | 17.4 | 83.0 | 1.6 | 1.6 | rarity: the ACE SPEC mark, a pink star | small glyphs after the number | typed |

- Same place as on SV-12 (within 0.5 mm, same meaning), 13 elements: `stock`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `class_rule_strip`, `class_rule_text`, `illustrator`, `regulation_mark`, `set_code`, `copyright`.
- On SV-12 but not on this card: `foot_band`.

### SV-17  ACE SPEC Special Energy (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-17.svg)

- Specimen: scan `sv5-162_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-162` (read 2026-12-31): supertype Energy; subtypes Special/ACE SPEC; rarity ACE SPEC Rare; regulationMark H.
- Art and frame: Window, as SV-19.
- Legibility: White text on magenta.
- Changed from SV-19: ACE SPEC marks as SV-16 on an Energy card.

Difference sheet against SV-19 (`sv5-161`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Magenta border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ACE SPEC treatment (2024): the ring and the text field are hot magenta instead of silver | - | typed |
| 2 | restyled | Provided-energy symbols (two) (`type_icon`) | icon | 51.4 | 6.8 | 8.8 | 4.6 | what the card provides, as two discs at the right end of the name band | - | typed |
| 3 | new | ACE SPEC wordmark, right edge (`ace_wordmark_r`) | icon | 56.8 | 20.5 | 5.4 | 32.5 | class restriction: ACE SPEC (one per deck) | outlined italic block caps in cyan on magenta, rotated to read bottom-to-top, upper right edge | typed |
| 4 | new | ACE SPEC wordmark, left edge (`ace_wordmark_l`) | icon | 0.8 | 36.8 | 5.4 | 39.5 | same mark repeated on the lower left edge | as the right one | typed |
| 5 | new | ACE SPEC rule capsule (`ace_rule_capsule`) | frame plate | 57.3 | 51.0 | 4.2 | 28.0 | cyan capsule on the lower right edge | - | typed |
| 6 | new | ACE SPEC rule text (`ace_rule_text`) | text | 57.8 | 53.0 | 3.2 | 22.0 | the one-per-deck rule | tiny sans, dark on cyan, rotated to read top-to-bottom | typed |
| 7 | restyled | Magenta text field (`text_panel`) | frame plate | 2.5 | 57.0 | 58.0 | 24.0 | carrier for the rules text; magenta | - | typed |
| 8 | row | Rules text (`rules_text`) | text | 7.6 | 62.3 | 45.5 | 13.7 | what the energy provides and its conditions | regular humanist sans, black | ink |
| 9 | restyled | Type symbols in the bottom-right corner (two) (`corner_type_icon`) | icon | 53.8 | 82.2 | 6.4 | 3.4 | repeats the provided type at the foot, so the type can be read from either end of a fanned or stacked card | - | typed |
| 10 | restyled | Rarity mark (`rarity_mark`) | icon | 17.4 | 83.0 | 1.6 | 1.6 | rarity: the ACE SPEC mark, a pink star | small glyph after the number | typed |
| 11 | moved | Copyright line (`copyright`) | text | 9.0 | 85.8 | 46.0 | 1.5 | copyright year and the four rights holders | tiny regular sans, centred on the border | ink |

- Same place as on SV-19 (within 0.5 mm, same meaning), 11 elements: `stock`, `header_band`, `subclass_label`, `class_banner`, `name_bar`, `name`, `art`, `foot_band`, `set_code`, `regulation_mark`, `collector_no`.
- On SV-19 but not on this card: none.

### SV-18  Basic Energy (2023)

[Labelled drawing: every measured box of this card, numbered](plates/SV-18.svg)

- Specimen: scan `sve-10_hires.png` (733 x 1024 px), looked at and measured. API row `sve-10` (read 2026-12-31): supertype Energy; subtypes Basic; rarity none; regulationMark none.
- Art and frame: Full field in the type colour with one large symbol.
- Legibility: Black name on the silver name band.
- Changed from SM-15: A basic Energy now has a printed name with the type symbol inside it, a subclass label, and the type symbol repeated in the bottom-right corner.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | about 2.4 mm; the header band overlaps the top of it | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for subclass and class, same band as the Trainer cards | - | typed |
| 4 | Basic Energy label (`subclass_label`) | text | 3.6 | 3.1 | 23.4 | 2.5 | subclass: Basic Energy or Special Energy | small italic sans, grey with a white edge, left end of the band | ink |
| 5 | ENERGY wordmark (`class_banner`) | text | 40.9 | 3.1 | 19.6 | 2.5 | card class: Energy | italic wide caps, grey with a white edge, right end of the band | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name | - | typed |
| 7 | Provided-energy symbol (`type_icon`) | icon | 55.6 | 6.8 | 4.7 | 4.7 | the type the card provides, as a disc at the right end of the name band | - | typed |
| 8 | Card name (`name`) | text | 4.3 | 7.0 | 27.5 | 4.1 | the card's name; from 2023 a basic Energy has a printed name with the type symbol inside it | bold humanist sans, black | ink |
| 9 | Type-colour field (`art`) | full-bleed art | 2.5 | 11.5 | 58.0 | 69.5 | faceted field in the type colour with a soft glow behind the symbol | - | typed |
| 10 | Large energy symbol (`energy_symbol`) | icon | 16.4 | 31.2 | 30.0 | 30.1 | the energy type as one large glossy disc | - | typed |
| 11 | Silver foot band (`foot_band`) | frame plate | 2.5 | 81.0 | 58.0 | 4.5 | carrier for the foot line | - | typed |
| 12 | Type symbol in the bottom-right corner (`corner_type_icon`) | icon | 56.0 | 82.0 | 4.0 | 4.0 | repeats the provided type at the foot, so the type can be read from either end of a fanned or stacked card | - | typed |
| 13 | Set code and language box (`set_code`) | text | 5.5 | 82.4 | 4.4 | 2.7 | expansion code and language | condensed bold caps, white on black | typed |
| 14 | Collector number (`collector_no`) | text | 10.5 | 83.7 | 2.7 | 1.1 | card number (a basic Energy of the SVE list carries no set total and no rarity mark) | tiny bold italic numerals | ink |
| 15 | Copyright line (`copyright`) | text | 18.7 | 86.2 | 25.4 | 0.8 | copyright year and the four rights holders | tiny regular sans, centred on the border | ink |

### SV-19  Special Energy (2024)

[Labelled drawing: every measured box of this card, numbered](plates/SV-19.svg)

- Specimen: scan `sv5-161_hires.png` (733 x 1024 px), looked at and measured. API row `sv5-161` (read 2026-12-31): supertype Energy; subtypes Special; rarity Uncommon; regulationMark H.
- Art and frame: Window: full-width art above a brushed panel.
- Legibility: Black text on brushed silver.
- Changed from SM-16: Class band mirrored as on Trainers; corner type symbol.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | about 2.4 mm; the header band overlaps the top of it | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for subclass and class, same band as the Trainer cards | - | typed |
| 4 | Special Energy label (`subclass_label`) | text | 3.7 | 3.1 | 23.3 | 2.5 | subclass: Basic Energy or Special Energy | small italic sans, grey with a white edge, left end of the band | ink |
| 5 | ENERGY wordmark (`class_banner`) | text | 40.9 | 3.1 | 19.0 | 2.5 | card class: Energy | italic wide caps, grey with a white edge, right end of the band | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name | - | typed |
| 7 | Provided-energy symbol (`type_icon`) | icon | 55.6 | 6.8 | 4.7 | 4.7 | the type the card provides, as a disc at the right end of the name band | - | typed |
| 8 | Card name (`name`) | text | 4.5 | 7.5 | 21.0 | 3.7 | the card's name; from 2023 a basic Energy has a printed name with the type symbol inside it | bold humanist sans, black | ink |
| 9 | Art window (`art`) | art window | 2.5 | 11.5 | 58.0 | 45.5 | the illustration, full frame width | - | typed |
| 10 | Brushed-silver text panel (`text_panel`) | frame plate | 2.5 | 57.0 | 58.0 | 24.0 | carrier for the rules text | - | typed |
| 11 | Rules text (`rules_text`) | text | 5.0 | 62.3 | 53.2 | 13.8 | what the energy provides and its conditions | regular humanist sans, black | ink |
| 12 | Silver foot band (`foot_band`) | frame plate | 2.5 | 81.0 | 58.0 | 4.5 | carrier for the foot line | - | typed |
| 13 | Type symbol in the bottom-right corner (`corner_type_icon`) | icon | 56.0 | 82.0 | 4.0 | 4.0 | repeats the provided type at the foot, so the type can be read from either end of a fanned or stacked card | - | typed |
| 14 | Set code and language box (`set_code`) | text | 5.5 | 82.4 | 4.4 | 2.7 | expansion code and language | condensed bold caps, white on black | typed |
| 15 | Regulation mark (`regulation_mark`) | icon | 3.4 | 82.5 | 2.1 | 2.7 | regulation block (from memory: used to tell which cards are legal in tournament play) letter | bold sans capital in a white box | typed |
| 16 | Rarity mark (`rarity_mark`) | icon | 17.6 | 83.0 | 1.4 | 1.4 | rarity: diamond (uncommon) | small glyph after the number | typed |
| 17 | Collector number (`collector_no`) | text | 10.7 | 83.4 | 8.2 | 1.4 | card number (a basic Energy of the SVE list carries no set total and no rarity mark) | tiny bold italic numerals | ink |
| 18 | Copyright line (`copyright`) | text | 18.7 | 86.1 | 25.4 | 0.9 | copyright year and the four rights holders | tiny regular sans, centred on the border | ink |

**Scarlet & Violet variants seen but not tabulated**: Future Pokemon ex sv5-25 (SV-11 with the Future plaque and a dot-matrix tint). Downloaded but not looked at, so not covered: ultra rare and special illustration rare Supporters (sv1-235, sv1-249), hyper rare Item and Energy (sv1-255, sv1-257). Not reached at all: shiny rares of Paldean Fates (sv4pt5), Trainer's Pokemon of Journey Together (sv9), the monochrome rares of Black Bolt and White Flare, and the Poke Ball and Master Ball pattern cards of Prismatic Evolutions.
