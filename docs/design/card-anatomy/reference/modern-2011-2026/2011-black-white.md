# Reference: the Black & White series, 2011 to 2013

The frame of 2011, kept by the XY series: 13 sheets, from the regular creature to the Special Energy.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 1. Black & White series, 2011 to 2013

Sets (API row, /v2/sets): `bw1` Black & White 2011-04-25 to `bw11` Legendary Treasures 2013-11-06. The era frame, measured on bw1-6:

- **Border.** Yellow ring, left 2.7, top 2.4 to 2.5, right 2.7, bottom 2.7 mm, rgb(255,229,90); corner cut about 2.4 mm on the scans (bw1-6, bw1-101, bw1-106, bw4-92).
- **Name row.** Silver name bar with a three-stripe swoosh; stage tab top-left on the border; name left-aligned at x 15.4; HP right-aligned against the type symbol.
- **Text plate.** All block names on a card share one left tab: x 17.4 when the widest thing to their left is three energy symbols or fewer (bw1-113, bw11-114, bw4-54, bw4-98, xy5-9), x 20.7 when an attack costs four or the card has an Ability label (bw1-6, xy1-41, xy1-1, xy1-141, xy1-2, xy5-86). Cost symbols start at x 5.4; damage is right-aligned at x 57.2 to 59.0; body text runs x 5.5 to 57.4.
- **Foot.** Bottom-left the stat block (weakness and resistance over retreat, hairline rules); bottom-right the Pokedex entry in a slanted outline box; under both one foot line: copyright at the far left (x 3.6), then right-aligned illustrator (to x 46.1), collector number (to x 54.0), rarity mark (x 54.3 to 55.2) and expansion symbol (x 56.9 to 58.8). No regulation mark, no set code, no language code on any BW or XY scan looked at.
- **Rarity marks seen.** Black circle, diamond or star on regular cards; white star on Full Art EX, gold secret, ACE SPEC and Full Art Supporter (bw4-98, bw11-114, bw7-137, bw7-149); no mark visible on the first Full Art bw1-113 (unknown whether one is there).

### BW-01  Regular Pokemon, Black & White frame (2011)

[Labelled drawing: every measured box of this card, numbered](plates/BW-01.svg)

- Specimen: scan `bw1-6_hires.png` (734 x 1024 px), looked at and measured. API row `bw1-6` (read 2026-12-31): supertype Pokémon; subtypes Stage 2; rarity Rare Holo; regulationMark none.
- Art and frame: Window: the illustration is clipped by a bevelled window in the upper half; nothing of it leaves the window. The stage tab and the previous-stage disc overlap the window's top-left corner and the border.
- Legibility: All text is black on the flat, lightly textured type plate; attack text never touches art.
- Changed from the 2010 frame: not compared here; the 2010 frame is in [../early-1996-2011/2010-heartgold-soulsilver.md](../early-1996-2011/2010-heartgold-soulsilver.md). This sheet is the base for the era.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card; corner cut about 2.4 mm on the scan | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | the border of a regular card of this era on the English scans | - | typed |
| 3 | Type-coloured frame plate (`frame_plate`) | frame plate | 2.7 | 2.8 | 57.5 | 82.4 | the Pokemon's type by colour and texture (Grass green here); every other element sits on it | - | edge |
| 4 | Silver name bar with the three-stripe swoosh (`name_bar`) | frame plate | 13.5 | 2.9 | 35.0 | 5.6 | carrier for the name; the black-and-white swoosh at its right end is the era's signature | - | typed |
| 5 | Stage label on the silver corner tab (`stage_badge`) | text | 2.9 | 3.4 | 11.2 | 3.2 | evolution stage: BASIC, STAGE 1, STAGE 2 | wide outlined caps, grey on silver, the numeral larger than the word | ink |
| 6 | Type symbol (`type_icon`) | icon | 55.7 | 3.7 | 3.9 | 4.0 | the Pokemon's energy type (one disc; two discs for dual types in 2016) | - | ink |
| 7 | Card name (`name`) | text | 15.4 | 4.0 | 16.7 | 3.9 | the Pokemon's name | bold humanist sans, black, left-aligned after the stage tab; the largest text on the card | ink |
| 8 | HP value (`hp_value`) | text | 49.9 | 4.4 | 4.8 | 2.9 | hit points | bold condensed numerals, right-aligned against the type symbol | ink |
| 9 | Previous-stage portrait disc (`evo_inset`) | art window | 2.0 | 5.2 | 9.9 | 8.9 | the Pokemon this card evolves from, as a cropped portrait in a silver ring (absent on Basic) | - | typed |
| 10 | HP label (`hp_label`) | text | 47.9 | 6.1 | 1.7 | 1.1 | labels the number that follows | tiny bold caps, baseline-aligned with the value | ink |
| 11 | Silver bevel around the art window (`art_frame`) | frame plate | 4.5 | 8.5 | 54.0 | 35.4 | frames the illustration | - | edge |
| 12 | Evolves-from line (`evolves_from`) | text | 12.8 | 8.7 | 13.3 | 1.2 | the name of the previous stage | small bold italic sans on a white strip under the name bar | typed |
| 13 | Art window (`art`) | art window | 5.4 | 9.8 | 52.0 | 34.1 | the illustration, landscape, clipped by the window (the stage tab and name bar overlap its top-left corner) | - | edge |
| 14 | Species strip (`dex_strip`) | frame plate | 3.6 | 43.9 | 55.9 | 2.1 | silver strip closing the art window | - | typed |
| 15 | Species line (`dex_text`) | text | 16.3 | 44.3 | 30.0 | 1.4 | National Pokedex number, category, height, weight | small regular sans, centred, caps-and-numerals | ink |
| 16 | Ability label plate (`ability_label`) | icon | 6.1 | 49.0 | 11.9 | 2.9 | marks the block as an Ability (a passive rule, not an attack) | small italic caps reversed out of a red-and-silver lozenge | rows |
| 17 | Ability name (`ability_name`) | text | 20.7 | 49.3 | 13.5 | 3.1 | name of the Ability | bold condensed sans, red; left edge on the attack-name tab | rows |
| 18 | Ability effect text (`ability_text`) | text | 5.5 | 53.0 | 51.8 | 4.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 19 | Attack 1 cost (`atk1_cost`) | icon | 5.4 | 58.9 | 5.7 | 2.8 | energy cost: one type symbol per energy required | row of 3 mm type discs, left-aligned on the text margin | rows |
| 20 | Attack 1 name (`atk1_name`) | text | 20.7 | 59.0 | 16.9 | 2.4 | attack name | bold condensed sans, black; left edge on a fixed tab | rows |
| 21 | Attack 1 damage (`atk1_damage`) | text | 53.9 | 59.0 | 3.3 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | rows |
| 22 | Attack effect text (`atk1_text`) | text | 5.6 | 62.6 | 51.8 | 4.7 | rules text of the block above | regular humanist sans, black, set in a justified or ragged block on the text margin | rows |
| 23 | Flavour box outline (`flavor_box`) | frame plate | 27.8 | 74.4 | 31.2 | 8.3 | silver parallelogram outline with a curled right end that holds the Pokedex entry | - | ink |
| 24 | Rule above weakness and resistance (`wr_rule_top`) | frame plate | 5.4 | 74.5 | 26.6 | 0.3 | divides the attack area from the stat block | - | typed |
| 25 | Weakness label (`weakness_label`) | text | 5.6 | 75.3 | 5.8 | 1.0 | labels the weakness | small bold lowercase sans | ink |
| 26 | Resistance label (`resistance_label`) | text | 16.8 | 75.3 | 6.2 | 0.9 | labels the resistance | small bold lowercase sans | ink |
| 27 | Pokedex entry (`flavor_text`) | text | 31.2 | 75.3 | 21.7 | 6.0 | the Pokedex entry, a sentence or two of flavour text | small italic calligraphic serif, ragged, slanted with the box | ink |
| 28 | Weakness value (`weakness_value`) | icon | 5.5 | 76.7 | 5.5 | 2.4 | type symbol and multiplier of the weakness | type disc plus bold numerals | ink |
| 29 | Resistance value (`resistance_value`) | icon | 16.9 | 76.8 | 6.5 | 2.3 | type symbol and reduction of the resistance (zone stays empty when there is none) | type disc plus bold numerals | ink |
| 30 | Rule under weakness and resistance (`wr_rule_mid`) | frame plate | 5.4 | 79.4 | 22.3 | 0.3 | divides weakness and resistance from retreat | - | typed |
| 31 | Retreat cost (`retreat_value`) | icon | 12.6 | 80.4 | 2.5 | 2.8 | retreat cost as a row of Colorless symbols | row of type discs | ink |
| 32 | Retreat label (`retreat_label`) | text | 5.6 | 81.5 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | ink |
| 33 | Expansion symbol (`set_mark`) | icon | 56.9 | 82.5 | 1.9 | 1.8 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | ink |
| 34 | Illustrator credit (`illustrator`) | text | 35.7 | 83.4 | 10.4 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans | ink |
| 35 | Collector number (`collector_no`) | text | 50.3 | 83.4 | 3.7 | 1.0 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, right-aligned before the rarity mark | ink |
| 36 | Rarity mark (`rarity_mark`) | icon | 54.3 | 83.5 | 0.9 | 0.9 | rarity: circle common, diamond uncommon, star rare | about 1.3 mm glyph after the number | ink |
| 37 | Copyright line (`copyright`) | text | 3.6 | 84.2 | 7.6 | 0.8 | copyright year and owner | tiny regular sans, bottom-left | ink |

