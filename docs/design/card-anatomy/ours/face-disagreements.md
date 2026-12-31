# Our card: where code, rows and comments disagree

Places where the code, a rule row and a comment say different things about the same part of the card. The code is what draws today; the row is what the
database says should draw.

Read: code at commit `2f3c49a71`; rule rows on 2026-12-30 between 23:01 and 23:35 AST. Labels and file abbreviations are in
[README.md](README.md).

## 10. Where code, rows and comments disagree

No item says which side is right. Items marked [not observed] follow from reading the code and were not seen on a device.

### 10.1 Comments in the Swift against the code beside them

| The comment says | The code does | Where |
|---|---|---|
| Type is "never under 11 pt at any width" | The floor is 10.5 pt | `TC:870` against `TC:873` |
| The frames draw in `u = width / 63` | For the six ordinary frames `u` is the face's width over 63, and the face is narrower than the box because the strip takes height first. At life size the box is 380.3 pt, width / 63 is 6.037 and `u` is 5.816. Only the slab uses the box (`TC:614`). | `ES:9` against `TC:612-614`, `PI:65-66` [computed] |
| A two-across cell is "189 pt, 3.0 pt/mm" | 189 / 63 is 3.0, and the face's `u` in a 189 pt box is 2.807 | `CC:8` [computed] |
| `moves` is "False for tiles and rows", so "a grid of cards never redraws as the phone moves" | The grid cell calls `cardFoil` without `moves`, so the default `true` applies and the grid's foil follows the phone's tilt | `CF:340-341` against `EG:341` [not observed] |
| The layers run "… type → foil → varnish" | The photo's foil is applied to the photo inside the art slot, under the type and plates. Only the foiled metal bands are drawn over the frame's own layers. | `PK:6-9` against `EG:341`, `EP:798`, `CC:194`, `TC:1945` |
| House has "a 6:5 photo window" | The window is 55.8 x 47.4 mm (1.18 to 1) with a lower row and no analysis, 55.8 x 43.6 mm with an analysis, and 10.4 mm taller when the lower row is empty | `TC:2170` against `TC:2213-2216` |
| House prints "three counts in sunk cells" | No counts print. The row holds a spec line, the listing's decals or the location. A later comment in the same file says the counts are not printed. | `TC:2170-2171` against `TC:2267-2282`, `TC:2311-2312` |
| Tech has "a two-cell panel for the price and the clock" | The clock is on the state plate at the top. The panel holds the price and the analysis. | `TC:1854-1856` against `TC:1969-1971`, `TC:2037-2117` |
| `card_frame_layers` (tech) "gives each zone's height in mm" | The heights are literals in the Swift (3.6, 12 or 7.2, 8.8, 6, 3.2, 10.4). They equal the rows' heights for the spec row, the market panel and the engagement row; the phone does not read them from the rows. | `TC:1865-1867` against `TC:1863`, `TC:1898-1919`; 8.10 |
| The compact body prints "in the frame's own border, stock and inks" | Arcane's compact board is not arcane's full board (10.3) | `CC:12` against `CC:203-212`, `TC:2340-2344` |
| The strip is "the publisher's label at the top of the slab ... printed straight on the glass" | The strip is drawn at the foot of the six ordinary frames, on the stock colour. The slab does not draw it; the one call site is in the ordinary branch. | `PI:256` against `TC:638-639`, `TC:661-675`, `TC:629-636` (grep for `CardImprintStrip(`) |

### 10.2 The same zone keyed, gated or declared differently from frame to frame

