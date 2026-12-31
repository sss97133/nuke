# Our card: the zone panel and what surrounds the card

A tap on most zones opens one shared panel that says what the zone shows, where the value came from and which rule placed it. This sheet lists its
parts, titles and sources, and then what sits around the card: its back, the actions, the grid cell, the long-press menu and the gallery.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

### 4.9 The zone panel (`CardZonePanel`, `TC:3275-3673`)

**What it is.** The one panel every panel-route zone opens. It rises from the bottom edge of the card, over a
black 0.28 scrim that covers the card; a tap on the scrim or on the X closes it (`TC:681-711`). It is at most 0.62
of the card's height, clipped to the card's corner, and scrolls inside. It is drawn in system type and colours on
a system surface with a 20 pt corner (`.nukeSurface(radius: 20)`, `TC:3368-3371`), not in card millimetres. The
rise and fade use the app's one curve, 180 ms `timingCurve(0.16, 1, 0.3, 1)` (`ExploreGlassCard.swift:26-28`).
Identifier `card-zone-panel`. A change of signed-in viewer closes it (`TC:3375-3379`).

**Layout, top to bottom.**

| # | Part | Content | Where |
|---|---|---|---|
| 1 | Header | The tapped stat's label, else the zone's title (table below), in `.footnote` semibold, secondary. A close X with a 44 x 44 pt hit area. | `TC:3315-3326` |
| 2 | Lead-in | Engagement only: "Recorded auction activity for this vehicle". Slab's `set` only: "Why this frame", the showcase's explanation or "This is a frame preview.", and "Ungraded. The holder does not certify identity, originality or condition." | `TC:3329-3337` |
| 3 | Value | The value the face printed in that zone, in `.title2` semibold. "Not on record" (secondary colour) when the face printed none. "Restricted evidence" when the source is withheld from this viewer. For `make`: the make mark at 30 pt tall (max 230 pt wide) and an "Artwork source" link when the artwork has one. | `TC:3338-3361` |
| 4 | Mark (state only) | "Mark", the state's symbol and label, and a disclosure "About this status" holding the row's `rule` and `reasoning` texts. | `TC:3384-3396` |
| 5 | Source | One of three blocks by where the value came from (below). While it loads: a spinner, "Reading source…". For `imprint`: the design notice block instead. | `TC:3397-3403`, `TC:3425-3523` |
| 6 | Rule | For every zone but `make` and `set`: a disclosure "How this is shown" holding the `card_frame_zones` row's `conversion` and `reasoning`, and inside it "Technical provenance" with the row's `reader`. With no row: "The display explanation is unavailable." | `TC:3404-3420` |

**Zone titles** (`TC:3083-3108`):

| Zone keys | Title | Zone keys | Title |
|---|---|---|---|
| state | Listing status | set | Model and production |
| name, type | Vehicle identity | seller | Seller |
| figure, level, pt | Performance | title | Title status |
| art | Vehicle photos | cylinders | Engine |
| source, credit | Listing source | analysis | Market comparison |
| move | Recorded price | make | Make |
| move2 | Auction timing | cost, mana | Model year |
| bar, info, specs | Configuration | combo | Torque |
| counts | Record coverage | engagement | Activity |
| flavor | Vehicle context | imprint | Card design |
| location | Location | any other key | Vehicle detail |

**The value shown per zone** (`TC:691-695`, `TC:3236-3269`). A tapped stat shows its own value. Otherwise:

| Zone | Value |
|---|---|
| state | The trim and body ("Premium · SUV") joined with the state mark's label. |
| name | Year, make, model line. |
| figure, level | "<value> HP". |
| art | "N photos" when the face row's photo count is above 0. |
| move | The amount joined with the phrase. |
| move2 | "Hammer clock" (a live lot with an end time), "Ends clock" (another item with one), else the location. |
| bar, info | Every stat, "Label value · Label value". |
| counts | Photos, Seen and VIN counts from the face row. This panel is the only place they appear. |
| seller, title, cylinders | That listing fact. |
| flavor | The note, else the location. |
| location | The location. |
| imprint | "Digital design" or "Linked print". |
| engagement | The printed counts, one a line, then "Discussion · <read time>", "Page · <read time>" and the page basis (`CD:73-84`). |
| set | "Catalogue n/t" joined with the trim; else the model. |
| cost, mana | The year. |
| combo | "N lb-ft". |
| pt | "N hp / N lb-ft". |
| type | "Vehicle — <make>". |
| make | The make's name. |
| source | The venue's name. |
| analysis | The lead and the range. |

