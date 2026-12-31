# Backend: zone rules

Most of what the zone rule tables say is prose that no code evaluates. Of the 19 columns of `card_zone_doctrine`, three reach the card: the key, the density rank and the photo fit. Which zones a frame prints is decided by that frame's Swift body, every coordinate is a Swift literal, and the zone gate of 2026-12-09 has no caller. This sheet gives, table by table, the rows, who reads each column, and where the same decision is made again in Swift.

Read: code at commit `2f3c49a71`; rule rows from the registry dump on 2026-12-30, 23:01 AST. The other times and the labels are in [README.md](README.md).

## 8. Zone rules

Twelve rule tables describe zones. Their rows are written by migrations only. Most of what they say is prose that no code evaluates. This section says, for each, what is actually read and by whom.

### 8.1 `card_zone_doctrine`: the 13 rows

`[reg rows/card_zone_doctrine.json, 23:01]`. No row is retired.

| Zone | Rank | Class | Shape | Label role | Value role | Palette | Lines | Figures | Overflow | Absence | Yields to | Photo fit | Tap opens |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `art` | 1 | art | window | | | cell | 0 | 0 | scale | print_unknown | | fit | gallery |
| `name` | 1 | identity | plate | name_sub | name | cell | 2 | 0 | wrap_then_scale | print_unknown | | | profile |
| `price` | 1 | market | plate | label | figure | band | 1 | 1 | scale | print_unknown | | | price sheet |
| `source` | 1 | provenance | mark | | micro | cell | 1 | 0 | scale | print_unknown | | | source sheet |
| `state` | 1 | state | tab | | state | state | 1 | 1 | scale | print_unknown | | | state panel |
| `analysis` | 2 | market | bar | label | verdict | band | 2 | 3 | wrap_then_scale | print_unknown | | | why sheet |
| `engagement` | 3 | engagement | cell_row | label | figure_small | cell | 2 | 4 | to_panel | yield | specs | | activity panel |
| `figure` | 3 | identity | hex | label | figure | band | 2 | 1 | scale | omit | | | field panel |
| `make` | 4 | identity | mark | | | cell | 1 | 0 | scale | omit | | | make panel |
| `location` | 5 | provenance | line | | micro | cell | 1 | 0 | scale | omit | | | county map |
| `specs` | 6 | spec | line | label | spec | cell | 1 | 4 | to_panel | omit | | | specs panel |
| `set` | 7 | set | line | | micro | cell | 1 | 2 | to_panel | omit | | | set panel |
| `imprint` | 8 | provenance | mark | label | spec | cell | 1 | 1 | to_panel | omit | | | imprint panel |

### 8.2 `card_zone_doctrine`: column by column, who reads it

19 columns. "Nothing" means no live function body names the column's table for that purpose and no Swift selects it (`[reg functions/*.sql]` searched for the table name; `[code]` the phone's select list is `zone_key, density_rank, photo_fit` at `S/CardDoctrine.swift:330-333`).

| Column | What it states | Read by |
|---|---|---|
| `zone_key` | the zone's key | the phone; `card_zone_readiness` (join); FK target of `card_zone_datums.zone_key` |
| `density_rank` | at which card size the zone drops | the phone: `prints(zone)` = `(rank ?? 9) <= step.max_density_rank` `[code S/CardDoctrine.swift:379]` |
| `photo_fit` | `fit` or `fill` for the art window | the phone, the `art` row only: `CardArtFit` `[code S/CardDoctrine.swift:386-402]` |
| `absence` | what to do when the zone's datum is missing: `print_unknown`, `omit`, `yield` | `card_zone_readiness` only, returned as `absence_action` `[reg functions/card_zone_readiness.sql:160-162]`. No client calls that function. So in effect: nothing |
| `yields_to` | which zone gets the room | nothing |
| `purpose`, `purpose_class` | what the zone is for | nothing |
| `shape` | plate, tab, hex, bar, cell_row, line, mark, window | nothing |
| `label_role`, `value_role` | FK to `card_type_roles` | nothing (the FK is checked on write) |
| `palette_key` | `cell`, `band` or `state` | nothing; Swift names the palette in code |
| `capacity_lines`, `capacity_figures` | how much the zone holds | nothing |
| `overflow` | scale, wrap_then_scale, to_panel | nothing |
| `tap` | what a tap opens | nothing; routes are a Swift switch `[code S/CardMarks.swift:30-62]` |
| `rule` | the zone's rule in prose | nothing |
| `run_id`, `created_at`, `retired_at` | bookkeeping | `card_zone_readiness` filters `retired_at IS NULL`; the phone's read does not |

