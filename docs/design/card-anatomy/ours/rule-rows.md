# Our card: the rule rows and readers the face depends on

The phone reads seven rule tables and eleven readers to draw a card. This sheet lists each read with its columns and its fallback, then quotes the rule
rows in full.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 8. The rule rows and readers the face depends on

Two kinds of read are used here, and each table says which.

- **[row]**: read directly from production on 2026-12-30 at the AST time given, rule tables only.
- **[registry]**: the copy in [`../backend/live/rows/`](../backend/live/README.md), read at 23:01:15 AST the same day (`card_venue_inks` and
  `card_venue_marks` at 23:01:25).
- Five tables were read both ways (`card_state_marks`, `card_zone_palettes`, `card_venue_inks`, `card_density_steps`, `card_zone_doctrine`)
  and compared by script: every value below is the same in both.

### 8.1 What the phone reads, and from where

Seven tables are read directly, once per launch, each with a built-in fallback in Swift except the last two:

| Table | Columns selected | Filter | Read at | Fallback when the read fails or is empty |
|---|---|---|---|---|
| `card_state_marks` | state_key, ord, label, symbol, rule, reader, reasoning | `retired_at is null` | `CM:124-128` | Built-in copy of the 5 rows (`CM:139-160`) |
| `card_zone_palettes` | palette_key, case_key, fill_hex, ink_hex, accent_hex | `retired_at is null` | `CD:120-123` | Built-in copy of 11 rows (`CD:134-146`) |
| `card_venue_inks` | mark_file, ink_hex | `retired_at is null` | `CD:257-260` | Built-in copy of the 14 rows (`CD:275-290`) |
| `card_density_steps` | step_key, min_pt_per_mm, max_density_rank, compact_analysis, proven_min_pt_per_mm | none | `CD:319-320` | Built-in 3 steps (`CD:365-369`) |
| `card_zone_doctrine` | zone_key, density_rank, photo_fit | none (a retired row would still count) | `CD:331-332` | Built-in 12 ranks (`CD:370-371`); art fit "fit" (`CD:392`) |
| `card_frame_zones` | frame_key, zone_key, ord, school_element, conversion, reader, reasoning | `retired_at is null` | `TC:3133-3137` | None: the panel says the explanation is unavailable |
| `card_frame_layers` | frame_key, layer_key, ord, zone_key, material, x_mm, y_mm, w_mm, h_mm, driven_by, reasoning | `retired_at is null` | `ZM:24-28` | None for the zone map; the compact order has a built-in (`CC:60-66`) |

- Steps and ranks are taken together or not at all (`CD:350-354`).
- `CardSettingsRead` reads each table once per launch and does not retry a failed or empty read for 600 s
  (CardSettingsRead.swift, read in full in an earlier pass).

Eleven readers (RPC) supply the card's data. Ten are called from the card's own files; the eleventh is called from
VehicleIdentityArtwork.swift through the reader the card mounts at `TC:596`:

| Reader | What the face takes from it | Called at |
|---|---|---|
| `vehicle_card_face` | Frame key, headline, stats, trim, body, counts, catalogue number, listing claims | `TC:304` (batched: 40 ms, up to 200 ids, cached 1 h, `TC:184-300`) |
| `vehicle_card_foil` | Foil recipe, the make's ink, production count, tier and source | `CF:178` |
| `card_cohort` | Cabinet number and label, dress tier, points, as-of time | `CD:438` |
| `card_lot_engagement_read` | Bids, bidders, comments, watchers, views and their read times | `CD:99` |
| `card_print_credit` | Design notice and any print record | `PI:17` |
| `vehicle_card_production_evidence` | The citations in the `set` panel | `PE:130` |
| `card_county` | The county sheet | `CardCounty.swift:60` |
| `card_cabinets` | The Cars tab's case plates (not the face) | `CardCabinets.swift:71` |
| `get_field_provenance` | The source block of a record field in the zone panel | `TC:3626-3672` |
| `get_make_market_stats` | The `make` panel's market figures | `TC:3626-3672` |
| `vehicle_identity_artwork_batch` | The make mark's and the model name's artwork, and whether the bundled wordmark may print (3.5) | `VA:223` (batches of 40, cached 45 s, re-read every 60 s, `VA:262-276`) |

