# Our card: the parts every frame draws with

The six frames are different layouts of the same parts. This sheet describes each part once: how a tap is routed, the state mark and its plate, the
clock, the venue mark, the make mark and the model name, the price, the analysis line and its bar, the specs, the activity row, the set line, the art
window and the strip under the card.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 3. The shared parts every frame draws with

Section 4 names these parts by their function name. Each is described once here.

### 3.1 How a tap is routed

**The zone wrapper.** `CardKit.zone(key, stat:, panel:, label)` (`TC:803-818`):

- With an action: a plain-style `Button` around the label, the whole label rectangle as its hit shape, a haptic
  (`Haptics.drill(depth: 1)`: a medium impact at 0.8, `Haptics.swift:45-48`), the accessibility identifier
  `card-zone-<key>`, and the hint "Shows where this comes from." for a panel key or "Opens this." for the others.
- With no action: the bare label. It cannot be tapped.
- In DEBUG builds it asserts that the frame declares the key in `printedZones` (`TC:820-827`, `CM:68-81`).

**The route of each key.** `CardZoneKey.route` (`CM:50-62`) and `CardKit.action` (`TC:775-796`):

| Route | Keys | What the tap does when the door is wired | When the door is not wired |
|---|---|---|---|
| profile | name, art | Calls `onOpen` (the vehicle profile). | `onOpen` defaults to an empty closure (`TC:561`): a tap does nothing. |
| price | move | Calls `onPrice`. | No action at all when the live status is unavailable; else the panel. |
| why | analysis | Calls `onWhy`; else `onPrice`. | The panel. |
| clock | move2 | Opens the clock sheet. Needs `onDrill`, an end time, and a known status. | The panel. |
| source | source, credit | Opens the source sheet. Needs `onDrill`. | The panel. |
| county | location | Opens the county sheet. Needs `onDrill` and a vehicle id. | The panel. |
| panel | state, figure, bar, counts, flavor, set, seller, title, cylinders, make, info, level, cost, mana, combo, pt, type, engagement, specs, imprint | Opens the zone panel in place over the card (section 4.9). | The same. |

- A key that is not in the enum gets the panel (`TC:777`).
- `zone(..., panel: true, ...)` forces the panel whatever the route (`TC:807`). One call uses it: the creature's
  evidence letters (`TC:1232`).
- `TradingCard` always passes `onZone` (`TC:619-622`), so the panel is always available inside a `TradingCard`.

**Five named doors** wrap a label without going through `zone` when their door is wired:

| Function | Where | Behaviour |
|---|---|---|
| `k.name(label)` | `TC:881-888` | A tap gesture that calls `onOpen`. It is not a button: no haptic and no `card-zone-name` identifier. VoiceOver reads the listing's full title and offers "Open vehicle". |
| `k.price(label)` | `TC:891-904` | With `onPrice`: a button with the haptic and `ExplorePriceButtonStyle` (scale 0.96 and opacity 0.85 while pressed, `EF:1548-1555`), hint "Shows the evidence behind this price." Without `onPrice`: the bare label when the status is unavailable, else `zone("move", label)`. |
| `k.clock(label)` | `TC:907-924` | With `onDrill`, an end time and a known status: a button that opens the clock sheet, redrawn on the lot's clock. Otherwise `zone("move2", label)`. |
| `k.source(label)` | `TC:927-938` | With `onDrill`: a button that opens the source sheet. Otherwise `zone("source", label)`. |
| `k.built(label)` | `TC:942-944` | Always `zone("set", label)`. |

**Who wires the doors.**

- The one-across pager passes `onOpen: openProfile`, `onPrice: whyAction ?? bidAction`, `onDrill`, `onWhy: whyAction`,
  and an `onPanelOpen` that only logs a signal (`EP:544-555`).
  - `whyAction` exists when `item.amount != nil && !item.liveStatusUnavailable` (`EP:1073-1076`). It opens the price
    details sheet.
  - `bidAction` exists when `hasBidReading && item.kind == .live` (`EP:600-603`). `hasBidReading` is
    `!item.liveStatusUnavailable && item.house == nil && lots[item.id] != nil` (`EF:720`). It opens the bid sheet.
- The grid cell passes no doors (`EG:340-343`) and lays a clear layer over the whole card that opens the item
  (`EG:347-350`). No zone can be tapped in the grid.
- The gallery passes no doors (`TC:2961-2963`). Every zone opens its panel; the name and art do nothing.