So three of the doctrine's columns reach the card (key, rank, photo fit). The absence behaviour, the type roles, the capacities, the overflow rule and the tap target are all decided again in Swift.

Things the doctrine's prose promises that the card does not do today:

- `set` rule: "Printed only as the cohort's own definition ("$15-20k · 2010s · 4x4"), from the cohort fold". The phone decodes `cohort_label` and never prints it `[code S/CardDoctrine.swift:413-434]`.
- `analysis` rule: "within 120 hours of the close the board's bid curve adds hot or cold". The printed card never asks for the hot or cold palette rows (2.6, [price.md](price.md)).
- `state` rule: "A stale status prints the unknown mark and no clock". On the state plates this is done, in Swift (1.3 d, [listing-state.md](listing-state.md)). On House and on the slab's full label the clock's place stays and prints "Status unavailable" `[code S/TradingCard.swift:543-553, :2250-2258, :2612-2615]`.
- `art` rule: "it never drops below 45 mm on a 63x88 face". No frame holds that floor. House fixes the window at 43.6 mm when an analysis line prints `[:2213-2216]`; the compact body's floor is 16 mm `[S/CardCompact.swift:118, :315]`; the other frames have none. The layer rows themselves give Creature 30.2 mm and Arcane 38.8.
- `name` rule: "two lines, then down to the role's 0.85 floor". Battle prints one line, down to 0.5 `[:1466]`; Stages, House and Arcane one line, down to 0.55 `[:1674, :2195, :2350]`; the slab down to 0.65 `[:2702]`.
- `price` rule: "Label beside the amount". House `[:2225]`, Stages `[:1789]` and Tech at full size `[:2075]` print it above.
- `analysis` rule: "No band prints "No similar-sales band"". Only Tech prints words for it `[:2088]`; the others print the rail's phrase or nothing `[:2854-2856]`.
- `specs` rule: "the row ends with their count (+2)". Tech's spec row, House, and Creature's line under the engagement row print "+n" `[:2133, :2914-2933]`; every other list is cut with no count.
- `make` rule: "The wordmark at the name plate's right edge". The slab puts it at the left `[:2695]`; Battle prints the make as type under the name `[:1471]`; Arcane in the type line `[:2371-2372]`.
- `set` rule: "Rarity always prints". The tier mark prints only when the foil reader returned a production count with a usable source link `[:502-506; S/CardPrintKit.swift:250-257]`; otherwise the case number stands alone, or an info mark when there is no cohort row. The slab draws no tier mark.
- `location` rule names `map_zip_counts` and `map_zip_activity`. The phone calls `card_county` `[S/CardCounty.swift:60]`.

### 8.3 Density steps

`card_density_steps` `[reg rows/card_density_steps.json, 23:01]`. The size is measured as points per millimetre of the drawn face (`u` = face width in points / 63). On the six ordinary frames the imprint strip takes its height first, so the face is narrower than the card: the card must be about 302 pt wide to reach `full` and about 239 pt to reach `mid` `[code S/TradingCard.swift:611-614; S/CardPrintImprint.swift:65-66]`. On the slab `u` is the card's own width / 63. The widths in the table are the face's. The step is the largest whose `min_pt_per_mm` the card meets `[code S/CardDoctrine.swift:355-361]`.

| Step | `min_pt_per_mm` | Face width | `max_density_rank` | Doctrine zones the step admits | Row's own words |
|---|---|---|---|---|---|
| `full` | 4.6 | about 290 pt and up | 9 | all 13 | "About 290 pt wide and up (real size is 380 pt): every zone." |
| `mid` | 3.6 | about 227 to 290 pt | 5 | art, name, price, source, state, analysis, engagement, figure, make, location | "the spec row and the set's words drop; the rarity mark stays" |
| `thumb` | 0 | under about 227 pt | 2 | art, name, price, source, state, analysis | "photo, state, name, price with its band bar, venue mark"; `compact_analysis` true: the band prints as its bar alone; `proven_min_pt_per_mm` 2.86 |