The price, state, clock, band, position and location come from the feed row (`EF:176-215`), which the Cars tab
builds from `market_pulse_live` (`LiveBoard.swift:353`), `market_pulse_live_houses` (`LiveHouses.swift:90`) and
`classified_ask_board` (`CapturedListings.swift:603`). The estimate is `live_finish_estimates`
(`LiveBoard.swift:584`), passed to the card only while the board is fresh (`TC:375-376`). Those three files
were not read beyond these lines.

`vehicle_card_face` runs a live body that no file on main holds, and 20 of the 33 card functions run bodies no migration holds word for
word ([`../backend/live/README.md`](../backend/live/README.md), section 6). What each reader does inside is in the backend sheets.

### 8.2 `card_zone_doctrine`: all 13 rows

[row: zone_key, density_rank, photo_fit, tap and absence read 23:34:44 AST. registry: the other columns, read
23:01:15 AST.] The phone reads only the first three columns named here.

| zone_key | rank | purpose_class | shape | palette_key | label_role | value_role | capacity (lines, figures) | overflow | absence | yields_to | tap | photo_fit |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| art | 1 | art | window | cell |  |  | 0, 0 | scale | print_unknown |  | gallery | fit |
| name | 1 | identity | plate | cell | name_sub | name | 2, 0 | wrap_then_scale | print_unknown |  | profile |  |
| price | 1 | market | plate | band | label | figure | 1, 1 | scale | print_unknown |  | price sheet |  |
| source | 1 | provenance | mark | cell |  | micro | 1, 0 | scale | print_unknown |  | source sheet |  |
| state | 1 | state | tab | state |  | state | 1, 1 | scale | print_unknown |  | state panel |  |
| analysis | 2 | market | bar | band | label | verdict | 2, 3 | wrap_then_scale | print_unknown |  | why sheet |  |
| engagement | 3 | engagement | cell_row | cell | label | figure_small | 2, 4 | to_panel | yield | specs | activity panel |  |
| figure | 3 | identity | hex | band | label | figure | 2, 1 | scale | omit |  | field panel |  |
| make | 4 | identity | mark | cell |  |  | 1, 0 | scale | omit |  | make panel |  |
| location | 5 | provenance | line | cell |  | micro | 1, 0 | scale | omit |  | county map |  |
| specs | 6 | spec | line | cell | label | spec | 1, 4 | to_panel | omit |  | specs panel |  |
| set | 7 | set | line | cell |  | micro | 1, 2 | to_panel | omit |  | set panel |  |
| imprint | 8 | provenance | mark | cell | label | spec | 1, 1 | to_panel | omit |  | imprint panel |  |

The `purpose` text of each row, in full:

- **art**: The car itself: the photos, primary first.
- **name**: The subject: the model line, whole, with the make's wordmark.
- **price**: The bid or the ask, with its label.
- **source**: The venue that published this listing. The source sheet identifies the vehicle and opens the recorded listing.
- **state**: What kind of listing this is right now and how long it has: the mark and the clock on one plate.
- **analysis**: Where the price sits: the bar of the similar-sales band (p10 to p90, median ticked, the bid marked) and one sentence placing it.
- **engagement**: How the market is treating this lot: bids, bidders, comments and watchers, with the last 24 hours and the watch rate.
- **figure**: The level: the car's measured output in horsepower.
- **make**: The make's wordmark: the series the card belongs to.
- **location**: Where the car is: city and state, as the listing gives it.
- **specs**: The hard facts as one row of label and value pairs (engine, transmission, miles, colour, ...).
- **set**: The cohort the data places this car in (price point first, then condition, engagement and production), its number in that cohort and its tier. A card changes set when its data moves it.
- **imprint**: Publisher, design copyright and any documented physical issue.

### 8.3 `card_density_steps`: all 3 rows

[row, read 23:34:44 AST]

