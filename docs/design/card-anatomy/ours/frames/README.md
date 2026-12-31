# Our card: the frames, zone by zone

Six frames, a slab, and one compact body that stands in for five of the frames when the card is small. Each has a sheet here with its decoration, its
zones, where each sits, when it prints and what a tap opens.

| Sheet | Frame | Stock | Drawn at |
|---|---|---|---|
| [creature.md](creature.md) | `creature` | paper | the full step |
| [battle.md](battle.md) | `battle` | night | the full step |
| [stages.md](stages.md) | `stages` | night | the full step |
| [tech.md](tech.md) | `tech` | night | every step |
| [house.md](house.md) | `house` | paper | the full step |
| [arcane.md](arcane.md) | `arcane` | night | the full step |
| [slab.md](slab.md) | `graded` | none: an acrylic block | every step |
| [compact-body.md](compact-body.md) | five frames | the frame's own | the mid and thumb steps |

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 at 23:01 AST. Labels and file abbreviations are in
[../README.md](../README.md).

## 4. The frames, zone by zone

How to read a frame sheet:

- "Box" is `x, y, w, h` in mm from the face's top left, on the 63 x 88 grid (`TC:955-959`). A box multiplies by `u`.
- "Flow" means the zone has no box. It sits in a vertical stack and takes the height its text needs. Whatever height
  is left goes to the art window. Only the house frame places every zone in a box (`TC:2172-2318`).
- Type is "size in mm, weight, design or width". Every size is multiplied by `u` and floored at 10.5 pt (`TC:871-876`).
  At life size (`u` 5.816) every size of 1.8 mm or less draws at the floor, so most small type on the face is the
  same 10.5 pt whatever its mm size says (section 5).
- "Prints when" lists the gates in code. `prints("x")` is the density gate of section 1.3.
- The tap column assumes the one-across pager's doors (section 3.1). In the grid nothing on the face is tappable.
- Inside creature, battle, stages, house and arcane, each `compact` branch (`k.densityStep.compact_analysis`) cannot
  be reached through `TradingCard`: below the full step the compact body draws instead (`TC:643`), and
  `compact_analysis` is true only at the thumb step. Those branches are listed for completeness. [computed from the
  code paths]

`card_frame_layers` (105 rows) and `card_frame_zones` (43 rows) describe these frames in the database. The Swift
does not lay the face out from them. They drive three things only: the zone-map overlay, the layer list in the
gallery, and the compact body's block order (`ZM:31-46`, `CC:49-56`).