- What prints also depends on the frame. The compact body never draws `engagement` `[code S/CardCompact.swift:71-73]`, so at `mid` only Tech prints it; the slab prints it at every step without a test `[S/TradingCard.swift:2664-2678]`. House draws no `engagement` and no `figure`; with no specs it prints the horsepower as its one spec cell `[:2313-2317]`. Arcane prints horsepower only at full size, in its `pt` box, when torque is known too `[:2388-2389]`. The imprint strip under the six ordinary frames prints at every step without a test `[:661-664]`.
- The phone uses the live rows only when **both** `card_density_steps` and `card_zone_doctrine` answered; otherwise its built-in copy of both `[code S/CardDoctrine.swift:342-353]`. The built-in ranks have 12 keys and lack `imprint`.
- A zone key with no doctrine row counts as rank 9, so it prints only at the full step `[code S/CardDoctrine.swift:376-379]`. Swift asks `prints()` about these keys: specs, make, location, set, flavor, figure, source, engagement, analysis, info (counted by grep). `flavor` and `info` have no doctrine row, so they print only at full size. `art`, `state`, `name`, `price` and `source` are rank 1 and `analysis` is rank 2, so all six pass every step. Swift never asks about `art`, `state`, `name` or `price`: it always draws them.
- Below the full step, a frame that does not lay itself out (everything but Tech and the slab) is drawn by the compact body `[code S/TradingCard.swift:643; S/CardCompact.swift:20-36]`.

### 8.4 Palettes

`card_zone_palettes` `[reg rows/card_zone_palettes.json, 23:01]`: 14 rows in three palettes. The phone selects `palette_key, case_key, fill_hex, ink_hex, accent_hex` and looks a row up by palette and case, falling back to its built-in row `[code S/CardDoctrine.swift:119-130]`.

| Palette | Cases | Who picks the case | Read on the card |
|---|---|---|---|
| `state` | live, live_no_reserve, final_day, ended, for_sale, status_unknown | Swift `stateCase` (1.1, [listing-state.md](listing-state.md)) | yes on Creature, Battle, Stages, Tech, Arcane and in the compact body. House at full size prints the state in black at 0.62 and the slab in one fixed red |
| `band` | below_low, low_half, high_half, above_high, no_band | Swift `Position` (2.6, [price.md](price.md)) | yes at full size on Creature, Battle, Stages and Arcane, and on Tech at every step. House's analysis line and the compact body take the make's ink instead; the slab prints no bar |
| `band` | hot, cold | nobody | **no** |
| `cell` | stock (fill token `stock`, ink `#FFFFFF`, accent token `make_ink`, texture tooth) | nobody | **no**: the frame's stock is chosen in Swift by frame (paper for Creature and House; night for Battle, Stages, Arcane and the slab; night mixed with the venue ink for Tech) `[code S/TradingCard.swift:323-331]` |

The columns `gradient`, `texture` and `rule` are not selected by the phone. The rule text of each state and band row says when the case applies; the Swift is what applies it. Do not read the texts as the look: `live_no_reserve` and `status_unknown` say the mark is "in yellow", and the mark prints in the row's `ink_hex`, white, with yellow on the clock only; `for_sale` says the plate "carries days on market", and no plate prints an age `[code S/CardMarks.swift:275]`.

Colour tokens the phone resolves: `make_ink` and `venue_ink` both resolve to the ink the caller passes `[code S/CardDoctrine.swift:159-163]`.

### 8.5 State marks

Covered in section 1 ([listing-state.md](listing-state.md)). Five rows. The card prints `label` and `symbol`; the state panel also prints `rule` and `reasoning`. The phone decodes `reader` and shows it nowhere.

### 8.6 Venue inks and venue marks

| Table | Rows | Read by | Use |
|---|---|---|---|
| `card_venue_inks` | 14: barrett-jackson `#C22127`, cars-and-bids `#4AD291`, classiccars-com `#83090A`, collecting-cars `#3A82F6`, craigslist `#8B12CB`, ebay-motors `#FCB401`, facebook_marketplace `#0866FE`, gateway-classic-cars `#CA181E`, gr-auto-gallery `#D24446`, hemmings `#006341`, ksl `#0D73DA`, mecum `#FEF300`, pcarmarket `#CD2127`, streetside-classics `#004B8C` | the phone `[code S/CardDoctrine.swift:256-272]` | matched by the venue logo's file name. At full size it becomes the field ink (`fieldInk`: the venue's ink, else the make's foil ink) of Creature, Battle, Stages and Arcane, the base of the state plate's token fill (mixed with black by 0.3), and the tint of the Tech frame's stock and keyline `[code S/TradingCard.swift:2790-2805, :1075, :1342, :1598, :2335, :323-331, :1948]`. The compact body never uses it: its state plate mixes the make's ink `[S/CardCompact.swift:329]` |
| `card_venue_marks` | 36 label keys mapping to 28 mark files | `card_zone_readiness` only `[reg functions/card_zone_readiness.sql:94-100, :143-146]` | the gate's "is there a mark for this venue" test. The phone picks the logo itself |

A venue whose mark has no saturated colour has no ink row, and the card keeps the make's ink: Bring a Trailer, Bonhams, RM Sotheby's and Gooding among them (table comment `[reg index.md section 1]`). So on a Bring a Trailer card every plate that asks for the venue ink gets the make's ink.

