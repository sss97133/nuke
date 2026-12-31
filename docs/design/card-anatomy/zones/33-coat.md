# 33. Coat

The clear top layer: gloss, matte, or varnish on chosen spots. It is what the eye reads as print rather than screen.

| | |
|---|---|
| Zone | 33, `coat`, group: Finish |
| Job | The clear top layer: gloss, matte or spot varnish. |
| Called, on the reference cards | gloss coat, clear coat, spot varnish |
| Called, on our card | `varnish` layer on every frame; no zone key |
| Counted on | 0 of 29 faces of the 30th set; 0 of 7 full sheets of 1996 to 2011; 0 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 6 of 6: creature, battle, stages, arcane, tech, house |
| Rows of `card_frame_zones` that name it | none |

A coat cannot be seen on a flat scan, so no study counts it.

## On the reference cards

- It cannot be seen on a flat scan, so no face or sheet counts it ([presence and positions 4.1](../reference/anniversary-set/matrix.md)).
- Ordinary cards are gloss all over. Raised parts, where there are any, stand out from the gloss at an angle ([fabrication 1](../reference/fabrication.md)).
- A pressed gloss coat is about 4 microns thick, film about 15; both figures are from a general trade text, not from this printer ([fabrication 4](../reference/fabrication.md)).

## How it is made

A clear coat over the whole sheet, cured by ultraviolet light, before stamping and cutting ([finishes 1.2](../reference/finishes.md)).

<details>
<summary>As drawn piece by piece: 40 rows, one per card</summary>

| Card | Coat |
|---|---|
| F00, The back | gloss |
| F01, The 1999 frame | gloss over everything |
| F02, The steel-plate class frame | gloss over everything |
| F03, The owner's-card frame | gloss over everything |
| F04, The late-2000 frame | gloss over everything |
| F05, The foil-subject frame | gloss over everything |
| F06, The 2003 reader frame | gloss over everything |
| F07, The 2003 silver-header frame | gloss over everything |
| F08, The 2004 dark frame | gloss over everything |
| F09, The 2005 class frame | gloss over everything |
| F10, The 2005 two-type frame | gloss over everything |
| F11, The 2008 frame | gloss over everything |
| F12, The raised-level frame | gloss over everything |
| F13, The owner's frame | gloss over everything |
| F14, The spiked frame | gloss over everything |
| F15a, The paired frame, upper card | gloss over everything |
| F15b, The paired frame, lower card | gloss over everything |
| F16, The full-picture class frame | gloss over everything |
| F17, The 2012 class frame | gloss over everything |
| F18, The 2013 faction frame | gloss over everything |
| F19, The 2015 second-form class frame | gloss over everything |
| F20, The sideways gold frame | gloss |
| F21, The cut-corner class frame | gloss that follows the ridges |
| F22, The cut-corner frame in red | gloss that follows the ridges |
| F23, The twin-class frame | gloss that follows the ridges |
| F24, The V-class frame | gloss that follows the ridges |
| F25, The torn-paint frame | gloss over everything |
| F26, The second-step class frame | gloss that follows the ridges |
| F27, The white-and-gold class frame | gloss that follows the ridges |
| F28, The full scratched picture | gloss over everything |
| F29, The regular frame, 2026 | gloss over everything |
| F30, The subset card, 2026 | gloss over everything |
| F31, The twin class, 2026 | gloss over everything |
| F32, The class card, 2026 | gloss over everything |
| F33, The resource card, 2026 | gloss over everything |
| F34, The full-picture twin class, 2026 | gloss that follows the ridges |
| F35, The pearl full picture, 2026 | gloss |
| F36, The painted full picture, 2026 | gloss that follows the ridges |
| F37, The three-colour card, 2026 | gloss |
| F38, The dark metal full picture, 2026 | gloss |

</details>

## On our card

- A soft sheen across the face, a fall of light at the edge on the two light stocks, and the cut edge ([layer stack 2.1](../ours/layer-stack.md)).
- It is the same on every car and does not move with the phone ([layer stack 2.1](../ours/layer-stack.md)).

<details>
<summary>The layer rows: 6 of 6 frames have one</summary>

Rows of `card_frame_layers` (live, read 2026-12-30 23:01 AST). A layer with frame `*` is on every frame.

| Frame | Layer key | Zone key | Material | Box (mm) | Driven by (the row's text) | Zone known from |
|---|---|---|---|---|---|---|
| * | `varnish` | - | varnish | 0, 0, 63 x 88 | fixed | assigned here: the row has no zone key |

</details>

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Frame (earned) | tier's frame list, hash of make and first model word | SQL function; rule row `card_dress_tiers.frames` | hourly; hidden when the cohort row's production inputs are stale |
| Frame (fallback) | no current cohort row: hash of the vehicle id over frame weights | SQL function `vehicle_card_face`; rule row `card_frames.weight` | on each read |

**When the data is missing.** Always drawn.

## Gaps

- One coat for the whole face. No part of our card is more matte or more glossy than another.
- The highlight stands still while the foil under it moves.
