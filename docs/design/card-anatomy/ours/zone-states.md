# Our card: every state a zone can be in, and the condition that selects it

For each zone: the forms it can take, the exact test that selects each form, and what prints. Every test in this sheet runs on the phone. The facts it
tests come from readers; [`../backend/README.md`](../backend/README.md) follows each one back to its rows.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 6. Every state a zone can be in, and the condition that selects it

All conditions are evaluated on the phone, from the feed row (`ExploreFeedItem`), the face row (`vehicle_card_face`),
the foil row (`vehicle_card_foil`), the cohort row (`card_cohort`), the engagement row (`card_lot_engagement_read`)
and the rule tables. `now` is the server clock (`ServerClock.now()`).

### 6.1 Listing state

**Five state keys** (`CardStatePick.key`, `CM:108-116`), tested in this order:

| # | Key | Condition | Label and symbol [row: `card_state_marks`, read 23:34:50 AST] |
|---|---|---|---|
| 1 | `status_unknown` | `item.liveStatusUnavailable` | "Status unknown", `questionmark.circle` |
| 2 | `for_sale` | `item.kind == .classified` | "For sale", `tag` |
| 3 | `ended` | A live lot with `endsAt <= now` | "Ended", `flag.checkered` |
| 4 | `live_no_reserve` | A live lot not ended, `item.noReserve` | "No reserve", `bolt.fill` |
| 5 | `live` | Any other live lot. A live lot with no end time is `live`. | "Live", `dot.radiowaves.left.and.right` |

- The label and symbol come from `card_state_marks` (5 rows, none retired); a built-in copy with the same five rows
  is used until the table is read and when the read fails (`CM:131-160`).
- With no row for the key the face prints `print.phase`: "Live" for a live lot, "For sale" otherwise (`CM:281`,
  `TC:495`).
- The mark is redrawn on the lot's clock (`CM:277`), so a lot turns to "Ended" on screen when its end passes.
- There is no state for sold, withdrawn, reserve not met or relisted. The feed row carries none of them to the card.

**Six palette cases** (`CardZonePalettes.stateCase`, `CD:150-155`): the state key, except that `live` and
`live_no_reserve` become `final_day` when the lot has an end time less than 24 hours away.

| Case | Fill | Ink | Accent (the clock) | Texture, gradient (not read by the phone) |
|---|---|---|---|---|
| `live` | #B3261E | #FFFFFF | #FFB4A9 | mottle, bevel |
| `live_no_reserve` | #B3261E | #FFFFFF | #FFE066 | mottle, bevel |
| `final_day` | #E8590C | #FFFFFF | #FFE066 | mottle, bevel |
| `ended` | #3A3A3C | #FFFFFF | #AEAEB2 | none, bevel |
| `for_sale` | "venue_ink" | #FFFFFF | #FFFFFF | mottle, bevel |
| `status_unknown` | #3A3A3C | #FFFFFF | #FFD60A | none, bevel |

[row: `card_zone_palettes` (palette `state`), read 23:34:50 AST. The built-in copy at `CD:134-140` holds the same
fill, ink and accent values.]

- "venue_ink" resolves to the ink the caller passes, mixed 0.3 toward black (`CD:159-163`):
  - `CardStatePlate` (creature, battle, stages, arcane): the venue's ink, else the make's ink (`TC:2795-2802`).
  - Tech's own plate: the venue's ink, else the make's ink (`TC:2017`).
  - The compact body's plate: the make's ink only (`CC:329`).
- The phone selects `palette_key, case_key, fill_hex, ink_hex, accent_hex` (`CD:121`). The table's `texture` and
  `gradient` columns are not decoded. Every plate gets the same grain whatever the row says (`TC:2743-2788`).
- `final_day` changes only the colours. The label stays "Live" or "No reserve".

**How each frame prints the state:**