### 8.7 Frame zones and frame layers

**`card_frame_zones`** (43 rows) `[reg rows/card_frame_zones.json, 23:01]`: which zones a frame has, in order, with the trading-card element each stands for (`school_element`), how it was converted (`conversion`), its `reader` and its `reasoning`. Frame `*` holds the 20 zones every frame shares.

| Frame | Zone keys (ord) |
|---|---|
| `*` | state 1, name 2, figure 3, art 4, credit 5, move 6, move2 7, bar 8, counts 9, flavor 10, set 11, seller 15, title 16, cylinders 17, source 19, analysis 20, make 21, engagement 22, specs 23, imprint 25 |
| `arcane` | mana 2, type 5, pt 7 |
| `battle` | cost 2, figure 3, combo 4, move 6, claims 18 |
| `creature` | state 1, figure 3, info 4, move 6, set 11, weakness 12, evolves 13, dex 14 |
| `house` | claims 18 |
| `stages` | level 3, move 6, pur 9, anger 10 |
| `tech` | bar 8, claims 18 |

- Read by the phone as text. The zone panel prints the conversion and the reasoning under "How this is shown", and the reader under "Technical provenance" `[code S/TradingCard.swift:3404-3417]`; for `make` and `set` it prints nothing. The element (`school_element`) is printed only in the frame gallery's zone list `[:3036-3050]`.
- Read by `private.record_my_research_batch`: when the app uploads a panel-open event, the event is admitted only when its zone (seller, title, cylinders, set or imprint) has a row for that frame or for `*`. `private.research_card_panels` has a foreign key to these rows.
- Read by the trigger `trg_card_frame_layers_zone_check`: a layer may name only a zone of its frame or of `*` `[reg functions/card_frame_layers_zone_check.sql:7-12]`.
- **Not** what decides which zones a frame prints. Each frame's Swift body does: the `k.zone(...)` calls it makes, the density test `k.prints(...)`, and whether the value exists. The set below only declares the allowed keys `[code S/CardMarks.swift:65-81]`; a debug check and the unit tests hold the bodies to it `[S/TradingCard.swift:803-806, :820-827]`. It is wider than what prints: `credit` on Creature, and `flavor` on House and Tech, are declared and never drawn.

```swift
let specs: Set<CardZoneKey> = [.bar, .counts, .seller, .title, .cylinders]
let every: Set<CardZoneKey> = [.state, .name, .art, .move, .move2, .flavor, .set, .source, .analysis, .make, .location, .imprint]
creature: every + specs + [.figure, .info, .credit, .engagement]
battle:   every + specs + [.figure, .cost, .combo, .engagement]
stages:   every + specs + [.level, .engagement]
tech:     every + specs + [.figure, .engagement, .specs]
house:    every + specs
arcane:   every + specs + [.mana, .type, .pt, .engagement]
graded:   specs + [.state, .name, .art, .move, .move2, .source, .set, .make, .imprint, .engagement]
```

- No foreign key joins `card_frame_zones.zone_key` to `card_zone_doctrine` `[reg index.md section 1c]`.
- Several `reader` and `conversion` texts are stale, and `conversion` is what a person reads in the panel. Against the frame bodies:
  - `figure` on `*`, Battle and Creature, and `level` on Stages, still offer litres, cubic inches, cylinders or the year; only horsepower prints `[S/TradingCard.swift:409-414]`.
  - `*`/`credit` and `*`/`counts` print on no face.
  - `*`/`set`, Creature/`set` and Creature/`dex` promise "n / N"; the face prints "Catalogue #n" `[:2870-2873]`.
  - `*`/`move` names evidence letters C, B and S; only C and E exist, on Creature only `[:1295-1301]`. Creature/`move` says the damage is the multiple; it is the amount.
  - `*`/`move2` promises "what the listing says", which never prints. Battle/`move` puts the clock in the skill panel; it is on the phase tab `[:1447]`. Battle/`cost` promises the short year; the gem prints nothing `[:1403-1418]`.
  - Creature/`info` says make, body, weight or engine; it is trim, body and weight `[:1305-1307, :2939-2942]`. Arcane/`type` adds the year; it is the make only `[:2372]`.
  - `*`/`art` names `vehicle_card_images`, which the phone never calls. `*`/`engagement` names the older reader (7.3, [engagement.md](engagement.md)).

