# Reference, 2011 to 2026: how the measurements were made

Fifteen years of frames, 2011 to 2026, in 82 sheets with 2,215 measured boxes. This page gives the findings, how each box is known, and which
fields of a card's data pick its frame.

The sheets hold frame and zone anatomy only. Finishes and rarity marks are in [../finishes.md](../finishes.md) and
[../rarity-and-marks.md](../rarity-and-marks.md), the frames before 2011 in [../early-1996-2011/README.md](../early-1996-2011/README.md), the anniversary set in
[../anniversary-set.md](../anniversary-set.md). No scan is reproduced, and no rule text, flavour text, logo or symbol artwork beyond a few identifying words.

| Sheet | Holds |
|---|---|
| [2011-black-white.md](2011-black-white.md) | section 1: 13 sheets |
| [2014-xy.md](2014-xy.md) | section 2: 15 sheets |
| [2017-sun-moon.md](2017-sun-moon.md) | section 3: 17 sheets |
| [2020-sword-shield.md](2020-sword-shield.md) | section 4: 13 sheets, and V-UNION read by eye |
| [2023-scarlet-violet.md](2023-scarlet-violet.md) | section 5: 19 sheets |
| [2025-mega-evolution.md](2025-mega-evolution.md) | section 6: 5 sheets |
| [zone-inventory.md](zone-inventory.md) | sections 7 to 11: every zone once, what moved, the foot line, Trainer and Energy skeletons, what never moved |
| [treatments.md](treatments.md) | section 12: what a rarity or a class may change |
| [not-covered.md](not-covered.md) | sections 13 and 14: gaps, unknown, sources |

## Findings in brief

1. Fifteen years of cards use three drawings of one slot map: 2011 (Black & White, kept by XY), 2017 (Sun & Moon, kept by Sword & Shield with a longer foot line), 2023 (Scarlet & Violet, kept by the Mega Evolution series). Sections 1 to 6 give 82 sheets with 2215 measured boxes.
2. A rarity treatment never moves text. The same card text printed as regular, Full Art, rainbow, gold, ultra rare or special illustration rare has every text element on the same pixel in seven of eight pairs tested (section 12).
3. Inside an era every mechanic family keeps the stat labels, the illustrator line and the copyright line within 0.1 mm of the regular card (section 12).
4. Zones that did not move from 2011 to 2026: HP value (right edge x 54.7), type symbol (centre x 57.3 to 57.7, y 5.7 to 6.3), stage badge, name row, evolves-from line (y 8.6 to 8.9), the picture band (nothing printed over y 17.0 to 41.5 on 43 Pokemon sheets), the text column and its row grammar, weakness as the first stat cell (section 11).
5. The one large move was 2017: retreat cost, illustrator, number, rarity and the Pokedex entry changed places, and the stat block became one row at y 75.5 to 78.4.
6. What a family is free to change: border ring, relation of art to frame, carriers, ink and keyline, the mark beside the name, one inserted zone at one of four places, and the occupant of the bottom-right slot (section 12, switch table).
7. The foot line grew by one field per era: regulation mark in 2020, set code with language in 2023 (replacing the expansion symbol). Section 9 has the boxes.
8. Trainer cards have three skeletons (2011, 2017, 2023); the split between picture and text sits at y 45.8 to 46.3 in all of them (section 10).
9. The Mega Evolution series (2025) uses the 2023 frame unchanged. It adds a display-lettered name, a ribbon naming the base Pokemon, and the Mega Hyper Rare: a gold card with an emblem and no illustration. The 2026 sets change the regulation letter to J and nothing else that can be seen at 733 px.

## How to read the sheets