**The sheets a drill opens** (`ED:107-121`): source opens `ExploreSourceSheet`; clock opens `ExploreClockSheet`; bid
opens `ExploreBidSheet` when the open lot is known, else the source sheet; county opens `CardCountySheet`
(`CardCounty.swift:93-135`, reader `card_county`, `CardCounty.swift:60`).

### 3.2 The state mark and the state plate

- `k.stateMark(uppercased:, trailing:)` (`CM:275-287`): `zone("state")`. It prints the state row's SF Symbol at
  `.imageScale(.small)` and the row's label, one line. It redraws on the lot's clock, so a lot reads "Ended" when its
  end passes on screen. With no row it prints `print.phase`: "Live" or "For sale" (`TC:495`).
- The row is picked by `CardStatePick.key` (`CM:108-116`); section 6.1 gives the conditions.
- `CardStatePlate` (`TC:2743-2788`) is the mark on a coloured plate, with the clock after it when the clock runs:
  - Contents: the mark; then, when `k.clockRuns(now)`, a divider `max(0.5 pt, 0.15 mm)` wide and `size * 1.3` mm tall
    at 0.45 opacity, and `k.clock(CardClockText)` in the accent colour with monospaced digits.
  - Type: `k.font(size, .black, design, width:, italic:)`; defaults size 1.5, expanded, uppercased.
  - Padding: leading 1.4 mm, trailing `trailingPad` (default 1.4 mm), vertical 0.35 mm.
  - Plate: the frame's shape filled with the state palette's fill, with ink grain (mottle 0.02, tooth 0.05, seed 6).
  - `plated: false` prints no plate; the type takes the palette's fill as its colour (arcane uses this).
  - `scaleToFit: true` lays the words across a fixed box and lets them shrink to 0.5 (battle's vertical tab).
- `k.clockRuns(now)` is `hasClock && endsAt > now && !liveStatusUnavailable` (`TC:2808-2810`). `hasClock` is
  `endsAt != nil` (`TC:950`).
- Colours come from `stateColors(now:)` (`TC:2799-2805`): the row `("state", stateCase)` of `card_zone_palettes`.
  The fill "venue_ink" or "make_ink" resolves to `fieldInk` mixed 0.3 toward black. `fieldInk` is the venue's ink
  when the venue has one, else the make's ink (`TC:2795`). Section 6.1 has the six cases.

### 3.3 The clock text

`CardClockText` (`TC:543-553`) prints nothing without an end time. Otherwise it prints "Status unavailable" when the
status is unavailable, else `ExploreClock.text` (`EF:1561-1568`):

| Seconds left `s` | Text |
|---|---|
| `s <= -900` | "Status unknown" |
| `-900 < s <= 0` | "Closing" |
| `0 < s < 3600` | minutes and seconds, "m:ss" |
| `3600 <= s < 86400` | "Xh Ym" |
| `s >= 86400` | "Xd Yh" |

On a plate the clock prints only while it runs, so the first two rows show only where a frame prints the clock by
`hasClock` alone: house's corner (`TC:2250`) and the slab's lot line (`TC:2613`).

### 3.4 The venue mark

`k.sourceMark(height:, on:, prefix:, uppercased:)` (`CM:296-308`): `zone("source")`.

- With a logo URL for the venue (`EF:167-169`, a fixed table of file names at `VehicleFirstScreen.swift:102-116`):
  `NukeSourceLogo` at the line height `height` mm and at most 16 mm wide, told the ground is light or dark.
  - A bundled mark draws as an image sized by equal area: `min(0.92 * line, 1.5 * line / sqrt(aspect), maxWidth / aspect)`
    tall (`DS:416-418`, `DS:436-440`).
  - A venue whose hosted mark is not bundled prints its name as text (`DS:419-420`).
  - Any other URL loads the image at `0.92 * line` tall and prints the name until it loads (`DS:421-426`).
- With no logo URL: the venue's name as text, uppercased when asked.

### 3.5 The make mark and the model name

`k.makeMark(make, height:, maxWidth:)` (`CM:311-318`): `zone("make")` around `MakeIdentityView`, with fallback type
`k.font(height * 0.85, .semibold)`, one line. The view's own text shrinks to 0.5 (`MI:61`, `MI:66`), which sits inside
the helper's 0.4 (`CM:317`). A frame that adds its own `.font` outside `makeMark` does not change this text: the
helper's font is nearer the text. Only creature does that (`TC:1127`). [from memory: the inner of two nested `.font`
modifiers applies; not observed]

