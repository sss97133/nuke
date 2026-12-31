# Backend: where the text and the running system disagree, and what the phone decides

In 27 places a comment, a rule text, a registry text or a migration says something other than what runs. Separately, the phone makes 39 decisions, the slab and the listing state among them, that the brief's rule would put in the database. The first table sets the words beside what runs. The other two list each phone decision with what the database holds for it, and the rule rows, columns and objects that nothing reads.

Read: code at commit `2f3c49a71`; job schedules in production at 23:28 AST, and rows 14 and 26 again on 2026-12-31 at 05:28 and 05:41 AST. The date, the other times and the labels are in [README.md](README.md).

## 11. Where a comment, a rule text or a registry text disagrees with what runs

Each line is a place where a writer who trusts the words would document the wrong trigger.

| # | The words | What runs | Sources |
|---|---|---|---|
| 1 | `card_state_marks` comment: "The first row in ord whose rule holds is printed" | no code evaluates `rule`; a Swift `switch` picks the state | `[reg index.md section 1]`; `[code S/CardMarks.swift:106-116]` |
| 2 | `card_foil_parallels` comment and `S/CardFoil.swift:12-13, :415`: the parallel is by cited scarcity, "Price never enters it" | the parallel is the dress parallel when a current cohort row exists, and dress points include price | `[reg functions/vehicle_card_foil.sql:48-50]` |
| 3 | `card_zone_requirements` comment: "Checked by card_zone_readiness(uuid[])" | the function hard-codes its checks and does not read the table; no client calls it | `[reg functions/card_zone_readiness.sql:102-156]` |
| 4 | County fold comment, `job_registry` purpose, `S/CardCounty.swift:5, :205`: each county refolded "every 6 hours" | 24 hours | `[reg functions/card_county_fold_run.sql:55]` |
| 5 | `card_county_stats` comment and `S/CardCounty.swift:6`: sold price is `coalesce(winning_bid, hammer_price)` | `auction_events.gross_price` | `[reg functions/card_county_fold_run.sql:102-107]` |
| 6 | `job_registry` purpose of `card-cohort-fold`: asks "of the 72-hour window" | 720 hours | `[reg functions/card_cohort_fold_run.sql:58-60, :85]` |
| 7 | `job_registry` budget basis of `card-face-fold`: measured at "every 10 min" | runs at minutes 13 and 43 | `[live 23:28]` |
| 8 | `S/ExploreFeed.swift:814, :1493`: "the board is rebuilt every 2 minutes" | the page read and the snapshot each run every 15 minutes | `[live 23:28]` |
| 9 | `card_frame_zones` `*`/`engagement` reader text: `card_lot_engagement`, `vehicles.bat_views, bat_watchers`; `tech.engagement_row` layer text: `card_lot_engagement` | `card_lot_engagement_read`: thread counts from `auction_comments`; views, watchers and the fallback counts from `auction_events_canonical` | `[reg functions/card_lot_engagement_read.sql]` |
| 10 | `card_frame_zones` `*`/`figure` reader text: `vehicles.engine_size`, the claims' engine text and cylinders | the figure zone prints horsepower only | `[code S/TradingCard.swift:409-414]` |
| 11 | `vehicle_card_claims` comment: "the newest classified listing observation (html_parse) that states a cylinder count or condition" | three extraction methods (`html_parse`, `ebay_browse_api_v1`, `ebay_browse_search_v1`); the richest wins before the newest; the row also holds engine text, title status and seller type | `[reg functions/card_claims_run.sql:30-47, :154-185]` |
| 12 | Doctrine `set` rule: the set prints "the cohort's own definition" | the phone decodes the label and never prints it | `[code S/CardDoctrine.swift:413-434]` |
| 13 | Doctrine `analysis` rule: the bid curve "adds hot or cold" | the card never asks for those palette rows | section 2.6 ([price.md](price.md)) |
| 14 | `S/ExploreFeed.swift:62-65` and `S/ExploreFeedFreshness.swift:9` comments: an ask's `first_seen_at` is `vehicle_events.created_at` | true for every source except marketplace listings, where `classified_asks_live_compute` uses `coalesce(ts.observed, ve.extracted_at, ve.created_at)`. (The Swift property `seen_at` holds the payload's `first_seen_at`; only its name misleads) | `[live 2026-12-31 05:41 AST]`; `[code S/CapturedListings.swift:402-405]` |
| 15 | Migrations on main | 20 of 33 card function bodies in production match no file; production schedules of two card jobs differ from the last migration | `[reg index.md section 6]`; `[older map]` |
| 16 | The condition basis the cohort fold stores on every row: "vehicle_condition_scores (photo readings); seller claims excluded"; the `card_dress_points` condition rows say the same | the fold reads `percentile_within_ymm` and tests nothing about how the score was made; two writers of that table are in the repository. `yono/condition_spectrometer.py` scores photo readings and writes the percentile; it runs from its command line or two endpoints of `yono/server.py`, and nothing schedules it. `extract-bonhams` stores a seller's own assessment, without a percentile | `[reg functions/card_cohort_fold_run.sql:156-160, :174-176, :195]`; `[code yono/condition_spectrometer.py:943-1026; supabase/functions/extract-bonhams/index.ts:474-485]` |
| 17 | `card_frame_layers` rows `house.price` and `stages.price`: price layers with no zone key | the House compact body cannot take its block order from the rows and uses the Swift built-in | `[reg rows/card_frame_layers.json]`; `[code S/CardCompact.swift:49-56]` |
| 18 | `vehicle_card_cohort` comment: "A row is written when the cohort, the dress or the price changes" | also when the points total, the watcher count, the engagement, identity or condition case, the production count, tier or link, or the listing kind changes | `[reg functions/card_cohort_fold_run.sql:224-233]` |
| 19 | `card_dress_tiers` `grail` rule: "the metal frame in gold" | Tech, that tier's only frame, always draws silver | `[code S/TradingCard.swift:1870]` |
| 20 | `card_density_steps` comment and rule texts: "its width in pt / 63", "About 290 pt wide and up" | the printed face's width / 63; an ordinary card needs about 302 pt | `[code S/TradingCard.swift:611-614; S/CardPrintImprint.swift:63-66]` |
| 21 | `card_zone_doctrine` comment: "card_frame_layers places each zone per frame" | every coordinate is a Swift literal | section 8.7 ([zone-rules.md](zone-rules.md)) |
| 22 | `card_zone_requirements` `make` rule: a "typed make standing in for the mark is a FAIL; with no mark the zone is omitted" | a make with no mark prints its name as type, and Battle and Arcane always print it as type | `[code S/CardMarks.swift:311-317; S/TradingCard.swift:1471, :2372]` |
| 23 | `S/TradingCard.swift:870` comment: type is "never under 11 pt at any width" | the floor is 10.5 pt | `[code S/TradingCard.swift:873]` |
| 24 | `card_frames` rule texts: House "three counts"; Battle "a cost gem with the headline number" and "a skill panel for the price and clock" | House prints no counts; Battle's gem prints nothing and its clock is on the phase tab | `[code S/TradingCard.swift:2267-2282, :1403-1418, :1447]` |
| 25 | Palette rule texts of `live_no_reserve` and `status_unknown` (the mark "in yellow") and `for_sale` ("carries days on market") | the marks print white; no plate prints an age | section 8.4 ([zone-rules.md](zone-rules.md)) |
| 26 | Last migrations: `refresh-market-pulse-live` `*/5`; `classified-asks-live-fold` `7-59/10` | `3-59/15`; `7-59/15` | `[live 2026-12-31 05:28 AST]`; `supabase/migrations/20261208220000_cron_schedule_turn2_gb15.sql:4`, `20261215170400_live_only_objects.sql:132` |
| 27 | `card_venue_marks` comment: labels normalised by "the iOS rule" | the two label lists differ: only the phone has `broadarrowauctions` and `goodingcompany`, only the rows have `classiccars` and `gatewayclassics` | `[code S/VehicleFirstScreen.swift:112-131]` |