**The source block** depends on `CardZoneSource.of` (`TC:3207-3231`):

| Source | Which zones | What the block says |
|---|---|---|
| A listing claim | A stat whose basis is "listing"; seller, title, cylinders when the fact is a listing's; figure or level when the headline's basis starts "listing." | "Evidence: Seller's claim", with a "Recorded source rating" disclosure when a trust score exists. Then "Reported in this listing." when the claim's URL matches this listing; else "Retained listing report · match to this listing unconfirmed" and "This report does not establish the current seller or condition." Then a Source line (host and date) and "Open the listing". (`TC:3427-3449`) |
| A record field | Any other stat with a field; figure or level (default field `year`); cost and mana (`year`); combo (`torque`); pt (`horsepower`) | Reads `get_field_provenance`. In order: the withheld words; a matching observation ("Seller's claim", "Specification reading", "Condition reading" or "Recorded observation", "A recorded report with this value.", Source, "Open the source"); matching evidence ("Accepted source" or "Recorded evidence"); "Source recorded on this field"; "Could not read the source just now."; "No matching source is attached to this displayed value." Then a button "Inspect field sources". (`TC:3450-3493`) |
| A reader | Every other zone | `set`: "Nuke recorded this car as #n of t in its make and model catalogue. The total grows as cars are added." and the production evidence panel (`PE:85-158`, reader `vehicle_card_production_evidence`). `make`: recorded sales by model, or the make's market figures, or "No market figures available for this make." Others: a Source line with fixed words (`TC:3110-3120`) and "Open the source" when a link exists. (`TC:3494-3521`) |

Notes:

- The score disclosure always carries the sentence "A score recorded by the source reader; it does not establish
  this claim as fact." (`TC:3539`).
- The battle's `cost` zone and the arcane's `mana` zone both open "Model year" with the year. The battle gem prints
  no year on the face, so that panel is the only place the gem's meaning is stated.
- The compact body's location is keyed `move2`, so its panel is titled "Auction timing" and shows the location as
  its value (`CC:392`, `TC:3091`, `TC:3246`).
- Rule rows are read once per launch from `card_frame_zones`; a frame's own row wins over the "*" row
  (`TC:3125-3151`). The table has no row for `location` and six keys the Swift never asks for (claims, dex,
  evolves, weakness, anger, pur). [registry, read 23:01:15 AST]
- The imprint block (`PI:311-346`) prints the design notice ("Card design © 2026 NUKE LTD" when the server gave
  none, `PI:40`), "Frame artwork and layout", and, only with a print record, "Related physical copy", the stamp,
  a "View issued artwork" button, the set, edition, run, serial and issue date, and links to the receipts.

### 4.10 Around the card: the back, the actions, the grid cell, the menu, the gallery

**The art slot the pager supplies** (`framedPager`, `EP:607-659`). `TradingCard` draws whatever view it is given as
its art. One across, that view is a paging `TabView` with these parts:

| Part | What | Where |
|---|---|---|
| Pages | Photos (up to 60), then a location map when the item has valid coordinates, then the listing's own timeline when it has dates, then a "listing" page when it has a link (`EX:32-44`). Swiping to the listing page opens the listing and returns (`EP:1155-1178`). | `EP:776-876` |
| Photo page | `BrowseCardPhoto` with the foil: the frame's stock as matte, the bitmap placed whole inside the frame's opening, never enlarged past one point per pixel. A tap opens the profile. | `EP:794-802`; `EP:119-171`; `AG:165-172` |
| Photo source capsule | The photo's source, `.caption2`, white on black 0.6, top left. Identifier `explore-photo-source`. | `EP:616-630` |
| Counter | "i / N", `.caption2` with monospaced digits, white on black 0.55, bottom left. Only when the reel is known and has more than one photo. | `EP:631-642`; `EX:268-300` |
| Page bar | Capsules 3 x 12 pt, down the trailing edge; in a short window, across the bottom trailing corner. No hit testing. | `EP:643-658`; `EP:908-926` |
| Empty and failed | `car.side` when there is no photo URL; `photo.badge.exclamationmark` when the read failed; a shimmer while loading. | `EP:119-171` |

These marks are in points, not card millimetres, and sit inside every frame's art window.