**`card_frame_layers`** (105 rows, 97 live; the 8 retired are all on Tech) `[reg rows/card_frame_layers.json, 23:01]`: the print layers the rows declare for each frame, with material, zone, box in millimetres and what drives them. It is not a list of what is drawn: no body draws `tech.ink_name`, `tech.fade_v2`, `arcane.window_frame` or the counts of `house.counts`, and the venue's mark and the engagement row of Creature, Battle, Stages and Arcane have no row. Materials of the 97 live rows: type 26, plate 19, mark 12, ink 9, metal 9, foil 8, window 6, field 6, board 1, varnish 1. Over all 105: plate 24, ink 10, foil 9, window 7, the rest the same.

Layers that carry a data zone, per frame (x, y, w x h in mm):

| Frame | Layer | Material | Zone | Box | Driven by (the row's own text, shortened) |
|---|---|---|---|---|---|
| `*` | publisher_imprint | mark | imprint | 0, 84.8, 63 x 3.2 | card_print_credit |
| tech | art_v2 / art_foil_v2 | window / foil | art | 0, 0, 63 x 50 | vehicle_card_images / vehicle_card_foil |
| tech | level | mark | figure | 2.6, 2.6, 10 x 8.6 | vehicle_card_face.headline_* |
| tech | state_plate | plate | state | 13.5, 3.9, 34 x 4.6 | card_state_marks; the feed clock; card_zone_palettes state |
| tech | name_plate_v2 | plate | name | 3.4, 43.6, 56.2 x 10.4 | model line; year; make wordmark |
| tech | spec_row | type | specs | 3.4, 54.6, 56.2 x 3.6 | vehicle_card_face.stats |
| tech | market_panel | plate | analysis | 3.4, 58.8, 56.2 x 12 | feed price; market_pulse_live band; live_finish_estimates; the board's bid curve |
| tech | engagement_row | plate | engagement | 3.4, 71.6, 56.2 x 8.8 | card_lot_engagement |
| tech | set_mark / set_line | mark / type | set | 5, 81.4, 2.5 x 2.5 / 8.2, 81.2, 26 x 3.2 | card_foil_sets.name; vehicle_card_foil.tier / vehicle_card_numbers; vehicle_card_scarcity |
| creature | stage_tab | plate | state | 4.4, 3.3, 30 x 2.5 | vehicles.trim, canonical_body_style; else the set name |
| creature | name | type | name | 5, 5.6, 33.5 x 4.6 | modelTitle(title, year, make) |
| creature | figure | type | figure | 37.8, 5, 15.4 x 5.2 | vehicle_card_face.headline_value, headline_label |
| creature | art / art_foil | window / foil | art | 6.2, 11.2, 50.6 x 30.2 | vehicle_card_images / vehicle_card_foil |
| creature | info_strip | metal | info | 10, 42.5, 43 x 3.1 | year, make, stats Body, Weight or Engine |
| creature | cost / move | mark / type | move | 5.6, 48.5, 3.2 x 3.2 / 5.6, 46.6, 51.8 x 8.6 | ExplorePriceRail.basis / feed price + phrase |
| creature | move2 | type | move2 | 5.6, 56, 51.8 x 7.6 | the feed clock; else the venue and location |
| creature | stat_band | plate | bar | 5.6, 64.2, 51.8 x 7.2 | vehicle_card_face.stats; else counts |
| creature | flavor_box | plate | flavor | 6, 72.2, 51 x 7.8 | the listing's facts and seen line |
| creature | credit / set_line / set_mark | type / type / mark | credit / set / set | 6, 81.2, 28 x 3.2 / 34, 81.2, 19.6 x 3.2 / 54.3, 81.4, 2.7 x 2.7 | the photo row's source / numbers and scarcity / set name and tier |
| battle | art / art_foil | window / foil | art | 3.4, 11, 56.2 x 45 | vehicle_card_images / vehicle_card_foil |
| battle | cost_gem | mark | cost | 2.6, 2.4, 10 x 10 | vehicles.year (short) |
| battle | figure | type | figure | 32, 2.2, 28 x 9 | vehicle_card_face.headline_* |
| battle | combo | plate | combo | 38, 11.2, 21.4 x 3 | vehicles.torque, only beside horsepower |
| battle | phase_tab | metal | state | 0.6, 30, 3.4 x 16 | the feed state |
| battle | name_banner | plate | name | 3, 55.5, 57 x 8.4 | model line; year; make |
| battle | skill_panel | plate | move | 4, 64.6, 55 x 17.6 | feed price, clock; phrase |
| battle | specs | type | bar | 6.2, 73.6, 50.6 x 7.4 | stats (first four) |
| battle | set_mark / set_line / credit | mark / type / type | set / set / credit | 5, 82.8, 2.6 x 2.6 / 8.4, 82.8, 26 x 3.2 / 35, 82.8, 23 x 3.2 | set name and tier / numbers and scarcity / the photo row's source |
| house | name / wordmark | type | name | 3.6, 3.2, 43.8 x 6.4 / 47.4, 4.6, 12 x 3.4 | vehicles.year; model line / vehicles.make |
| house | art / art_foil | window / foil | art | 3.6, 10.6, 55.8 x 47.4 | vehicle_card_images / vehicle_card_foil |
| house | clock | type | move2 | 40, 59, 19.4 x 9.4 | the feed clock |
| house | counts | plate | counts | 3.6, 70, 55.8 x 9 | photos, seen, vin_confidence; else the specs |
| house | credit / set_line / set_mark | type / type / mark | credit / set / set | 3.6, 80.4, 30 x 4.2 / 33.6, 80.4, 22.6 x 4.2 / 56.8, 81.2, 2.6 x 2.6 | the photo row's source / set line, numbers and scarcity, else the ink name / set name and tier |
| stages | name_bar | plate | name | 3.2, 3.6, 56.6 x 6.4 | model line; make wordmark |
| stages | level | metal | level | 1.6, 1.8, 10 x 10 | vehicle_card_face.headline_* |
| stages | art / art_foil | window / foil | art | 4.2, 11, 43.8 x 47 | vehicle_card_images / vehicle_card_foil |
| stages | ladder | plate | move | 48.6, 11, 10.6 x 47 | ExplorePriceRail.high/low + feed price; else the first four specs |
| stages | specs / flavor | type | bar / flavor | 6, 68.2, 51.4 x 5.2 / 6, 73.6, 51.4 x 6.2 | vehicle_card_face.stats after the ladder's / the listing's facts and seen line |
| stages | set_line / set_mark | type / mark | set | 4.4, 81.6, 30 x 3 / 56.4, 81.8, 2.5 x 2.5 | numbers and scarcity / set name and tier |
| arcane | title_bar | plate | name | 4.2, 4.2, 54.6 x 5.6 | model line |
| arcane | year_pip | mark | mana | 52.6, 4.8, 4.4 x 4.4 | vehicles.year (short) |
| arcane | art / art_foil | window / foil | art | 5.4, 10.9, 52.2 x 38.8 | vehicle_card_images / vehicle_card_foil |
| arcane | type_line | plate | type | 4.2, 50.5, 54.6 x 5 | "Vehicle — " make, year |
| arcane | rules_box | plate | move | 5.4, 56.2, 52.2 x 23.4 | feed price, clock; phrase |
| arcane | specs / flavor | type | bar / flavor | 7.2, 63.8, 48.6 x 8.2 / 7.2, 72.4, 48.6 x 5.6 | vehicle_card_face.stats (up to six) / the listing's facts, else the venue line |
| arcane | pt | plate | pt | 45.6, 77.6, 12.4 x 4.8 | vehicles.horsepower, vehicles.torque |
| arcane | set_mark / set_line | mark / type | set | 54.6, 51.4, 3.2 x 3.2 / 5.6, 80.6, 39 x 3.4 | set name and tier / numbers, scarcity, the photo source |

Which frames have a live layer for each doctrine zone (computed from the rows): `art`, `name`, `set`: all six; `state`, `figure`: battle, creature, tech (Stages carries the figure as `level`); `analysis`, `engagement`, `specs`: tech only; `imprint`: `*`; `location`, `make`, `price`, `source`: no layer row on any frame.

How the three key sets line up (computed from the rows `[reg rows/card_frame_layers.json, card_frame_zones.json, card_zone_doctrine.json]`):

- 66 of the 97 live layers name a zone; 31 do not. By their own text 17 of the 31 are the card's chrome (border, field, keyline, frame, burst, band) driven by the foil reader's ink, pattern or tier, and 10 are fixed. The Swift differs: Creature's field, Battle's band and burst, Stages' border, Arcane's field and Tech's keyline take the venue's ink where it has one, else the make's. Four carry a datum and name no zone: `house.price` ("feed price + ExplorePriceRail.phrase"), `stages.price` ("feed price + clock"), `tech.ink_name` (`vehicle_card_foil.ink_name`) and `creature.type_badge` (the make's initial).
- `card_frame_zones` has 33 zone keys; 22 are not doctrine keys: anger, bar, claims, combo, cost, counts, credit, cylinders, dex, evolves, flavor, info, level, mana, move, move2, pt, pur, seller, title, type, weakness. The doctrine's `price` and `location` are not frame-zone keys: the price zone is `price` in the doctrine and `move` in the frames and in Swift.
- 11 frame-zone keys have no live layer on any frame: anger, claims, cylinders, dex, evolves, make, pur, seller, source, title, weakness.