| step_key | min_pt_per_mm | max_density_rank | compact_analysis | proven_min_pt_per_mm | rule (row text) |
|---|---|---|---|---|---|
| full | 4.6 | 9 | false | null | About 290 pt wide and up (real size is 380 pt): every zone. |
| mid | 3.6 | 5 | false | null | About 227 to 290 pt: the spec row and the set's words drop; the rarity mark stays. |
| thumb | 0 | 2 | true | 2.86 | Under about 227 pt (the Duo cover screen draws 180 pt): photo, state, name, price with its band bar, venue mark. |

The rule texts give widths in points ("about 290 pt", "about 227 pt"). The Swift compares `u`, not a width:
4.6 x 63 is 289.8 pt and 3.6 x 63 is 226.8 pt of face. With the imprint strip beside it, the box has to be 302.0 pt
and 239.0 pt wide to reach those steps (section 1.2). [computed]

### 8.4 `card_state_marks`: all 5 rows

[row, read 23:34:50 AST; none retired]

| ord | state_key | label | symbol | rule (row text) |
|---|---|---|---|---|
| 1 | status_unknown | Status unknown | `questionmark.circle` | The feed row says its live status could not be read (liveStatusUnavailable). |
| 2 | live_no_reserve | No reserve | `bolt.fill` | An open auction lot (ends_at in the future) that the venue lists with no reserve. |
| 3 | live | Live | `dot.radiowaves.left.and.right` | An open auction lot (ends_at in the future). |
| 4 | ended | Ended | `flag.checkered` | An auction lot whose ends_at has passed and whose result is not on the row yet. |
| 5 | for_sale | For sale | `tag` | A classified listing with an asking price (the ask board). |

### 8.5 `card_zone_palettes`: all 14 rows

[row, read 23:34:50 AST; none retired] The phone reads fill, ink and accent. It does not read texture or gradient.

| palette_key | case_key | fill_hex | ink_hex | accent_hex | texture | gradient | Asked for by Swift |
|---|---|---|---|---|---|---|---|
| band | above_high | null | #FFFFFF | #FF9F0A | none | none | yes |
| band | below_low | null | #FFFFFF | #64D2FF | none | none | yes |
| band | cold | null | #FFFFFF | #64D2FF | none | none | no |
| band | high_half | null | #FFFFFF | #FFD60A | none | none | yes |
| band | hot | null | #FFFFFF | #FF453A | none | none | no |
| band | low_half | null | #FFFFFF | #5AC8FA | none | none | yes |
| band | no_band | null | #FFFFFF | #8E8E93 | none | none | yes |
| cell | stock | stock | #FFFFFF | make_ink | tooth | none | no |
| state | ended | #3A3A3C | #FFFFFF | #AEAEB2 | none | bevel | yes |
| state | final_day | #E8590C | #FFFFFF | #FFE066 | mottle | bevel | yes |
| state | for_sale | venue_ink | #FFFFFF | #FFFFFF | mottle | bevel | yes |
| state | live | #B3261E | #FFFFFF | #FFB4A9 | mottle | bevel | yes |
| state | live_no_reserve | #B3261E | #FFFFFF | #FFE066 | mottle | bevel | yes |
| state | status_unknown | #3A3A3C | #FFFFFF | #FFD60A | none | bevel | yes |

The doctrine names a `cell` palette for nine zones (8.2). The only `cell` row is `stock`, and no Swift code asks
for it: the frames' plates and stocks are fixed inks in Swift (`PK:14-34`, `TC:325-331`).

### 8.6 `card_type_roles`: all 9 rows, beside the Swift

[registry, read 23:01:15 AST; none retired] No Swift file reads this table (grep of `card_type_roles` under
`apps/nuke-capture-ios/Sources`: no match). The last column compares each row with the literals in section 5.