| What | Where | Effect |
|---|---|---|
| The location is keyed `location` in all six full frames and `move2` in the compact body | `TC:1160`, `TC:1549`, `TC:1839`, `TC:1900`, `TC:2271`, `TC:2275`, `TC:2475` against `CC:392` | At full size a tap on the location opens the county sheet (`CM:57`). Below full size the same words open a panel titled "Auction timing" (4.8). |
| `credit` is declared for creature and has layer rows in creature, battle and house | `CM:73`; [registry] `card_frame_layers` | No frame calls `zone("credit")` (grep). The key's route, the source sheet (`CM:56`), is never reached through it. |
| `flavor` is declared for every ordinary frame | `CM:70` | House and tech never draw it. Creature, battle, stages and arcane do (`TC:1186`, `TC:1545`, `TC:1835`, `TC:2482`). |
| Arcane declares `make` | `CM:70`, `CM:78` | At full size arcane prints the make inside the `type` zone as "Vehicle — make" (`TC:2372`); a `make` zone draws on an arcane card only through the compact body. |
| Stages gates its `level` zone with `prints("figure")` | `TC:1604` | `level` has no doctrine row of its own. It follows the rank of `figure`. |
| Arcane gates `pt` with `prints("figure")` and `type` with `prints("make")` | `TC:2388`, `TC:2371` | The same: frame-only keys borrow a doctrine key's rank. Arcane's `mana` has no gate. |
| Tech reads the engagement row without the `prints("engagement")` gate when it decides whether the spec row prints | `TC:1871`, `TC:1897` against `TC:1913` | The spec row's condition and the engagement row's condition can differ at a step that ranks specs in and engagement out. No such step exists in today's rows (engagement is rank 3, specs rank 6). |
| The slab's make mark and engagement row are not gated by `prints` | `TC:2695`, `TC:2664` | They print at every size the slab is drawn at. |
| `info` and `flavor` have no doctrine row | [row] `card_zone_doctrine`, 13 keys | `prints` is false for them below the full step (7.3). |
| Battle's gem carries no figure. The `cost` zone is a clear tap target laid over it, hidden from VoiceOver. | `TC:1403-1418` | Both rows for it say it prints the short model year ([registry] `card_frame_layers` battle `cost_gem`; `card_frame_zones` battle `cost`). Its panel is titled "Model year" and shows the year (`TC:3221`, `TC:3260`). |
| A house card with no stats prints the horsepower through the spec line | `TC:2313-2317` | The figure is keyed `counts`, the key of a spec with no field (`TC:169`). The test `h.label != "YR"` is always true because a headline exists only with the label "HP" (`TC:411-414`). `headlineIsYear` (`TC:404`) has no caller and cannot be true. |
| Tech's bar with its three numbers, and its thumb bar, are outside any zone | `TC:2095-2111`, `TC:2061` | Not tappable. In creature, battle, arcane and house the bar is inside the `analysis` zone (`TC:2834-2850`, `CM:333`), as are the stages ladder (`TC:1708`) and the compact body's bar (`CC:378`). The slab prints no bar. |
| The phrase (printed when there is no analysis) is plain text in creature, battle and stages; part of the price door in house and arcane; an `analysis` zone in tech and in the compact body | `TC:2854-2856` (called at `TC:1245`, `TC:1513`), `TC:1803-1806`; `TC:2234-2237`, `TC:2434`; `TC:2088`, `CC:386-388` | A tap on the same words opens nothing, the price evidence or the why sheet, by frame and size. |
| Stages: a card with an analysis and no verdict prints no analysis words in its panel; the call at `TC:1807` cannot draw | `TC:1601`, `TC:1798-1808`, `CM:330-340` | That branch runs only when there is no analysis, and the helper draws only when there is one. The ladder at the side still shows the band. |
| The `compact` branches inside creature, battle, stages, house and arcane | for example `TC:1798-1799` | Not reachable with today's rows: the only step with `compact_analysis` is thumb, where those frames draw the compact body instead (`TC:643`). Tech's are reachable. |
| The compact body's spec lines | `CC:397`, `CC:404-416` | Not reachable with today's rows, as its own comment says: no step ranks specs in and is not the full step. |
| The compact body's set words | `CC:444` | Not reachable with today's rows (`set` is rank 7; mid allows 5). If reached it would print the card number as "n/t" (`TC:121-124`) where the full frames print "Catalogue #n" (`TC:2870-2873`). |

### 10.3 Ink and palette