### BW-02  Full Art Pokemon (2011)

[Labelled drawing: every measured box of this card, numbered](plates/BW-02.svg)

- Specimen: scan `bw1-113_hires.png` (734 x 1024 px), looked at and measured. API row `bw1-113` (read 2026-12-31): supertype Pokémon; subtypes Basic; rarity Rare Ultra; regulationMark none.
- Art and frame: Full bleed with floating text: the illustration fills everything inside a grey ring; the window, the bevel and the species strip are gone; name bar, tab and flavour box are redrawn as thin silver outlines on the art.
- Legibility: Black text with a white keyline directly on the art; the art is drawn pale and low-contrast in the lower half so the keylined text holds.
- Changed from BW-01: Border yellow to grey (2.6 mm); art window to full bleed; species strip removed; every text zone keeps its position (attack rows land where the same text lands on the gold reprint bw11-114).

Difference sheet against BW-01 (`bw1-6`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Grey-silver border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | marks the Full Art treatment: the yellow border is replaced by a neutral grey ring 2.6 mm wide | - | inh bw1-6 |
| 2 | moved | Full-bleed illustration (`art`) | full-bleed art | 2.7 | 2.5 | 57.7 | 83.0 | the illustration fills the whole field inside the border; no window, no species strip; pale line-art rendering so black text reads on it | - | typed |
| 3 | row | Attack 1 cost (`atk1_cost`) | icon | 5.6 | 49.3 | 5.5 | 2.3 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | typed |
| 4 | row | Attack 1 name (`atk1_name`) | text | 17.3 | 49.3 | 10.5 | 3.2 | attack name | bold condensed sans; left edge on a fixed tab | typed |
| 5 | row | Attack 1 damage (`atk1_damage`) | text | 54.0 | 49.3 | 5.0 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | typed |
| 6 | row | Attack 1 effect text (`atk1_text`) | text | 5.5 | 53.0 | 51.8 | 4.2 | rules text of the attack | regular humanist sans on the text margin | typed |
| 7 | new | Attack 2 cost (`atk2_cost`) | icon | 5.4 | 60.2 | 9.1 | 2.7 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | typed |
| 8 | new | Attack 2 name (`atk2_name`) | text | 17.4 | 60.5 | 13.0 | 2.4 | attack name | bold condensed sans; left edge on a fixed tab | typed |
| 9 | new | Attack 2 damage (`atk2_damage`) | text | 52.7 | 60.5 | 4.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | typed |
| 10 | new | Attack 2 effect text (`atk2_text`) | text | 5.7 | 64.1 | 46.4 | 2.3 | rules text of the attack | regular humanist sans on the text margin | typed |
| 11 | row | Pokedex entry (`flavor_text`) | text | 31.2 | 75.3 | 21.7 | 6.0 | the Pokedex entry, a sentence or two of flavour text | small italic calligraphic serif, ragged, slanted with the box | inh bw1-6 |

- Same place as on BW-01 (within 0.5 mm, same meaning), 19 elements: `stock`, `name_bar`, `stage_badge`, `type_icon`, `name`, `hp_value`, `hp_label`, `flavor_box`, `wr_rule_top`, `weakness_label`, `resistance_label`, `weakness_value`, `wr_rule_mid`, `retreat_value`, `retreat_label`, `set_mark`, `illustrator`, `collector_no`, `copyright`.
- On BW-01 but not on this card: `frame_plate`, `evo_inset`, `evolves_from`, `art_frame`, `dex_strip`, `ability_label`, `ability_name`, `ability_text`, `dex_text`, `resistance_value`, `rarity_mark`.

### BW-03  Pokemon-EX, regular (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-03.svg)

- Specimen: scan `bw4-54_hires.png` (734 x 1024 px), looked at and measured. API row `bw4-54` (read 2026-12-31): supertype Pokémon; subtypes Basic/EX; rarity Rare Holo EX; regulationMark none.
- Art and frame: Bleed behind the frame: no flat ring and no window; the 3D-rendered figure and a starfield run to the trim, and the lower half carries a translucent type panel.
- Legibility: Black text on the translucent panel; name in black with the silver EX logo; rule box in yellow on black.
- Changed from BW-01: No yellow ring; no species strip; EX logo after the name; a rule box (title bar plus two lines) takes the place of the flavour box; the rule above the stat block is lengthened to x 51.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card; corner cut about 2.4 mm on the scan | - | inh bw1-6 |
| 2 | Dark starfield border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | no flat border colour: a dark ring with printed gold light-streaks and sparkles; the illustration's glow runs across it | - | inh bw1-6 |
| 3 | Type-coloured frame plate (Psychic purple) (`frame_plate`) | frame plate | 2.6 | 2.5 | 57.9 | 83.0 | the Pokemon's type by colour and texture (Grass green here); every other element sits on it | - | inh bw1-6 |
| 4 | Illustration breaking the window (`art`) | full-bleed art | 2.6 | 2.5 | 57.9 | 72.0 | the Pokemon is drawn over the frame: a window outline survives at the left (x 5-6 mm, y 33-47) but the figure and its light effects cross the name bar, the plate and the border | - | typed |
| 5 | Silver name bar with the three-stripe swoosh (`name_bar`) | frame plate | 13.5 | 2.9 | 35.0 | 5.6 | carrier for the name; the black-and-white swoosh at its right end is the era's signature | - | inh bw1-6 |
| 6 | Stage label on the silver corner tab (`stage_badge`) | text | 2.6 | 3.6 | 9.5 | 3.2 | evolution stage: BASIC, STAGE 1, STAGE 2 | wide outlined caps, grey on silver, the numeral larger than the word | inh bw1-6 |
| 7 | Type symbol (`type_icon`) | icon | 55.7 | 3.7 | 3.9 | 4.0 | the Pokemon's energy type (one disc; two discs for dual types in 2016) | - | inh bw1-6 |
| 8 | Card name (`name`) | text | 15.5 | 4.0 | 14.3 | 2.9 | the Pokemon's name | bold humanist sans, black, left-aligned after the stage tab; the largest text on the card | inh bw1-6 |
| 9 | EX logo (`name_suffix`) | icon | 30.3 | 4.0 | 7.2 | 3.9 | mechanic mark: the card is a Pokemon-EX (worth two Prize cards); part of the card's name | heavy italic gold letters with a dark outline, set directly after the name on the same baseline | typed |
| 10 | HP value (`hp_value`) | text | 49.9 | 4.4 | 4.8 | 2.9 | hit points | bold condensed numerals, right-aligned against the type symbol | inh bw1-6 |
| 11 | HP label (`hp_label`) | text | 47.9 | 6.1 | 1.7 | 1.1 | labels the number that follows | tiny bold caps, baseline-aligned with the value | inh bw1-6 |
| 12 | Attack 1 cost (`atk1_cost`) | icon | 5.6 | 50.7 | 5.6 | 2.8 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | typed |
| 13 | Attack 1 name (`atk1_name`) | text | 17.3 | 51.0 | 7.6 | 2.3 | attack name | bold condensed sans; left edge on a fixed tab | typed |
| 14 | Attack 1 damage (`atk1_damage`) | text | 54.0 | 51.0 | 4.9 | 2.3 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | typed |
| 15 | Attack 1 effect text (`atk1_text`) | text | 5.5 | 54.6 | 51.8 | 4.7 | rules text of the attack | regular humanist sans on the text margin | typed |
| 16 | Attack 2 cost (`atk2_cost`) | icon | 5.3 | 61.7 | 9.2 | 2.8 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | typed |
| 17 | Attack 2 name (`atk2_name`) | text | 17.5 | 62.0 | 10.8 | 3.2 | attack name | bold condensed sans; left edge on a fixed tab | typed |
| 18 | Attack 2 damage (`atk2_damage`) | text | 52.8 | 62.0 | 4.5 | 2.3 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | typed |
| 19 | Attack 2 effect text (`atk2_text`) | text | 5.8 | 65.7 | 44.6 | 2.1 | rules text of the attack | regular humanist sans on the text margin | typed |
| 20 | Rule above weakness and resistance (`wr_rule_top`) | frame plate | 5.4 | 74.4 | 45.6 | 0.3 | divides the attack area from the stat block; on EX cards it runs on to meet the rule box | - | inh bw1-6 |
| 21 | Pokemon-EX rule box (`ex_rule_box`) | frame plate | 28.6 | 74.8 | 30.6 | 7.8 | replaces the flavour box: silver-edged panel carrying the mechanic's rule | - | typed |
| 22 | Rule box title bar (`ex_rule_title`) | text | 30.8 | 75.2 | 27.1 | 1.8 | names the rule (Pokemon-EX rule) | small bold italic sans, yellow reversed out of a black bar | typed |
| 23 | Weakness label (`weakness_label`) | text | 5.6 | 75.3 | 5.8 | 1.0 | labels the weakness | small bold lowercase sans | inh bw1-6 |
| 24 | Resistance label (`resistance_label`) | text | 16.8 | 75.3 | 6.2 | 0.9 | labels the resistance | small bold lowercase sans | inh bw1-6 |
| 25 | Weakness value (`weakness_value`) | icon | 5.7 | 76.9 | 5.3 | 2.1 | type symbol and multiplier of the weakness | type disc plus bold numerals | inh bw1-6 |
| 26 | Rule box text (`ex_rule_text`) | text | 31.8 | 78.0 | 21.6 | 2.4 | the Prize-card penalty rule of the mechanic | tiny bold condensed sans, black on a yellow panel, two lines | typed |
| 27 | Rule under weakness and resistance (`wr_rule_mid`) | frame plate | 5.4 | 79.4 | 22.3 | 0.3 | divides weakness and resistance from retreat | - | inh bw1-6 |
| 28 | Retreat cost (`retreat_value`) | icon | 12.6 | 80.4 | 5.6 | 2.8 | retreat cost as a row of Colorless symbols | row of type discs | inh bw1-6 |
| 29 | Retreat label (`retreat_label`) | text | 5.6 | 81.5 | 4.3 | 0.9 | labels the retreat cost | small bold lowercase sans | inh bw1-6 |
| 30 | Expansion symbol (`set_mark`) | icon | 56.8 | 82.8 | 2.1 | 1.6 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | inh bw1-6 |
| 31 | Rarity mark (`rarity_mark`) | icon | 54.2 | 83.3 | 1.2 | 1.2 | rarity: white star (ultra-rare class); faint against the pale ground on this scan | about 1.3 mm glyph after the number | inh bw1-6 |
| 32 | Collector number (`collector_no`) | text | 50.1 | 83.4 | 3.9 | 1.0 | card number / printed set total (a number above the total marks a secret rare) | tiny bold italic numerals, right-aligned before the rarity mark | inh bw1-6 |
| 33 | Illustrator credit (`illustrator`) | text | 38.7 | 83.5 | 7.4 | 0.9 | the artist, prefixed Illus. | tiny bold italic sans | inh bw1-6 |
| 34 | Copyright line (`copyright`) | text | 3.6 | 84.2 | 7.6 | 0.7 | copyright year and owner | tiny regular sans, bottom-left | inh bw1-6 |

### BW-04  Pokemon-EX, Full Art (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-04.svg)

- Specimen: scan `bw4-98_hires.png` (734 x 1024 px), looked at and measured. API row `bw4-98` (read 2026-12-31): supertype Pokémon; subtypes Basic/EX; rarity Rare Ultra; regulationMark none.
- Art and frame: Full bleed with floating text inside a charcoal ring 2.5 mm wide.
- Legibility: Black text with a white keyline; foot line in black with a white keyline; rarity mark becomes a white star.
- Changed from BW-03: Same rows as BW-03 on the same card text; ring added; texture over the whole face (finish: [../finishes.md](../finishes.md)).

Difference sheet against BW-03 (`bw4-54`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Charcoal border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Full Art treatment: flat dark-grey ring, 2.5 to 2.6 mm | - | inh bw4-54 |
| 2 | moved | Full-bleed illustration (`art`) | full-bleed art | 2.5 | 2.6 | 57.9 | 82.9 | the illustration fills the whole field inside the border: figure with a gold keyline on a streaked energy ground; every text zone floats on it | - | inh bw4-54 |
| 3 | restyled | Silver name bar with the three-stripe swoosh (`name_bar`) | frame plate | 13.5 | 2.9 | 35.0 | 5.6 | carrier for the name: silver bar with a blue holo gradient and the swoosh, floating on the art | - | inh bw4-54 |
| 4 | row | Attack 1 cost (`atk1_cost`) | icon | 5.6 | 50.7 | 5.6 | 2.8 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | inh bw4-54 |
| 5 | row | Attack 1 name (`atk1_name`) | text | 17.3 | 51.0 | 7.6 | 2.3 | attack name | bold condensed sans; left edge on a fixed tab | inh bw4-54 |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 54.0 | 51.0 | 4.9 | 2.3 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh bw4-54 |
| 7 | row | Attack 1 effect text (`atk1_text`) | text | 5.5 | 54.6 | 51.8 | 4.7 | rules text of the attack | regular humanist sans on the text margin | inh bw4-54 |
| 8 | row | Attack 2 cost (`atk2_cost`) | icon | 5.3 | 61.7 | 9.2 | 2.8 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | inh bw4-54 |
| 9 | row | Attack 2 name (`atk2_name`) | text | 17.5 | 62.0 | 10.8 | 3.2 | attack name | bold condensed sans; left edge on a fixed tab | inh bw4-54 |
| 10 | row | Attack 2 damage (`atk2_damage`) | text | 52.8 | 62.0 | 4.5 | 2.3 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh bw4-54 |
| 11 | row | Attack 2 effect text (`atk2_text`) | text | 5.8 | 65.7 | 44.6 | 2.1 | rules text of the attack | regular humanist sans on the text margin | inh bw4-54 |
| 12 | restyled | Rarity mark (`rarity_mark`) | icon | 54.1 | 83.5 | 1.5 | 1.1 | rarity: white star (ultra rare) | about 1.3 mm glyph after the number | inh bw4-54 |

- Same place as on BW-03 (within 0.5 mm, same meaning), 21 elements: `stock`, `stage_badge`, `type_icon`, `name`, `name_suffix`, `hp_value`, `hp_label`, `wr_rule_top`, `ex_rule_box`, `ex_rule_title`, `weakness_label`, `resistance_label`, `weakness_value`, `ex_rule_text`, `wr_rule_mid`, `retreat_value`, `retreat_label`, `set_mark`, `illustrator`, `collector_no`, `copyright`.
- On BW-03 but not on this card: `frame_plate`.

### BW-05  Gold secret-rare Pokemon (2013)

[Labelled drawing: every measured box of this card, numbered](plates/BW-05.svg)

- Specimen: scan `bw11-114_hires.png` (734 x 1024 px), looked at and measured. API row `bw11-114` (read 2026-12-31): not cached (the API answered 5xx for this set's list); class as printed on the scan.
- Art and frame: Full bleed, tone on tone: the whole face is one gold; the drawing is line work in a darker gold; the ring is only a tone step.
- Legibility: Black text straight on the gold; no keyline needed because the ground is flat.
- Changed from BW-02: Same zones and the same row positions as bw1-113 (same card text). Collector number above the set total (114/113) and a white star.

Difference sheet against BW-01 (`bw1-6`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Gold border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | secret-rare treatment: the ring is the same gold as the field, set off only by a tone step about 2.7 mm from the edge | - | inh bw1-113 |
| 2 | moved | Tone-on-tone gold illustration (`art`) | full-bleed art | 2.7 | 2.7 | 57.6 | 82.6 | the Full Art drawing reduced to darker-gold line work on a flat gold field; the whole card is one metal colour | - | inh bw1-113 |
| 3 | restyled | Silver name bar with the three-stripe swoosh (`name_bar`) | frame plate | 13.5 | 2.9 | 35.0 | 5.6 | name bar drawn only as a darker-gold outline with the swoosh | - | inh bw1-113 |
| 4 | row | Attack 1 cost (`atk1_cost`) | icon | 5.6 | 49.3 | 5.5 | 2.3 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | inh bw1-113 |
| 5 | row | Attack 1 name (`atk1_name`) | text | 17.3 | 49.3 | 10.5 | 3.2 | attack name | bold condensed sans; left edge on a fixed tab | inh bw1-113 |
| 6 | row | Attack 1 damage (`atk1_damage`) | text | 54.0 | 49.3 | 5.0 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh bw1-113 |
| 7 | row | Attack 1 effect text (`atk1_text`) | text | 5.5 | 53.0 | 51.8 | 4.2 | rules text of the attack | regular humanist sans on the text margin | inh bw1-113 |
| 8 | new | Attack 2 cost (`atk2_cost`) | icon | 5.4 | 60.2 | 9.1 | 2.7 | energy cost: one type symbol per energy required | row of type discs about 2.8 mm across, left-aligned on the text margin | inh bw1-113 |
| 9 | new | Attack 2 name (`atk2_name`) | text | 17.4 | 60.5 | 13.0 | 2.4 | attack name | bold condensed sans; left edge on a fixed tab | inh bw1-113 |
| 10 | new | Attack 2 damage (`atk2_damage`) | text | 52.7 | 60.5 | 4.5 | 2.4 | base damage (with +, x or - modifiers when present) | bold condensed numerals, right-aligned on the text margin | inh bw1-113 |
| 11 | new | Attack 2 effect text (`atk2_text`) | text | 5.7 | 64.1 | 46.4 | 2.3 | rules text of the attack | regular humanist sans on the text margin | inh bw1-113 |
| 12 | row | Pokedex entry (`flavor_text`) | text | 31.2 | 75.3 | 21.7 | 6.0 | the Pokedex entry, a sentence or two of flavour text | small italic calligraphic serif, ragged, slanted with the box | inh bw1-113 |
| 13 | restyled | Rarity mark (`rarity_mark`) | icon | 54.2 | 83.5 | 1.2 | 1.2 | rarity: white star (secret rare; the number 114 exceeds the printed total 113) | about 1.2 mm glyph after the number | typed |

- Same place as on BW-01 (within 0.5 mm, same meaning), 18 elements: `stock`, `stage_badge`, `type_icon`, `name`, `hp_value`, `hp_label`, `flavor_box`, `wr_rule_top`, `weakness_label`, `resistance_label`, `weakness_value`, `wr_rule_mid`, `retreat_value`, `retreat_label`, `set_mark`, `illustrator`, `collector_no`, `copyright`.
- On BW-01 but not on this card: `frame_plate`, `evo_inset`, `evolves_from`, `art_frame`, `dex_strip`, `ability_label`, `ability_name`, `ability_text`, `dex_text`, `resistance_value`.

### BW-06  Trainer: Supporter (2011)

[Labelled drawing: every measured box of this card, numbered](plates/BW-06.svg)

- Specimen: scan `bw1-101_hires.png` (734 x 1024 px), looked at and measured. API row `bw1-101` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Uncommon; regulationMark none.
- Art and frame: Window: landscape art in a bevelled window under a full-width name lozenge.
- Legibility: Black text on a brushed-silver panel; the rules text is centred vertically in the panel, so short texts float in the middle.
- Changed from the 2010 frame: Header band with the TRAINER wordmark and a coloured subclass tab (orange Supporter); the subclass colour repeats in the edge ticks and in the rule strip at the foot.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | same border as Pokemon cards of the era | - | typed |
| 3 | Header band (`header_band`) | frame plate | 2.9 | 2.4 | 57.4 | 5.8 | silver band across the top carrying the class wordmark and the subclass tab | - | typed |
| 4 | Silver trainer frame (`frame_plate`) | frame plate | 2.7 | 2.5 | 57.5 | 82.8 | brushed-metal field shared by every Trainer card; the class is carried by colour accents, not by the plate | - | edge |
| 5 | TRAINER wordmark (`class_banner`) | text | 4.5 | 3.7 | 19.2 | 3.5 | card class: Trainer | very wide outlined caps, grey on the silver header band | ink |
| 6 | Subclass tab (ITEM / SUPPORTER / STADIUM) (`subclass_label`) | text | 41.2 | 3.8 | 19.5 | 4.4 | Trainer subclass, by word and by colour: Item blue, Supporter orange, Stadium green | heavy italic caps in the subclass colour on a white slanted tab behind a black diagonal stroke | ink |
| 7 | Name lozenge (`name_bar`) | frame plate | 4.6 | 8.9 | 53.6 | 4.9 | rounded silver bar that carries the card name | - | edge |
| 8 | Card name (`name`) | text | 7.0 | 10.0 | 24.8 | 3.3 | the card's name | bold humanist sans, black, left-aligned in the lozenge | ink |
| 9 | Art window bevel (`art_frame`) | frame plate | 6.1 | 13.8 | 50.7 | 32.2 | silver bevel around the illustration | - | edge |
| 10 | Art window (`art`) | art window | 6.4 | 13.8 | 50.0 | 31.1 | the illustration: the item, the character or the place | - | edge |
| 11 | Rules text panel (`text_panel`) | frame plate | 5.4 | 46.1 | 52.0 | 29.0 | brushed-silver panel for the rules text; short tick marks in the subclass colour run down both outer edges | - | edge |
| 12 | Rules text (`rules_text`) | text | 8.7 | 60.8 | 32.8 | 2.0 | what the card does | regular humanist sans, black, ragged-left block centred vertically in the panel | ink |
| 13 | Class rule strip (`class_rule_strip`) | frame plate | 6.0 | 76.1 | 50.9 | 5.8 | gradient strip in the subclass colour under the text panel | - | ink |
| 14 | Class rule text (`class_rule_text`) | text | 8.0 | 76.8 | 43.9 | 3.5 | the standing rule of the subclass (how many may be played, when) | small regular sans with italic parenthesis, black on the coloured strip | ink |
| 15 | Expansion symbol (`set_mark`) | icon | 56.6 | 82.1 | 1.9 | 2.7 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | ink |
| 16 | Tick row under the strip (`class_ticks`) | frame plate | 8.6 | 82.5 | 16.1 | 2.0 | decorative vertical ticks in the subclass colour | - | ink |
| 17 | Collector number (`collector_no`) | text | 48.8 | 83.8 | 5.1 | 1.0 | card number / printed set total | tiny bold italic numerals, right-aligned before the rarity mark | ink |
| 18 | Rarity mark (`rarity_mark`) | icon | 54.3 | 83.8 | 1.0 | 1.0 | rarity: circle common, diamond uncommon, star rare | about 1 mm glyph after the number | ink |
| 19 | Copyright line (`copyright`) | text | 3.5 | 83.9 | 7.6 | 1.3 | copyright year and owner | tiny regular sans, bottom-left | ink |
| 20 | Illustrator credit (`illustrator`) | text | 36.5 | 83.9 | 9.7 | 1.3 | the artist, prefixed Illus. | tiny bold italic sans, right-aligned at x 46.3 | ink |

### BW-07  Trainer: Item (2011)

[Labelled drawing: every measured box of this card, numbered](plates/BW-07.svg)

- Specimen: scan `bw1-100_hires.png` (734 x 1024 px), looked at and measured. API row `bw1-100` (read 2026-12-31): supertype Trainer; subtypes Item; rarity Common; regulationMark none.
- Art and frame: As BW-06.
- Legibility: As BW-06.
- Changed from BW-06: Subclass tab blue and shorter (x 49.2 to 60.7); rule strip blue.

Difference sheet against BW-06 (`bw1-101`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | row | Rules text (`rules_text`) | text | 8.7 | 60.8 | 37.4 | 2.0 | what the card does | regular humanist sans, black, ragged-left block centred vertically in the panel | ink |
| 2 | moved | Tick row under the strip (`class_ticks`) | frame plate | 12.3 | 82.5 | 12.4 | 1.8 | decorative vertical ticks in the subclass colour | - | ink |

- Same place as on BW-06 (within 0.5 mm, same meaning), 18 elements: `stock`, `border`, `header_band`, `frame_plate`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `class_rule_text`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`, `illustrator`.
- On BW-06 but not on this card: none.

### BW-08  Trainer: Stadium (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-08.svg)

- Specimen: scan `bw4-91_hires.png` (734 x 1024 px), looked at and measured. API row `bw4-91` (read 2026-12-31): supertype Trainer; subtypes Stadium; rarity Uncommon; regulationMark none.
- Art and frame: As BW-06.
- Legibility: As BW-06.
- Changed from BW-06: Subclass tab green; the class rule runs to three lines.

Difference sheet against BW-06 (`bw1-101`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Subclass tab (ITEM / SUPPORTER / STADIUM) (`subclass_label`) | text | 44.3 | 3.8 | 15.1 | 3.2 | Trainer subclass, by word and by colour: Item blue, Supporter orange, Stadium green | heavy italic caps in the subclass colour on a white slanted tab behind a black diagonal stroke | typed |
| 2 | row | Rules text (`rules_text`) | text | 8.6 | 59.2 | 45.7 | 4.6 | what the card does | regular humanist sans, black, ragged-left block centred vertically in the panel | ink |
| 3 | moved | Class rule text (`class_rule_text`) | text | 8.0 | 76.5 | 46.8 | 4.6 | the standing rule of the subclass (how many may be played, when) | small regular sans with italic parenthesis, black on the coloured strip | ink |

- Same place as on BW-06 (within 0.5 mm, same meaning), 17 elements: `stock`, `border`, `header_band`, `frame_plate`, `class_banner`, `name_bar`, `name`, `art_frame`, `art`, `text_panel`, `class_rule_strip`, `set_mark`, `class_ticks`, `collector_no`, `rarity_mark`, `copyright`, `illustrator`.
- On BW-06 but not on this card: none.

### BW-09  Trainer: Item with Pokemon Tool strip (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-09.svg)

- Specimen: scan `bw4-87_hires.png` (734 x 1024 px), looked at and measured. API row `bw4-87` (read 2026-12-31): supertype Trainer; subtypes Pokémon Tool; rarity Uncommon; regulationMark none.
- Art and frame: Window, shortened by the Tool strip.
- Legibility: As BW-06.
- Changed from BW-07: A strip 5 mm high between art and panel (label plus attach rule); art and panel each give up about 4 mm.

Difference sheet against BW-06 (`bw1-101`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | moved | Art window bevel (`art_frame`) | frame plate | 6.1 | 13.8 | 50.7 | 31.0 | silver bevel around the illustration | - | edge |
| 2 | new | Pokemon Tool strip (`tool_strip`) | frame plate | 5.6 | 44.6 | 51.8 | 5.0 | extra strip between art and rules that turns an Item into a Pokemon Tool (attaches to a Pokemon) | - | typed |
| 3 | new | Pokemon Tool label (`tool_label`) | text | 6.5 | 44.9 | 14.7 | 1.4 | sub-subclass: Pokemon Tool | bold italic sans, blue, on a white tab at the left of the strip | ink |
| 4 | new | Tool attach rule (`tool_rule_text`) | text | 8.2 | 45.0 | 48.8 | 4.3 | the standing rule for Tools (attach to one Pokemon that has none) | small regular sans, two lines, the first starting after the label tab | ink |
| 5 | moved | Rules text panel (`text_panel`) | frame plate | 5.4 | 50.3 | 52.0 | 24.8 | brushed-silver panel for the rules text; short tick marks in the subclass colour run down both outer edges | - | edge |
| 6 | row | Rules text (`rules_text`) | text | 8.6 | 56.3 | 45.8 | 10.5 | what the card does | regular humanist sans, black, ragged-left block centred vertically in the panel | ink |
| 7 | moved | Tick row under the strip (`class_ticks`) | frame plate | 12.3 | 82.5 | 12.4 | 1.8 | decorative vertical ticks in the subclass colour | - | ink |

- Same place as on BW-06 (within 0.5 mm, same meaning), 16 elements: `stock`, `border`, `header_band`, `frame_plate`, `class_banner`, `subclass_label`, `name_bar`, `name`, `art`, `class_rule_strip`, `class_rule_text`, `set_mark`, `collector_no`, `rarity_mark`, `copyright`, `illustrator`.
- On BW-06 but not on this card: none.

### BW-10  ACE SPEC Trainer (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-10.svg)

- Specimen: scan `bw7-137_hires.png` (734 x 1024 px), looked at and measured. API row `bw7-137` (read 2026-12-31): supertype Trainer; subtypes Item/ACE SPEC; rarity Rare ACE; regulationMark none.
- Art and frame: Window, as BW-07; the vertical ACE SPEC wordmarks overprint the border and the frame edge.
- Legibility: White name on a black lozenge; rules text on a dark brushed panel.
- Changed from BW-07: Dark-grey ring; TRAINER in red; two rotated chrome wordmarks (upper right, lower left) and a rotated rule capsule on the right edge.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Dark-grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | ACE SPEC treatment: the yellow border becomes dark grey; the ACE SPEC wordmarks overprint it on both sides | - | typed |
| 3 | Header band (`header_band`) | frame plate | 2.9 | 2.4 | 57.4 | 5.8 | silver band across the top carrying the class wordmark and the subclass tab | - | typed |
| 4 | Silver trainer frame (`frame_plate`) | frame plate | 2.7 | 2.5 | 57.5 | 82.8 | brushed-metal field shared by every Trainer card; the class is carried by colour accents, not by the plate | - | typed |
| 5 | TRAINER wordmark (`class_banner`) | text | 4.5 | 3.7 | 19.2 | 3.5 | card class: Trainer; printed in a red gradient on ACE SPEC cards | very wide outlined caps, grey on the silver header band | typed |
| 6 | Subclass tab (ITEM / SUPPORTER / STADIUM) (`subclass_label`) | text | 49.2 | 3.8 | 11.5 | 4.4 | Trainer subclass, by word and by colour: Item blue, Supporter orange, Stadium green | heavy italic caps in the subclass colour on a white slanted tab behind a black diagonal stroke | typed |
| 7 | ACE SPEC wordmark, right edge (`ace_wordmark_r`) | stamp | 54.5 | 7.0 | 7.0 | 41.9 | mechanic mark: ACE SPEC (one per deck); reads top to bottom | huge heavy italic caps rotated 90 degrees, red-to-blue chrome, overlapping border and art | typed |
| 8 | Name lozenge (black on ACE SPEC) (`name_bar`) | frame plate | 4.6 | 8.9 | 54.2 | 5.2 | rounded silver bar that carries the card name | - | edge |
| 9 | Card name (`name`) | text | 7.0 | 10.0 | 25.8 | 3.3 | the card's name | bold humanist sans, white reversed out of a black lozenge | typed |
| 10 | Art window bevel (`art_frame`) | frame plate | 6.0 | 14.0 | 50.9 | 32.0 | silver bevel around the illustration | - | edge |
| 11 | Art window (`art`) | art window | 6.0 | 14.0 | 49.9 | 30.9 | the illustration: the item, the character or the place | - | edge |
| 12 | ACE SPEC wordmark, left edge (`ace_wordmark_l`) | stamp | 1.8 | 40.0 | 6.7 | 41.7 | the same mark repeated, reading bottom to top | same lettering, rotated the other way | typed |
| 13 | Rules text panel (`text_panel`) | frame plate | 5.8 | 46.0 | 51.2 | 29.0 | brushed-silver panel for the rules text; short tick marks in the subclass colour run down both outer edges | - | edge |
| 14 | ACE SPEC rule capsule (`ace_rule_capsule`) | frame plate | 55.9 | 47.5 | 5.2 | 33.9 | vertical blue-to-red capsule on the right edge holding the deck-limit rule | - | typed |
| 15 | ACE SPEC rule text (`ace_rule_text`) | text | 56.6 | 49.0 | 3.6 | 30.5 | the one-per-deck rule of the mechanic | small regular sans with bold italic mechanic name, white, rotated 90 degrees, two lines | typed |
| 16 | Rules text (`rules_text`) | text | 8.5 | 56.2 | 44.5 | 10.6 | what the card does | regular humanist sans, black, ragged-left block centred vertically in the panel | typed |
| 17 | Class rule strip (`class_rule_strip`) | frame plate | 5.5 | 75.8 | 52.0 | 5.8 | gradient strip in the subclass colour under the text panel | - | ink |
| 18 | Class rule text (`class_rule_text`) | text | 8.1 | 76.8 | 44.2 | 3.5 | the standing rule of the subclass (how many may be played, when) | small regular sans with italic parenthesis, black on the coloured strip | ink |
| 19 | Expansion symbol (`set_mark`) | icon | 56.2 | 82.0 | 3.2 | 2.8 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | ink |
| 20 | Tick row under the strip (`class_ticks`) | frame plate | 8.2 | 82.4 | 16.6 | 2.2 | decorative vertical ticks in the subclass colour | - | typed |
| 21 | Rarity mark (`rarity_mark`) | icon | 54.2 | 83.7 | 1.2 | 1.2 | rarity: white star | about 1 mm glyph after the number | typed |
| 22 | Collector number (`collector_no`) | text | 48.8 | 83.8 | 5.2 | 1.0 | card number / printed set total | tiny bold italic numerals, right-aligned before the rarity mark | ink |
| 23 | Copyright line (`copyright`) | text | 3.5 | 83.9 | 7.6 | 1.3 | copyright year and owner | tiny regular sans, bottom-left | ink |
| 24 | Illustrator credit (`illustrator`) | text | 38.5 | 83.9 | 7.7 | 1.2 | the artist, prefixed Illus. | tiny bold italic sans, right-aligned at x 46.3 | ink |

### BW-11  Full Art Supporter (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-11.svg)

- Specimen: scan `bw7-149_hires.png` (734 x 1024 px), looked at and measured. API row `bw7-149` (read 2026-12-31): supertype Trainer; subtypes Supporter; rarity Rare Ultra; regulationMark none.
- Art and frame: Full bleed with floating text: a portrait-format figure fills the card inside a grey ring; header band, name lozenge, ticks and rule strip float on it; the text panel is gone.
- Legibility: Black rules text with a white keyline on the art.
- Changed from BW-06: First Trainer without a text panel; white star.

Difference sheet against BW-06 (`bw1-101`).

| # | vs base | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | restyled | Grey border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | Full Art treatment: neutral grey ring, 2.5 mm | - | inh bw1-101 |
| 2 | moved | Full-bleed illustration (`art`) | full-bleed art | 2.5 | 2.5 | 57.9 | 83.0 | the character portrait fills the field inside the border; header band, name lozenge, rule strip and edge ticks float on it; no text panel | - | typed |
| 3 | row | Rules text (`rules_text`) | text | 8.6 | 58.6 | 46.0 | 4.7 | what the card does | regular humanist sans, black with a white keyline so it reads on the illustration | inh bw1-101 |
| 4 | restyled | Rarity mark (`rarity_mark`) | icon | 54.2 | 83.7 | 1.2 | 1.2 | rarity: white star (ultra rare) | about 1 mm glyph after the number | inh bw1-101 |

- Same place as on BW-06 (within 0.5 mm, same meaning), 13 elements: `stock`, `header_band`, `class_banner`, `subclass_label`, `name_bar`, `name`, `class_rule_strip`, `class_rule_text`, `class_ticks`, `set_mark`, `collector_no`, `copyright`, `illustrator`.
- On BW-06 but not on this card: `frame_plate`, `art_frame`, `text_panel`.

### BW-12  Basic Energy (2011)

[Labelled drawing: every measured box of this card, numbered](plates/BW-12.svg)

- Specimen: scan `bw1-106_hires.png` (734 x 1024 px), looked at and measured. API row `bw1-106` (read 2026-12-31): supertype Energy; subtypes Basic; rarity Common; regulationMark none.
- Art and frame: Full field: a flat checked field in the type colour with one large symbol (about 29 mm); no illustration.
- Legibility: The only words are the ENERGY wordmark and the foot line.
- Changed from the 2010 frame: Header band with wordmark and a small type symbol; silver foot band; no name, no rules text, no illustrator.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | same border as the rest of the era | - | typed |
| 3 | Header band (`header_band`) | frame plate | 2.5 | 2.8 | 57.9 | 5.4 | silver band carrying the class wordmark and the type symbol | - | edge |
| 4 | Type symbol (`type_icon`) | icon | 55.4 | 3.6 | 4.3 | 4.2 | the type of energy the card provides (one disc) | - | typed |
| 5 | ENERGY wordmark (`class_banner`) | text | 4.6 | 3.8 | 21.5 | 3.4 | card class: Energy; coloured with the energy type on basic Energy | very wide outlined caps in the type colour | typed |
| 6 | Energy field (`art`) | full-bleed art | 2.7 | 8.2 | 57.5 | 73.0 | no window and no rules text: a type-coloured field with a woven check texture, a flare and one large type symbol | - | edge |
| 7 | Large type symbol (`energy_symbol`) | icon | 17.2 | 39.6 | 28.6 | 29.8 | the energy type, readable across a table; the card's whole meaning | - | typed |
| 8 | Pokemon League stamp (`promo_stamp`) | stamp | 48.9 | 68.1 | 9.1 | 14.9 | event overprint on this copy (organised-play distribution); not part of the base design | logo lock-up printed over the field | typed |
| 9 | Foot band (`foot_band`) | frame plate | 2.7 | 81.3 | 57.5 | 4.0 | plain band in the type colour under a thin rule; carries the information line | - | edge |
| 10 | Expansion symbol (`set_mark`) | icon | 56.7 | 82.6 | 2.1 | 2.0 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | typed |
| 11 | Collector number (`collector_no`) | text | 48.7 | 83.8 | 5.3 | 1.0 | card number / printed set total | tiny bold italic numerals, right-aligned before the rarity mark | typed |
| 12 | Rarity mark (`rarity_mark`) | icon | 54.3 | 83.8 | 1.0 | 1.0 | rarity: circle common, diamond uncommon, star rare | about 1 mm glyph after the number | typed |
| 13 | Copyright line (`copyright`) | text | 3.6 | 84.2 | 7.6 | 0.9 | copyright year and owner | tiny regular sans, bottom-left | typed |

### BW-13  Special Energy (2012)

[Labelled drawing: every measured box of this card, numbered](plates/BW-13.svg)

- Specimen: scan `bw4-92_hires.png` (734 x 1024 px), looked at and measured. API row `bw4-92` (read 2026-12-31): supertype Energy; subtypes Special; rarity Uncommon; regulationMark none.
- Art and frame: Window: full-width art (57.5 x 47.2 mm) above a text panel.
- Legibility: Black text on a silver panel; the name sits on an underline rule.
- Changed from BW-12: Provided-energy symbols in the header; a Special Energy tab over the art; name moved below the art.

Full sheet: every element found on the scan, top to bottom.

| # | element | layer | x | y | w | h | encodes | typographic role | how |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Card stock, die-cut with rounded corners (`stock`) | stock | 0.0 | 0.0 | 63.0 | 88.0 | the physical card | - | typed |
| 2 | Yellow border ring (`border`) | border | 0.0 | 0.0 | 63.0 | 88.0 | same border as the rest of the era | - | typed |
| 3 | Header band (`header_band`) | frame plate | 2.5 | 2.8 | 57.9 | 5.5 | silver band carrying the class wordmark and the type symbol | - | edge |
| 4 | Provided-energy symbols (`provides_icons`) | icon | 50.4 | 3.6 | 8.2 | 4.0 | what the card provides (here two Colorless discs) | row of type discs, right-aligned in the header band | typed |
| 5 | ENERGY wordmark (`class_banner`) | text | 4.6 | 3.7 | 21.9 | 3.5 | card class: Energy; dark grey on Special Energy | very wide outlined caps in the type colour | typed |
| 6 | Art window (`art`) | art window | 2.7 | 8.3 | 57.5 | 47.2 | full-width illustration of the energy; the header band and the Special Energy tab overlap its top | - | edge |
| 7 | Special Energy tab (`subclass_label`) | text | 4.2 | 10.6 | 22.5 | 3.8 | subclass: Special Energy (limited to four copies) | bold sans, black, in a silver lozenge tab hanging under the header | typed |
| 8 | Text panel (`text_panel`) | frame plate | 2.7 | 55.5 | 57.5 | 25.5 | flat grey panel for name and rules | - | edge |
| 9 | Card name (`name`) | text | 5.2 | 57.3 | 30.1 | 2.5 | the card's name | bold humanist sans, black, left-aligned, above a full-width black underline | ink |
| 10 | Underline rule (`name_rule`) | frame plate | 5.2 | 60.4 | 52.6 | 0.5 | separates the name from the rules | - | typed |
| 11 | Rules text (`rules_text`) | text | 5.4 | 62.1 | 41.2 | 2.1 | what the energy provides and any conditions | regular humanist sans, black, top-aligned under the rule | typed |
| 12 | Foot band (`foot_band`) | frame plate | 2.7 | 81.0 | 57.5 | 4.2 | silver band carrying the information line | - | edge |
| 13 | Expansion symbol (`set_mark`) | icon | 56.7 | 82.6 | 2.1 | 2.0 | which expansion the card belongs to | pictogram about 2 mm square at the bottom-right corner | typed |
| 14 | Illustrator credit (`illustrator`) | text | 35.7 | 83.8 | 10.5 | 1.5 | the artist, prefixed Illus. | tiny bold italic sans, right-aligned at x 46.2 | ink |
| 15 | Collector number (`collector_no`) | text | 48.7 | 83.8 | 5.3 | 1.0 | card number / printed set total | tiny bold italic numerals, right-aligned before the rarity mark | typed |
| 16 | Rarity mark (`rarity_mark`) | icon | 54.3 | 83.8 | 1.0 | 1.0 | rarity: circle common, diamond uncommon, star rare | about 1 mm glyph after the number | typed |
| 17 | Copyright line (`copyright`) | text | 3.6 | 84.2 | 7.6 | 0.9 | copyright year and owner | tiny regular sans, bottom-left | typed |

**Black & White variants seen but not tabulated** (looked at in the named scans): Team Plasma Pokemon bw8-17 (blue ring instead of yellow, a Team Plasma flag under the HP at the top-right of the art, a large shield watermark printed on the plate under the text); Dragon type bw6-97 (regular frame with a two-tone olive and gold plate); shiny secret rare bw4-102 (regular frame, number 102/99, the Pokedex entry replaced by a note about the colour); ACE SPEC Tool bw9-108 (ACE SPEC frame plus the Tool strip, wordmarks in blue and red). `bw5-111` is only 366 x 512 px and was not measured.
