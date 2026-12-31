# Reference: the 30th Celebration set and its Classic Collection

One print run of 2026 that carries 28 different card frames from 1999 to 2023 with the same zones, next to the publisher's own new frames.
It is the closest thing the hobby has to a test of the idea behind this document set: one skeleton, many famous styles.

Study date: 2026-12-31. The files of this folder number their sections as one document, 1 to 13, so "section 7.3" names the same place from any of them.

## Files

| Sections | File | Holds |
|---|---|---|
| 1 | [set-facts.md](anniversary-set/set-facts.md) | names, dates, every count of the set and what it counts, rarities and their marks, how the reprints are numbered |
| 2 | [the-30-cards.md](anniversary-set/the-30-cards.md) | the 30 reprinted cards with set, number, date, rarity and illustrator |
| 3.1 to 3.3 | [families.md](anniversary-set/families.md) | the 28 frame families, how they were dissected, the zone names used |
| 3.4 | [dissections-1999-2009.md](anniversary-set/dissections-1999-2009.md), [dissections-2010-2023.md](anniversary-set/dissections-2010-2023.md) | one card of each family, element by element, in millimetres |
| 4 | [matrix.md](anniversary-set/matrix.md) | zone by family: present or absent, where it sits, how far it moves, border widths, picture sizes |
| 5 | [type-sizes.md](anniversary-set/type-sizes.md) | every size of type, and its ratio to the name |
| 6 | [triggers.md](anniversary-set/triggers.md) | which field of the card's data calls each zone, checked against the card rows |
| 7 | [stamp.md](anniversary-set/stamp.md) | the anniversary stamp: one mark placed on 28 layouts |
| 8 | [reprints.md](anniversary-set/reprints.md) | what the reprints change against the originals |
| 9 | [frames-2026.md](anniversary-set/frames-2026.md) | the nine frames the set prints for its new cards, piece by piece |
| 10 | [lessons.md](anniversary-set/lessons.md) | what one subject in many styles needs, read out of sections 3 to 9 |
| 11 to 13 | [not-covered-and-sources.md](anniversary-set/not-covered-and-sources.md) | what was not established, open questions, the numbered sources |

How the foil and the texture of these cards are made is in [`fabrication.md`](fabrication.md); which finish each class wears is in
[`finishes.md`](finishes.md).

## Findings in brief