| What | Where |
|---|---|
| The four frames with a field ink (creature, battle, stages, arcane) take the venue's ink when the venue has one. Their compact body uses the make's ink for the board, the plates and the state plate's "venue_ink". So a card can change colour between one across and two across. [not observed] | `TC:2795`, `TC:1075`, `TC:1342`, `TC:1598`, `TC:2335` against `CC:165-212`, `CC:329` |
| House never uses the venue's ink. Tech uses the venue's ink, else the make's, for its stock, keyline and state plate. | `TC:2180-2189`; `TC:1872-1874`, `TC:1948` |
| House prints the state as plain black type at 0.62 opacity and the slab prints every state in one fixed red. Neither reads the state palette. The other five use it. | `TC:2248-2249`; `TC:2527`, `TC:2530`, `TC:2612`, `PI:164` |
| The bar's band colour comes from the band palette in creature, battle, arcane and tech and on the stages ladder. House's analysis line and the compact body's bar and line take it from the make's ink instead. | `TC:2843`, `TC:2852`, `TC:2039-2041`, `TC:1707`, `TC:2819-2824` against `TC:2218`, `CC:378`, `CC:385`, `CC:221-240` |
| The compact style carries a `clock` ink per frame that nothing reads; the compact clock is drawn in the state palette's accent. | `CC:221-240` against `CC:338`, `CC:344` |
| Arcane's compact board is a black ground with the field inset at 3, 3, 57, 82 inside a raised bevel. Arcane's full board is the field alone at 0, 0, 63, 88. The layer rows match the compact board (a `border` ink row at 0, 0, 63, 88 and a `frame` field row at 3, 3, 57, 82). | `CC:203-212`; `TC:2340-2344`; [registry] `card_frame_layers` (arcane, ord 1 and 2) |
| The palette table has rows `band/hot`, `band/cold` and `cell/stock`, and columns `texture` and `gradient`. No Swift call asks for those cases and the select does not name those columns. The doctrine names the `cell` palette for nine zones. | [row] `card_zone_palettes`; `CD:120-123`; [registry] `card_zone_doctrine.palette_key` |
| The card never passes a ground to the make mark, so the mark's tone is never chosen for the stock it sits on. | grep for `markGround` in the card files: no use |

### 10.4 Rule rows against the Swift

