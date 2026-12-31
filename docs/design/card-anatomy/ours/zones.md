# Our card: the zone list

The Swift has 28 tap keys, the zone doctrine has 13 keys and the frame layers use 22, and they overlap without matching. This sheet lists every key,
which frame declares it and which frame draws it.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 7. The zone list

### 7.1 Three vocabularies

The Swift and the rows name zones in three overlapping ways. A tech sheet has to say which one it means.

| Vocabulary | Where it lives | Count | What it controls on the phone |
|---|---|---|---|
| Tap keys | `CardZoneKey` (`CM:21-26`) and `card_frame_zones.zone_key` | 28 cases in the enum | What a tap does (`CM:50-62`), the panel's title and source, and the "How this is shown" text |
| Doctrine keys | `card_zone_doctrine.zone_key`, asked through `k.prints(key)` (`CD:379`) | 13 rows | Whether a part prints at this size, and the art's fit. Nothing else. |
| Layer keys | `card_frame_layers.zone_key` | 22 distinct keys on 97 live rows [registry, read 23:01:15 AST] | The zone-map overlay in the gallery (`ZM:52-97`) and the order of the compact body's blocks (`CC:44-56`). Not the full frames' geometry. |

- The doctrine key for the price is `price`. The tap key for the price is `move`. The clock's tap key is `move2`. No
  enum case is named `price`.
- 12 of the 13 doctrine keys are also enum cases: art, name, source, state, analysis, engagement, figure, make,
  location, specs, set, imprint.
- 16 enum cases have no doctrine row: credit, move, move2, bar, counts, flavor, seller, title, cylinders, info,
  level, cost, mana, combo, pt, type. A `prints` call on any of them returns true only at the full step.
- The zone wrapper asserts, in DEBUG builds only, that a frame draws only keys it declares in `printedZones`
  (`TC:804-806`, `TC:820-827`; `CM:68-81`).

### 7.2 Every tap key, with the frames that declare and draw it

"Declared" is `printedZones`. "Drawn" means a `zone(...)` call or a door helper in that frame's code. A dash means
not declared. The compact body draws for creature, battle, stages, house and arcane below the full step.