| role_key | size_mm | weight | width | digits | letter_case | min_scale | purpose (row text) | Nearest Swift literal |
|---|---|---|---|---|---|---|---|---|
| figure | 2.9 | heavy | condensed | monospaced | as_written | 0.8 | A headline number: the bid, the level, a count. | Tech's amount, 2.9 heavy condensed (`TC:2076`). Other frames' amounts are 2.0 to 4.4 (section 5.5). |
| figure_small | 2 | heavy | condensed | monospaced | as_written | 0.85 | A count inside a cell of a row. | The engagement value, 2.0 heavy condensed (`CD:223`). |
| label | 1.2 | black | expanded | proportional | upper | 0.9 | The name of a figure or a spec, printed above or beside it. | The engagement label, 1.2 black, standard width (`CD:221`). Spec labels are 1.1 to 1.65 across frames. |
| micro | 1.3 | bold | condensed | monospaced | as_written | 0.9 | Footer lines: set, number, ink, the panel count of specs that did not fit. | Tech's set words and footer are 1.4 (`TC:1936`); no site is 1.3 bold condensed in a footer. |
| name | 2.7 | heavy | condensed | proportional | upper | 0.85 | The model line: the subject of the card. | Tech's model line, 2.7 heavy condensed (`TC:2006`). Other frames use 2.9 to 3.4, or 4.0 in the compact body. |
| name_sub | 1.5 | bold | expanded | monospaced | upper | 0.9 | The year or trim under the name when the level hex does not carry it. | Tech's year, 1.5 (`TC:1986`). |
| spec | 1.4 | bold | condensed | proportional | as_written | 0.85 | A spec value in the spec row. | The spec line's value, 1.4 bold condensed (`TC:2921`); tech's spec row value (`TC:2128`). |
| state | 1.5 | black | expanded | monospaced | upper | 0.9 | The state mark and its clock on one plate. | The state plate's default, 1.5 black expanded uppercase (`TC:2743-2788`); tech's plate (`TC:2027`). |
| verdict | 1.4 | semibold | standard | monospaced | as_written | 0.85 | One sentence placing a figure against its cohort (position, multiple). | Tech's verdict, 1.4 semibold (`TC:2084`). The band block's verdict is 1.5 to 1.65 by frame. |

At life size (`u` 5.816) six of the nine role sizes are under the 10.5 pt floor: label 1.2, micro 1.3, spec 1.4,
verdict 1.4, name_sub 1.5 and state 1.5 would all draw at 10.5 pt. The other three would draw at 11.6 pt (2.0),
15.7 pt (2.7) and 16.9 pt (2.9). [computed] So six of the nine roles would draw at one size if the phone used the
rows as they stand with its present floor.

### 8.7 `card_venue_inks`: all 14 rows

[row, read 23:34:56 AST; none retired] The key is the venue logo's file name (`CD:267-272`).

| mark_file | ink_hex |
|---|---|
| barrett-jackson | #C22127 |
| cars-and-bids | #4AD291 |
| classiccars-com | #83090A |
| collecting-cars | #3A82F6 |
| craigslist | #8B12CB |
| ebay-motors | #FCB401 |
| facebook_marketplace | #0866FE |
| gateway-classic-cars | #CA181E |
| gr-auto-gallery | #D24446 |
| hemmings | #006341 |
| ksl | #0D73DA |
| mecum | #FEF300 |
| pcarmarket | #CD2127 |
| streetside-classics | #004B8C |

[registry] `card_venue_marks` has 36 rows mapping venue labels to mark files (for example `bat` and
`bringatrailer` to the file `bat`). No ink row is keyed `bat`, so a Bring a Trailer card takes the make's ink.
The phone does not read `card_venue_marks`; its own table of file names is at `VehicleFirstScreen.swift:102-116`.

### 8.8 `card_frames`: all 6 rows

[registry, read 23:01:15 AST; none retired]

| key | name | weight | school (row text) |
|---|---|---|---|
| arcane | Arcane | 0 | Fantasy TCG, 2014 creature-frame grammar |
| battle | Battle | 2 | Anime battle cards, 1990s prism-sticker and 2017 battle-card grammar |
| creature | Creature | 2 | Monster TCG, 1999 base-set grammar |
| house | Nuke | 1 | The house frame: the working group's skeleton B (63 x 88, 2 mm frame, 6:5 photo) |
| stages | Stages | 2 | Anime battle CCG, 2000 main-personality grammar |
| tech | Tech | 2 | Anime battle CCG, 2014 revival grammar |

- There is no `graded` row. The slab exists as a frame only in Swift (`TC:319`).
- [registry: `functions/vehicle_card_face.sql`, live body saved 23:19 AST] The reader gives a car the frame of its
  newest cohort row when that names a non-retired frame, else a hash pick over the frames with weight above 0. So
  the hash never picks arcane (weight 0).