| Row says | Swift does | Where |
|---|---|---|
| The `art` zone's tap is "gallery" | The route of `art` is the profile. On the six ordinary frames the photo is not a zone at all: the tap belongs to the pager's page. | [registry] `card_zone_doctrine` (art); `CM:52`; `EP:794-802`; `TC:2712` (the slab's art is a zone) |
| The doctrine's key for the price is `price` | The tap key is `move`; the Swift asks `prints("price")` nowhere and treats the price as always printed | 7.1, 7.3 |
| `card_frame_zones` has six keys the Swift's enum does not have: `anger`, `claims`, `dex`, `evolves`, `pur`, `weakness` | No zone on a card can be tapped under those keys, and no Swift file names them (grep). Their rows appear only in the gallery's list "How this card reads", which prints every row of the table. | [registry] `card_frame_zones`; `CM:21-26`; `TC:3009-3051` |
| `card_frame_zones` has no row for `location` | When a tap on the location opens the panel (no drill host, or no vehicle id, `TC:791-793`), the lookup finds no rule row for it | [registry]; `TC:3147-3150`, `TC:3636-3638` |
| `card_frame_layers` has no row keyed `make`, `source`, `location`, `seller`, `title` or `cylinders` | The zone map cannot outline them, though every frame prints a venue mark | [registry]; `ZM:52-97` |
| `card_frames` and `card_frame_layers` have no `graded` rows | The slab is a frame only in Swift. Only the three rows every frame shares (`*`: board, publisher imprint, varnish) apply to its zone map. | [registry]; `TC:319`, `PI:129-152`, `ZM:44-46` |
| House `price`: 3.6, 59, 40, 9.4, with no zone key | 3.6, 59, 36, 9.4, the `move` zone. The row's box would overlap the clock's box, which starts at 40. Because the row has no key, the compact order for house comes from the built-in list. | [registry] house ord 9, 10; `TC:2244`, `TC:2264`; 4.8 |
| House `counts`: a plate driven by photos, seen and VIN confidence, "else the specs" | A spec line, the decals or the location | [registry] house ord 12; `TC:2267-2282` |
| House `credit`: 3.6, 80.4, 30, 4.2, "the photo row's source; set line" | The venue mark and, on a classified, "Posted …" or "First seen …", keyed `source` | [registry] house ord 13; `TC:2286-2295` |
| House `wordmark` is keyed `name` | The make mark is the `make` zone | [registry] house ord 5; `TC:2202-2205` |
| House `set_line`: "else the ink name" | No frame prints the foil's ink name | [registry] house ord 14; `TC:498` has no caller on the face (grep) |
| Tech `art_v2`: 0, 0, 63, 50, with `fade_v2`: an ink fade at 0, 38, 63, 12 | The art is stacked above the name plate and takes the height the rows leave. No fade is drawn. | [registry] tech ord 2 to 4; `TC:1889-1894` |
| Tech `state_plate`: 13.5, 3.9, 34, 4.6 | 13.5 (or 3.6 with no hex), 3.9, 40, 4.6 | [registry] tech ord 9; `TC:1971` |
| Tech `ink_name`: type at 40, 81.2, 18, 3.2 | The venue mark is there | [registry] tech ord 16; `TC:1934` |
| Stages `ladder` is keyed `move` | The ladder is tapped as `analysis`; the `move` zone is the price in the text panel | [registry] stages ord 8; 4.3 |
| Stages `art`: 43.8 mm wide | 43.4 mm beside a ladder [computed] | [registry] stages ord 6; `TC:1617-1618` |
| `publisher_imprint` (`*`): 0, 84.8, 63, 3.2, inside the face | The strip is drawn under the 88 mm face, `clamp(0.051 W, 17, 24)` pt tall and `max(118 pt, 0.60 face)` wide | [registry] `*` ord 95; `PI:65-77` |
| `card_density_steps` rule text: full is "About 290 pt wide and up", mid "About 227 to 290 pt" | A box must be 302.0 pt wide to reach the full step and 239.0 pt to reach mid, because the strip narrows the face. The slab reaches full at 289.8 pt. | [row] `card_density_steps`, 23:34:44 AST; [computed] 1.3 |
| `card_type_roles`: nine sizes | The Swift's sizes are its own (8.6) | [registry]; section 5 |
| `card_zone_doctrine` has a `retired_at` column | The phone's read of it does not filter on that column, so a retired doctrine row would still set a rank (with two rows for one key the lower rank wins, `CD:353`). The five other reads of tables with that column do filter. `card_density_steps` has no such column. No doctrine row is retired today. | `CD:331-332` against `CM:124-128`, `CD:120-123`, `CD:257-260`, `TC:3133-3137`, `ZM:24-28`; [registry] |

### 10.5 What the server sends and the face does not print

| Field | What happens to it | Where |
|---|---|---|
| The headline labels L, CI, CYL and YR | Decoded. Only "HP" prints. The server sets the label to HP, L, CI, CYL or YR, in that order of precedence. | `TC:411-414`; [registry] `functions/vehicle_card_face_fold_compute.sql`, lines 95 to 102 |
| `frame_name`, `frame_rule` | Decoded, never used | `TC:42-43`, `TC:91-92` (grep) |
| `photos`, `seen`, the VIN count | Decoded. No frame prints them on the face. They appear only as panel values: the photo count under `art`, the three counts under `counts`. | `TC:175-181`, `TC:3243`, `TC:3249` |
| The cohort's `cohort_label`, `cohort_key` and `points_total` | Decoded and never read. Of the cohort row the face prints only the cabinet number on the set mark's badge, with the cabinet's label for VoiceOver; the slab's label line prints the cabinet's label. The per-axis `points` and `as_of` are read only by the slab test. | `CD:415-434`; `PK:243-248`; `TC:2573`; `CS:27-31` |
| The foil's `ink_name` | Shown only in the foil gallery's line "This car: set · ink · parallel". `print.inkName` has no caller. | `CF:82`, `CF:419`; `TC:498` (grep) |
| The print credit's issue | A card reads "Linked print" only with a copy id, and only the debug host passes one | `TC:692`; `Debug/DebugCardHost.swift:60` |
| `TradingCardPrint.grade` | Never set. Every slab prints UNGRADED. | `TC:377-379` (grep) |

### 10.6 Against the rules the brief states

The rules quoted here are from `docs/PRODUCT_BRIEF.md` as of 2026-12-30.

| The brief's rule | The code | Where |
|---|---|---|
| "A price is always small and sits next to its label" (at subheadline size) | Every frame that prints a label prints the amount larger than it. Stages, tech and house print the label over the amount, as do the compact body and tech's thumb layout when the line is too narrow. House's amount is 4.0 mm (23.3 pt at life size) under a 1.9 mm label. The slab's compact label prints the amount with no label. | 5.5; `TC:2225-2227`, `TC:1789-1791`, `TC:2075-2076`, `CC:357-371`, `TC:2532` |
| "the phone reads and displays; it does not decide" | The phone decides which lots get the slab (a guard of 38 clauses and a switch, 6.6), the frame fallback, the final-day state, the analysis basis and its verdict words, and "Low ask" | Section 9; `CS:18-49`, `TC:355-362`, `CD:150-155`, `CM:186-225`, `CS:87-121` |
| "Motion uses one curve everywhere: 180 ms cubic-bezier(0.16, 1, 0.3, 1)" | The zone panel and the page jump use that curve. The printed card's page bar animates with a 150 ms ease-out and the price button with a 120 ms ease-out. (A 200 ms ease-out at `EP:705` belongs to the classic 4:3 card.) | `ExploreGlassCard.swift:27`; `TC:620`, `EP:901`; `EP:923`, `EF:1553` |
| "An empty field shows the honest absence" | Mixed. The price, the state, the grade, the set words and arcane's make print words for a missing value ("No price listed", "Status unknown", "UNGRADED", "Catalogue", "make not recorded"). The headline, the specs, the location, the flavour, the engagement row and the make mark are not drawn when missing, and the art takes the room. | Section 6; `TC:464-468`, `TC:2372`, `TC:2872` |
| Zero radius, shadow and gradient, with the printed card as the one exception (ruling 5) | The face uses rounded corners, gradients and bevels throughout. A drop shadow sits under the one-across card and the slab adds two of its own. | `EP:556`; `PI:94-95` |
| Ruling 2: the "Liquid Glass cards" switch goes | The pager still reads the switch (key `explore.glassCard`). Nothing the printed card draws depends on it: it changes only the classic 4:3 card's overlays, shadow, page indicator and action bar, which the printed card does not use. | `ExploreGlassCard.swift:21`, `EP:355-360`; `EP:690-755`, `EP:882`, `EP:979`; `EP:412`, `EP:592` (the Filters sheet that holds the switch was not read) |

### 10.7 Other

- **"Opens at" twice.** A lot with no bids and a known opening price has the label "Opens at" (`EF:187`) and the
  amount text "Opens at $X" (`TC:465`, `EF:1499`), so a frame that prints both prints the words twice.
  [read in code; not observed]
- **The grid is one tap.** In the grid the whole cell is one tap target that opens the card one across
  (`EG:347-350`). No zone, door or panel can be reached there.
- **The gallery.** The frame gallery draws its cards 300 pt wide (`TC:2965`). There `u` is 4.569 for the six
  ordinary frames, which is the mid step, so five of them show the compact body and not their full layout. The
  slab's `u` there is 4.762, the full step, so it shows its full label. [computed; not observed]
- **Two notches.** The face is clipped to a 3.2 mm radius on all four corners (`TC:660`) and the strip is then
  stacked under it (`TC:661-675`) before the outer clip (`TC:677`). The face's two bottom corners therefore leave
  two small gaps above the strip where the card draws nothing. [computed from the code; not observed]
- **Strokes in points.** Some line widths are in points and do not scale with the card: the outlines of battle's
  name and figure, 1.2 pt and 1.4 pt (`TC:1463`, `TC:1434`); the compact name's outline, 1 pt (`CC:254`); the
  slab's rules, 0.5 pt (`TC:2661`, `TC:2663`); and the slab block's bevel strokes (`PI:99-103`).
- **A text style in a millimetre card.** "Low ask" is set in `.caption2` bold (`TC:668`), a system text style. The
  strip's own two lines are sized from the strip's height (`PI:271`, `PI:276`). Everything else on the face is sized
  in millimetres with a floor, apart from the few glyphs in 5.6.
- **A debug variable in release code.** `NUKE_DEBUG_CARD_FRAME` is read outside `#if DEBUG` (`TC:356`).
- **A slab measure that is not the drawn one.** `GradedSlabLayout.artHeight` computes 55.5 mm; the window as drawn
  is 55.8 mm. The constant is used only by a unit test (`UnitTests/GradedSlabTests.swift:60`).
- **Helpers with no caller.** `GradedSlab.specText`, `labelTop`, `labelBottom`, `gold` and the `.windowFrame(` modifier have
  no call site. Unwired is not dead: they are listed so that nobody documents them as drawn.
- **What a reader returns.** 20 of the 33 card functions run bodies that no migration holds word for word
  ([`../backend/live/README.md`](../backend/live/README.md), section 6). Where this folder says what a reader returns, it is from the
  Swift's decoding, not from the function's body.