1. **Set size depends on what is counted.** English: 128 printed total; 158 numbered; 161 with three unlisted RGB Mew; 191 with the 30 Classic Collection reprints; 199 with eight Basic Energy; one guide shows 209 by adding 18 promos and leaving the Energy out; Serebii's index says 210 and its set page 191. Japanese: 103 printed total, numbers run to 165/103, 168 with the Mew, 176 with Energy. Release: 16 September 2026 worldwide in every source except Serebii's set page (18 September) and Pokellector (15 September, the day the set reached the digital game). Section 1.
2. **English Classic Collection cards keep the original card's number, set symbol, rarity symbol and (from 2020 on) regulation mark.** Nothing on the face says "30th Celebration" except the stamp and the gold border. Asian prints renumber the same 30 cards as one block (136–165/103 in Japan) with the 30th set code. Because originals are kept, the number is not unique inside the subset: 106 appears three times and 11 twice. Sections 1.5 and 2.
3. **The 30 cards make 28 frame families** (29 faces, since the LEGEND is a two-card picture). Seven zones are on all 29 faces: border, card-kind or stage marker, name, art, collector number, rarity mark, copyright. Seven more are on 25 to 28. No zone is on exactly one face: what is unique is always an element inside a shared zone. Section 4.
4. **The name is the fixed point.** Its capital height is 2.84–2.99 mm on every upright frame from 1999 to 2023 where it could be measured by script, while HP numerals grow from 0.85–1.01 of the name (1999–2015) to 1.22–1.34 of it on GX, V, VMAX and VSTAR. Section 5.
5. **Header and bottom strip are stable; the middle and the administration marks migrate.** Over the 24 upright Pokémon faces the type icon's centre moves 4.7 × 3.5 mm and the HP 4.0 × 3.2 mm, but the set symbol moves 54.6 × 35.8 mm, the illustrator credit 45.5 × 42.1 mm and the stage marker 48.2 × 39.3 mm. Section 4.3.
6. **Data fields predict zones.** Checked against the API's card rows: an evolution line appears exactly when `evolvesFrom` is set (29 of 29 faces), a regulation mark exactly when `regulationMark` is set (29 of 29), flavour text exactly when `flavorText` is set (29 of 29), the type icon exactly when `types` is set (29 of 29). The misses are all structural: a two-card subject prints each datum once, and a BREAK card prints only what it adds. Section 6.
7. **The stamp is one artwork at one size** (face 11.0–11.2 × 9.5–9.6 mm) on all 29 stamped faces: 7 left, 20 right, 2 turned with the text on landscape cards, none on the second half of the two-card picture. Its bottom edge sits on the bottom of the art block on boxed-art frames (13 of 15 within 0.7 mm) and near the top of the first rules block on full-art frames. Section 7.
8. **What the reprints change is small and measurable.** From Dark Tyranitar (2004) to Magikarp (2023), 22 pairs, every one of 48 blocks per card that is not under the stamp sits within 0.4 mm of the original, with two single-block exceptions examined in section 8.3. The older eight differ more: both Base Set cards follow a later print and are identical in layout to the 2021 Celebrations reprint; Lugia is re-set and loses its e-Reader logo and ID code; Delcatty's plate is extended down over the former e-Reader strip and its bottom row moves 3.6–4.0 mm; four cards lose the Wizards copyright notice; Sneasel's picture is re-cropped. Section 8.
9. **"Gold border" means: wherever a border shows.** The outer ring turns gold on every card whatever it was (yellow, silver foil, cream, black, white, grey). Where the art runs over the border the art wins, so M Gardevoir-EX and Mew VMAX show almost no gold. Section 8.2.
10. **The new 2026 frames keep one footer for every rarity.** Illustrator; then regulation mark box, set-and-language code box, number, rarity mark on one line; copyright centred in the bottom border. Rarity is carried by the last mark on that line alone: black circle, black star, two black stars, yellow pill with a sub-number (Pikachu rare), one gold star, two gold stars, one star in the card's own ink colour (Futuristic Rare), a three-colour disc (RGB Rare). Section 9.

## How to read this folder

### How each fact is labelled

| Tag | Meaning |
|---|---|
| **[M file]** | Measured by script (Pillow, numpy) on the named scan: edge positions, ink boxes, glyph heights, colour samples, block matching. |
| **[S file]** | Seen in the named scan, read by eye against a millimetre grid drawn over it. |
| **[R n]** | Read in source n of section 13, on 2026-12-31. |
| **[API]** | A row of `api.pokemontcg.io/v2`, read 2026-12-31. |
| **[mem]** | From memory, not checked against a scan or a source. Treat as unverified. |
| **[U]** | Unknown. Not established here. |
| **[J]** | A judgment or a reading of the findings, not a finding. Section 10 is [J] throughout. |

A table headed "measured on X" means every box in it is [M X] or [S X]. Inside the dissection tables a value written with "~" or "about" was read by eye [S]; every other number is [M].

### Coordinates

- The card is 63 × 88 mm. x runs right and y runs down from the card's top-left corner.
- A box in a dissection table is `x, y, w, h` in millimetres. A cell of the matrix is `x0–x1 × y0–y1` (left–right × top–bottom).
- Boxes are good to about 0.5 mm where measured by script and to about 1 mm where read by eye. The border ring is given by its inner edge: the ring runs from the card edge to that box.
- Two families are read turned (LEGEND, BREAK). Their boxes are still given on the upright portrait card, so a text line that reads sideways has a box that is tall and narrow.

### Which image each number comes from