- [registry: `rows/card_dress_tiers.json`, read 23:01:25 AST] The five dress tiers name these frames: tech (grail
  and premium), stages or battle (foil), house or creature (standard), house (plain). None names arcane. So with
  these rows arcane is reached only by a pin, unless the cohort fold writes a frame key outside its tier's list.
  How the fold picks is in [`../backend/cohort-score.md`](../backend/cohort-score.md).

### 8.9 `card_frame_zones`: all 43 rows (the reference-card element each zone stands for)

[registry, 23:01:15 AST, and row, 23:34:56 AST: 43 rows, none retired.] The panel prints
a row's `conversion`, `reasoning` and `reader` texts (section 4.9). Those long texts are in the registry file
`rows/card_frame_zones.json` and are not copied here.

| frame_key | ord | zone_key | school_element (row text) | In `CardZoneKey` |
|---|---|---|---|---|
| * | 1 | state | Stage tag / card-type tab | yes |
| * | 2 | name | Name bar | yes |
| * | 3 | figure | HP / power / level | yes |
| * | 4 | art | Art window | yes |
| * | 5 | credit | Illustrator line | yes |
| * | 6 | move | Attack: energy cost, name, damage | yes |
| * | 7 | move2 | Second attack | yes |
| * | 8 | bar | Weakness / resistance / retreat | yes |
| * | 9 | counts | Three counts (house) | yes |
| * | 10 | flavor | Flavour text | yes |
| * | 11 | set | Set symbol, number, rarity | yes |
| * | 15 | seller | Trainer / owner line | yes |
| * | 16 | title | Status condition marker | yes |
| * | 17 | cylinders | Energy type symbol | yes |
| * | 19 | source | Set symbol of the publisher | yes |
| * | 20 | analysis | Ability line | yes |
| * | 21 | make | Card series badge | yes |
| * | 22 | engagement | Attack energy row | yes |
| * | 23 | specs | Retreat cost row | yes |
| * | 25 | imprint | Publisher imprint | yes |
| arcane | 2 | mana | Mana cost, top right | yes |
| arcane | 5 | type | Type line ("Creature — Elf Warrior") | yes |
| arcane | 7 | pt | Power / toughness | yes |
| battle | 2 | cost | Energy cost gem, top left | yes |
| battle | 3 | figure | Power number, upper right | yes |
| battle | 4 | combo | Combo power ("+5000") | yes |
| battle | 6 | move | Skill panel | yes |
| battle | 18 | claims | Skill panel spec grid | no |
| creature | 1 | state | "Basic" stage tag above the name | yes |
| creature | 3 | figure | HP top right, red | yes |
| creature | 4 | info | Info strip under the art ("Length… Weight…") | yes |
| creature | 6 | move | Attack row with energy circles and damage | yes |
| creature | 11 | set | Set number "58/102" and rarity symbol, bottom right | yes |
| creature | 12 | weakness | Weakness / resistance / retreat cost | no |
| creature | 13 | evolves | Stage 1 / Stage 2, "evolves from" | no |
| creature | 14 | dex | Species number ("No. 025") | no |
| house | 18 | claims | Right corner of the price row | no |
| stages | 3 | level | Personality level badge | yes |
| stages | 6 | move | Power-stage ladder down the right edge | yes |
| stages | 9 | pur | Power-up rating (PUR) | no |
| stages | 10 | anger | Anger counter | no |
| tech | 8 | bar | Hex stat cells | yes |
| tech | 18 | claims | Last hex cells | no |

### 8.10 `card_frame_layers`: the 97 live rows

[registry, read 23:01:15 AST: 105 rows, 97 not retired; the 8 retired rows are older tech layers. Row count at
23:34:56 AST: 105 rows; not retired by frame: `*` 3, tech 16, house 15, arcane 14, battle 16, stages 14,
creature 19; no graded rows.]

Boxes are x, y, width, height in millimetres on the 63 x 88 card. On the phone these rows draw only the zone-map
overlay and the gallery's layer list, and order the compact body's blocks. The frames' own geometry is in Swift
(section 4), and it differs from these rows in the places section 10 lists.