| Key | Route | Panel title | creature | battle | stages | tech | house | arcane | slab | compact body |
|---|---|---|---|---|---|---|---|---|---|---|
| state | panel | Listing status | `TC:1101` | `TC:1377`, `TC:1447` | `TC:1796` | `TC:2020` | `TC:2248` | `TC:2376` | `TC:2527`, `TC:2530`, `TC:2612` | `CC:335`, `CC:343` |
| name | profile | Vehicle identity | `TC:1106` | `TC:1456`, `TC:1470` | `TC:1670` | `TC:1978` | `TC:2191` | `TC:2349` | `TC:2696` | `CC:251`, `CC:266` |
| art | profile | Vehicle photos | declared, not a zone | declared, not a zone | declared, not a zone | declared, not a zone | declared, not a zone | declared, not a zone | `TC:2712` | not a zone |
| move (price) | price | Recorded price | `TC:1234`; evidence letters `TC:1232` | `TC:1496` | `TC:1787` | `TC:2045`, `TC:2073` | `TC:2222` | `TC:2429` | `TC:2532`, `TC:2617` | `CC:361` |
| move2 (clock) | clock | Auction timing | in the plate (`TC:2769`) | in the plate | in the plate | `TC:2024` | `TC:2251` | in the plate | `TC:2614` | `CC:338`, `CC:344`; and the location, `CC:392` |
| analysis | why | Market comparison | `TC:1243`, `TC:1245` | `TC:1511`, `TC:1513` | `TC:1708`, `TC:1799`, `TC:1801`, `TC:1807` | `TC:2083`, `TC:2088` | `TC:2218` | `TC:2440`, `TC:2442` | – | `CC:378`, `CC:385`, `CC:387` |
| source | source | Listing source | `TC:1200` | `TC:1393` | `TC:1633` | `TC:1934`; decals `TC:1917` | `TC:2287`, `TC:2291`, `TC:2293`; decals `TC:2269` | `TC:2402` | `TC:2528`, `TC:2577` | `CC:441` |
| set | panel | Model and production | `TC:1202` | `TC:1386` | `TC:1635` | `TC:1926` | `TC:2297` | `TC:2378`, `TC:2404` | `TC:2551`, `TC:2630` (the grade box) | `CC:443` |
| make | panel | Make | `TC:1126` | `TC:1471` (words) | `TC:1682` | `TC:1991` | `TC:2203` | declared; drawn only by the compact body | `TC:2695` | `CC:279` |
| location | county | Location | `TC:1160` | `TC:1549` | `TC:1839` | `TC:1900` | `TC:2271`, `TC:2275` | `TC:2475` | – | drawn under `move2` |
| imprint | panel | Card design | strip `TC:662` | strip | strip | strip | strip | strip | `TC:2584` (the ID line) | strip |
| flavor | panel | Vehicle context | `TC:1186` | `TC:1545` | `TC:1835` | declared, never drawn | declared, never drawn | `TC:2482` | – | not drawn |
| bar | panel | Configuration | `TC:1258`; spec line `TC:1182` | `TC:1529` | `TC:1759`, `TC:1819` | `TC:2146` | spec line `TC:2280` | `TC:2459` | `TC:2725` | `CC:409` |
| seller, title, cylinders | panel | Seller; Title status; Engine | claims `TC:1184`; cells | cells | claims `TC:1833`; cells | cells | claims `TC:2260`; spec line | claims `TC:2472`; cells | cells | `CC:409` |
| counts | panel | Record coverage | by a stat with no field | the same | the same | the same | the same; house's own HP stat (`TC:2313-2317`) | the same | the same | the same |
| engagement | panel | Activity | `TC:1169` | `TC:1517` | `TC:1627` | `TC:1914` | – | `TC:2447` (a sentence) | `TC:2668` | not drawn |
| figure | panel | Performance | `TC:1117` | `TC:1431` | – | `TC:1954` | – | – | – | `CC:271` for creature and battle |
| level | panel | Performance | – | – | `TC:1651` | – | – | – | – | `CC:271` for stages |
| info | panel | Configuration | `TC:1142` | – | – | – | – | – | – | – |
| credit | source | Listing source | declared, never drawn | – | – | – | – | – | – | – |
| cost | panel | Model year | – | `TC:1417` (an empty layer over the gem) | – | – | – | – | – | – |
| combo | panel | Torque | – | `TC:1424` | – | – | – | – | – | – |
| mana | panel | Model year | – | – | – | – | – | `TC:2354` | – | – |
| type | panel | Vehicle identity | – | – | – | – | – | `TC:2372` (the make, as words) | – | – |
| pt | panel | Performance | – | – | – | – | – | `TC:2389` | – | – |
| specs | panel | Configuration | – | – | – | `TC:2125`, `TC:2133` | – | – | – | – |

Notes:

- The dynamic keys bar, seller, title, cylinders and counts come from `CardFace.zone(of:)` (`TC:164-172`): the
  stat's field decides. They are passed by the stat cells, the claims line (`TC:842`, `TC:851`) and the spec line
  (`TC:2919`). The spec line's "+n" and "N specs" are `bar` (`TC:2926`, `TC:2932`).
- `analysis` is also the key of "Low ask" in the imprint strip (`TC:667`), on the six ordinary frames.
- A location prints only on a classified. A live lot's feed row is built with no location (`EF:188`); a
  classified's carries one (`EF:210`).
- The art is a zone only on the slab. On the other frames a tap on the photo is the pager page's own gesture
  (`EP:794-802`).
- In the grid no key can be reached (`EG:347-350`).

### 7.3 Every doctrine key the Swift asks about

`k.prints(key)` call sites [counted]:

| Doctrine key | Rank [row, read 23:34:44 AST] | creature | battle | stages | tech | house | arcane | slab | compact body |
|---|---|---|---|---|---|---|---|---|---|
| analysis | 2 | – | – | – | – | – | – | `TC:2538` (the grade box on the compact label) | `CC:375` |
| engagement | 3 | via `printedEngagement` (`TC:2814`) | the same | the same | `TC:1913` | – | the same | not asked (`TC:2664`) | – |
| figure | 3 | `TC:1116` | `TC:1345` | `TC:1604` (gates `level`) | `TC:1876` | – | `TC:2388`, `TC:2411` (gates `pt`) | – | `CC:270` |
| make | 4 | `TC:1125` | `TC:1471` | `TC:1682` | `TC:1991` | `TC:2201`, `TC:2202` | `TC:2371` (gates `type`) | not asked (`TC:2695`) | `CC:279` |
| location | 5 | `TC:1083` | `TC:1548` | `TC:1783` | `TC:1899` | `TC:2211`, `TC:2270` | `TC:2426` | – | `CC:391` |
| specs | 6 | `TC:1079`, `TC:1080` | `TC:1493` | `TC:1602`, `TC:1780` | `TC:1897`, `TC:1916`, `TC:1918` | `TC:2210`, `TC:2212` | `TC:2423` | `TC:2721` | `CC:397` |
| set | 7 | `TC:1203` | `TC:1388` | `TC:1636` | `TC:1928` | `TC:2298` | `TC:2403` | – | `CC:444` |
| source | 1 | – | – | – | – | – | – | `TC:2528` | `CC:441` |
| flavor | no row (acts as 9) | `TC:1081`, `TC:1082` | `TC:1494` | `TC:1781`, `TC:1782` | – | – | `TC:2424`, `TC:2425` | – | – |
| info | no row (acts as 9) | `TC:1141` | – | – | – | – | – | – | – |
| price, art, state, name | 1 | never asked: always drawn | | | | | | | |
| imprint | 8 | never asked: the strip is always drawn | | | | | | | |

- `set` gates the set words only. The set mark prints at every step (for example `TC:2297-2303`, `CC:443`).
- `source` is rank 1, so both calls are true at every step with the live rows.
- `analysis` is rank 2 and the lowest step allows rank 2, so both calls are true at every step with the live rows.
  What changes at the thumb step is the form: `compact_analysis` prints the bar alone.

### 7.4 Keys the rows have and the Swift does not, and the reverse

- `card_frame_zones` (43 rows, none retired) has six keys that are not enum cases: `claims` (battle, house, tech),
  `dex`, `evolves`, `weakness` (creature), `anger`, `pur` (stages). The panel can never be asked for them, because
  a frame can only pass keys it declares. [registry, 23:01 AST; row, 23:34:56 AST: 43 rows]
- `card_frame_zones` has no row for `location`. A location panel prints "The display explanation is
  unavailable." in its rule block (`TC:3418-3419`). It is reached only where the county door is not wired.
- `card_frame_layers` uses 22 keys: analysis, art, bar, combo, cost, counts, credit, engagement, figure, flavor,
  imprint, info, level, mana, move, move2, name, pt, set, specs, state, type. It has no row keyed make, source,
  location, seller, title or cylinders, and no rows at all for the slab. [registry]
- `card_frames` has six rows (arcane, battle, creature, house, stages, tech) and none for `graded`. The slab is a
  frame only in Swift. [registry]
- `card_zone_datums` (34 rows) and `card_zone_requirements` (31 rows) name the data each zone owns and needs.
  No Swift file reads either table; two comments cite the first (`TC:410`, `TC:1304`). (grep) [registry]
- `card_type_roles` (9 rows) names nine type roles with a size, weight, width and case. No Swift file reads it.
  (grep) Section 8.6 sets the rows beside the Swift's literals.

### 7.5 Printed parts that are not zones

These print on the face and take no tap:

| Part | Frames | Where |
|---|---|---|
| The phrase under the price, when there is no analysis | creature, battle, stages | `TC:2854-2856`; `TC:1803-1806` |
| The bar and its three numbers in the market panel; the thumb step's bar | tech | `TC:2095-2111`; `TC:2061` |
| "NUKE" and the cabinet label (or "FRAME PREVIEW") on the slab's label | slab | `TC:2572-2575` |
| Every plate, rule, keyline, border, burst and band | all | section 4 |
| The photo source capsule, the counter and the page bar inside the art | pager | `EP:616-658` |
| The art itself | every frame but the slab | a tap is the pager page's gesture |