| Frame | Form | Colours | Where |
|---|---|---|---|
| creature | Plate (tab shape), mixed case, italic, with the clock while it runs | The palette row | `TC:1101-1102` |
| battle | Plate (vertical tab on the art's left edge), uppercase, with the clock | The palette row | `TC:1375` |
| stages | Plate (rectangle), uppercase, with the clock | The palette row | `TC:1796` |
| tech | Its own plate (chamfered), uppercase, with the clock | The palette row | `TC:2013-2030` |
| house | Plain type, no plate | Black at 0.62, whatever the state | `TC:2248-2249` |
| arcane | Type with no plate, serif, mixed case | The palette's fill is the type's colour | `TC:2376-2377` |
| slab | Plain type, uppercase | `GradedSlab.liveRed`, whatever the state | `TC:2527`, `TC:2530`, `TC:2612` |
| compact body | Its own plate (chamfered), uppercase, with the clock; on two lines when one is too wide | The palette row, "venue_ink" as the make's ink | `CC:325-350` |

So an ended lot, a lot of unknown status and an ask all print in the same red on the slab, and in the same grey-black
on the house frame. Only the label and symbol tell them apart there.

### 6.2 Price

**The label** (`ExploreCardOverlay.priceLabel`, `EF:1498-1506`), tested in this order:

| # | Condition | Label |
|---|---|---|
| 1 | A classified | "Asking" (`EF:208`) |
| 2 | A live lot with `noBidsYet` | "Opens at" when an opening price is known, else "Current bid" (`EF:187`) |
| 3 | A live lot with `liveStatusUnavailable` | "Bid on record · <age>" with a record time, else "Bid on record" |
| 4 | A live lot with no end time | "Current bid" |
| 5 | A live lot with under 3,600 s left (or past its end) and a record time | "Bid on record · <age>" |
| 6 | Any other live lot | "Current bid" |

**The amount** (`TC:464-468`, `EF:92-98`, `TC:947`):

| Condition | Text | Drawn as a number (`hasAmountNumber`, `TC:470`) |
|---|---|---|
| A live lot with `noBidsYet` and an opening price | "Opens at $X" | No (the item's amount is empty) |
| A live lot with `noBidsYet` and no opening price | "No bids yet" (or the money text if the row carries a positive amount) | No, unless positive |
| No amount on the item (and not `noBidsYet`) | "No price listed" | No |
| A classified with an amount of zero or less | "No price listed" (the feed row sets a non-positive ask to nil, `EF:208`) | No |
| A live lot whose row carries an amount of zero or less, not `noBidsYet` | "Amount unavailable" | No |
| A positive amount | The money text in the lot's currency | Yes |

- A frame draws a non-number at a smaller size (section 5.5).
- Rows 1 of the two tables together: a lot with no bids and a known opening price prints the label "Opens at" and
  the amount "Opens at $X". [read in code; not observed]
- A price is never hidden by the density step. No frame calls `prints("price")` (section 7).
- The price's tap: section 3.1. With an unavailable status and no price door the amount cannot be tapped (`TC:783`).

### 6.3 The analysis and its band

**Whether there is an analysis, and on what basis** (`CardAnalysis.make`, `CM:186-205`):

| # | Condition | Basis | Lead | Low to high | Mid | Range's name |
|---|---|---|---|---|---|---|
| 0 | `liveStatusUnavailable` | none | | | | |
| 1 | Live, and an estimate was passed with `estimate` finite and above 0, `low > 0`, `high >= low` | `estimate` | "Est. $X" | The estimate's low and high | The estimate | "80% range" |
| 2 | Live, else a band with `p10 > 0` and `p90 >= p10` | `band` | "N sales", or "Sold range" when the count is 0 | p10 to p90 | p50 when above 0 | "10th to 90th percentile" |
| 3 | Live, neither | none | | | | |
| 4 | Classified, and `soldBracket(position)` holds: a sold slice with at least `minSales` sales, not thin, `p25 > 0`, `p75 >= p25` (`ER:159-168`) | `ask` | "N sales" | p25 to p75 | p50 when above 0 | "middle half" |
| 5 | Classified, otherwise | none | | | | |

- The estimate is passed only while the feed's board is fresh (`EP:490`, `EG:385`).
- `at` (the marker on the bar) is the item's amount when it is finite and above 0, else none (`CM:188`).

**Where the amount sits** (`position`, `CD:172-178`) and what follows from it:

| Position | Condition | Accent [row: `card_zone_palettes` (palette `band`), read 23:34:50 AST] | Verdict sentence (`CD:189-202`) |
|---|---|---|---|
| `below_low` | `at < low` | #64D2FF | "Bid below the estimate's 80% range" / "<Bid or Ask> under the low end of N similar sales" |
| `low_half` | In range, `at < mid` | #5AC8FA | "Bid inside the range, under the estimate" / "… between the low end and the median of N similar sales" |
| `high_half` | In range, `at >= mid` | #FFD60A | "Bid inside the range, over the estimate" / "… between the median and the high end of N similar sales" |
| `above_high` | `at > high` | #FF9F0A | "Bid above the estimate's 80% range" / "… over the high end of N similar sales" |
| none | No amount, or in range with no mid | #5AC8FA (the `low_half` row is used, `TC:2821`) | No verdict |
| no analysis | | #8E8E93 (`no_band`) | |

- The sentence begins "Ask" for basis `ask` and "Bid" for the other two (`CD:191`).
- On a light stock the accent is mixed 0.5 toward black (`TC:2824`).
- The live table also has `hot` (#FF453A) and `cold` (#64D2FF) band rows and a `cell`/`stock` row. No Swift code
  asks for them. (grep)

**What prints in the analysis zone, by state:**

| State | creature, battle | arcane | stages | tech (full and mid) | house | compact body (mid) | compact body and tech (thumb) |
|---|---|---|---|---|---|---|---|
| Analysis with a verdict | The verdict in the accent, then the bar and the range (and the lead, for an estimate) | The same, in serif italic, with a full stop | The ladder beside the art (label "EST", "SALES" or "SOLD", `TC:1701-1706`); the verdict in the text panel | The verdict; under it the bar and three numbers | The line: lead, bar, range | The line: lead, bar, range | The bar alone |
| Analysis, no verdict | The line: lead, bar, range | The same line | The ladder only; no words in the panel (`TC:1799-1807`) | The lead; under it the bar and three numbers | The same line | The same line | The bar alone |
| No analysis | The phrase, as plain text that cannot be tapped | The phrase on the price line, after the amount | The phrase, as plain text that cannot be tapped | The rail's phrase, else "No similar-sales band yet" (`TC:2088`) | Beside the amount: "$X median" over "N asks", else the phrase | The phrase, as a zone | Nothing |

The slab prints no analysis in any state.

**The phrase when there is no analysis** (`TC:472-478`):

| # | Condition | Text |
|---|---|---|
| 1 | `liveStatusUnavailable`, or an analysis exists | none |
| 2 | `item.comparableAsks(at: now)` holds (`ED:172-182`) | "$X median · N asks" |
| 3 | Otherwise | The price rail's phrase (`ER:60-74`): "Likely $a – $b", "Under similar sales", "Over similar sales", "In line with similar sales", "Few sales, rough guess", "No opinion yet", or none |

**"Low ask"** in the imprint strip (`TC:665-671`). It prints when both hold:

- The strip has room: `faceWidth - labelWidth >= 74` pt.
- `item.showsLowAsk(at: now)` (`CS:87-89`): `position.asked.at_or_below == 0` and `lowAsk(at: now) != nil`.
  `lowAsk` (`CS:91-121`) needs all of:
  - `lowAskUntil > now`;
  - a classified with a known status, a year and a vehicle id;
  - an https link with a host;
  - `priceKind` nil, "asking" or "buy_it_now";
  - a finite price above 0 that is not 1, 123, 1234, 12345 or 123456;
  - the ask witnessed within the last 72 hours and `askExpires` still ahead;
  - a position whose basis is "asked", with a family id that parses as a UUID and a non-empty family name;
  - `asked.n >= 10` and `sold.n >= minSales`;
  - `0 <= at_or_below <= asked.n / 10`;
  - for both the asked and the sold sample: not thin, `year_from` and `year_to` both equal to the car's year, an
    as-of time within the last 7 days, and `price < p25 <= p50 <= p75` with p75 finite.

### 6.4 The make mark

Four forms (`MI:42-67`; `MF:215-228`), tested in this order:

| # | Form | Condition |
|---|---|---|
| 1 | Identity artwork, an image | The card's identity artwork has a make mark that names this make: a managed row's selected slot, or a bundled catalogue row (3.5). The make's name prints as text until the image loads and passes its checks. |
| 2 | Bundled vector, in chrome | The identity artwork allows the bundled wordmark (3.5: an unmanaged row, or a card with no vehicle id); a bundled wordmark exists and applies to the car's year; and at this size its thinnest stroke and gap are at or above the minimum. |
| 3 | The name, in chrome | The vector is too fine, and the name's strokes at 0.9 of the height are not. |
| 4 | The name, plain | Everything else: the artwork read has not landed, gave no usable row, or is managed with no selected make; no bundled mark; none for this year; or too small for chrome. An empty make prints "Make unrecorded" (`MI:26-29`). |

Thresholds (`MF:176-200`):

- `minStroke` 0.75 pt; `strokePerEdge` 1.5; `textSizePerHeight` 0.9; `edgeWidth = min(1.0, max(0.5, height / 30))`.
- On a photo or an unknown ground the minimum is `max(0.75, 1.5 * edgeWidth)`. No card file names the ground, so
  this is the minimum the card's marks are held to. (grep)
- The chrome follows tilt only when the mark is drawn 16 pt tall or more and Reduce Motion is off (`MF:116`,
  `MF:160-161`, `MF:312-321`).

Heights the frames ask for [points computed at life size]:

| Frame | Height (mm) | Max width (mm) | Points | Reaches the 16 pt tilt threshold |
|---|---|---|---|---|
| creature | 3.2 | 12 | 18.6 | Yes |
| stages | 2.6 | 14 | 15.1 | No |
| tech | 3.0 | 15 | 17.4 | Yes |
| house | 3.2 | 12 | 18.6 | Yes |
| slab | 2.8 | 10 | 16.9 | Yes |
| compact body, two across | 2.8 | 16 | 7.9 | No |
| battle, arcane (full size) | none: the make prints as words | | | |

Whether a given make's vector passes at these heights depends on each mark's measured strokes
(`MarkGeometry`), which are not tabulated here. Unknown per make.

### 6.5 The grade (slab only)

| State | Condition | What prints |
|---|---|---|
| Graded | `print.grade` is finite and from 1 to 10 (`PI:190-194`) | The grade rounded to the nearest half ("9", "8.5"), at 8.2 mm on the full label (`TC:2634`) and 4.4 mm on the compact label (`TC:2555`) |
| UNGRADED | Anything else | "UNGRADED" at 2.6 mm (`TC:2558`, `TC:2638`); on the full label "Why this frame" under it (`TC:2640`). The hatch is drawn behind it when the grade is nil (`TC:2563`, `TC:2646`). |

`TradingCardPrint.grade` is never set by any caller (`TC:377-379`; grep). So every slab prints UNGRADED today.

### 6.6 Which lots get the slab

The slab is drawn when the frame is `graded`. That happens in two ways (`TC:355-362`):

- **Pinned by hand**: "Slab preview" picked in the "Card frame" menu. Every card then draws in a slab with
  `showcase` nil: the label prints "FRAME PREVIEW" where the cabinet's name would be (`TC:2573`), and the `set`
  panel says "This is a frame preview." (`TC:3334`).
- **By rule**: the pin is "By rule" and `CardShowcase.select` returns a showcase.

`CardShowcase.select` (`CS:18-49`) returns one only when **all** of these hold. The guard at `CS:20-38` has 38
comma-separated clauses [counted by script]; rows 1 to 16 group them. Row 17 is the `switch` that follows the guard.

| # | Condition | Line |
|---|---|---|
| 1 | A live lot, status known, with a vehicle id | `CS:20` |
| 2 | The lot id parses as a UUID equal to the vehicle id | `CS:21` |
| 3 | An https link with a host | `CS:22` |
| 4 | `endsAt > now` | `CS:23` |
| 5 | `ingestedAt <= now` | `CS:24` |
| 6 | A face row for this vehicle whose `frameKey` is "tech" | `CS:25` |
| 7 | A cohort row for this vehicle | `CS:26` |
| 8 | The cohort's `asOf` is at or after `ingestedAt`, and no more than 48 hours old | `CS:27-28` |
| 9 | `cohort.points["identity"].key == "resolved"` | `CS:29` |
| 10 | `cohort.points["engagement"].key == "top_quartile"` | `CS:30` |
| 11 | `cohort.points["condition"].key != "witnessed_bottom"` | `CS:31` |
| 12 | An engagement row for this vehicle with watchers above 0 | `CS:32` |
| 13 | Its `pageBasis` begins "the live listing's page" | `CS:33` |
| 14 | Its thread and page read times both parse; the older is at or after `ingestedAt` and within 48 hours; the newer is at or before now | `CS:34-36` |
| 15 | Bidders at least 2, and bids at least bidders | `CS:37` |
| 16 | Comments above 0 | `CS:38` |
| 17 | `(cohort.cabinet, cohort.dressTier)` is `(1, "grail")`; or `(2, "premium")` with a production tier of rare, ultra, grail or one-off | `CS:41-46` |

- The pager and the grid cell call `select` only when the pin is "By rule" and a cohort row was read
  (`EP:337-341`, `EG:321-325`). They read the cohort and engagement rows only for a live lot whose face frame is
  "tech" (`EP:464-476`, `EG:362-374`).
- The explanation text (`CS:51-54`): "<cabinet> · N bidders · N watching. Watchers ranked in the top quarter of the
  price group. Oldest reading <when>."
- Every one of the 17 rows (38 clauses and the switch) is in Swift. No rule row is read for the decision; the
  cohort and engagement rows are its inputs.

### 6.7 The clock

| State | Condition | What prints |
|---|---|---|
| No clock | No end time (`TC:950`) | Nothing |
| Running | End time ahead and status known (`TC:2808-2810`) | The countdown (section 3.3), in the state palette's accent on plates |
| Stopped | End time passed, or status unavailable | On a plate: nothing. On house and the slab, which print by `hasClock` alone: "Closing" for 15 minutes after the end, then "Status unknown"; "Status unavailable" when the status is unavailable (`TC:543-553`, `EF:1561-1568`) |

Countdown forms: "m:ss" under an hour, "Xh Ym" under a day, "Xd Yh" beyond.

### 6.8 The set line, the set mark and the production tier

| Part | State | Condition | Prints |
|---|---|---|---|
| Catalogue words | Numbered | The face row belongs to this vehicle and `cardNo > 0` (`TC:2870-2873`) | "Catalogue #N", joined with the built line |
| | Unnumbered | Otherwise | The built line alone; "Catalogue" when there is none either |
| Built line | Present | A production tier exists (`TC:508-511`) | "<Tier> · N built" or "<Tier> · N built (trim)" |
| Production tier | Present | A foil row for this vehicle, `produced > 0`, and an http or https source URL (`TC:502-506`) | The tier's mark |
| Set mark | Cabinet badge | A cohort row was read (`PK:241-249`) | The row's `cabinet` number on a paper square (1 is the top case, 5 the commons, `CD:413-419`) |
| | Tier mark | A production tier (`PK:250-251`) | Dot, diamond, 1 to 3 stars or a seal with "1"; gold for grail and one-off, silver otherwise (`PE:11-37`) |
| | Info circle | Neither a cohort nor a tier (`PK:252-256`) | `info.circle` |

The server prints the catalogue number only once the numbering has caught up (`card_number_state.caught_up_at` not
null). [registry: `functions/vehicle_card_face.sql`, live body saved 23:19 AST]

### 6.9 The engagement row

| State | Condition | Prints |
|---|---|---|
| Not read | Not a live lot, or no vehicle id (`TC:727-730`) | Nothing |
| Empty | No thread read, no watchers and no views (`CD:54`) | Nothing |
| Hidden by size | `prints("engagement")` false: rank 3 against the step's maximum (`TC:2813-2816`) | Nothing. The slab's row is not gated this way (`TC:2664`). |
| Printed | Otherwise | Four cells; a count the reader did not see is a dash (`CD:58-69`) |

### 6.10 The foil on the photo

| State | Condition | Result |
|---|---|---|
| No foil | No recipe, or `parallelKey` is "base" or "none" (`CF:347`) | The photo untouched |
| Foil, at rest | A recipe, and Reduce Motion on, or `moves` false, or a held light | The shader with the rest light, upper left |
| Foil, following tilt | A recipe, `moves` true, Reduce Motion off, no held light (`CF:348`) | The shader with the phone's tilt. The tilt source stops under Low Power, a pause or a serious thermal state (`CF:199-249`). |
| Starlight | A live lot with an end time ahead, and `parallelKey != "none" && strength > 0` (`CF:100-113`, `CF:353`) | Added at 0.4 three days or more before the close, rising in a straight line to 1.0 at the close |

- Callers: the pager's photo pages (`EP:798`), the grid cell (`EG:341`, default `moves: true`), the gallery
  (`TC:2962`). Battle and tech also foil their frame bands with sheets 97 and 98 (`TC:1359`, `TC:1945`).
- The comment at `CF:340` says `moves` is "False for tiles and rows". The grid cell does not pass it, so grid
  foil follows tilt. [read in code; not observed]

### 6.11 The art window

| State | Condition | What shows |
|---|---|---|
| Photo | A URL that loads | The whole photo inside the frame's opening, on the frame's stock as matte, never larger than one point per pixel (`AG:165-172`). [row: `card_zone_doctrine` (art) `photo_fit` "fit", read 23:34:44 AST] |
| Loading | The read is in flight | A shimmer (`EP:119-171`) |
| Failed | The read failed | `photo.badge.exclamationmark` |
| None | No URL | `car.side` |
| Grid | Always | The listing's cover only, 600 px (`EG:334-341`) |

### 6.12 The imprint strip

| State | Condition | Prints |
|---|---|---|
| Digital design | No print record for this card (`TC:663-664`) | The die, "NUKE", "Digital design" |
| Linked print | `credit.issue(for:)` holds: the card was given a copy id, and the credit row matches the design key, the frame and that copy, with an edition name and code, a run code, a serial above 0 (within the run size when one is given), an issue date and an https receipt (`PI:49-58`) | The die, "NUKE", "Linked print" |

- A credit is read (`card_print_credit`) only when the card has a copy id or its imprint panel is open
  (`TC:586-589`, `TC:722-726`).
- The only caller that passes a copy id is the debug host with fixtures on (`Debug/DebugCardHost.swift:60`; grep of
  `copyID`). The pager and the grid pass none. So in the app every strip reads "Digital design".
- The slab has no strip. Its label carries the die and "ID <first eight characters of the vehicle id>"
  (`PI:216-218`).

### 6.13 Size as a state

| Step | `u` (pt/mm) [row: `card_density_steps`, read 23:34:44 AST] | Ordinary frames draw | Tech draws | Slab draws |
|---|---|---|---|---|
| full | 4.6 and up | Their own layout, every zone | Full layout | Full label |
| mid | 3.6 to under 4.6 | The compact body, zones of rank 1 to 5 | Its mid layout | Compact label (`TC:2514`: the full label needs the full step) |
| thumb | under 3.6 | The compact body, zones of rank 1 to 2, with the analysis as a bar alone (`compact_analysis`) | Its thumb layout | Compact label |

Which zones each rank holds is in section 1.3.

### 6.14 The headline figure

| State | Condition | Prints |
|---|---|---|
| Printed | The face row has a headline value and its label is "HP", and the listing does not say the car has no engine or transmission (`TC:411-414`, `CS:78-80`) | "HP" and the value, in the frame's figure zone |
| Not printed | Any other label, or none | Nothing: the frame's figure zone is not drawn (section 4). |

The server can also send L, CI, CYL and YR as the headline's label. The phone prints none of them.
[registry: `functions/vehicle_card_face_live.sql`]

### 6.15 The venue mark and the venue's ink

| State | Condition | Prints |
|---|---|---|
| Bundled mark | The venue has a logo URL whose mark is bundled (`CM:300-301`, `DS:416-418`) | The mark, sized by equal area |
| Hosted mark | A logo URL that is not bundled | The venue's name until the image loads, then the image |
| Name | No logo URL (`CM:302-303`) | The venue's name as text |
| Venue ink | The logo URL's file name matches a `card_venue_inks` key (`CD:267-272`) | That ink is the field ink of creature, battle, stages and arcane (`TC:1075`, `TC:1342`, `TC:1598`, `TC:2335`), tints tech's stock, keyline and plate (`TC:328`, `TC:1872`), and fills "venue_ink" plates. House and the compact body use the make's ink only. |
| No venue ink | No match. None of the 14 rows is keyed for Bring a Trailer. | The make's ink is used instead |

[row: `card_venue_inks`, 14 rows, read 23:34:56 AST: section 8]

### 6.16 Ink and stock

| Part | State | Condition | Value |
|---|---|---|---|
| Make's ink (`print.ink`) | From the foil row | The foil row has an ink hex (`TC:497`) | That colour |
| | Default | No foil row, or no hex | RGB 0.75, 0.78, 0.80 (a cool grey) |
| Stock | Paper | creature, house (`TC:325-331`) | `CardInk.paper`; light colour scheme |
| | Night | battle, stages, arcane, slab | `CardInk.night`; dark colour scheme |
| | Night with venue | tech with a venue ink | Night mixed 0.3 toward the venue's ink |
| Metal | Gold | `foil.gold > 0.3`, or the tier is grail or one-off (`PK:47-50`) | Gold ramp |
| | Silver | Otherwise | Silver ramp |
