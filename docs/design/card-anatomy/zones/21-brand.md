# 21. Publisher or series mark

The maker's or the series' own mark on the face. The reference game prints none; other families do. On our card the venue's mark and the maker's mark carry this element in the rule rows.

| | |
|---|---|
| Zone | 21, `brand`, group: Print identity |
| Job | The maker's or the series' own mark on the face. |
| Called, on the reference cards | series logo, publisher logo |
| Called, on our card | `source`, `make` |
| Counted on | 0 of 29 faces of the 30th set; 1 of 7 full sheets of 1996 to 2011; 0 of 23 full sheets of 2011 to 2026 |
| Our frames with a layer row for it | 0 of 6 |
| Rows of `card_frame_zones` that name it | `*/source`, `*/make` |

## On the reference cards

- On none of the 29 faces and on no sheet since 2011 ([presence and positions 4.1](../reference/anniversary-set/matrix.md)). The "e" of the e-Card series is the one case: the study of 1996 to 2011 filed it here, the study of the 30th set with the machine code, zone 27.
- The game's logo is on the back, where all cards are alike ([zones 1996 to 2011 12.2](../reference/early-1996-2011/zone-inventory.md)).
- Sports cards print the brand's logo on the front, in a corner of the picture ([other families 5.1](../reference/other-families.md)).

<details>
<summary>Measured: 1996 to 2011: 1 of 7 full sheets carry it</summary>

| Sheet | Family | Card image | Row | Element | Kind | Box (mm) |
|---|---|---|---|---|---|---|
| E6-1 | e-Card series, 2002 to 2003 | ecard1-124_pikachu.png | 4 | "e" logo | mark | 1.9, 79.5, 7.8 x 5.5 |

</details>

## How it is made

Printed ink, or foil on the higher prints of a sports series ([other families 5.3](../reference/other-families.md)).

<details>
<summary>As drawn piece by piece: 3 pieces</summary>

| Card | Piece | Box (mm) | What it is for | Made as |
|---|---|---|---|---|
| F00, The back | Centre piece | 17.5, 29.1, 29 x 29 | the object the game is known by: here a pearl with our own shell on it | four-colour print; the shine is drawn |
| F00, The back | Word mark | 5.5, 8, 51.2 x 17.7 | heavy letters with a blue edge and a solid side | white and blue ink; the depth is drawn |
| F00, The back | Word mark, turned round | 6.1, 62.3, 51.2 x 17.7 | the same word turned half a turn, so neither end is the top | white and blue ink; the depth is drawn |

</details>

## On our card

- `source`: the venue's own mark, 2.6 to 4.2 mm tall, in the bottom row of every frame ([shared parts 3.4](../ours/shared-parts.md)). A tap opens where the listing is ([zone list 7.2](../ours/zones.md)).
- `make`: the maker's mark in the header; its four forms are in zone 9 ([shared parts 3.5](../ours/shared-parts.md)).
- On an ask the source zone can also hold decals such as 4×4 or MANUAL ([shared parts 3.8](../ours/shared-parts.md)).

<details>
<summary>The zone rows: 2 of 43 rows of <code>card_frame_zones</code></summary>

Each row of `card_frame_zones` (live, read 2026-12-30 23:01 AST) names, in `school_element`, the reference-card element its zone stands for. These are the rows whose element is this zone. Frame `*` is the rule for every frame; a named frame overrides it.

| Frame | Zone key | `school_element` | `conversion` (what our card prints there) | `reader` |
|---|---|---|---|---|
| * | `source` | Set symbol of the publisher | The venue's own mark (logo) where the listing is, printed on the face; a tap opens the source sheet with the venue, the kind of listing and the link. | the feed row's source; VehicleFirstScreen.sourceMarkURL (nuke.ag/source-logos) |
| * | `make` | Card series badge | The make's wordmark; a tap opens the make: how many of its listings Nuke holds, the share that sold, and its models by count, each opening that model. | vehicles.make; get_make_market_stats(p_make) (total_listings, sell_through_pct, top_models[].count) |

</details>

## What triggers it on our card

| State | Trigger | Where it is decided | Recomputed |
|---|---|---|---|
| Venue mark as a drawing | the venue has a bundled mark | Swift: a fixed table of file names ([shared parts 3.4](../ours/shared-parts.md)) | on render |
| Venue name as words | it has none, or its mark has not loaded | Swift ([shared parts 3.4](../ours/shared-parts.md)) | on render |
| Venue's ink | the venue has a row in `card_venue_inks` | rule row, read by the phone ([zone states 6.15](../ours/zone-states.md)) | once per launch |

**When the data is missing.** The venue's name in words. This zone is never empty ([shared parts 3.4](../ours/shared-parts.md)).

## Gaps

- `card_venue_marks` holds rows for the venues' marks. The app reads its own table of file names instead ([zone rules 8.6](../backend/zone-rules.md)).
- Our own mark is not on the face. It is on the strip under it ([shared parts 3.12](../ours/shared-parts.md)).
