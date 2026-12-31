# Reference, 2011 to 2026: how a family changes the look and keeps the zones

The measured answer to how very different cards keep the same zones: which parts a rarity or a class may change, and which it never touches.

Read on 2026-12-31. Boxes are `x, y, w, h` in millimetres on the 63 x 88 mm card; how each box is known: [README.md](README.md). Element keys such as `hp_value` map to the 34 zones in the table there.

## 12. How the families vary the look while keeping the zones

### Measured: a treatment does not move text

Method: correlation of gradient images. The box of an element on the first scan is the template; it is searched within 4 mm on the second scan in steps of one pixel (0.09 mm); a match scoring under 0.6 is discarded. Names are matched on their first 14 mm, the illustrator line on the word before the artist's name, rules text on its first line.

| first scan to second scan | elements matched (score 0.6 or more) | on the same spot (0.1 mm or less) | moved: element (dx, dy in mm) | no reliable match |
|---|---|---|---|---|
| BW-03 `bw4-54` to BW-04 `bw4-98`: one card text, regular and Full Art (2012) | 8 | `name`, `hp_value`, `atk1_name`, `atk2_name`, `weakness_label`, `ex_rule_title`, `retreat_label`, `copyright` | none | `illustrator` |
| XY-02 `xy1-1` to XY-03 `xy1-141`: one card text, regular and Full Art (2014) | 9 | `name`, `hp_value`, `weakness_label`, `ex_rule_title`, `retreat_label`, `copyright` | `atk1_name` (+0.0, -1.4); `atk2_name` (+0.0, -1.5); `illustrator` (+2.4, +0.0) | none |
| BW-02 `bw1-113` to BW-05 `bw11-114`: one card text, Full Art (2011) and gold (2013) | 8 | `name`, `hp_value`, `atk1_name`, `atk2_name`, `weakness_label`, `retreat_label`, `copyright`, `illustrator` | none | none |
| SM-04 `sm1-153` to SM-03 `sm1-141`: one card text, rainbow and Full Art (2017) | 10 | `name`, `hp_value`, `evolves_from`, `weakness_label`, `retreat_label`, `illustrator`, `copyright`, `gx_rule_title`, `atk1_name`, `gx_name` | none | none |
| SM-09 `sm1-123` to SM-14 `sm1-158`: one card text, regular and gold (2017) | 7 | `class_banner`, `subclass_label`, `name`, `rules_text`, `class_rule_text`, `illustrator`, `copyright` | none | none |
| SWSH-12 `swsh1-169` to SWSH-14 `swsh1-200`: one card text, regular and Full Art (2020) | 7 | `class_banner`, `subclass_label`, `name`, `rules_text`, `class_rule_text`, `illustrator`, `copyright` | none | none |
| SV-02 `sv1-86` to SV-04 `sv1-228`: one card text, double rare and ultra rare (2023) | 10 | `name`, `hp_value`, `evolves_from`, `weakness_label`, `retreat_label`, `illustrator`, `copyright`, `rule_box_title`, `ability_name`, `atk1_name` | none | none |
| SV-02 `sv1-86` to SV-05 `sv1-245`: one card text, double rare and special illustration rare (2023) | 10 | `name`, `hp_value`, `evolves_from`, `weakness_label`, `retreat_label`, `illustrator`, `copyright`, `rule_box_title`, `ability_name`, `atk1_name` | none | none |
| BW-06 `bw1-101` to XY-08 `xy1-122`: two different Supporters, 2011 and 2014 frame | 7 | `class_banner`, `subclass_label`, `name`, `class_rule_text`, `copyright` | `rules_text` (+0.0, -0.6); `illustrator` (-1.4, +0.0) | none |
| BW-07 `bw1-100` to XY-09 `xy1-118`: two different Items, 2011 and 2014 frame | 4 | `class_banner`, `subclass_label`, `class_rule_text`, `copyright` | none | `name`, `rules_text`, `illustrator` |

Reading. A Full Art, rainbow, gold, ultra rare or special illustration rare print puts every matched text element on the same pixel as the plainer print of the same card in seven of the eight same-text pairs. The exception is the 2014 Full Art (xy1-141): its two attack rows sit 1.4 and 1.5 mm higher than on the regular print, while name, HP, stat labels, rule box and copyright stay put. An illustrator line moves only where it is right-aligned and the artist's name has another length. The last two rows compare different cards of 2011 and 2014 and show that the XY Trainer frame is the BW one.