**Every frame (`*`)** (3 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 0 | board |  | board | 0 | 0 | 63 | 88 | fixed |
| 95 | publisher_imprint | imprint | mark | 0 | 84.8 | 63 | 3.2 | card_print_credit |
| 99 | varnish |  | varnish | 0 | 0 | 63 | 88 | fixed |

**creature** (19 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | border |  | metal | 0 | 0 | 63 | 88 | vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver) |
| 2 | field |  | field | 2.6 | 2.6 | 57.8 | 82.8 | vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 3 | stage_tab | state | plate | 4.4 | 3.3 | 30 | 2.5 | vehicles.trim, vehicles.canonical_body_style; else the set name |
| 4 | name | name | type | 5 | 5.6 | 33.5 | 4.6 | NukeDisplay.modelTitle(vehicles title, year, make) |
| 5 | figure | figure | type | 37.8 | 5 | 15.4 | 5.2 | vehicle_card_face.headline_value, headline_label |
| 6 | type_badge |  | mark | 54 | 5.1 | 5 | 5 | vehicles.make (initial); vehicle_card_foil.ink |
| 7 | window_frame |  | metal | 5.35 | 10.35 | 52.3 | 31.9 | vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver) |
| 8 | art | art | window | 6.2 | 11.2 | 50.6 | 30.2 | vehicle_card_images; the gallery reader |
| 9 | art_foil | art | foil | 6.2 | 11.2 | 50.6 | 30.2 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 10 | info_strip | info | metal | 10 | 42.5 | 43 | 3.1 | year, make, vehicle_card_face.stats Body, Weight or Engine |
| 11 | cost | move | mark | 5.6 | 48.5 | 3.2 | 3.2 | ExplorePriceRail.basis (C similar sales, E estimate) |
| 12 | move | move | type | 5.6 | 46.6 | 51.8 | 8.6 | feed price + ExplorePriceRail.phrase |
| 13 | move_rule |  | ink | 6.4 | 55.6 | 50.2 | 0.2 | fixed |
| 14 | move2 | move2 | type | 5.6 | 56 | 51.8 | 7.6 | the feed clock; else the venue and location |
| 15 | stat_band | bar | plate | 5.6 | 64.2 | 51.8 | 7.2 | vehicle_card_face.stats; else counts |
| 16 | flavor_box | flavor | plate | 6 | 72.2 | 51 | 7.8 | the listing's facts and seen line |
| 17 | credit | credit | type | 6 | 81.2 | 28 | 3.2 | the photo row's source |
| 18 | set_line | set | type | 34 | 81.2 | 19.6 | 3.2 | vehicle_card_numbers (n/N); vehicle_card_scarcity built line; else the set line |
| 19 | set_mark | set | mark | 54.3 | 81.4 | 2.7 | 2.7 | card_foil_sets.name (initial); vehicle_card_foil.tier (colour) |