What reads the layer rows:

- the trigger above;
- `card_frame_repeats(p_frame)`, a check that lists zones placed by two live data layers of one frame; no client calls it `[reg functions/card_frame_repeats.sql; index.md section 2c]`;
- the phone, for the zone-map overlay, the layer list, and the order of name, art and price in the compact body `[code S/CardZoneMap.swift:23-29; S/CardCompact.swift:49-56]`.

**The boxes do not draw the card.** Only the House frame is laid out wholly in millimetre boxes, and every coordinate of every frame is a Swift literal `[code S/TradingCard.swift:964-2640]`. A change to a layer row moves the overlay, not the print. The one print effect is the compact body's block order, taken from the rows' `y_mm`, then `ord` on a tie, for the zones `name`, `art` and `move`; a frame missing one of the three keeps a Swift built-in order `[code S/CardCompact.swift:39-66]`. House has no layer row with zone `move`, so its compact order is always the built-in one `[reading of the rows]`. Many `driven_by` texts are stale, so do not read the column as the trigger. The frame bodies contradict these:

| Layer rows | What the body draws |
|---|---|
| `art`, all six frames (`vehicle_card_images`) | the feed row's cover; the phone never calls that reader |
| `creature.stage_tab` | the state mark and clock `[S/TradingCard.swift:1101]` |
| `creature.info_strip` | trim, body, weight |
| `creature.move2` | the location only `[:1160]` |
| `creature.stat_band` | the engagement row, else three specs, never the counts `[:1168-1176]` |
| `creature.flavor_box`, `stages.flavor` | no seen line |
| `creature.credit`, `battle.credit`, `house.credit`, `arcane.set_line` | the venue's mark `[:1200, :1393, :2287, :2402]`; House adds the ask's posted or first-seen age `[:2288-2295]` |
| `battle.cost_gem` | no year |
| `battle.skill_panel`, `arcane.rules_box` | no clock: it is on the state plate `[:1447, :2376]` |
| `house.counts` | specs, else the location or the listing's decals `[:2267-2282]` |
| `house.set_line` | no ink name |
| `tech.market_panel` | no bid curve |
| `tech.engagement_row` | `card_lot_engagement_read`, not `card_lot_engagement` |
| `arcane.type_line`, `arcane.flavor` | no year; no venue line |
| `stages.ladder` | keyed `move` in the rows and `analysis` in the Swift `[:1708]` |