`MakeIdentityView` picks one of four forms (`MI:42-67`):

| Form | Condition |
|---|---|
| Identity artwork, an image | The card's identity artwork has a make mark and that mark names this make (`MI:44-47`). Where the artwork comes from is in the next table. Until the image loads, and when it fails a check, the make's name prints as text (`MI:46`, `VA:332-334`). |
| Bundled vector, drawn as chrome | The identity artwork allows the bundled wordmark (`CM:316`, `MI:48`); a bundled wordmark exists for the make and applies to the car's year; and its thin strokes and gaps render at or above the minimum at this size (`MI:48-57`; `MF:215-221`). |
| The name in chrome | The same gate, but the vector is too fine at this size and the name's strokes are not (`MF:222-226`). |
| The name as plain text | Everything else (`MI:60-66`): the identity artwork does not allow the bundled wordmark, the make has none, it has none for this year, or the size is too small for chrome. |

**Where the identity artwork comes from** (`TC:591-603`; VehicleIdentityArtwork.swift, short VA). [read in code]

| Case | Make mark | Model mark | Bundled wordmark allowed |
|---|---|---|---|
| The item has a vehicle id, a year, a make and a model, and the artwork read has not landed | none | none | No (`VA:15-20`, `VA:66`, `VA:261`) |
| The read returned no row, or failed | none | none | No (`VA:274`) |
| The row fails a guard: another vehicle id, a presentation version other than 1, or an identity snapshot whose year, make or model is not the card's | none | none | No (`VA:198-205`) |
| The row passes and is not `managed` | The bundled catalogue's first make row for this make, year and model | The catalogue's first model row | Yes (`VA:206-208`, `VA:74-88`) |
| The row passes and is `managed` | The row's selected `make` slot, when it passes the slot guard | The row's selected `model` slot | No (`VA:209-211`) |
| The item has no vehicle id but has a year, a make and a model | The catalogue, as above | The catalogue | Yes (`TC:602`, `VA:15-20`) |
| Anything else: a vehicle id with the year, the make or the model missing, or no id and one of them missing | none | none | No (`VA:16-18`) |

- **The read.** The reader `vehicle_identity_artwork_batch` (`VA:223`): batches of 40, an answer cached for 45 s,
  at most 240 rows, kept per signed-in viewer. It is repeated every 60 s while the card is mounted and the app is
  active (`VA:262-276`). This is an eleventh reader behind the face (8.1).
- **The slot guard** (`VA:167-182`, `VA:189-192`): exactly one slot of the role; status "selected"; exactly one
  eligible binding, and it is the selected one; the selected label equals the card's make (or model); the asset
  derives from the original; the original is a "source" asset in review state "reference" or "usable"; the asset is
  a "raster" in review state "usable", of type png, jpeg or webp; a path, a hash, a width, a height and a source
  context are present.
- **The catalogue** (`VA:74-88`, `VA:123-127`): the bundled file `vehicle-identities.json` (in the repository at
  `nuke_frontend/public/stacks/makes/vehicle-identities.json`; bundled by `apps/nuke-capture-ios/project.yml:56`).
  A row applies when its year range holds the car's year, its make is the car's, its headline is not "library", it
  names no vehicle ids, variants or excepted variants, and it names no models or names the car's model.
  [counted from the file at this commit] 37 rows. 18 have role `make`, across 11 makes: Chevrolet (1963; 1984 for the
  K10; 2015 to 2020), Ferrari (1994), Ford (1977 to 2003), Honda (2002 to 2022), Hyundai (2020 to 2026), Jeep (2008
  to 2026), Mercedes-Benz (2010 to 2026), Nissan (2023 to 2026), Pontiac (1973; the Firebird 1970 to 1973), Porsche
  (2006 to 2022) and Ram (2010 to 2011; 2021 to 2025). 6 have role `model`: Chevrolet Corvette (1963 to 1965),
  Chevrolet K5 Blazer (1981 to 1988) and Pontiac Firebird (1971 to 1981, four rows). The other 13 rows (variant,
  emblem, year, engine) are not used by this rule.