- **Card and units.** Every box is `x, y, w, h` in millimetres on a 63 x 88 mm card, origin at the top-left corner of the cut card. Scans are `images.pokemontcg.io/<set>/<number>_hires.png`, normally 734 x 1024 px (about 11.65 px per mm); a sheet names its scan as `<set>-<number>_hires.png`. The scans are not in the repository. These are clean digital card images, not photographs, so positions repeat to the pixel between prints. Four images of 2026 cards come from `www.serebii.net/card/<set>/<n>.jpg`, because the first source answered 404 for every set released after November 2025 (checked 2026-12-31).
- **How each box is known** (last column of every table; the box was measured on the scan named in that sheet):
  - `ink`: bounding box of the ink found by threshold inside a search box (tool).
  - `edge`: strongest straight edges inside a search box (tool).
  - `rows`: text rows and their segments found by projection (tool).
  - `typed`: a box typed around the element from a gridded or ruled view of the scan. Its left and top edges are good to about 1 mm (0.5 mm where a 2x ruler strip was used). On full-art cards, where ink cannot be thresholded, a typed box is the slot the element sits in and can be 1 to 2 mm larger than the ink; the tight box of the same element is on the era's regular sheet, and section 12 shows it sits on the same spot.
  - `inh <card>`: carried over from the named card's sheet.
  - `matched`: the box of the era's regular sheet, after a gradient correlation found the same glyphs within 0.3 mm of that spot on this scan (section 12).
  - `profile+typed`: sides and top from a colour profile across the scan, bottom edge typed from a ruler strip.
  - `empty`: the zone belongs to the family but holds nothing on this specimen (for example no Resistance); box typed.
  - Over all sheets: typed 846, ink 620, inherited 390, rows 169, edge 106, matched 49, empty 23, profile+typed 12.
- **Checked on an overlay.** For these sheets the boxes were drawn back onto the scan and looked at: all BW sheets, XY-01 to XY-07, SM-01, SM-02, SM-05, SM-09, SM-12, SM-16, SWSH-01, SWSH-02, SWSH-04, SWSH-05, SWSH-06, SWSH-11, SV-01, SV-02, SV-03, SV-07, SV-10, SV-12, SV-16, SV-17, SV-18, ME-01, ME-02, ME-03. The other sheets were produced by the same templates and tools and not looked at as overlays; where a typed or inherited box on them matters, the correlation tables of section 12 are the independent check.
- **Other labels.** "API row" means a row of `api.pokemontcg.io/v2/cards` or `/v2/sets` cached on 2026-12-31. "Seen" means looked at in the named scan without measuring. "From memory" is said where used. Anything else is marked unknown.
- **Precision.** Tool boxes are good to about 0.3 mm on flat plates. Cost boxes are ink extents: on light energy symbols the tool finds only the dark part, so a cost box can be narrower than the row of discs (one disc is about 2.8 mm wide at a pitch of about 3.45 mm, measured on bw1-113 and bw4-54). Attack and Ability rows depend on the text of the specimen; what is constant is their left tab, their margins and their order.
- **Layer kinds.** stock, border, frame plate (any printed carrier: plate, bar, band, bevel, capsule, rule), art window, full-bleed art, foil, texture, text, icon, stamp. Foil and texture are covered in [../finishes.md](../finishes.md) and named here only where they change a zone.
- **Full and difference sheets.** 82 sheets, 2215 element boxes. The base family of each era and each new mechanic has a full sheet. A variant has a difference sheet against one named full sheet, so any box is at most one hop away. A difference sheet lists: `new` elements; `moved` ones (carriers and art: any of x, y, w, h differs by more than 0.5 mm; text and icons: the top edge differs, or none of left edge, right edge and centre agrees, because width follows the content); `restyled` ones (same box, different layer or meaning); and `row` for the text rows of the specimen, which always depend on its text. Under the table it names the elements that stay in place and those of the base that the card lacks. Sheets are numbered by era: BW, XY, SM, SWSH, SV, ME.

## Element keys and the 34 zones

The sheets name each box by an element key. 113 keys fill 25 of the set's 34 zones; the number is the zone's number everywhere in the set.

