# Our card: the layer stack, back to front

An ordinary frame is built in nine steps from stock to varnish. The photo and its foil sit in the art window, under the type. The slab is a different
object: an acrylic block with a paper label and a small printed card in a well. Look here for what lies over what.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 2. The layer stack, back to front

### 2.1 An ordinary frame (creature, battle, stages, tech, house, arcane)

| # | Layer | What it is | Where |
|---|---|---|---|
| 0 | Drop shadow under the card | `.shadow(color: .black.opacity(0.18), radius: 8, y: 4)`. One-across pager only. The grid cell and the gallery have none. | `EP:556`; `EG:340-343`; `TC:2961-2965` |
| 1 | Stock | A flat colour behind the whole face: `frame.stock(venue:)`. Creature and house: `CardInk.paper`. Tech: `CardInk.night` mixed 0.3 toward the venue's ink when the venue has one, else `CardInk.night`. Battle, stages, arcane: `CardInk.night`. | `TC:658`, `TC:325-331` |
| 2 | Board or border ink | Each frame's first shape: a metal sheen (creature), night with a field screen (battle), the make's or venue's ink (stages, house, arcane), the stock itself (tech). | section 4 |
| 3 | Field screen | `printField`: the era's pattern screened into the ink by the shader `nukeCardField`. The pattern number is `foil.pattern`, 0 when the car has no foil row. | `PK:78-81`, `PK:62` |
| 4 | Ink grain | `printInk`: press mottle and paper tooth by the shader `nukeCardInk`, seeded per car (`sheetSeed`). | `PK:72-75`, `PK:64-67` |
| 5 | Metal bands | `metalBand` (a stroked shape with `nukeCardMetal` brushing and two bevels) or a sheen fill. Battle's and tech's outer bands also carry the foil shader (`cardFoil(sheet: 97)` and `(sheet: 98)`). | `PK:141-151`; `TC:1358-1360`; `TC:1944-1947` |
| 6 | Plates | `plate` (ink with tooth, a bevel and a keyline) or `tone` (ink with tooth, no edge). Name bars, text boxes, stat cells. | `PK:133-138`, `PK:167-169` |
| 7 | Art window | The art slot (layer 7a to 7e below), clipped to its window, with a hairline edge (`windowEdge`, black 0.35) or a shade (`CardWindowShade`). | `PK:154-163`, `PK:115-129` |
| 7a | Matte | The frame's stock colour, across the whole window. | `EP:135`; `TC:626`; `CD:406-408` |
| 7b | Photo | The bitmap, fitted whole inside the window's open part and never enlarged past one point per pixel. | `EP:138-150`; `AG:165-172` |
| 7c | Foil on the photo | A colour effect on the photo view itself (shader `nukeFoilPhoto`). Nothing is drawn when there is no recipe or the parallel is "base" or "none". | `CF:346-367`; `EP:794-802` |
| 7d | Pager marks | Over the pager: the photo's source capsule (top leading), the "i / N" counter (bottom leading), the page bar (trailing edge, or bottom trailing in a short window). | `EP:616-658` |
| 7e | Frame parts over the art | Battle's slanted foot and state tab; tech's name plate, figure hex and state plate. These are printed over the window, and the photo is told to stay clear of them through `nukePhotoInset`. | `TC:1366-1381`; `TC:1890-1893` |
| 8 | Type and marks | Every zone's text, the state mark, the venue mark, the make mark, the set mark. | sections 3 and 4 |
| 9 | Varnish | `CardVarnish`: a gloss gradient (screen blend), an edge falloff (light stocks only) and the die-cut edge, a `CardInk.core` stroke `max(0.6, 0.22 u)` wide. It is static; it does not follow tilt. `dark` is true for every frame but creature and house. | `TC:659`; `PK:212-232` |
| 10 | Face clip | Rounded rectangle, radius `3.2 u`, continuous. | `TC:660` |
| 11 | Imprint strip | Under the face, on the stock colour: the publisher die and "NUKE", then "Digital design" or "Linked print"; to its right "Low ask" or empty space. | `TC:661-675`; `PI:257-287` |
| 12 | Outer clip | Rounded rectangle, radius `layout.corner` (also `3.2 u`), around face and strip together. | `TC:677` |
| 13 | Zone panel, when a zone is open | A black 0.28 scrim over the whole card (a tap on it closes the panel), then `CardZonePanel` rising from the bottom, at most 0.62 of the box tall, clipped to the card's corner. | `TC:681-711` |
| 14 | Zone map, gallery only | `CardZoneMapOverlay`: the `card_frame_layers` boxes drawn over the card when the gallery's "Zone map" switch is on. | `TC:2964`; `ZM:52-97` |

Notes on the stack:

- The face is clipped at all four corners (layer 10) before the strip is added under it, and the pair is clipped
  again (layer 12). The stack between them has no background, so the code leaves two small clear notches where the
  face's bottom corners meet the strip. [computed from `TC:657-677`; not observed]