- **The image** (`VA:314-359`): fetched from `https://nuke.ag/stacks/makes/…` (the path must match the pattern at
  `VA:52`). It is kept only with status 200 from that host, at most 8,000,000 bytes, a SHA-256 equal to the row's
  hash, and the row's pixel size; then it is cropped to the row's viewport when the row has one. A mark whose tone is
  "monochrome" is drawn as a mask in the type's colour; any other is drawn in its own colours (`VA:326`). It is not
  drawn in chrome: `MarkChrome` draws only the bundled vector and the chrome name (`MI:55`, `MI:59`).
- **The ink.** The ink a frame sets on the make zone (the ink column in section 4) colours only the plain-text name
  and a monochrome image. The two chrome forms take their greys from the ground's finish (`MF:317-348`), and an
  image that is not monochrome keeps its own colours.
- **The subject** (`ED:158-163`): the item's vehicle id, year and make, with its model, or the market family in
  place of the model when the item is placed in a family whose name the model begins with. When the subject's model
  is not the item's model, the model mark is dropped and the title prints as text (`TC:598-599`).
- **What this means for a card in the Cars tab.** A card for a car with an id prints its make as plain text until
  the read lands. It stays plain text when the read gives no usable row, or a managed row with no selected make.
  The chrome wordmark can print only from an unmanaged row (or on a card with no vehicle id) when the catalogue has
  no make row for that car. How often each case holds is unknown: the reader's body was not read
  and nothing was observed on a device.

- A dated car gets a bundled wordmark only when the wordmark's first year is cited and is at or before the car's
  model year (`MI:125-133`). The card passes the item's year (`CM:314`). An item with no year has text-only
  identity artwork (table above), so its make prints as plain text and the undated lookup at `MI:33-36` is never
  what decides a card's mark.
- The bundle holds 34 wordmarks (`Resources/MakeIdentity/make-wordmarks.json`). 13 have a cited first year
  (`Resources/MakeWordmarkEras/make-wordmark-eras.json`): acura 1986, cadillac 2021, dodge 2010, ford 1976,
  honda 2000, hummer 1992, jeep 1976, lexus 1987, lotus 2019, mazda 1975, mini 2001, mitsubishi 2017, toyota 1978.
  The other 21 (chevrolet, porsche, ferrari, mercedes-benz, volkswagen and 16 more) never print as a bundled
  wordmark on a dated card. [counted from the two files at this commit]
- The minimum stroke depends on the ground: 0.75 pt on a named light or dark ground, more on a photo or an unknown
  ground (`MF:196-200`). No card file sets the ground (`markGround`), so the card's make marks are judged as if on a
  photo. (grep)
- The chrome follows the phone's tilt only when the mark is drawn 16 pt tall or more and Reduce Motion is off
  (`MF:116`, `MF:160-161`).
- Battle and arcane do not use `makeMark`. They print the make as text (`TC:1471`, `TC:2372`).

`k.modelName(title, height:)` (`CM:320-327`): when the identity artwork has a model mark and the item has a model,
`VehicleModelIdentityView` at `height` mm and at most 29 mm wide; otherwise the title as text, with only an
all-lowercase title getting a capital first letter. `VehicleModelIdentityView` (`VA:281-312`) draws the mark's image
followed by the rest of the title as text when the mark names the model and `VehicleIdentity.modelSuffix` finds the
model at the head of the title (`VA:290-293`; `modelSuffix` itself was not read); otherwise it prints the whole title as
text.

### 3.6 The price label and the amount

- The label is `CardPriceLabel` (`TC:533-540`), text from `ExploreCardOverlay.priceLabel` (`EF:1498-1506`):
  - A classified: "Asking" (`EF:208`).
  - A live lot nobody has bid on: "Opens at" when an opening price is known, else "Current bid" (`EF:187`).
  - A live lot whose status is unavailable: "Bid on record · <age>" or "Bid on record".
  - A live lot inside its last hour with a record time: "Bid on record · <age>".
  - Any other live lot: "Current bid".
- The amount is `k.amountText`: `print.amount ?? "No price listed"` (`TC:947`). `print.amount` (`TC:464-468`):
  - Live with no bids: `displayedAmount` when there is no opening price ("No bids yet"), else "Opens at " plus the
    opening price. (`EF:92-98`)
  - No amount on the item: nil, so the face prints "No price listed".
  - An amount of zero or less on a classified: nil. On a live lot: `displayedAmount`, which is "Amount unavailable".
  - A positive amount: the money text in the lot's currency.
- `print.hasAmountNumber` is `amount > 0` (`TC:470`). Frames use it to print words smaller than a number.

### 3.7 The analysis line, the bar, the band block and the phrase