| Zone | Element keys on these sheets |
|---|---|
| 1 Card and corner | `stock` |
| 2 Border | `border` |
| 3 Frame plate | `foot_band`, `frame_plate` |
| 4 Stage or class line | `class_banner`, `class_ticks`, `header_band`, `stage_badge`, `subclass_label`, `tool_label` |
| 5 Lineage | `evo_inset`, `evolves_from`, `form_ribbon`, `form_tag`, `mega_form_icon`, `mega_form_ribbon`, `mega_form_text` |
| 6 Name | `name`, `name_bar`, `name_rule` |
| 7 Sub-class mark | `ace_wordmark_l`, `ace_wordmark_r`, `name_prefix`, `name_suffix`, `tera_label` |
| 8 Owner or faction mark | `era_tag`, `style_tag`, `tag_label` |
| 9 Kind marker | `corner_type_icon`, `energy_symbol`, `provides_icons`, `type_icon` |
| 10 Headline number | `hp_label`, `hp_value` |
| 12 Cost | `atk1_cost`, `atk2_cost`, `gx_cost`, `vstar_cost` |
| 13 Art window | `art`, `art_frame`, `art_lettering`, `art_spill` |
| 14 Picture credit | `illustrator` |
| 15 Info strip | `dex_strip`, `dex_text` |
| 16 Ability block | `ability_label`, `ability_name`, `ability_text`, `trait_band`, `trait_label`, `trait_text` |
| 17 Move rows | `atk1_damage`, `atk1_name`, `atk1_text`, `atk2_block`, `atk2_damage`, `atk2_name`, `atk2_text`, `gx_band`, `gx_damage`, `gx_name`, `gx_text`, `rules_text`, `text1`, `text_panel`, `vstar_band`, `vstar_damage`, `vstar_label`, `vstar_name`, `vstar_text` |
| 18 Weakness, resistance, retreat | `resistance_label`, `resistance_value`, `retreat_bar`, `retreat_label`, `retreat_value`, `stat_rules`, `weakness_bar`, `weakness_label`, `weakness_value`, `wr_rule_mid`, `wr_rule_top` |
| 19 Rule box | `ace_rule_capsule`, `ace_rule_text`, `break_rule_text`, `break_rule_title`, `class_rule_strip`, `class_rule_text`, `ex_rule_box`, `ex_rule_text`, `ex_rule_title`, `gx_rule_box`, `gx_rule_text`, `gx_rule_title`, `mega_rule_box`, `mega_rule_icon`, `mega_rule_text`, `mega_rule_title`, `rule_box`, `rule_box_text`, `rule_box_title`, `tera_rule_strip`, `tera_rule_text`, `tool_rule_text`, `tool_strip` |
| 20 Flavour text | `flavor_box`, `flavor_text` |
| 22 Set mark | `set_code`, `set_mark` |
| 23 Collector number | `collector_no` |
| 24 Rarity mark | `rarity_mark` |
| 25 Regulation mark | `regulation_mark` |
| 26 Rights line | `copyright` |
| 29 Event or timeline stamp | `promo_stamp` |

## What selects a frame family (the trigger side)

The card data that decides which family is drawn is small. Read from the API rows of the specimens (supertype, subtypes, rarity, regulationMark), each quoted in its sheet:

| data field | values seen on the specimens | what it switches on the face |
|---|---|---|
| supertype | Pokemon, Trainer, Energy | the whole skeleton: stat card, text-panel card, or symbol card |
| subtypes, stage | Basic, Stage 1, Stage 2; MEGA (with EX, 2014); BREAK; VMAX; VSTAR; MEGA (with ex and a stage, 2025) | stage badge text; whether the previous-stage portrait and the evolves-from line exist |
| subtypes, mechanic | EX, GX, TAG TEAM, Prism Star, V, Single Strike, Radiant, ex, Tera, Ancient, Future | mark beside the name, border colour, rule box, extra band or tag; BREAK and V-UNION also change the layout |
| subtypes, Trainer and Energy class | Item, Supporter, Stadium, Pokemon Tool, ACE SPEC, Basic, Special | subclass label and its colour, rule strip, Tool strip, ACE SPEC marks |
| rarity | Common, Uncommon, Rare, Rare Holo; Rare Holo EX, Rare BREAK, Rare ACE, Rare Ultra, Rare Secret; Rare Holo GX, Rare Rainbow, Rare Prism Star, Rare Shiny, Rare Shiny GX; Rare Holo V, Rare Holo VMAX, Rare Holo VSTAR, Amazing Rare, Radiant Rare, Trainer Gallery Rare Holo; Double Rare, Ultra Rare, Illustration Rare, Special Illustration Rare, Hyper Rare, ACE SPEC Rare; Mega Hyper Rare | the rarity mark; and above Rare Holo the art relation (window, bleed behind the frame, full bleed with floating text) and the gold, rainbow or white colourings |
| regulationMark | none before 2020; D (2020), E (2021), F (2022), G (2023), H (2024), I (2025), J (2026) | the letter box in the foot line |
| number against printed total | 114/113, 153/149, 245/198, 187/132; prefixes SV and TG | a number above the total marks the secret and special rarities; a prefix marks a subset track |
| types, hp, abilities, attacks, weakness, resistance, retreat | card text | plate colour and type symbol; the rows of the text plate; the three stat cells |

Two limits of the data as a trigger. The API calls a Tool `Pokemon Tool` from 2012, but the card prints it as an Item with a strip until 2023. The API gives the alternate-art V (swsh5-155) the same rarity as the ordinary Full Art V (swsh1-187), `Rare Ultra`: the change of art direction is not in the row.