**Under or beside the card** (`EP:561-597`):

| Layout | Condition | What is drawn |
|---|---|---|
| Actions beneath | The screen has less than 64 pt beyond the life-size card (`EP:505-509`). [computed] This is every iPhone in portrait. | The card, then a row of labelled buttons at the card's width, 8 pt under it. The card is sized for a box 52 pt shorter so the row fits (`EP:495-502`). |
| Actions beside | 64 pt or more beyond the card. | The card, then 12 pt, then the actions as one vertical glass capsule (`glassEffect(.regular, in: .capsule)`, `EP:519-524`), as tall as the card. |
| Back beside | Actions beside, the card has a price and a known status, and 240 pt more room (`EP:511-514`). | After the capsule: the card's back, at most the card's width and exactly its height. |

**The actions** (`EP:989-1018`; `EP:1289-1327`): Save ("Save to collection"), Comments, Follow / Following /
"Check follow", Share, Listing. Save and Comments need a vehicle id; Share and Listing need a link. In the row each
is an icon at 18 pt over a `.caption2` title, 44 pt tall. In the capsule each is an icon alone, 44 x 44 pt.
Identifier `explore-card-perimeter`. The controls are system glass and system type; none is drawn in card
millimetres.

**The back of the card** (`cardBack`, `EP:528-542`): a title ("Price details" when the status is unavailable, else
"Why this range" or "Price details", `ER:78`) and `ExploreWhyContent` as a plain list, on `systemBackground`, corner
16 pt, with a 0.5 pt separator stroke. Identifier `explore-card-back`. It is not a printed card back: no frame, no
millimetres, no stock. On an iPhone the same content opens as a sheet (`ExploreWhySheet`, `EF:493-494`) from the
price door.

`ExploreWhyContent` (`ER:460-574`) lists, in order: the vehicle's identity row; for an unavailable status
"Auction status unavailable" and its explanation; otherwise an optional "Listing" section, a relation chart when
the rail has a band, the configuration section, the price stack's rows with a "Technical details" disclosure and a
footer, and for a Bring a Trailer live lot a "Comparable lots" section. The footer is one of three sentences
(`ER:444-455`): "This projection is tied to this listing. It is not a guarantee."; "Vehicle-level estimate; its
match to this auction is unconfirmed."; "A cohort's sold spread. It is not a condition-adjusted value."

**The grid cell** (`ExploreBrowseCell`, `EG:311-387`):

- The same `TradingCard` at the cell's width, with no doors. Its art is the listing's cover photo only
  (`NukePhoto`, 600 px) with the foil (`EG:339-342`).
- A clear layer over the whole cell takes every tap and opens the item (`EG:347-350`). No zone, door or panel can
  be reached in the grid. VoiceOver reads the item's title as one button.
- The cell reads the cohort and the engagement only for a live lot whose face frame is "tech" (`EG:362-374`), so a
  slab can be drawn in the grid.
- No drop shadow.
- Columns come from a pinch or the density button; the gap is 8 pt; the smallest cell allowed is the least
  `proven_min_pt_per_mm` of the density rows, 2.86 built in (`EG:17-109`). [row: thumb's proven floor 2.86, read
  23:34:44 AST]

**The long-press menu** (`EP:1032-1063`) and its preview (`EP:401-411`):

- The preview is a `NukeVehicleCard` at tile size, 320 pt wide, not the printed card.
- Entries: "Save to collection"; the price details entry; "Show more like this"; "Show less like this"; "Hide this
  listing"; "Open listing"; "Copy link"; "Share"; a divider; "Every card frame"; a "Card frame" picker.
- The picker's values: "By rule", then every frame by name (Creature, Battle, Stages, Tech, Nuke, Arcane, Slab
  preview), then "Classic 4:3". It writes the key `nuke.card.frame.v2` and applies to every card (`TC:348-349`).
  Neither entry sits behind a debug switch.

**The gallery** ("Every card frame", `TC:2948-2985`): every frame for this car, each in a 300 pt wide box, with a
"Zone map" switch that lays the `card_frame_layers` boxes over each card (`ZM:52-97`) and a list of the rule rows
under them (`TC:3001-3063`). No doors are wired, so every zone opens its panel. At 300 pt the face's `u` is 4.569:
creature, battle, stages, house and arcane draw the compact body here, tech draws its mid-step layout, and the slab
(`u` 4.762) draws its full label. [computed]