`print.analysis` is `CardAnalysis.make(item:, estimate:)` (`TC:493`, `CM:186-205`). Section 6.3 gives its three bases.

- **The bar**, `CardAnalysisBar` (`CM:238-268`): a hairline scale `max(0.5, 0.15 u)` thick at 0.3 opacity; the
  range as a band 0.45 of the bar's height; the estimate or median as a tick `max(1, 0.2 u)` wide and 0.8 of the
  height; the amount as a dot 0.7 of the height with a ring. The scale runs from `min(low, at) * 0.9` to
  `max(high, at) * 1.1` (`CM:207-216`).
- **The line**, `k.analysis(ink:, soft:, band:, size:)` (`CM:330-355`): `zone("analysis")`. It prints the lead
  (`size` semibold), the bar (`size * 1.25` mm tall, at least 8 mm wide) and the range (`size * 0.95`), on one line.
  When the three do not fit it drops the range words and keeps the bar. With no analysis it prints nothing.
- **The band block**, `k.bandBlock(...)` (`TC:2830-2857`):
  - Analysis with a verdict: `zone("analysis")` holding the verdict sentence (`size` semibold, in the band case's
    accent, up to 2 lines), then a row with the lead (only for an estimate), the bar and the range.
  - Analysis with no verdict (no bid or ask to place): the line above.
  - No analysis, and `phrase` allowed: `print.phrase` at `size` medium, one line. This text is not a zone.
- **The compact bar**, `k.compactBar(ink:, onLight:)` (`TC:2860-2867`): `zone("analysis")` holding the bar alone,
  `max(1.9 mm, 6 pt)` tall. Nothing without an analysis.
- **The accent**, `k.bandAccent(onLight:)` (`TC:2819-2825`): the `card_zone_palettes` row `("band", case)`. The case
  is the analysis position; "no_band" when there is no analysis; "low_half" when there is an analysis and no
  position. On a light stock the accent is mixed 0.5 toward black.
- **The phrase**, `print.phrase` (`TC:472-478`): nil when the status is unavailable or an analysis exists. Else
  "$X median · N asks" when `comparableAsks` holds (`ED:172-182`). Else the price rail's phrase (`ER:60-74`):
  "Likely $a – $b", "Under similar sales", "Over similar sales", "In line with similar sales",
  "Few sales, rough guess", "No opinion yet", or nothing.

### 3.8 Specs, claims and decals

- **`print.stats`** (`TC:427-432`): the reader's stats, less the ones a classified's own offer contradicts or cannot
  support (`TC:416-425`), and less Miles when the listing has an odometer note.
- **`print.cells(n, claims:)`** (`TC:437-444`): the first `n` stats, with up to `claims` listing claims replacing the
  least telling stats in the order Drive, Trans, Color, Inside, Fuel, Body.
- **`print.facts(besides:)`** (`TC:447-456`): the listing claims (Seller, Title, Cyl; `TC:135-148`) the frame has not
  already printed, less placeholders such as "unknown" or "n/a" (`TC:459-462`).
- **The zone key of a stat**, `CardFace.zone(of:)` (`TC:164-172`): field `seller_type` gives "seller"; `title_status`
  gives "title"; `cylinders` gives "cylinders"; no field gives "counts"; anything else gives "bar".
- **The spec line**, `k.specLine(all, label:, value:, size:)` (`TC:2914-2934`): whole specs on one line, as many as
  fit, each its own zone. Label `size * 0.82` black expanded uppercase; value `size` bold condensed; default size
  1.4. When some do not fit it adds "+n" (`size * 0.93` heavy condensed) as `zone("bar")`. When not even one fits
  it prints "N specs" as `zone("bar")`.
- **The claims line**, `k.facts(...)` (`TC:831-868`): each claim its own zone. In a row: label (default 1.3 black
  expanded uppercase) beside value (default 1.55 semibold condensed). Stacked: the value alone, right aligned, in
  the corner wording (`TC:33-37`: "Private" for a private seller). Nothing when there are no claims.
- **The decal strip**, `k.qualifierStrip(ink:)` (`TC:2899-2911`): one `zone("source")` holding the listing's
  qualifiers as outlined decals: 2.1 heavy condensed (italic for Drive), in a chamfered stroke `max(1, 0.18 mm)`
  wide. The decals are ROLLOVER, ODO BROKEN, EXEMPT, 4×4, AWD, AUTO, MANUAL and a two-letter region
  (`ED:131-152`). Only a classified has qualifiers (`EF:227`).