The same list, seen from the card's side, is in [our card's disagreements](../ours/face-disagreements.md).

### 8.8 Type roles, zone datums, design imprints

| Table | Rows | States | Read by |
|---|---|---|---|
| `card_type_roles` | 9: figure 2.9 mm heavy condensed; figure_small 2.0; label 1.2 black expanded upper; micro 1.3; name 2.7; name_sub 1.5; spec 1.4; state 1.5; verdict 1.4 semibold; each with a `min_scale` of 0.8 to 0.9 | the type of each role | **nothing**. Type sizes are Swift literals in millimetres; the font floor is `max(size * u, 10.5)` points `[code S/TradingCard.swift:871-876]` |
| `card_zone_datums` | 34: one row per datum, `UNIQUE (datum_key)`, each owned by one zone | "absolutely no repeat data allowed on a card" (owner rule 2026-12-04, table comment) | no card function and no Swift (comments only). `private.record_my_research_batch` reads it when the app uploads a panel-open event (`record_my_research_signals`), and accepts three datums: seller_type, title_status, design_credit |
| `card_design_imprints` | 6: design `nuke-frame-2026-v1` for each of the six frames | issuer mark, rights holder, publication year | `card_print_credit`; `card_zone_readiness` (exists test) |

`card_zone_datums` rows by zone: analysis: band, estimate, heat; art: photos; engagement: bidders, bids, comments, views, watchers; figure: headline; imprint: design_credit, print_copy; location: location; make: make; name: model, year; price: price; set: card_number, cohort, production, tier; source: venue; specs: color, drive, engine, interior, mileage, seller_type, title_status, transmission; state: clock, days_on_market, no_reserve, state_mark `[reg rows/card_zone_datums.json]`. The no-repeat rule is enforced on the rule table's own keys only. No rule row, constraint or run-time check sees that a frame prints a datum once. The Swift filters (`note`, `facts(besides:)`, `headline`) do that by hand, and unit tests pin a few cases (`CardNoRepeatTests`, `CardClaimsLineTests`, `GradedSlabTests`).