- The print kit's own comment gives the intended order as board, border ink, field screen, metal bands, plates, art
  window, type, foil, varnish (`PK:6-9`). In the code the photo's foil is part of the art slot (layer 7c), so type
  printed over the art sits above the foil, not under it.
- Foil is the only shader on a photo. Tilt moves only the foil's light and, where it is drawn in chrome, the make
  mark. The ink, field, metal and varnish are static. [`PK:210-211`; `CF:346-349`]
- Three shaders make the print: `nukeCardInk`, `nukeCardField`, `nukeCardMetal` (CardPrint.metal). One makes the
  foil: `nukeFoilPhoto` (CardFoil.metal).

### 2.2 The slab (frame `graded`)

`TC:629-636`. The whole 63 x 88 box is the holder. There is no stock layer, no varnish and no strip under it.

| # | Layer | What it is | Where |
|---|---|---|---|
| 0 | Drop shadow under the card | The same pager shadow as an ordinary frame. | `EP:556` |
| 1 | Acrylic block | `CardSlab`: a black 0.34 fill with two shadows of its own (radius 1.5 y 2, and radius 12 y 12), a white gradient fill, then four bevel strokes. Corner radius `2.6 u`. | `PI:86-108`; `PI:136` |
| 2 | Label recess | `GradedSlabWell(radius: 0.9 mm)`: black 0.28 fill, a lit stroke and an inner top shade. | `TC:2546`, `TC:2605`; `PI:239-254` |
| 3 | Label paper | Ivory `labelPaper`, clipped at 0.4 mm, inset 0.5 mm in the recess. | `TC:2543-2545`, `TC:2602-2604`; `PI:160` |
| 4 | Label print | A holographic strip 1.6 mm wide at the left edge, the text column, a 0.5 pt rule, the grade box 17 mm wide (hatched when ungraded). | `TC:2521-2606`; `PI:165-177` |
| 5 | Card well | `GradedSlabWell(radius: 1.9 mm)` behind the card, 1.0 mm larger all round. | `TC:2650-2654` |
| 6 | Card foil border | `GradedSlab.foil`, a fixed seven-stop gold gradient, 1.3 mm wide. It is a gradient, not the foil shader. Card corner 1.6 mm, with a black 0.5 hairline. | `TC:2685-2688`; `PI:179-183` |
| 7 | Card face | `GradedSlab.face` (near black), clipped at 0.6 mm. | `TC:2683-2684`; `PI:184` |
| 8 | Face print | Name line, a 0.5 pt gold rule, the square art window (matte, photo, foil on the photo, pager marks as in 2.1), a 0.5 pt gold rule, the stat row or the engagement cells. | `TC:2657-2736` |
| 9 | Glare | `CardSlabGlare`: two diagonal white streaks over everything. Hit testing is off. | `TC:634`; `PI:111-125` |
| 10 | Zone panel, when open | As 2.1 layer 13, clipped at `2.6 u`. | `TC:681-711` |

Slab geometry in mm on the 63 x 88 box [computed from `PI:129-152` and `TC:2501-2509`]:

| Part | x | y | w | h |
|---|---|---|---|---|
| Block | 0 | 0 | 63 | 88 |
| Label recess | 1.3 | 1.3 | 60.4 | 12.5 |
| Label paper | 1.8 | 1.8 | 59.4 | 11.5 |
| Holographic strip | 1.8 | 1.8 | 1.6 | 11.5 |
| Grade box | 44.2 | 1.8 | 17 | 11.5 |
| Text column (before its padding) | 3.4 | 1.8 | 40.8 less 0.5 pt | 11.5 |
| Gap | 1.3 | 13.8 | 60.4 | 1.0 |
| Well | 1.3 | 14.8 | 60.4 | 71.9 offered |
| Card in the well | 2.3 | 15.8 | 58.4 | 69.9 offered |
| Card face inside the foil border | 3.6 | 17.1 | 55.8 | 67.3 offered |
| Name line | 3.6 | 17.1 | 55.8 | 4.6 |
| Art window | 3.6 | 21.7 plus 0.5 pt | 55.8 | 55.8 |
| Stat row | 3.6 | 77.5 plus 1 pt | 55.8 | 6.2 |

- The art window is held to an aspect of 1 (`AG:11`, `PI:143`, `TC:2713`), so it takes the face's full 55.8 mm
  width and the same height. The three zones then total 66.6 mm plus 1 pt, about 0.5 mm short of the 67.3 mm
  offered at life size. The label, gap and well stack is centred in the block, so that slack is split above and
  below. The y values in the table ignore that shift (about 0.27 mm). [computed; not observed]
- `GradedSlabLayout.artHeight` (55.5 mm, `PI:151`) is used only by `UnitTests/GradedSlabTests.swift:60`. The drawn
  window is 55.8 mm. [computed]
- The slab's drop shadows (`PI:94-95`) and the pager's shadow (`EP:556`) both apply when the slab is drawn one
  across.