- Every dissection was measured on the scan of the ORIGINAL print served at `images.pokemontcg.io/<set id>/<number>_hires.png`. File names are given in each family's header. The images themselves are third-party artwork and are not in this repository.
- Those files are of two kinds [M, image sizes]:
  - 14 are trimmed scans of physical cards (600 × 825, one 600 × 835, one 400 × 550): everything from Base Set (1999) to Platinum (2009). About 1 mm of the card is cut off on every side, so pixel positions were mapped to the full card with a linear calibration per card, `card = b + a × scan`, found by registering the scan to the image of the 2026 reprint of the same card (a full-card render with rounded corners). The calibration is printed in each family header. Physical scans show foil patterns.
  - 16 are full-card renders (734 × 1024, rounded corners): everything from HS—Triumphant (2010) on. Their pixels map straight to millimetres. A render shows no foil, no texture and no gloss.
- The 30 reprint images (`rep_me55c-*.png`, from `images.scrydex.com`, the image host the API names for set `me55c`) are full-card renders, 654 × 914 or 732 × 1024. They show layout, ink and the stamp, and no finish.
- The calibration assumes the reprint has the layout size of the original. Two checks support it. For the 16 pairs where both images are full-card renders, block matching puts every block of the reprint within 0.4 mm of the original across the whole face (section 8.3) [M]. For the trimmed scans, the scale found here (9.83 px/mm across, 9.63 px/mm down on a 600 × 825 file) agrees within 0.6 percent with the scale found separately from full-card photographs of physical Base Set cards (9.89 and 9.68 px/mm; [`early-1996-2011/README.md`](early-1996-2011/README.md)).
- A physical scan is one copy. Its centring can be off by about 0.5 mm, so border widths of the 1999–2009 families are properties of that copy to that tolerance.
- The pokemontcg.io scans of the two Base Set cards are first-print copies (1st Edition stamp, no drop shadow at the art frame, thin HP numerals) [S]. The reprints follow the later print of the same cards (section 8.4).

### Zone names

Zones carry short keys (`name`, `hp`, `wrr` and so on) so that the same zone can be followed across 29 faces. Section 3.3 defines each key; the table below gives the zone number it stands for in the rest of the set.

## Zone keys of this folder and the 34 zones

The dissections use 31 short keys. This table gives the zone each one belongs to in the numbering of the whole set.

| Key here | Zone |
|---|---|
| `border` (border) | 2 Border |
| `plate` (frame plate) | 3 Frame plate |
| `stage` (stage or class label) | 4 Stage or class line |
| `evo_inset` (earlier-form picture) | 5 Lineage |
| `evo_text` (evolves-from line) | 5 Lineage |
| `name` (name) | 6 Name |
| `suffix` (sub-class mark) | 7 Sub-class mark |
| `level` (level) | 11 Level |
| `hp` (hp) | 10 Headline number |
| `type` (type symbol) | 9 Kind marker |
| `art_frame` (art frame) | 13 Art window |
| `art` (art window) | 13 Art window |
| `species` (species strip) | 15 Info strip |
| `ability` (ability block) | 16 Ability block |
| `attack` (attack) | 17 Move rows |
| `special` (once-per-game move) | 17 Move rows |
| `rule` (rule box) | 19 Rule box |
| `wrr` (weakness, resistance, retreat) | 18 Weakness, resistance, retreat |
| `flavor` (flavour text) | 20 Flavour text |
| `illus` (illustrator credit) | 14 Picture credit |
| `number` (collector number) | 23 Collector number |
| `rarity` (rarity mark) | 24 Rarity mark |
| `set_symbol` (set symbol) | 22 Set mark |
| `regmark` (regulation mark) | 25 Regulation mark |
| `copyright` (rights line) | 26 Rights line |
| `faction` (faction mark) | 8 Owner or faction mark |
| `texture` (texture) | 32 Texture |
| `foil` (foil) | 31 Foil |
| `stamp_edition` (edition stamp) | 28 Edition stamp |
| `machine` (machine code) | 27 Machine or collection code |
| `stamp30` (anniversary stamp) | 29 Event or timeline stamp |

The cost of a move (zone 12) is printed inside `attack` rows here. Zones 1, 28 and 30 to 33 are covered as follows: the card and its corner under `border`, the edition stamp under `stamp_edition`, foil and texture under their own keys. No card of the set carries a serial number (zone 30).