### 8.9 The zone gate of 2026-12-09: built, and asked by no one

Three objects were added to answer "is this zone ready to print for this car":

| Object | What it is | Read or called by |
|---|---|---|
| `card_zone_requirements` | 31 rule rows: per zone, what must exist (`req_kind` datum, asset or gate), its `identity_key`, `source`, `provenance`, `freshness`, `blocking` (all true), `rule` | **no function, no client** `[reg functions/*.sql searched; code searched]` |
| `card_zone_readiness(p_vehicle_ids uuid[])` | returns per vehicle and zone: `status` (`ready` or `absent`), `absence_action`, `missing text[]`; first 500 ids. Its engagement and production inputs stop at the first 200, so `engagement` and `set` can read absent for a later id for that reason alone `[reg functions/card_lot_engagement_read.sql:12; vehicle_card_production_evidence.sql:20]` | granted to authenticated, not anon; **no caller** under `apps/`, `nuke_frontend/`, `supabase/functions/` `[code searched]` |
| `card_zone_coverage(p_vehicle_ids uuid[])` | per zone: cards, ready, ready_pct, top 5 missing; calls readiness | same; **no caller** |

The table comment on `card_zone_requirements` says "A zone prints only when every blocking row holds; otherwise its card_zone_doctrine absence applies. Checked by card_zone_readiness(uuid[])" `[reg index.md section 1]`. The live function does not read the table. Its checks are written into its body `[reg functions/card_zone_readiness.sql:102-156]`:

| Zone | Missing key reported | When |
|---|---|---|
| `name` | `year`; `model`; `canonical_make`; `model_line_in_taxonomy_for_year`; `model_provenance`; `period_model_lettering` | year null; model line null; no canonical make; model line not in the taxonomy for the year; no `model_source` and no live `field_evidence` row for `model`; lettering recorded but not covering the year |
| `make` | `canonical_make`; `period_make_mark:<make> <decade>s` | no canonical make; no usable vector mark or emblem in `brand_marks` whose era covers the model year (the decade is only in the reported key) |
| `art` | `art_frame_not_read`; `whole_vehicle_photo_without_people` | no photo has been read; none passed the gate |
| `state` | `listing_status`; `clock_ends_at`; `status_stale_48h` | no cohort row and no auction or sale status; live with no end date; the cohort row is older than 48 hours and the lot has not ended |
| `price` | `current_bid`; `ask_price`; `price`; `price_stale_7d` | live with no bid in the snapshot and no sold price; ask with no price; no cohort row; cohort row older than 7 days |
| `analysis` | `estimate_or_similar_sales_band` | no model-32 estimate under 2 hours old for a live lot, no band-based cohort price on a live lot, no positioned ask |
| `engagement` | `thread_or_page_counts` | no thread read and no page read |
| `figure` | `horsepower` | none on the fold, none on the record and none stated in the description |
| `specs` | `face_fold`; `specs` | no fold row; fold row with no specs |
| `set` | `card_number`; `cited_production`; `rarity_tier_mark` | not numbered; no selected production row; no scale row for the tier |
| `source` | `source_label`; `venue_mark:<key>` | no source label; no `card_venue_marks` row for it |
| `location` | `location` | no listing location, city or state |
| `imprint` | `design_imprint` | `card_design_imprints` is empty |
| `credit` | `gated_photo`; `photo_source` | no gated photo; no source label |
| `counts` | `photos_seen_vin_confidence` | no fold row, or photos, seen or `vin_confidence` null |
| `seller`, `title`, `cylinders` | `seller_type`, `title_status`, `cylinders` | null on the fold row |
| `flavor` | `listing_claim_observation` | no claim observation on the fold row |

`absence_action` is null when nothing is missing; otherwise the doctrine's `absence` for the zone, or `omit` when the zone has no doctrine row (credit, counts, seller, title, cylinders, flavor) `[:158-162]`.

Three things a writer should know before treating the gate as the trigger for a zone:

1. **No client asks it.** The phone decides zone presence from what its own reads returned. The gate has never controlled a print.
2. **It can disagree with the card.** It reads the fold and the raw newest cohort row; the card reads through `card_cohorts_with_current_production` and may compute a face live.
3. `[reading]` **Its freshness tests measure the wrong clock.** `status_stale_48h` and `price_stale_7d` compare `vehicle_card_cohort.as_of` to now. `as_of` is when the cohort row last *changed*, and the fold writes a row only on change (3.6, [cohort-score.md](cohort-score.md)). An ask whose price has simply not moved for 48 hours would read as stale status; after 7 days, stale price. If the gate were wired as written, the state zone would report absent for most asks older than two days.

---