**battle** (16 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | ground |  | field | 0 | 0 | 63 | 88 | card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 2 | burst |  | ink | 0 | 0 | 63 | 88 | vehicle_card_foil.ink |
| 3 | band |  | metal | 0.8 | 0.8 | 61.4 | 86.4 | vehicle_card_foil.ink (tinted metal) |
| 4 | band_foil |  | foil | 0.8 | 0.8 | 61.4 | 86.4 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 5 | art | art | window | 3.4 | 11 | 56.2 | 45 | vehicle_card_images |
| 6 | art_foil | art | foil | 3.4 | 11 | 56.2 | 45 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 7 | cost_gem | cost | mark | 2.6 | 2.4 | 10 | 10 | vehicles.year (short); the make's initial when the year is the headline |
| 8 | figure | figure | type | 32 | 2.2 | 28 | 9 | vehicle_card_face.headline_* |
| 9 | combo | combo | plate | 38 | 11.2 | 21.4 | 3 | vehicles.torque, only beside horsepower |
| 10 | phase_tab | state | metal | 0.6 | 30 | 3.4 | 16 | the feed state (Live, For sale) |
| 11 | name_banner | name | plate | 3 | 55.5 | 57 | 8.4 | model line; year; make |
| 12 | skill_panel | move | plate | 4 | 64.6 | 55 | 17.6 | feed price, clock; ExplorePriceRail.phrase |
| 13 | specs | bar | type | 6.2 | 73.6 | 50.6 | 7.4 | vehicle_card_face.stats (first four) |
| 14 | set_mark | set | mark | 5 | 82.8 | 2.6 | 2.6 | card_foil_sets.name; vehicle_card_foil.tier |
| 15 | set_line | set | type | 8.4 | 82.8 | 26 | 3.2 | vehicle_card_numbers; vehicle_card_scarcity |
| 16 | credit | credit | type | 35 | 82.8 | 23 | 3.2 | the photo row's source |

**stages** (14 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | border |  | field | 0 | 0 | 63 | 88 | vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 2 | keyline |  | metal | 2.4 | 2.4 | 58.2 | 83.2 | vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver) |
| 3 | night |  | ink | 3.2 | 3.2 | 56.6 | 81.6 | fixed |
| 4 | name_bar | name | plate | 3.2 | 3.6 | 56.6 | 6.4 | model line; make wordmark |
| 5 | level | level | metal | 1.6 | 1.8 | 10 | 10 | vehicle_card_face.headline_* |
| 6 | art | art | window | 4.2 | 11 | 43.8 | 47 | vehicle_card_images |
| 7 | art_foil | art | foil | 4.2 | 11 | 43.8 | 47 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 8 | ladder | move | plate | 48.6 | 11 | 10.6 | 47 | ExplorePriceRail.high/low + feed price; else the first four specs |
| 9 | text_panel |  | plate | 4.2 | 59.4 | 55 | 21.8 | fixed |
| 10 | price |  | type | 6 | 60.7 | 51.4 | 6.2 | feed price + clock |
| 11 | specs | bar | type | 6 | 68.2 | 51.4 | 5.2 | vehicle_card_face.stats after the ladders |
| 12 | flavor | flavor | type | 6 | 73.6 | 51.4 | 6.2 | the listing's facts and seen line |
| 13 | set_line | set | type | 4.4 | 81.6 | 30 | 3 | vehicle_card_numbers; vehicle_card_scarcity |
| 14 | set_mark | set | mark | 56.4 | 81.8 | 2.5 | 2.5 | card_foil_sets.name; vehicle_card_foil.tier |

**tech** (16 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | ground |  | field | 0 | 0 | 63 | 88 | card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 2 | art_v2 | art | window | 0 | 0 | 63 | 50 | vehicle_card_images |
| 3 | art_foil_v2 | art | foil | 0 | 0 | 63 | 50 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 4 | fade_v2 |  | ink | 0 | 38 | 63 | 12 | fixed |
| 5 | frame |  | metal | 1 | 1 | 61 | 86 | silver |
| 6 | frame_foil |  | foil | 1 | 1 | 61 | 86 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 7 | ink_keyline |  | ink | 2.55 | 2.55 | 57.9 | 82.9 | vehicle_card_foil.ink |
| 8 | level | figure | mark | 2.6 | 2.6 | 10 | 8.6 | vehicle_card_face.headline_* |
| 9 | state_plate | state | plate | 13.5 | 3.9 | 34 | 4.6 | card_state_marks; the feed clock; card_zone_palettes state |
| 10 | name_plate_v2 | name | plate | 3.4 | 43.6 | 56.2 | 10.4 | model line; year; make wordmark |
| 11 | spec_row | specs | type | 3.4 | 54.6 | 56.2 | 3.6 | vehicle_card_face.stats |
| 12 | market_panel | analysis | plate | 3.4 | 58.8 | 56.2 | 12 | feed price; market_pulse_live band; live_finish_estimates; the board's bid curve |
| 13 | engagement_row | engagement | plate | 3.4 | 71.6 | 56.2 | 8.8 | card_lot_engagement |
| 14 | set_mark | set | mark | 5 | 81.4 | 2.5 | 2.5 | card_foil_sets.name; vehicle_card_foil.tier |
| 15 | set_line | set | type | 8.2 | 81.2 | 26 | 3.2 | vehicle_card_numbers; vehicle_card_scarcity |
| 16 | ink_name |  | type | 40 | 81.2 | 18 | 3.2 | vehicle_card_foil.ink_name |

**house** (15 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | border |  | field | 0 | 0 | 63 | 88 | vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 2 | paper |  | plate | 2 | 2 | 59 | 84 | fixed |
| 3 | keyline |  | ink | 2.8 | 2.8 | 57.4 | 82.4 | vehicle_card_foil.ink |
| 4 | name | name | type | 3.6 | 3.2 | 43.8 | 6.4 | vehicles.year; model line |
| 5 | wordmark | name | type | 47.4 | 4.6 | 12 | 3.4 | vehicles.make (MakeIdentityView) |
| 6 | header_rule |  | ink | 3.6 | 9.5 | 55.8 | 0.6 | vehicle_card_foil.ink |
| 7 | art | art | window | 3.6 | 10.6 | 55.8 | 47.4 | vehicle_card_images |
| 8 | art_foil | art | foil | 3.6 | 10.6 | 55.8 | 47.4 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 9 | price |  | type | 3.6 | 59 | 40 | 9.4 | feed price + ExplorePriceRail.phrase |
| 10 | clock | move2 | type | 40 | 59 | 19.4 | 9.4 | the feed clock |
| 11 | counts_rule |  | ink | 3.6 | 68.8 | 55.8 | 0.6 | fixed |
| 12 | counts | counts | plate | 3.6 | 70 | 55.8 | 9 | vehicle_card_face.photos, seen, vin_confidence; else the specs |
| 13 | credit | credit | type | 3.6 | 80.4 | 30 | 4.2 | the photo row's source; set line |
| 14 | set_line | set | type | 33.6 | 80.4 | 22.6 | 4.2 | vehicle_card_numbers; vehicle_card_scarcity; else the ink name |
| 15 | set_mark | set | mark | 56.8 | 81.2 | 2.6 | 2.6 | card_foil_sets.name; vehicle_card_foil.tier |

**arcane** (14 rows)

| ord | layer_key | zone_key | material | x | y | w | h | driven_by (row text) |
|---|---|---|---|---|---|---|---|---|
| 1 | border |  | ink | 0 | 0 | 63 | 88 | fixed |
| 2 | frame |  | field | 3 | 3 | 57 | 82 | vehicle_card_foil.ink; card_foil_sets.pattern (vehicle_card_foil.set_key, by era) |
| 3 | title_bar | name | plate | 4.2 | 4.2 | 54.6 | 5.6 | model line |
| 4 | year_pip | mana | mark | 52.6 | 4.8 | 4.4 | 4.4 | vehicles.year (short) |
| 5 | window_frame |  | metal | 4.9 | 10.4 | 53.2 | 39.8 | vehicle_card_foil.tier, gold (metal: gold on gold-and-higher parallels, else silver) |
| 6 | art | art | window | 5.4 | 10.9 | 52.2 | 38.8 | vehicle_card_images |
| 7 | art_foil | art | foil | 5.4 | 10.9 | 52.2 | 38.8 | vehicle_card_foil (set pattern, ink, cut, parallel); CardFoil.metal |
| 8 | type_line | type | plate | 4.2 | 50.5 | 54.6 | 5 | "Vehicle — " make, year |
| 9 | set_mark | set | mark | 54.6 | 51.4 | 3.2 | 3.2 | card_foil_sets.name; vehicle_card_foil.tier |
| 10 | rules_box | move | plate | 5.4 | 56.2 | 52.2 | 23.4 | feed price, clock; ExplorePriceRail.phrase |
| 11 | specs | bar | type | 7.2 | 63.8 | 48.6 | 8.2 | vehicle_card_face.stats (up to six) |
| 12 | flavor | flavor | type | 7.2 | 72.4 | 48.6 | 5.6 | the listing's facts; else the venue line |
| 13 | pt | pt | plate | 45.6 | 77.6 | 12.4 | 4.8 | vehicles.horsepower, vehicles.torque |
| 14 | set_line | set | type | 5.6 | 80.6 | 39 | 3.4 | vehicle_card_numbers; vehicle_card_scarcity; the photo source |

Materials used by the 97 rows: type 26, plate 19, mark 12, ink 9, metal 9, foil 8, window 6, field 6, board 1,
varnish 1. [counted from the registry file]