The same test across families, on the glyphs that are identical on every card (stat labels, the word before the artist's name, the copyright line, class wordmark, subclass rule text):

| first scan to second scan | elements matched (score 0.6 or more) | on the same spot (0.1 mm or less) | moved: element (dx, dy in mm) | no reliable match |
|---|---|---|---|---|
| BW-01 `bw1-6` to BW-03 `bw4-54` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `copyright` | `hp_label` (+0.2, +0.0); `illustrator` (+2.9, +0.0) | none |
| BW-01 `bw1-6` to BW-02 `bw1-113` | 6 | `hp_label`, `weakness_label`, `resistance_label`, `retreat_label`, `copyright`, `illustrator` | none | none |
| BW-01 `bw1-6` to XY-01 `xy1-41` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `copyright`, `illustrator` | `hp_label` (-0.2, +0.0) | none |
| BW-01 `bw1-6` to XY-06 `xy5-9` | 3 | `weakness_label`, `resistance_label`, `retreat_label` | none | `hp_label`, `copyright`, `illustrator` |
| SM-01 `sm1-20` to SM-02 `sm1-12` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SM-01 `sm1-20` to SM-05 `sm9-33` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SM-01 `sm1-20` to SM-06 `sm5-58` | 6 | `hp_label`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |
| SM-01 `sm1-20` to SM-08 `sma-SV49` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SWSH-01 `swsh1-58` to SWSH-02 `swsh1-1` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SWSH-01 `swsh1-58` to SWSH-05 `swsh1-50` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SWSH-01 `swsh1-58` to SWSH-06 `swsh9-18` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SWSH-01 `swsh1-58` to SWSH-09 `swsh9tg-TG05` | 4 | `weakness_label`, `resistance_label`, `retreat_label`, `copyright` | none | `hp_label`, `illustrator` |
| SWSH-01 `swsh1-58` to SWSH-04 `swsh5-155` | 4 | `weakness_label`, `resistance_label`, `retreat_label`, `copyright` | none | `hp_label`, `illustrator` |
| SV-01 `sv1-15` to SV-02 `sv1-86` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | `hp_label` (+0.3, +0.0) | none |
| SV-01 `sv1-15` to SV-03 `sv1-32` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | `hp_label` (-0.3, +0.0) | none |
| SV-01 `sv1-15` to SV-07 `sv1-209` | 6 | `hp_label`, `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |
| SV-01 `sv1-15` to SV-10 `sv5-62` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SV-01 `sv1-15` to SV-06 `sv1-253` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | `hp_label` |
| SV-01 `sv1-15` to ME-01 `me1-1` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | `hp_label` (+2.4, +0.0) | none |
| SV-01 `sv1-15` to ME-02 `me1-3` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | `hp_label` (-0.2, +0.0) | none |
| SV-01 `sv1-15` to ME-03 `me1-187` | 6 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | `hp_label` (-0.2, +0.0) | none |
| SM-01 `sm1-20` to SWSH-01 `swsh1-58` | 3 | none | `hp_label` (-0.2, -0.3); `resistance_label` (-1.5, +0.1); `retreat_label` (-2.3, +0.0) | `weakness_label`, `illustrator`, `copyright` |
| SWSH-01 `swsh1-58` to SV-01 `sv1-15` | 4 | `weakness_label`, `resistance_label`, `retreat_label`, `copyright` | none | `hp_label`, `illustrator` |
| SM-09 `sm1-123` to SWSH-11 `swsh1-183` | 2 | none | `class_banner` (+0.5, +0.0); `illustrator` (-0.2, +0.7) | `class_rule_text`, `copyright` |
| SWSH-11 `swsh1-183` to SV-12 `sv1-181` | 1 | `copyright` | none | `class_banner`, `class_rule_text`, `illustrator` |
| SV-12 `sv1-181` to ME-04 `me1-113` | 3 | `class_banner`, `illustrator`, `copyright` | none | `class_rule_text` |
| SV-12 `sv1-181` to SV-16 `sv5-153` | 3 | `class_rule_text`, `copyright` | `class_banner` (+0.2, +0.0) | `illustrator` |
| SV-12 `sv1-181` to ME-05 `me1-167` | 3 | `class_banner`, `class_rule_text`, `copyright` | none | `illustrator` |
| SV-01 `sv1-15` to SV-11 `sv5-38` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |
| SV-01 `sv1-15` to SV-08 `sv7-128` | 5 | none | `weakness_label` (-0.1, +0.3); `resistance_label` (+0.1, +0.3); `retreat_label` (+0.2, +0.3); `illustrator` (-0.1, +0.3); `copyright` (+0.2, +0.4) | none |
| SV-01 `sv1-15` to SV-09 `sv5-78` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |
| SV-01 `sv1-15` to SV-04 `sv1-228` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |
| SV-01 `sv1-15` to SV-05 `sv1-245` | 5 | `weakness_label`, `resistance_label`, `retreat_label`, `illustrator`, `copyright` | none | none |

Reading. Inside an era every mechanic family and every rarity treatment keeps the stat labels, the illustrator line and the copyright line where the regular card has them, to 0.1 mm (0.3 mm on sv7-128, whose scan has another resolution). Between eras the same test shows what section 11 lists. The HP label is right-aligned to a number of varying width and seldom matches.

### What is held constant

1. **The slot map of section 11.** Top row: badge, name, mark, HP, type. Picture band. Text plate. One stat row. Foot block bottom left, one occupant bottom right.
2. **Text position under any treatment** (tables above). Rarity changes ring, ground, ink and picture; it does not move or resize a text zone.
3. **One row grammar on the text plate.** Cost, then name on the tab at x 20.4, then damage right-aligned; body text under it on the same margins. An Ability is a red label where the cost would be and its name on the same tab.
4. **One occupant in the bottom-right slot.** Pokedex entry on a card without a rule box; the prize rule box on EX (28.6, 74.8, 30.6, 7.8 on bw4-54), GX (about 21.0, 79.4, 39.5, 6.4), V (about 21.2, 79.8, 39.8, 5.4), ex (about 21.4, 78.7, 39.4, 6.4) and Mega ex (same box, yellow); the subclass rule on a Trainer. Never two.
5. **A fixed set of text roles.** The table gives the ink height of each role where the tool measured it; the faces were not identified (font names: unknown).

| text role | BW | XY | SM | SWSH | SV | ME |
|---|---|---|---|---|---|---|
| card name: bold sans, the largest words on the card, ink height in mm | 3.3 (2.5-3.9, n=6) | 2.9 (2.5-3.2, n=4) | 2.9 (2.8-4.6, n=15) | 3.4 (2.9-5.0, n=13) | 3.2 (2.8-4.2, n=19) | 2.9 (2.9-3.8, n=3) |
| HP numerals: the largest figures, ink height in mm | 2.9 (2.9-2.9, n=1) | - | 3.4 (2.9-4.6, n=8) | 3.2 (2.9-3.8, n=4) | 3.8 (3.7-5.0, n=4) | 3.7 (3.7-3.7, n=1) |
| HP label: tiny bold caps, ink height in mm | 1.1 (1.1-1.1, n=1) | - | 1.5 (1.1-2.8, n=8) | 1.8 (1.1-3.0, n=3) | 1.3 (1.2-3.7, n=3) | 1.3 (1.3-1.3, n=1) |
| attack and Ability names: bold condensed sans, ink height in mm | 2.8 (2.4-3.1, n=2) | 2.5 (2.4-2.5, n=2) | 3.2 (2.4-3.3, n=11) | 3.3 (2.5-4.0, n=12) | 2.8 (2.4-3.3, n=14) | 3.2 (2.4-3.2, n=5) |
| damage numerals, ink height in mm | 2.4 (2.4-2.4, n=1) | 2.4 (2.4-2.4, n=1) | 2.4 (2.4-2.7, n=7) | 2.4 (2.4-3.2, n=9) | 2.4 (2.4-2.4, n=11) | 2.4 (2.4-2.4, n=3) |
| stat labels: tiny lower-case, ink height in mm | 0.9 (0.9-1.0, n=3) | - | 1.0 (0.7-1.2, n=24) | 1.0 (0.9-1.2, n=12) | 1.0 (0.8-2.2, n=9) | 1.0 (0.9-1.2, n=3) |
| illustrator line: tiny bold italic, ink height in mm | 1.3 (1.2-1.5, n=7) | 1.3 (1.0-1.3, n=4) | 1.4 (1.1-1.5, n=11) | 1.0 (0.9-1.8, n=7) | 1.1 (0.9-1.3, n=7) | 1.0 (1.0-1.0, n=2) |
| collector number: tiny bold italic numerals, ink height in mm | 1.0 (1.0-1.0, n=6) | 1.0 (1.0-1.0, n=4) | 1.1 (1.0-1.1, n=11) | 1.1 (1.1-1.7, n=6) | 1.1 (1.1-1.4, n=9) | 1.1 (1.1-1.1, n=2) |
| copyright line: the smallest text, ink height in mm | 1.3 (0.8-1.3, n=6) | 1.3 (1.3-1.3, n=4) | 0.7 (0.7-1.0, n=14) | 0.6 (0.6-1.9, n=5) | 0.8 (0.8-1.5, n=10) | 0.8 (0.8-0.8, n=2) |

### What is freed

1. **The border ring.** Yellow (regular, 2011 to 2022) or silver-grey (2023 on), and per family grey, charcoal, dark grey, black, silver with a keyline, white pearl with gold, gold, magenta, blue (Team Plasma, seen), red (Team Flare, seen), stone on the outer edges only (V-UNION, seen), or no ring at all with art to the trim (EX regular, VMAX, Tera ex).
2. **The relation of art to frame.** Window; bleed behind the frame with text on a translucent tint; full bleed with floating text; a flat field with no picture (Energy, Mega Hyper Rare). A fifth degree is art printed over the ring (TAG TEAM, VMAX, Tera).
3. **Art direction.** Posed 3D render, drawn figure, painted scene, tone-on-tone gold line, pastel rainbow, white shiny field, emblem only; lettering drawn into the picture (Mega 2014).
4. **Carriers.** A name bar, plate, stat bar or rule box can be opaque, translucent, a thin outline or absent. The text keeps its place and takes a keyline when its carrier goes.
5. **Ink and keyline.** Black on a plate; black with a white keyline on art; white with a dark keyline (xy8-161) or white on a saturated field (sv5-153); white on a dark band (GX attack, VSTAR Power, V rule box); blue for GX attack text.
6. **The name row.** A mark after the name (EX, GX, V, VMAX, VSTAR, ex), a prefix or word in the name (M, Radiant, Mega), a coloured capsule or bar behind it, and in 2025 display lettering for the name itself.
7. **Inserted mechanic zones**, at four places only: under the name row or over the top-right corner of the picture (TAG TEAM label, Dynamax tag, Battle Style flag, Tera label, Ancient or Future plaque, Mega-form ribbon, Team Plasma flag); across the top of the picture (Ancient Trait band, Tera rule strip); in place of the species line or between picture and text (Prism Star and Radiant rule strips, the 2014 Mega rule box); at the bottom of the text plate (GX band, VSTAR Power block).
8. **Rarity mark, number above total, subset prefix** (the marks themselves: [../rarity-and-marks.md](../rarity-and-marks.md)).
9. **Orientation and card count**, twice only: BREAK is read sideways (xy8-50) and V-UNION is four cards making one picture (seen). From memory, neither layout outlived its series.

### The switches, as one table (derived from the sheets)

| switch | values seen 2011 to 2026 | sheets or scans |
|---|---|---|
| skeleton | Pokemon; Trainer; Energy | by supertype |
| border ring | yellow; silver-grey; grey; charcoal; dark grey; black; silver with keyline; white pearl with gold; gold; magenta; none | BW-01; SV-01; BW-02; BW-04; BW-10; SM-06, SWSH-02; SM-02; SWSH-06; BW-05, SV-06, ME-03; SV-16; BW-03, SWSH-05 |
| art relation | window; bleed behind the frame; full bleed, floating text; field without picture | BW-01; BW-03, SM-02, SWSH-02, SV-02; BW-02, SM-03, SV-04, SV-07; BW-12, ME-03 |
| text ground | opaque plate; translucent tint; none, keyline only; dark band | BW-01; SV-02; BW-02, SV-05; SM-02, SWSH-06 |
| mark beside the name | none; EX; M and EX; GX; prism symbol; V; VMAX; VSTAR; ex; display-lettered name and ex | BW-01; BW-03; XY-04; SM-02; SM-06; SWSH-02; SWSH-05; SWSH-06; SV-02; ME-02 |
| insert at the top of the picture | none; label under the name; flag or plaque top right; band across | BW-01; SM-05, SWSH-05; SWSH-04, SV-03, SV-09, ME-02; XY-05, XY-06, SV-03 |
| under the picture | species line; rule strip; mid-card rule box; nothing | BW-01; SM-06, SWSH-08; XY-04; SV-02 |
| special attack block | none; band; block with label | BW-01; SM-02; SWSH-06 |
| bottom-right slot | Pokedex entry; prize rule box; subclass rule | BW-01; BW-03, SM-02, SWSH-02, SV-02, ME-02; SM-09, SV-12 |
| identity line | symbol, number, rarity; plus regulation mark; regulation mark, set code and language, number, rarity | BW-01, SM-01; SWSH-01; SV-01 |
| orientation | upright; sideways; quarter of a four-card picture | all; XY-07; SWSH-10 |

Judgment, not measurement: the period reads as one slot map per skeleton, redrawn three times (2011, 2017, 2023), with a short list of independent switches on top. Rarity sets ring, art relation, ground and ink and never touches a text box. A mechanic adds at most one insert at one of four known places, changes the mark beside the name, and takes the bottom-right slot for its rule. The two families that broke the slot map (sideways, four-card) are the ones that were not continued.