### 3.9 The engagement row

`CardEngagementRow` (`CD:209-237`): four hexagonal cells in one `zone("engagement")`: Bids, Bidders, Comments,
Watching (`CD:58-69`).

- Label 1.2 black uppercase; value 2.0 heavy condensed, white; second line 1.15 semibold condensed, white 0.62.
- The second line is "+N 24h" under Bids, "N Q" under Comments, "x% of views" under Watching.
- A count the reader did not see prints as a dash, never as zero.
- Cell: a hexagon filled white 0.07 with tooth, stroked `max(0.6, 0.15 mm)`.
- The row is read only for a live lot (`TC:727-730`, reader `card_lot_engagement_read`, `CD:99`).
- `k.printedEngagement` is the row when `prints("engagement")` and it is not empty (`TC:2813-2816`). Empty means no
  thread read, no watchers and no views (`CD:54`).

### 3.10 The set line and the set mark

- `k.setWords` (`TC:2870-2873`): "Catalogue #N" when the face belongs to this vehicle and `cardNo > 0`, joined with
  the built line; "Catalogue" when there is neither.
- `print.builtLine` (`TC:508-511`): "<Tier> · N built" or "<Tier> · N built (trim)". It exists only with a production
  tier. `print.productionTier` (`TC:502-506`) needs a foil row for this vehicle, a count above 0 and an http or
  https source URL.
- `k.setText(alignment)` (`TC:2875-2884`): the full words when they fit; else the built line alone (or the full
  words) on one line; monospaced digits.
- `CardSetMark(size:)` (`PK:235-261`), in this order:
  - A cabinet badge when a cohort row exists: the cabinet's number, black serif at `size * 0.62` mm, on a chamfered
    paper square `size` mm on a side.
  - The production tier's mark when there is a tier: a dot (common), a diamond (uncommon), one, two or three stars
    (rare, ultra, grail), or a seal with "1" (one-off), on a black lozenge. Gold metal for grail and one-off, silver
    for the rest (`PE:11-37`).
  - An `info.circle` when there is neither a cohort nor a tier.
- The cohort's label, key and points are decoded and never printed on the face (`CD:415-434`). Only the cabinet
  number prints.

### 3.11 The art window helpers

- `k.window(art, x, y, w, h)` (`PK:154-158`): the art at a fixed box in mm, clipped, with the hairline edge.
- `k.flexWindow(art, edge:)` (`TC:2894-2897`): the art in whatever space the stack leaves, clipped, with the
  hairline edge unless `edge: false`.
- `k.windowEdge()` (`PK:161-163`): a black 0.35 hairline, `max(0.5, 0.1 u)`.
- `CardWindowShade` (`PK:115-129`): a shade along the top (1.1 mm) and left (0.8 mm) and a light lip along the
  bottom (0.5 mm).
- The art slot is told how to fit by `cardArt(artFit, stock:)` (`TC:626`, `CD:406-408`): whole photo when
  `photo_fit` is "fit", on the frame's stock as matte. [row: `card_zone_doctrine` (art), `photo_fit` "fit", read
  23:34:44 AST 2026-12-30]

### 3.12 The imprint strip

`CardImprintStrip` (`PI:257-287`), wrapped as `zone("imprint")` (`TC:662-664`):

- The publisher die (a two-part N shape, `PI:290-309`), `0.76 x 0.65` of the mark height, and "NUKE" in black
  expanded italic at `0.71` of the mark height. The mark height is `0.73` of the strip height.
- Then "Linked print" when a print record matches this card, else "Digital design", at
  `max(9, 0.47 * stripHeight)` pt, medium, secondary colour.
- Horizontal padding `max(5, 3% of the label width)`. The strip's colours are the system's primary and secondary on
  the frame's colour scheme: light for creature and house, dark for the others (`TC:674`, `TC:714`).
- To the right of the label, `zone("analysis")` with the words "Low ask" in `.caption2` bold prints when
  `faceWidth - labelWidth >= 74` and `item.showsLowAsk(at: now)` (`TC:665-671`; `CS:87-89`). Otherwise empty space.
- [computed] `faceWidth - labelWidth` is 146.6 pt at life size and 115.1 pt in the gallery, so "Low ask" can print
  there. At two across it is under 59 pt, so it cannot.
- The strip's type does not go through `CardKit.font`. It has its own 9 pt floor.