---

## 13. Table (b): what the phone decides that the database should, and rule rows nothing reads

The brief's rule: "the phone reads and displays; it does not decide" (`docs/PRODUCT_BRIEF.md`, section 3).

### 13.1 Decisions made on the phone

| # | Decision | Swift | What the database holds for it |
|---|---|---|---|
| 1 | The listing state: live, no reserve, ended, for sale | `S/CardMarks.swift:106-116` | `card_state_marks.rule` in prose; no reader returns a state |
| 2 | Final day at under 24 hours | `S/CardDoctrine.swift:150-155` | the palette row's rule text; the 24 is a Swift literal |
| 3 | Ended | same switch, the phone's clock against a held end time | no board reader returns an ended lot, and no card reader returns a result |
| 4 | Status unknown: a fresh read of its board no longer returns the lot, or returns it without a usable cover | `S/ExploreFeed.swift:292-304` | a different rule: `card_zone_requirements` (`state`) says a status older than 48 hours prints status unknown, and `card_zone_readiness` tests it, with no caller. The `card_state_marks` row only names the phone's own flag |
| 5 | The price label, and its switch to "Bid on record" under one hour | `S/ExploreFeed.swift:1498-1506` | doctrine `price` rule in prose ("a stale bid says so in its label") |
| 6 | The words for a missing amount | `S/ExploreFeed.swift:92-98`; `S/TradingCard.swift:947` | nothing |
| 7 | Clock words and their thresholds (900 s past the end, the end, 3,600 s, 86,400 s); the closing watch's window (180 s); tick 1 s or 30 s | `S/ExploreFeed.swift:1561-1591` | nothing |
| 8 | Which source the analysis uses | `S/CardMarks.swift:167-216` | doctrine `analysis` rule in prose |
| 9 | Whether an estimate is current (2 hours; bid unchanged) | `S/LiveBoard.swift:435-462` | the reader returns `fresh`; the phone repeats the 2-hour test and adds the bid test |
| 10 | The price's position against the range, and its colour case | `S/CardDoctrine.swift:168-178` | palette rows' rule text |
| 11 | The verdict sentence | `S/CardDoctrine.swift:189-202` | prose that one sentence prints (doctrine `analysis` purpose; type role `verdict`), not its words. For an estimate, `live_finish_estimates` returns a sentence of its own (the model's track record), which the phone shows only in the live board's sheet `[code S/LiveBoard.swift:2161-2162]` |
| 12 | Whether a sold slice is thick enough to print (5 sales, not thin) | `S/ExplorePriceRail.swift:159-168` | the reader returns `n` and `thin` |
| 13 | The low-ask marker's conditions (re-tested; can withhold, never grant) | `S/CardShowcase.swift:87-121` | the board grants `low_ask_until` |
| 14 | **The slab** | `S/CardShowcase.swift:18-49` | no rule row, no reader |
| 15 | The frame, when pinned or when the key is nil, unknown or `graded` | `S/TradingCard.swift:348-362` | `vehicle_card_face.frame_key` |
| 16 | Which zones each frame prints | the frame bodies in `S/TradingCard.swift` and `S/CardCompact.swift`; `S/CardMarks.swift:65-81` only declares the allowed keys | `card_frame_zones` rows, not consulted |
| 17 | Every coordinate and every type size | Swift literals in `S/TradingCard.swift`, `S/CardCompact.swift`, `S/CardPrintImprint.swift:129-152` and `S/CardDoctrine.swift:209-237` | `card_frame_layers` boxes; `card_type_roles` |
| 18 | What a tap on a zone opens; panel titles | `S/CardMarks.swift:30-62`; `S/TradingCard.swift:3083-3120` | doctrine `tap` |
| 19 | What a zone does when its datum is missing | per zone in Swift | doctrine `absence`, `yields_to`; `card_zone_readiness` |
| 20 | The frame's stock | `S/TradingCard.swift:323-331` | palette row `cell/stock` |
| 21 | Horsepower-only headline | `S/TradingCard.swift:409-414` | the reader returns ten rungs; the doctrine's prose says horsepower only |
| 22 | Which specs print: title match on asks, "no engine" asks, rolled odometers, drop order, de-duplication, placeholder words | `S/TradingCard.swift:416-491`; the slab's own pick and order, `S/CardPrintImprint.swift:198-208` | prose only: `card_frame_zones` (`bar`: up to eight specs in a fixed order; `claims`: the drop order; `seller`, `title`, `cylinders`: when a claim prints), the doctrine `specs` rule and the `specs` row of `card_zone_requirements`. No row covers the title match on asks, "no engine" asks, rolled odometers or placeholder words. `card_zone_datums` states the no-repeat rule and enforces nothing |
| 23 | Whether a production tier is honoured | `S/TradingCard.swift:502-506` | the reader already selected it |
| 24 | The glyph for each rarity tier | `S/CardProductionEvidence.swift:11-36` | `card_production_rarity_scale.mark_key` |
| 25 | Gold or silver metal | `S/CardPrintKit.swift:47-50` | the `driven_by` text of the Creature, Stages and Arcane metal layers ("gold on gold-and-higher parallels, else silver") and of `tech.frame` ("silver"). `card_dress_tiers.ornament` and the `grail` tier's rule text state another scale and are unread |
| 26 | Whether the foil shader draws; starlight strength | `S/CardFoil.swift:347, :100-113` | `card_foil_parallels.strength` is returned; the on/off and the 72-hour ramp are Swift |
| 27 | The engagement cells, their sub-lines, and "empty" | `S/CardDoctrine.swift:54-69` | doctrine `engagement` rule in prose |
| 28 | Cabinet 0 for a live lot in no case; counting unshelved lots into it | `S/CardCabinets.swift:128-142` | the board's `live_ids` |
| 29 | Believing a kept cases menu for 24 hours | `S/CardCabinets.swift:34-59` | the reader's own 50-minute rule |
| 30 | Which county sold band prints (same make at 5 sales, else all makes) | `S/CardCounty.swift:50-56` | both rows are returned |
| 31 | The model line, cut from the listing title | `S/TradingCard.swift:382-395` | the gate's `name` zone wants a canonical model line; the card does not use one |
| 32 | The venue's name: the house name the read sends, else the link's host; for an ask, a name table over the row's source | `S/ExploreFeed.swift:177-185, :209` | `card_venue_marks`, `source_alias_mapping` |
| 33 | Dropping a band when the lot is not in USD | `S/LiveBoard.swift:134-141` | the board returns `bid_units` |
| 34 | Heat on the live board list: switched off. The code holds 1.25x, 0.8x and 120 hours, and `showsHeatVerdict` is `false`, so no screen shows it | `S/LiveBoard.swift:167-178, :1994` | the server computes heat and strips it from its answer; it still sends the numbers as `thresholds` (`heat_thresholds()`), which the phone does not decode; the palette rows `band/hot` and `band/cold` state the same numbers in prose |
| 35 | The "median · n asks" phrase | `S/TradingCard.swift:472-478`; `S/ExploreCardDrill.swift:172` | the ask's position |
| 36 | Built-in copies of rule rows, drawn until the read answers and for 600 s after a failed read: state marks, palettes, venue inks, density steps, doctrine ranks and photo fit, the compact order, the smallest proven size, and the design notice | `S/CardMarks.swift:139-160`; `S/CardDoctrine.swift:134-146, :275-290, :364-372, :392`; `S/CardCompact.swift:58-66`; `S/ExploreBrowseGrid.swift:96`; `S/CardPrintImprint.swift:40` | the tables themselves. The built-in palette has no hot, cold or stock row; the built-in ranks have no imprint |
| 37 | An unranked zone prints only at full size | `S/CardDoctrine.swift:376-379` | the zone has no doctrine row (`flavor`, `info`) |
| 38 | Which photo is the card's art, and whether a photo is fit for the window (people, shot type, box, edge, resolution; fill or fit; view rank) | `S/CardArtGate.swift:62-119`; `S/ExplorePagerCard.swift:89-106` | the measurement columns on `vehicle_images`; `vehicle_card_images` exists and the web, the edge function `feed-query` and the SQL function `browse_source_read` call it, the phone does not; the zone gate's `art` check asks the same in SQL and has no caller |
| 39 | Whether a listing appears in the Cars tab at all (cover URL tests, a photo filed under another vehicle's key, title tests, parts and accessory lots) | `S/ExploreFeed.swift:107-139` | `vehicles.listing_kind`: the live readers already drop `non_vehicle_item`, and the phone's title tests catch what it misses; nothing for the cover URL tests |

### 13.2 Rule rows, columns and objects that nothing reads

"Nothing" means: no live function body names it for that use, and no client selects it. Unwired is not dead: none of this is a recommendation to remove anything.

| Object | What it states | Who reads it |
|---|---|---|
| `card_zone_requirements`, all 31 rows | what each zone needs before it prints | nothing |
| `card_type_roles`, all 9 rows | type size, weight, width, case, digits, minimum scale per role | nothing (FK target only) |
| `card_zone_datums`, all 34 rows | one owner zone per datum | no card function, and no client selects it; `private.record_my_research_batch` reads it when the app uploads a panel-open event |
| `card_zone_doctrine`: `purpose`, `purpose_class`, `shape`, `label_role`, `value_role`, `palette_key`, `capacity_lines`, `capacity_figures`, `overflow`, `yields_to`, `tap`, `rule` | 12 of 19 columns | nothing |
| `card_zone_doctrine.absence` | print_unknown, omit, yield | only `card_zone_readiness`, which no client calls |
| `card_zone_palettes` rows `band/hot`, `band/cold`, `cell/stock` | heat colours; the stock | nothing |
| `card_zone_palettes`: `gradient`, `texture`, `rule` | | not selected by the phone |
| `card_state_marks`: `rule`, `reader`, `reasoning` | when each state holds | `rule` and `reasoning` are shown as panel text; `reader` is decoded and shown nowhere; none is evaluated |
| `card_density_steps.rule` | the step in words | not selected |
| `card_dress_points`: `rule`, `method` | the test that places a car in each case, in prose | nothing. The fold joins on `axis` and `case_key` and reads `points`; the tests themselves are in its body `[reg functions/card_cohort_fold_run.sql:200-205]` |
| `card_dress_tiers.rule` | the tier in words | nothing |
| `card_dress_tiers.ornament` | gold, bevel_metal, bevel, keyline, none | nothing |
| `card_production_rarity_scale`: `mark_key`, `mark_description` | the mark for each tier | nothing |
| `card_venue_marks`, all 36 rows | venue label -> mark file | only `card_zone_readiness` |
| `card_frame_zones` rows | a frame's zones and their readers | panel and gallery text, the layer trigger, and `private.record_my_research_batch` (which panel-open events are admitted); not what decides the printed zones |
| `card_frame_layers`: `x_mm`, `y_mm`, `w_mm`, `h_mm`, `material`, `driven_by` | where each layer sits and what drives it | the zone-map overlay, the layer list, and `y_mm` for the compact order; not the print |
| `card_frames`: `school`, `source_url` | the card school a frame comes from | nothing (the reader returns key, name, rule) |
| `card_frames` row `arcane` (weight 0) | a frame | drawn only by a pin or in the frame gallery `[code S/TradingCard.swift:2948-2972]` |
| `vehicle_card_cohort`: `own_price`, `own_price_basis` | the lot's own price when scored | nothing |
| `card_cohort` return columns `price`, `price_basis`, `frame_key`, `parallel_key`, `rarity_tier`, `produced`, `production_url`, `set_since` | | returned; not decoded by the phone |
| `card_cohort` columns `cohort_key`, `cohort_label`, `points_total` | the set and the score | decoded; never printed |
| `vehicle_card_face` rungs 2 to 10 of the headline | litres, cubic inches, cylinders, year | returned; not printed in the figure zone. A `CYL` headline still suppresses the cylinders claim `[code S/TradingCard.swift:451]` |
| `market_pulse_live_build` slot 17 `heat` | hot, cold | stripped by `market_pulse_live` |
| `hammer_predictions` model 33 | a second estimate | the reader has it switched off |
| `card_zone_readiness`, `card_zone_coverage` | the zone gate | no caller; not granted to anon |
| `card_frame_repeats` | zones placed twice in a frame | no caller |
| `card_lot_engagement` | a wrapper over `card_lot_engagement_read` without `discussion_auction` | no client; the gate calls it |
| `nuke_vehicle_grade_read` | a grade | no caller; the slab prints UNGRADED |
| `private.card_print_editions`, `card_print_runs`, `card_print_copies` | printings | 0 rows each |

---
