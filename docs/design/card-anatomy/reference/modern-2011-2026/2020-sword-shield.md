# Reference: the Sword & Shield series, 2020 to 2023

The 2017 skeleton with a new stat bar and a longer foot line, and the V classes, which change the name row, the border and the rule box.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 4. Sword & Shield series, 2020 to 2023

Sets (API row): `swsh1` Sword & Shield 2020-02-07 to `swsh12pt5` Crown Zenith 2023-01-20; Trainer Gallery subsets `swsh9tg` to `swsh12tg`, Galarian Gallery `swsh12pt5gg`, Shiny Vault `swsh45sv`. The regular frame is the 2017 one with a new stat bar and a longer foot line (swsh1-58):

- **Border.** Yellow, 2.4 to 2.5 mm. Last era with a yellow ring.
- **Foot.** Illustrator (y 80.9); then on one line at y 82.8 to 84.9 the expansion symbol (x 4.1), regulation mark (x 7.9), three-digit number (x 9.9 to 15.9) and rarity mark (x 16.4); the copyright line moves out of the plate to the centre of the border (x 18.7 to 44.1, y about 86) and lists four rights holders.
- **Regulation mark.** D on the 2020 scans, E on 2021 (swsh5-155), F on 2022 (swsh9-18, swsh11-69): API rows and scans agree.
- **V family.** Black ring, type-coloured name capsule, mark after the name, type symbol 5.2 mm, rule box at the foot right. VMAX removes the ring; VSTAR adds a dark power block.

### SWSH-01  Regular Pokemon, Sword & Shield frame (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-01.svg)

- Specimen: scan `swsh1-58_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-58` (read 2026-12-31): supertype Pokémon; subtypes Stage 2; rarity Rare Holo; regulationMark D.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on the flat type plate.
- Changed from SM-01: Stat row is one chrome bar cut into three pills; a regulation mark (a letter in a white box) appears between the expansion symbol and the number; numbers are zero-padded to three digits; the copyright line moves to the centre of the border below the plate and names four rights holders.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | the international border, 2.5 mm; the last era that uses yellow | - | typed |
| 3 | Type-coloured frame plate (`frame_plate`) | frame plate | 2.4 | 2.5 | 58.0 | 83.0 | the Pokemon's type by colour and texture; flat field, every other element sits on it | - | edge |
| 4 | Type symbol (`type_icon`) | icon | 55.3 | 3.7 | 4.3 | 4.3 | the Pokemon's energy type | - | typed |
| 5 | Stage label tab (`stage_badge`) | text | 1.8 | 3.8 | 11.8 | 3.8 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | ink |
| 6 | Card name (`name`) | text | 13.4 | 3.8 | 13.1 | 2.9 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 7 | HP value (`hp_value`) | text | 45.4 | 3.8 | 9.2 | 3.4 | hit points | bold condensed numerals, right-aligned against the type symbol | ink |
| 8 | HP label (`hp_label`) | text | 43.2 | 5.4 | 2.2 | 3.0 | labels the number that follows | tiny bold caps | ink |
| 9 | Previous-stage portrait (`evo_inset`) | art window | 2.2 | 7.4 | 10.6 | 9.6 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | ink |
| 10 | Silver bevel around the art window (`art_frame`) | frame plate | 4.9 | 8.1 | 53.6 | 33.5 | frames the illustration | - | edge |
| 11 | Evolves-from line (`evolves_from`) | text | 12.2 | 8.7 | 12.7 | 1.2 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | ink |
| 12 | Art window (`art`) | art window | 4.9 | 10.4 | 53.6 | 31.2 | the illustration, landscape, clipped by the window | - | edge |
| 13 | Species strip (`dex_strip`) | frame plate | 4.9 | 41.8 | 53.8 | 2.5 | silver strip closing the art window | - | typed |
| 14 | Species line (`dex_text`) | text | 9.6 | 42.6 | 37.8 | 1.9 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 15 | Ability label plate (`ability_label`) | icon | 4.1 | 47.4 | 14.4 | 2.8 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 16 | Ability name (`ability_name`) | text | 20.4 | 47.6 | 19.5 | 3.3 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 17 | Ability effect text (`ability_text`) | text | 5.1 | 51.4 | 52.8 | 9.5 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 18 | Attack 1 name (`atk1_name`) | text | 20.3 | 63.4 | 15.2 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 19 | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 63.5 | 2.0 | 2.2 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 20 | Attack 1 damage (`atk1_damage`) | text | 53.4 | 63.5 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 21 | Attack effect text (`atk1_text`) | text | 5.1 | 67.3 | 52.8 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 22 | Silver bar: weakness and resistance pills (`weakness_bar`) | frame plate | 1.4 | 75.6 | 34.0 | 2.7 | two chrome pills with slanted ends; the row is one continuous bar across the card that hangs over both borders | - | typed |
| 23 | Silver bar: retreat pill (`retreat_bar`) | frame plate | 35.9 | 75.6 | 25.4 | 2.7 | third pill of the stat row | - | typed |
| 24 | Resistance value (`resistance_value`) | icon | 27.2 | 75.8 | 7.5 | 2.3 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 25 | Weakness value (`weakness_value`) | icon | 10.6 | 75.9 | 4.8 | 2.2 | type symbol and multiplier | type disc plus bold numerals | ink |
| 26 | Retreat cost (`retreat_value`) | icon | 45.5 | 76.0 | 2.0 | 2.1 | retreat cost as Colorless symbols | row of type discs | ink |
| 27 | Weakness label (`weakness_label`) | text | 3.4 | 76.4 | 5.8 | 1.0 | labels the weakness | small bold lowercase sans | ink |
| 28 | Resistance label (`resistance_label`) | text | 19.5 | 76.5 | 6.2 | 0.9 | labels the resistance | small bold lowercase sans | ink |
| 29 | Retreat label (`retreat_label`) | text | 39.1 | 76.6 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | ink |
| 30 | Pokedex entry (`flavor_text`) | text | 25.7 | 79.6 | 33.2 | 5.2 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 31 | Illustrator credit (`illustrator`) | text | 4.3 | 80.9 | 13.2 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | ink |
| 32 | Regulation mark (`regulation_mark`) | icon | 7.9 | 82.8 | 1.2 | 2.0 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (D in 2020, E 2021, F 2022) in a white rounded box; new in this era | bold sans capital, black in a white box with a black keyline | ink |
| 33 | Expansion symbol (`set_mark`) | icon | 4.1 | 83.4 | 2.1 | 1.2 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | ink |
| 34 | Collector number (`collector_no`) | text | 9.9 | 83.8 | 6.0 | 1.1 | card number / printed set total, now zero-padded to three digits | tiny bold italic numerals | ink |
| 35 | Rarity mark (`rarity_mark`) | icon | 16.4 | 83.8 | 1.2 | 1.0 | rarity: circle, diamond, star (black on regular cards) | small glyph after the number | ink |
| 36 | Copyright line (`copyright`) | text | 18.7 | 85.2 | 25.4 | 1.6 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | ink |

### SWSH-02  Pokemon V, regular (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-02.svg)

- Specimen: scan `swsh1-1_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-1` (read 2026-12-31): supertype Pokémon; subtypes Basic/V; rarity Rare Holo V; regulationMark D.
- Art and frame: Bleed behind the frame inside a black ring; a chrome V wedge fills the top-left corner.
- Legibility: Black text with a white keyline on a type tint; foot line and rule in white on black.
- Changed from SM-02: The name bar returns as a type-coloured capsule; V logo after the name; type symbol grows to about 5.2 mm; rule box at the foot right.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Black border ring with a chrome V wedge (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ultra-rare treatment: black ring about 2.5 mm; a chrome V shape fills the top-left corner behind the stage tab | - | typed |
| 3 | Type tint under the text (`frame_plate`) | frame plate | 2.5 | 2.4 | 58.0 | 83.0 | what is left of the type plate: a translucent tint over the art inside the border | - | typed |
| 4 | Illustration behind the frame (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 73.0 | 3D-rendered Pokemon over the whole card; text floats on a type-colour tint | - | typed |
| 5 | Type-coloured name capsule (`name_bar`) | frame plate | 8.0 | 3.3 | 36.5 | 5.5 | a rounded capsule in the type colour behind the name: the name bar returns for Pokemon V | - | typed |
| 6 | Card name (`name`) | text | 11.6 | 3.4 | 11.7 | 5.0 | the Pokemon's name (the ink box includes the edge of the name carrier; the letters are about 3 mm high) | bold humanist sans, black, directly on the type plate | ink |
| 7 | Type symbol (`type_icon`) | icon | 54.7 | 3.7 | 5.2 | 5.2 | the Pokemon's energy type; the disc is larger than on regular cards (about 5.2 mm) | - | typed |
| 8 | V logo (`name_suffix`) | icon | 23.4 | 3.8 | 5.7 | 4.5 | mechanic mark: Pokemon V (part of the card name) | chrome italic display letters set tight against the name | typed |
| 9 | HP value (`hp_value`) | text | 46.9 | 3.9 | 7.8 | 4.2 | hit points | bold condensed numerals, right-aligned against the type symbol | typed |
| 10 | Stage label tab (`stage_badge`) | text | 1.7 | 4.2 | 9.0 | 3.0 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | typed |
| 11 | HP label (`hp_label`) | text | 44.2 | 6.2 | 2.4 | 1.6 | labels the number that follows | tiny bold caps | typed |
| 12 | Attack 1 name (`atk1_name`) | text | 20.4 | 54.2 | 16.9 | 2.5 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 13 | Attack 1 cost (`atk1_cost`) | icon | 5.3 | 54.3 | 1.2 | 1.5 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 14 | Attack effect text (`atk1_text`) | text | 5.1 | 58.1 | 52.6 | 4.5 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 15 | Attack 2 name (`atk2_name`) | text | 20.4 | 65.1 | 13.0 | 2.5 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 16 | Attack 2 damage (`atk2_damage`) | text | 54.7 | 65.2 | 4.9 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 17 | Attack 2 cost (`atk2_cost`) | icon | 5.3 | 65.3 | 1.3 | 1.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 18 | Attack effect text (`atk2_text`) | text | 5.1 | 69.0 | 52.8 | 4.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 19 | Silver bar: weakness and resistance pills (`weakness_bar`) | frame plate | 1.4 | 75.6 | 34.0 | 2.7 | two chrome pills with slanted ends; the row is one continuous bar across the card that hangs over both borders | - | typed |
| 20 | Silver bar: retreat pill (`retreat_bar`) | frame plate | 35.9 | 75.6 | 25.4 | 2.7 | third pill of the stat row | - | typed |
| 21 | Resistance value (`resistance_value`) | icon | 27.2 | 75.8 | 7.5 | 2.3 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | empty |
| 22 | Weakness value (`weakness_value`) | icon | 10.6 | 75.9 | 4.8 | 2.2 | type symbol and multiplier | type disc plus bold numerals | ink |
| 23 | Retreat cost (`retreat_value`) | icon | 45.3 | 75.9 | 2.1 | 2.2 | retreat cost as Colorless symbols | row of type discs | ink |
| 24 | Weakness label (`weakness_label`) | text | 3.4 | 76.4 | 5.8 | 1.0 | labels the weakness | small bold lowercase sans | matched |
| 25 | Resistance label (`resistance_label`) | text | 19.5 | 76.5 | 6.2 | 0.9 | labels the resistance | small bold lowercase sans | matched |
| 26 | Retreat label (`retreat_label`) | text | 39.1 | 76.6 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | matched |
| 27 | Rule box (`rule_box`) | frame plate | 21.2 | 79.8 | 39.8 | 5.4 | holds the prize rule of the mechanic; replaces the Pokedex entry; rounded bar that hangs over the right border | - | typed |
| 28 | Illustrator credit (`illustrator`) | text | 3.6 | 80.3 | 17.5 | 2.1 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | typed |
| 29 | Rule box title (`rule_box_title`) | text | 25.4 | 80.5 | 5.4 | 1.7 | names the rule (V rule) | small bold italic sans on a chrome tab | typed |
| 30 | Rule box text (`rule_box_text`) | text | 23.6 | 80.7 | 36.2 | 3.9 | the rule: the opponent takes 2 (V, VSTAR) or 3 (VMAX) Prize cards | tiny bold sans, white on black (black on white for VMAX and VSTAR), two lines wrapped around the title tab | typed |
| 31 | Collector number (`collector_no`) | text | 9.4 | 82.6 | 10.4 | 2.8 | card number / printed set total, now zero-padded to three digits | tiny bold italic numerals | typed |
| 32 | Regulation mark (`regulation_mark`) | icon | 7.6 | 83.1 | 1.5 | 2.1 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (D in 2020, E 2021, F 2022) in a white rounded box; new in this era | bold sans capital, black in a white box with a black keyline | typed |
| 33 | Expansion symbol (`set_mark`) | icon | 3.8 | 83.2 | 2.8 | 2.0 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | typed |
| 34 | Rarity mark (`rarity_mark`) | icon | 16.3 | 83.3 | 1.5 | 1.5 | rarity: white star (ultra rare and above) | small glyph after the number | typed |
| 35 | Copyright line (`copyright`) | text | 18.6 | 85.9 | 25.4 | 1.2 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | typed |

### SWSH-03  Pokemon V, Full Art (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-03.svg)

- Specimen: scan `swsh1-187_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-187` (read 2026-12-31): supertype Pokémon; subtypes Basic/V; rarity Rare Ultra; regulationMark D.
- Art and frame: Full bleed with floating text inside a silver-grey ring.
- Legibility: Black text with a white keyline.
- Changed from SWSH-02: Attack rows were not separated by the tool on this textured art and are not listed; they follow the regular V grammar.

Difference sheet against SWSH-02 (`swsh1-1`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Silver-grey textured border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Full Art treatment: silver ring about 2.5 mm with the etched texture running across it | - | typed |
| 2 | moved | Full-bleed etched illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | line-art Pokemon on a patterned field with an etched texture, edge to edge inside the ring | - | typed |
| 3 | moved | V logo (`name_suffix`) | icon | 27.2 | 3.8 | 5.7 | 4.5 | mechanic mark: Pokemon V (part of the card name) | chrome italic display letters set tight against the name | typed |
| 4 | moved | Weakness label (`weakness_label`) | text | 3.3 | 76.0 | 7.2 | 2.2 | labels the weakness | small bold lowercase sans | typed |
| 5 | moved | Resistance label (`resistance_label`) | text | 19.0 | 76.0 | 8.0 | 2.2 | labels the resistance | small bold lowercase sans | typed |
| 6 | moved | Retreat label (`retreat_label`) | text | 38.5 | 76.0 | 6.0 | 2.2 | labels the retreat cost | small bold lowercase sans | typed |

- Same place as on SWSH-02 (within 0.5 mm, same meaning), 22 elements: `stock`, `frame_plate`, `name_bar`, `name`, `type_icon`, `hp_value`, `stage_badge`, `hp_label`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `rule_box`, `illustrator`, `rule_box_title`, `rule_box_text`, `collector_no`, `regulation_mark`, `set_mark`, `rarity_mark`, `copyright`.
- On SWSH-02 but not on this card: none. The Ability and attack rows exist on this card, but the tool could not separate them on its textured art; they are not listed.

### SWSH-04  Pokemon V, alternate art with Battle Style tag (2021)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-04.svg)

- Specimen: scan `swsh5-155_hires.png` (734 x 1024 px), looked at and measured. API row `swsh5-155` (read 2026-12-31): supertype Pokémon; subtypes Basic/V/Single Strike; rarity Rare Ultra; regulationMark E.
- Art and frame: Full bleed with floating text; the art is a painted scene instead of a posed figure.
- Legibility: Black text with a white keyline.
- Changed from SWSH-03: Art direction only; plus a Battle Style flag under the HP (seen again on swsh9tg-TG29).

Difference sheet against SWSH-02 (`swsh1-1`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Silver-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | same ring as the Full Art | - | typed |
| 2 | moved | Full-bleed scene illustration (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | a painted scene (the Pokemon in a setting) instead of a posed figure on a pattern; same zones on top | - | typed |
| 3 | moved | V logo (`name_suffix`) | icon | 30.2 | 3.8 | 5.7 | 4.5 | mechanic mark: Pokemon V (part of the card name) | chrome italic display letters set tight against the name | typed |
| 4 | new | Battle Style tag (`style_tag`) | icon | 43.0 | 9.0 | 17.5 | 4.2 | deck archetype: Single Strike (red) or Rapid Strike (blue); Fusion Strike (pink) from late 2021 | block caps logo on a coloured flag hanging from the right edge under the HP | typed |
| 5 | row | Attack 1 name (`atk1_name`) | text | 20.4 | 59.1 | 15.7 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 6 | new | Attack 1 damage (`atk1_damage`) | text | 54.5 | 59.2 | 3.4 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 7 | row | Attack 1 cost (`atk1_cost`) | icon | 5.4 | 59.3 | 2.3 | 2.2 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 8 | row | Attack effect text (`atk1_text`) | text | 4.8 | 63.0 | 45.1 | 2.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 9 | new | Attack 2 row with its text (the tool did not separate them on this art) (`atk2_block`) | text | 4.4 | 66.8 | 53.6 | 6.8 | second attack: cost, name, damage and effect text | as attack 1 | rows |

- Same place as on SWSH-02 (within 0.5 mm, same meaning), 25 elements: `stock`, `frame_plate`, `name_bar`, `name`, `type_icon`, `hp_value`, `stage_badge`, `hp_label`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `illustrator`, `rule_box_title`, `rule_box_text`, `collector_no`, `regulation_mark`, `set_mark`, `rarity_mark`, `copyright`.
- On SWSH-02 but not on this card: `atk2_cost`, `atk2_name`, `atk2_damage`, `atk2_text`.

### SWSH-05  Pokemon VMAX (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-05.svg)

- Specimen: scan `swsh1-50_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-50` (read 2026-12-31): supertype Pokémon; subtypes VMAX; rarity Rare Holo VMAX; regulationMark D.
- Art and frame: Bleed over the frame: no flat ring; the oversized figure and its colour streaks run to the trim.
- Legibility: Black text with a white keyline.
- Changed from SWSH-02: Stage tab reads VMAX; a Dynamax or Gigantamax tag under the evolves-from line; rule box says three Prize cards.

Difference sheet against SWSH-02 (`swsh1-1`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | No flat ring: art and a dark prismatic edge to the trim (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | VMAX treatment: the illustration and its colour streaks run to the cut edge; only the corners keep a dark edge | - | typed |
| 2 | moved | Full-bleed illustration over the border (`art`) | full-bleed art | 0.0 | 0.0 | 63.0 | 75.0 | oversized 3D-rendered Pokemon that fills the card and crosses the trim line | - | typed |
| 3 | restyled | VMAX logo (`name_suffix`) | icon | 23.9 | 3.6 | 8.6 | 4.8 | mechanic mark: Pokemon VMAX (part of the card name) | chrome italic display letters set tight against the name | typed |
| 4 | moved | Card name (`name`) | text | 11.8 | 3.8 | 11.8 | 3.8 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 5 | new | Previous-stage portrait (`evo_inset`) | art window | 2.3 | 6.6 | 7.7 | 8.0 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | typed |
| 6 | new | Evolves-from line (`evolves_from`) | text | 12.2 | 8.9 | 13.6 | 1.3 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | typed |
| 7 | new | Dynamax / Gigantamax tag (`form_tag`) | text | 12.2 | 11.1 | 12.4 | 1.4 | which giant form the card shows | white italic wide caps on a magenta strip under the evolves-from line | typed |
| 8 | row | Attack 1 cost (`atk1_cost`) | icon | 5.3 | 64.7 | 2.0 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | row | Attack 1 name (`atk1_name`) | text | 20.4 | 64.8 | 16.7 | 3.1 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 10 | new | Attack 1 damage (`atk1_damage`) | text | 54.5 | 64.9 | 5.1 | 2.8 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 11 | row | Attack effect text (`atk1_text`) | text | 5.1 | 68.3 | 52.8 | 5.1 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 12 | restyled | Rule box title (`rule_box_title`) | text | 25.4 | 80.5 | 9.5 | 1.7 | names the rule (VMAX rule) | small bold italic sans on a chrome tab | typed |

- Same place as on SWSH-02 (within 0.5 mm, same meaning), 22 elements: `stock`, `frame_plate`, `type_icon`, `stage_badge`, `hp_value`, `hp_label`, `weakness_bar`, `retreat_bar`, `weakness_value`, `resistance_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `rule_box`, `illustrator`, `rule_box_text`, `collector_no`, `regulation_mark`, `set_mark`, `rarity_mark`, `copyright`.
- On SWSH-02 but not on this card: `name_bar`, `atk2_cost`, `atk2_name`, `atk2_damage`, `atk2_text`.

### SWSH-06  Pokemon VSTAR (2022)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-06.svg)

- Specimen: scan `swsh9-18_hires.png` (734 x 1024 px), looked at and measured. API row `swsh9-18` (read 2026-12-31): supertype Pokémon; subtypes VSTAR; rarity Rare Holo VSTAR; regulationMark F.
- Art and frame: Bleed behind the frame inside a white pearl ring with gold trim.
- Legibility: Black text with a white keyline above; white text on the dark block below.
- Changed from SWSH-05: A VSTAR Power block (label on its top edge, then cost, name, damage and text) fills y 59.5 to 75.2; block boxes are typed from the overlay.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | White pearl border ring with gold trim (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | VSTAR treatment: white-to-pastel ring about 2.5 mm, gold lines on the frame | - | typed |
| 3 | Type tint under the text (`frame_plate`) | frame plate | 2.5 | 2.4 | 58.0 | 83.0 | what is left of the type plate: a translucent tint over the art inside the border | - | typed |
| 4 | Illustration behind the frame (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 73.0 | 3D-rendered Pokemon; the lower third sits under the dark VSTAR Power block | - | typed |
| 5 | Type-coloured name capsule (`name_bar`) | frame plate | 8.0 | 3.3 | 36.5 | 5.5 | a rounded capsule in the type colour behind the name: the name bar returns for Pokemon V | - | typed |
| 6 | Card name (`name`) | text | 11.7 | 3.4 | 17.9 | 3.4 | the Pokemon's name | bold humanist sans, black, directly on the type plate | ink |
| 7 | VSTAR logo (`name_suffix`) | icon | 30.2 | 3.6 | 8.6 | 4.8 | mechanic mark: Pokemon VSTAR (part of the card name) | chrome italic display letters set tight against the name | typed |
| 8 | Type symbol (`type_icon`) | icon | 54.7 | 3.7 | 5.2 | 5.2 | the Pokemon's energy type; the disc is larger than on regular cards (about 5.2 mm) | - | typed |
| 9 | Stage label tab (`stage_badge`) | text | 2.2 | 3.9 | 8.4 | 2.5 | evolution stage: BASIC, STAGE 1, STAGE 2 | italic wide caps, dark grey on a silver tab that hangs over the left border | typed |
| 10 | HP value (`hp_value`) | text | 46.9 | 3.9 | 7.8 | 4.2 | hit points | bold condensed numerals, right-aligned against the type symbol | typed |
| 11 | HP label (`hp_label`) | text | 44.2 | 6.2 | 2.4 | 1.6 | labels the number that follows | tiny bold caps | typed |
| 12 | Previous-stage portrait (`evo_inset`) | art window | 2.3 | 6.6 | 7.7 | 8.0 | the Pokemon this card evolves from, in a silver frame (absent on Basic) | - | typed |
| 13 | Evolves-from line (`evolves_from`) | text | 12.2 | 8.8 | 15.0 | 1.4 | the name of the previous stage | small bold italic sans on a silver strip along the top of the art | typed |
| 14 | Attack 1 cost (`atk1_cost`) | icon | 5.5 | 47.6 | 1.9 | 2.3 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 15 | Attack 1 name (`atk1_name`) | text | 20.5 | 47.9 | 17.8 | 3.1 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 16 | Attack 1 damage (`atk1_damage`) | text | 53.3 | 47.9 | 6.2 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 17 | Attack effect text (`atk1_text`) | text | 5.1 | 51.6 | 52.6 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 18 | VSTAR Power label (`vstar_label`) | text | 23.5 | 58.0 | 16.5 | 2.5 | names the block | gold italic caps on a gold-edged tab centred on the top edge of the block | typed |
| 19 | VSTAR Power block (`vstar_band`) | frame plate | 2.5 | 59.5 | 58.0 | 15.7 | dark block that holds the once-per-game VSTAR Power (an attack or an Ability) | - | typed |
| 20 | VSTAR attack cost (`vstar_cost`) | icon | 5.3 | 61.6 | 13.5 | 3.0 | energy cost of the VSTAR attack | row of type discs | typed |
| 21 | VSTAR attack name (`vstar_name`) | text | 20.4 | 61.7 | 13.0 | 3.0 | name of the VSTAR Power | bold condensed sans, white | typed |
| 22 | VSTAR attack damage (`vstar_damage`) | text | 52.8 | 61.8 | 6.0 | 2.8 | damage | bold condensed numerals, white | typed |
| 23 | VSTAR Power text (`vstar_text`) | text | 5.0 | 65.6 | 53.5 | 5.2 | rules text with the once-per-game reminder | regular sans, white, last sentence smaller in brackets | typed |
| 24 | Silver bar: weakness and resistance pills (`weakness_bar`) | frame plate | 1.4 | 75.6 | 34.0 | 2.7 | two chrome pills with slanted ends; the row is one continuous bar across the card that hangs over both borders | - | typed |
| 25 | Silver bar: retreat pill (`retreat_bar`) | frame plate | 35.9 | 75.6 | 25.4 | 2.7 | third pill of the stat row | - | typed |
| 26 | Weakness value (`weakness_value`) | icon | 10.6 | 75.9 | 4.8 | 2.2 | type symbol and multiplier | type disc plus bold numerals | ink |
| 27 | Retreat cost (`retreat_value`) | icon | 45.0 | 75.9 | 13.6 | 2.2 | retreat cost as Colorless symbols | row of type discs | ink |
| 28 | Weakness label (`weakness_label`) | text | 3.4 | 76.4 | 5.8 | 1.0 | labels the weakness | small bold lowercase sans | matched |
| 29 | Resistance label (`resistance_label`) | text | 19.5 | 76.5 | 6.2 | 0.9 | labels the resistance | small bold lowercase sans | matched |
| 30 | Retreat label (`retreat_label`) | text | 39.1 | 76.6 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | matched |
| 31 | Resistance value (`resistance_value`) | icon | 27.2 | 77.5 | 7.5 | 0.5 | type symbol and reduction (zone stays empty when there is none) | type disc plus bold numerals | ink |
| 32 | Rule box (`rule_box`) | frame plate | 21.2 | 79.8 | 39.8 | 5.4 | holds the prize rule of the mechanic; replaces the Pokedex entry; rounded bar that hangs over the right border | - | typed |
| 33 | Illustrator credit (`illustrator`) | text | 3.6 | 80.3 | 17.5 | 2.1 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | typed |
| 34 | Rule box title (`rule_box_title`) | text | 25.4 | 80.5 | 9.5 | 1.7 | names the rule (VSTAR rule) | small bold italic sans on a chrome tab | typed |
| 35 | Rule box text (`rule_box_text`) | text | 23.6 | 80.7 | 36.2 | 3.9 | the rule: the opponent takes 2 (V, VSTAR) or 3 (VMAX) Prize cards | tiny bold sans, white on black (black on white for VMAX and VSTAR), two lines wrapped around the title tab | typed |
| 36 | Collector number (`collector_no`) | text | 9.4 | 82.6 | 10.4 | 2.8 | card number / printed set total, now zero-padded to three digits | tiny bold italic numerals | typed |
| 37 | Regulation mark (`regulation_mark`) | icon | 7.6 | 83.1 | 1.5 | 2.1 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (D in 2020, E 2021, F 2022) in a white rounded box; new in this era | bold sans capital, black in a white box with a black keyline | typed |
| 38 | Expansion symbol (`set_mark`) | icon | 3.8 | 83.2 | 2.8 | 2.0 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | typed |
| 39 | Rarity mark (`rarity_mark`) | icon | 16.3 | 83.3 | 1.5 | 1.5 | rarity: white star (ultra rare and above) | small glyph after the number | typed |
| 40 | Copyright line (`copyright`) | text | 18.6 | 85.9 | 25.4 | 1.2 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | typed |

### SWSH-07  Amazing Rare (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-07.svg)

- Specimen: scan `swsh4-50_hires.png` (734 x 1024 px), looked at and measured. API row `swsh4-50` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Amazing Rare; regulationMark D.
- Art and frame: Window plus spill: the art stays in its window but a rainbow splash continues outside it across the plate and behind the name row.
- Legibility: Black text on the plate where the splash is pale.
- Changed from SWSH-01: The only change is the spill and the rarity mark (a multicoloured A).

Difference sheet against SWSH-01 (`swsh1-58`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | new | Rainbow splash that leaves the window (`art_spill`) | foil | 2.5 | 2.4 | 58.0 | 45.0 | the art's colour burst continues outside the window across the plate and behind the name row: the window stays, the art is allowed out of it | - | typed |
| 2 | moved | HP label (`hp_label`) | text | 47.3 | 5.9 | 1.6 | 1.1 | labels the number that follows | tiny bold caps | ink |
| 3 | moved | Species line (`dex_text`) | text | 8.2 | 42.5 | 45.8 | 2.0 | National Pokedex number, category, height, weight | small regular sans, centred | ink |
| 4 | row | Attack 1 cost (`atk1_cost`) | icon | 5.1 | 55.0 | 2.3 | 2.6 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 5 | row | Attack 1 name (`atk1_name`) | text | 20.3 | 55.3 | 17.9 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 53.3 | 55.3 | 4.6 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 7 | row | Attack effect text (`atk1_text`) | text | 5.0 | 59.1 | 52.9 | 6.9 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 8 | row | Pokedex entry (`flavor_text`) | text | 24.7 | 80.5 | 34.2 | 3.4 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 9 | moved | Expansion symbol (`set_mark`) | icon | 4.2 | 82.8 | 2.1 | 1.6 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | ink |
| 10 | moved | Rarity mark (`rarity_mark`) | icon | 17.1 | 83.0 | 1.0 | 1.9 | rarity: the Amazing Rare mark, a multicoloured letter A (not a star) | small glyph after the number | ink |

- Same place as on SWSH-01 (within 0.5 mm, same meaning), 22 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `name`, `hp_value`, `art_frame`, `art`, `dex_strip`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `regulation_mark`, `collector_no`, `copyright`.
- On SWSH-01 but not on this card: `evo_inset`, `evolves_from`, `ability_label`, `ability_name`, `ability_text`.

### SWSH-08  Radiant Pokemon (2022)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-08.svg)

- Specimen: scan `swsh11-69_hires.png` (734 x 1024 px), looked at and measured. API row `swsh11-69` (read 2026-12-31): supertype Pokémon; subtypes Basic/Radiant; rarity Radiant Rare; regulationMark F.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window.
- Legibility: Black text on a scale-textured plate.
- Changed from SWSH-01: A rule strip replaces the species line; the name starts with the word Radiant; special rarity mark.

Difference sheet against SWSH-01 (`swsh1-58`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | HP label (`hp_label`) | text | 43.0 | 3.2 | 12.0 | 5.2 | labels the number that follows | tiny bold caps | empty |
| 2 | moved | HP value (`hp_value`) | text | 43.0 | 4.6 | 11.3 | 3.0 | hit points | bold condensed numerals, right-aligned against the type symbol | ink |
| 3 | moved | Art window (`art`) | art window | 4.9 | 9.6 | 53.5 | 32.0 | the illustration, landscape, clipped by the window | - | edge |
| 4 | moved | Radiant rule strip (`dex_strip`) | text | 4.9 | 41.6 | 53.8 | 4.6 | replaces the species line: the one-per-deck rule of the Radiant mechanic | - | typed |
| 5 | row | Ability label plate (`ability_label`) | icon | 4.1 | 47.4 | 14.4 | 2.8 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 6 | row | Ability name (`ability_name`) | text | 20.5 | 47.6 | 13.3 | 3.2 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 7 | row | Ability effect text (`ability_text`) | text | 5.0 | 51.4 | 52.9 | 7.0 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 8 | row | Attack 1 name (`atk1_name`) | text | 20.5 | 60.9 | 9.3 | 3.3 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 9 | row | Attack 1 cost (`atk1_cost`) | icon | 5.0 | 61.0 | 2.7 | 2.5 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 10 | row | Attack 1 damage (`atk1_damage`) | text | 54.7 | 61.0 | 4.9 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 11 | row | Attack effect text (`atk1_text`) | text | 5.1 | 64.8 | 52.7 | 4.6 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 12 | row | Pokedex entry (`flavor_text`) | text | 24.5 | 79.3 | 35.0 | 5.6 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 13 | moved | Expansion symbol (`set_mark`) | icon | 3.2 | 82.6 | 4.0 | 2.8 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | ink |
| 14 | restyled | Rarity mark (`rarity_mark`) | icon | 16.3 | 83.3 | 1.5 | 1.5 | rarity: the Radiant mark (a star-burst glyph), white | small glyph after the number | typed |

- Same place as on SWSH-01 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `frame_plate`, `stage_badge`, `type_icon`, `name`, `art_frame`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `regulation_mark`, `collector_no`, `copyright`.
- On SWSH-01 but not on this card: `evo_inset`, `evolves_from`, `dex_text`.

### SWSH-09  Trainer Gallery character rare (2022)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-09.svg)

- Specimen: scan `swsh9tg-TG05_hires.png` (734 x 1024 px), looked at and measured. API row `swsh9tg-TG05` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Trainer Gallery Rare Holo; regulationMark D.
- Art and frame: Full bleed with floating text inside the ordinary yellow ring: a regular card without plate or window.
- Legibility: Black text with a white keyline.
- Changed from SWSH-01: Subset numbering with a TG prefix; the Pokemon is drawn with its Trainer.

Difference sheet against SWSH-01 (`swsh1-58`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | No plate: art fills the frame (`frame_plate`) | frame plate | 2.5 | 2.4 | 58.0 | 83.0 | the type plate is gone; only the yellow ring and the stat bar remain as frame | - | typed |
| 2 | moved | Full-bleed illustration with a Trainer (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the Pokemon with its Trainer, full frame inside the yellow ring; text floats with a white keyline | - | typed |
| 3 | moved | HP label (`hp_label`) | text | 46.4 | 5.6 | 2.4 | 1.8 | labels the number that follows | tiny bold caps | ink |
| 4 | row | Attack 1 damage (`atk1_damage`) | text | 54.2 | 51.4 | 4.1 | 3.2 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 5 | row | Attack 1 cost (`atk1_cost`) | icon | 5.2 | 51.7 | 2.1 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 6 | row | Attack 1 name (`atk1_name`) | text | 20.4 | 51.7 | 12.8 | 3.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 7 | new | Attack 2 name (`atk2_name`) | text | 20.3 | 59.0 | 14.9 | 4.0 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 8 | new | Attack 2 cost (`atk2_cost`) | icon | 5.4 | 60.2 | 1.7 | 2.1 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 9 | new | Attack 2 damage (`atk2_damage`) | text | 53.3 | 60.3 | 4.6 | 2.7 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 10 | new | Attack effect text (`atk2_text`) | text | 5.1 | 63.7 | 53.0 | 5.2 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 11 | row | Pokedex entry (`flavor_text`) | text | 31.1 | 79.3 | 27.9 | 5.5 | the Pokedex entry, a sentence or two of flavour text | small regular text, right-aligned in the right half of the foot, no box | ink |
| 12 | moved | Expansion symbol (`set_mark`) | icon | 3.2 | 82.6 | 4.0 | 2.8 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | ink |
| 13 | moved | Collector number (`collector_no`) | text | 9.4 | 82.6 | 10.4 | 2.8 | subset number with a TG prefix (TG05/TG30): a second numbering track beside the main set | tiny bold italic numerals | typed |

- Same place as on SWSH-01 (within 0.5 mm, same meaning), 18 elements: `stock`, `border`, `name`, `stage_badge`, `type_icon`, `hp_value`, `weakness_bar`, `retreat_bar`, `resistance_value`, `weakness_value`, `retreat_value`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `regulation_mark`, `rarity_mark`, `copyright`.
- On SWSH-01 but not on this card: `evo_inset`, `evolves_from`, `art_frame`, `dex_strip`, `ability_label`, `ability_name`, `ability_text`, `atk1_text`, `dex_text`.

### SWSH-11  Trainer: Item (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-11.svg)

- Specimen: scan `swsh1-183_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-183` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Uncommon; regulationMark D.
- Art and frame: Window, as SM-09.
- Legibility: As SM-09.
- Changed from SM-09: Rule tab becomes a rounded pill; foot gains the regulation mark; copyright centred on the border.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | 2.5 mm left, right and bottom; the header band overlaps the top of it | - | typed |
| 3 | Silver class band (`header_band`) | frame plate | 1.7 | 1.8 | 59.3 | 4.0 | carrier for the card class; wider than the frame plate, it hangs over the border left and right | - | typed |
| 4 | TRAINER wordmark (`class_banner`) | text | 3.2 | 3.0 | 20.1 | 2.0 | card class: Trainer | italic wide caps, grey with a white edge, left end of the band | ink |
| 5 | Subclass label (`subclass_label`) | text | 53.4 | 3.2 | 6.4 | 1.5 | Item (blue), Supporter (orange), Stadium (green); a Pokemon Tool is printed as Item | small italic sans in the subclass colour on a white tab at the right end, after a short vertical divider | ink |
| 6 | Silver name band (`name_bar`) | frame plate | 2.4 | 5.8 | 58.4 | 5.7 | carrier for the name, full width of the frame | - | typed |
| 7 | Card name (`name`) | text | 4.1 | 7.0 | 11.5 | 2.9 | the card's name | bold humanist sans, black, left-aligned | ink |
| 8 | Art frame (`art_frame`) | frame plate | 2.7 | 11.9 | 57.9 | 34.2 | white-and-colour pinstripe margins left and right of the art carry the subclass colour | - | typed |
| 9 | Art window (`art`) | art window | 4.9 | 12.5 | 53.6 | 33.5 | the illustration, landscape, clipped by the window | - | edge |
| 10 | Brushed-silver text panel (`text_panel`) | frame plate | 4.4 | 46.3 | 53.1 | 33.0 | carrier for the rules text; its bottom edge steps up at x 20 where the rule tab sits | - | profile+typed |
| 11 | Rules text (`rules_text`) | text | 7.4 | 57.7 | 48.2 | 4.5 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 12 | Subclass rule pill (`class_rule_strip`) | frame plate | 22.5 | 77.6 | 38.8 | 6.9 | rounded pill in the subclass colour at the bottom right, hanging over the right border | - | typed |
| 13 | Brushed-silver foot band under the panel (`foot_band`) | frame plate | 2.5 | 79.3 | 58.0 | 6.2 | carrier for the foot block and the rule tab | - | typed |
| 14 | Subclass rule text (`class_rule_text`) | text | 24.5 | 79.3 | 30.0 | 3.8 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | ink |
| 15 | Illustrator credit (`illustrator`) | text | 4.3 | 80.9 | 11.5 | 0.9 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | ink |
| 16 | Regulation mark (`regulation_mark`) | icon | 7.2 | 82.8 | 2.5 | 2.4 | regulation block (from memory: used to tell which cards are legal in tournament play): one capital letter (D in 2020, E 2021, F 2022) in a white rounded box; new in this era | bold sans capital, black in a white box with a black keyline | ink |
| 17 | Expansion symbol (`set_mark`) | icon | 4.1 | 83.4 | 2.1 | 1.2 | which expansion the card belongs to (pictogram; international cards still carry no letter code) | pictogram at the left end of the second foot line | ink |
| 18 | Rarity mark (`rarity_mark`) | icon | 16.5 | 83.7 | 1.0 | 1.1 | rarity: circle, diamond, star (black on regular cards) | small glyph after the number | ink |
| 19 | Collector number (`collector_no`) | text | 10.1 | 83.8 | 5.7 | 1.1 | card number / printed set total, now zero-padded to three digits | tiny bold italic numerals | ink |
| 20 | Copyright line (`copyright`) | text | 18.7 | 86.3 | 25.4 | 0.6 | copyright year and the four rights holders | tiny regular sans, centred, printed on the border below the frame plate | ink |

### SWSH-12  Trainer: Supporter (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-12.svg)

- Specimen: scan `swsh1-169_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-169` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Rare Holo; regulationMark D.
- Art and frame: As SWSH-11.
- Legibility: As SM-09.
- Changed from SWSH-11: Subclass colour orange.

Difference sheet against SWSH-11 (`swsh1-183`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 7.4 | 55.9 | 48.2 | 11.0 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SWSH-11 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `class_rule_text`, `foot_band`, `illustrator`, `regulation_mark`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`.
- On SWSH-11 but not on this card: none.

### SWSH-13  Trainer: Item with Pokemon Tool strip (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-13.svg)

- Specimen: scan `swsh1-156_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-156` (read 2026-12-31): supertype Trainer; subtypes Pokémon Tool; rarity Uncommon; regulationMark D.
- Art and frame: Window; Tool strip under the art.
- Legibility: As SM-09.
- Changed from SWSH-11: As SM-12.

Difference sheet against SWSH-11 (`swsh1-183`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | new | Pokemon Tool strip (`tool_strip`) | frame plate | 4.9 | 45.6 | 54.0 | 5.4 | marks the Item as a Pokemon Tool and carries the attach rule | - | typed |
| 2 | new | Pokemon Tool label (`tool_label`) | text | 5.2 | 46.2 | 15.8 | 1.5 | subclass: Pokemon Tool | small bold italic sans, blue on a white tab | ink |
| 3 | new | Attach rule (`tool_rule_text`) | text | 6.0 | 47.0 | 46.5 | 3.6 | how a Tool is attached | tiny regular sans, two lines | ink |
| 4 | row | Rules text (`rules_text`) | text | 7.4 | 59.4 | 48.2 | 4.7 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |

- Same place as on SWSH-11 (within 0.5 mm, same meaning), 19 elements: `stock`, `border`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `foot_band`, `class_rule_text`, `illustrator`, `regulation_mark`, `set_mark`, `rarity_mark`, `collector_no`, `copyright`.
- On SWSH-11 but not on this card: none.

### SWSH-14  Full Art Supporter (2020)

[Labelled drawing: every measured box of this card, numbered](plates/SWSH-14.svg)

- Specimen: scan `swsh1-200_hires.png` (734 x 1024 px), looked at and measured. API row `swsh1-200` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Rare Ultra; regulationMark D.
- Art and frame: Full bleed with floating text inside a silver-grey ring.
- Legibility: Black text with a white keyline.
- Changed from SWSH-12: As SM-13.

Difference sheet against SWSH-11 (`swsh1-183`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Silver-grey textured border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Full Art treatment | - | typed |
| 2 | moved | Full-bleed portrait (`art`) | full-bleed art | 2.5 | 2.4 | 58.0 | 83.0 | the character, portrait format; header band, name band and rule pill float on it | - | typed |
| 3 | moved | Card name (`name`) | text | 4.2 | 6.6 | 47.3 | 4.6 | the card's name (the ink box includes the edge of the name carrier; the letters are about 3 mm high) | bold humanist sans, black, left-aligned | ink |
| 4 | row | Rules text (`rules_text`) | text | 7.4 | 55.5 | 50.3 | 17.4 | what the card does | regular humanist sans, black, ragged or justified, vertically centred in the panel | ink |
| 5 | moved | Subclass rule text (`class_rule_text`) | text | 24.5 | 78.2 | 34.0 | 5.6 | the play rule of the subclass (how many per turn, how a Stadium stays in play) | small regular sans, black on the coloured tab | typed |
| 6 | moved | Illustrator credit (`illustrator`) | text | 3.6 | 80.3 | 17.5 | 2.1 | the artist, prefixed Illus. | tiny bold italic sans, bottom-left, first line of the foot block | typed |
| 7 | moved | Collector number (`collector_no`) | text | 9.4 | 82.6 | 10.4 | 2.8 | card number / printed set total, now zero-padded to three digits | tiny bold italic numerals | typed |
| 8 | restyled | Rarity mark (`rarity_mark`) | icon | 16.3 | 83.3 | 1.5 | 1.5 | rarity: white star (ultra rare and above) | small glyph after the number | typed |

- Same place as on SWSH-11 (within 0.5 mm, same meaning), 9 elements: `stock`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `class_rule_strip`, `regulation_mark`, `set_mark`, `copyright`.
- On SWSH-11 but not on this card: `art_frame`, `text_panel`, `foot_band`.

### SWSH-10  Pokemon V-UNION (2021), four cards that make one picture

Seen on scans `swshp-SWSH159` to `swshp-SWSH162` (four promos; API rows not cached). Not measured with the tools: positions below are read from a half-scale gridded montage and are good to about 1.5 mm.

- Each card is one quadrant of a single picture 126 x 176 mm. Only the two outer sides of each piece carry a border (dark stone texture, irregular, about 3 mm at the side and up to 12 mm at the top of the top pieces); the two inner sides bleed.
- Top-left piece (SWSH159): stage tab reading V-UNION at about 7,19.5,10,3; name with the V-UNION mark at about 19,19,38,5; a how-to-play rule box under it at about 14,25,49,8; one attack row at y 36 with its text to y 44.
- Top-right piece (SWSH160): HP and type symbol at about 37,18,24,7 (the name row continues across the cut); one attack row at y 36.
- Bottom-left piece (SWSH161): one attack at y 58 to 65; weakness and resistance pills at about 13,68,45,3; the rule box title at about 37,74,22,5.
- Bottom-right piece (SWSH162): an Ability row at y 49 to 60, an attack row at y 62 to 65, the retreat pill at about 4,68,36,3 and the rule text at about 2,73,48,7.
- Every piece repeats, rotated along its outer vertical edge, a strip with the card name, the type symbol, the expansion symbol, regulation mark, number and illustrator, so each piece is identifiable on its own.

**Sword & Shield variants seen but not tabulated**: Rainbow VMAX swsh1-203 (zones of SWSH-05, pastel rainbow colouring, number 203/202); gold VSTAR swsh9-184 (zones of SWSH-06 in gold, the power block holds an Ability instead of an attack); Trainer Gallery VMAX swsh9tg-TG29 (black field with gold line art, Battle Style flag, number TG29/TG30); gold Item swsh1-214 (gold frame, art under the text, as SM-14); Special Energy swsh9-151 and basic Energy swsh12pt5-153 (SM-16 and SM-15 layouts with the SWSH foot line; the basic Energy still has no name); Shiny Vault swsh45sv-SV001 (regular frame, white sparkle background in the window, number SV001/SV122). Not looked at: swsh9-174, swsh9tg-TG13, swsh1-208. No Stadium of this era was measured.
