# Backend: what triggers each state of the card

No single reader returns a card: the phone joins a feed row to up to five batch reads keyed by vehicle id (face, foil, cohort, engagement, make artwork), plus rule tables it reads once per launch. The rule behind each state is held in one of three places: a rule row, a SQL function, or the Swift. Section 0 lists the readers, the rule tables and the stored tables with their clocks. Section 12 lists every state with its trigger, where it is decided and how often it is recomputed. The contents table links the file that holds each other section.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:34 AST, and the registry dump in [live/](live/README.md), 22:53:54 to 23:08:31 AST the same day.

This family covers the printed vehicle card (`TradingCard.swift`, 63 x 88 mm) in the iOS app. For every state the card can show, it gives the chain in the system's own terms:

**source rows (table, grain, keys, clocks) -> writer or fold (function, schedule or trigger, what it recomputes when a row lands) -> stored row -> reader the phone calls (function, arguments, return) -> the field the Swift decodes -> the zone or layer it changes.**

Scope and method

The code was read in the repository at commit `2f3c49a71`; paths are relative to the repository root. The rows, the catalog and the function bodies were read from production, Supabase project `qkgaybvrernstplzjaam` (PostgreSQL 17.6), and nothing was written to it. Production is not the repository: 20 of the 33 card functions run a body that no migration file on main holds verbatim ([live/README.md](live/README.md) section 6). Every function statement in this family cites the live body, not a migration.

How each fact is labelled

| Label | Meaning |
|---|---|
| `[live HH:MM]` | This row or catalog entry was read from production by this study. Time is AST (UTC-4) on 2026-12-30. These reads ran 23:28 to 23:34 AST (03:28 to 03:34 UTC on 2026-12-31). A figure whose text carries the date 2026-12-31 was read again that morning, 04:52 to 05:54 AST. |
| `[reg <file>:<line>]` | The registry dump, read from production on 2026-12-30 between 22:53:54 and 23:08:31 AST and kept in `docs/design/card-anatomy/backend/live/`. Function bodies in `live/functions/<name>.sql` are `pg_get_functiondef` output, byte for byte, read 22:58 AST. Rule rows in `live/rows/<table>.json` were read 23:01 AST. A label that says `index.md section N` means [live/README.md](live/README.md) section N. |
| `[code <path>:<line>]` | Read in the repository at `2f3c49a71`. `S/` = `apps/nuke-capture-ios/Sources/NukeCapture/`. |
| `[older map]` | An earlier reading on 2026-12-30 (about 21:00 to 22:02 AST), at an older commit, not re-measured here. |
| `[reading]` | What follows from a body that was read, not something measured on rows. |
| `unknown` | Not determined. Never a guess. |

Words that collide

- **Tier** names two different ladders. Dress tiers (`card_dress_tiers.tier_key`): grail, premium, foil, standard, plain. Production tiers (`card_production_rarity_scale.tier`, also the key of `card_foil_parallels`): one_off, grail, ultra, rare, uncommon, common, plus plain and unrated. `grail` is in both and means different things.
- **Live** names three different populations: the cohort fold's live lots (`market_pulse_live()` ids, Bring a Trailer only), the cabinet count's live lots (`auction_events` closing within 30 days on a public vehicle, every house), and the face fold's live cards (vehicles with a cohort row in the last 48 hours) `[reg functions/card_cohort_fold_run.sql:43-55, card_cabinets_count.sql:12-22, card_face_fold_run.sql:46-52]`.
- **Zone** keys come from two tables that do not agree. `card_zone_doctrine` has 13 zone keys. `card_frame_zones` uses 33 distinct zone keys, 22 of them not in the doctrine (for example `move`, `move2`, `bar`, `counts`, `flavor`), and the doctrine keys `price` and `location` are in no frame-zone row `[reg rows/card_zone_doctrine.json, rows/card_frame_zones.json, 23:01]`. The price zone is `price` in the doctrine and `move` in the frames and in Swift (`CardZoneKey` has no `price` case) `[code S/CardMarks.swift:21-26]`.

Contents

| Section | File | What it answers |
|---|---|---|
| 0 | this file | Which readers and rule tables the phone calls, how it batches and caches them, and which table each fold writes |
| 1 | [listing-state.md](listing-state.md) | Listing state: live, no reserve, final day, ended, for sale, status unknown |
| 2 | [price.md](price.md) | Price: amount, label, absences, band, estimate, position, own price |
| 3 | [cohort-score.md](cohort-score.md) | The cohort score: six axes, points, tier, case, frame pick, fallback hash, what re-scores |
| 4 | [rarity.md](rarity.md) | Rarity: tiers, thresholds, how one cited production row is selected, what unrated means |
| 5 | [foil.md](foil.md) | Foil: set, ink, cut, parallel, and what the phone adds |
| 6 | [face-fold.md](face-fold.md) | The face fold: every column of `vehicle_card_face`, the headline ladder, the specs; the art window (6.8) |
| 7 | [engagement.md](engagement.md) | Engagement: the printed counts, the read stamps, the quartile that scores |
| 8 | [zone-rules.md](zone-rules.md) | Zone rules: doctrine, density, palettes, marks, inks, frame zones and layers, the zone gate |
| 9 | [cabinets-slab-numbers-claims.md](cabinets-slab-numbers-claims.md) | Cabinets and the cases board, the slab, card numbers, the county sheet, claims |
| 10 | [jobs.md](jobs.md) | The jobs: schedule, what each writes, last runs, health, feeders, triggers |
| 11 | [disagreements.md](disagreements.md) | Where a comment or rule text disagrees with what runs |
| 12 | this file | **Table (a)**: state -> trigger -> where decided -> recompute cadence |
| 13 | [disagreements.md](disagreements.md) | **Table (b)**: what the phone decides that the database should; rule rows nothing reads |
| 14 | [state-variables.md](state-variables.md) | The card's state as a list of variables |
| 15 | [not-covered.md](not-covered.md) | Not covered, and unknown |

---

## 0. The card is assembled on the phone from independent reads

No single reader returns a card. The phone joins a feed row to up to five batch reads keyed by vehicle id (face, foil, cohort, engagement, make artwork), plus rule tables it reads once per launch.

### 0.1 Readers the phone calls (RPC)

| Reader | Arguments | Swift call site | How it is batched or cached | Returns | Feeds |
|---|---|---|---|---|---|
| `market_pulse_live()` | none | `S/LiveBoard.swift:353` | cache 30 s; 15 s in the closing watch `[code S/LiveBoard.swift:344-359, S/ExploreFeed.swift:812-837]` | jsonb board: `columns` (17 names), `auctions` (array of positional arrays), `bid_units`, `synced_at`, `source`, `thresholds`, `curve`, `baseline`, `band_notes`, `native_state`, `identity_links`, `v` | feed row of a Bring a Trailer lot: state, price, band |
| `market_pulse_live_houses()` | none | `S/LiveHouses.swift:90` | cache 30 s; 15 s in the closing watch `[code S/LiveHouses.swift:88-95, S/ExploreFeed.swift:831]` | jsonb: `columns` (17 names), `houses`, `auctions` | feed row of a lot at another house |
| `classified_ask_board(...)` or `classified_ask_finds(...)` | `p_hours` 720, sort, paging, filters, `p_cabinet` | `S/CapturedListings.swift:603-626` (names and parameters), `:654` (the call) | paged; `p_cabinet` goes only to `classified_ask_board`, `p_low_ask` and `p_ebay_private` only to `classified_ask_finds` | jsonb rows | feed row of an ask |
| `live_finish_estimates()` | none; `p_vehicle_ids: [id]` for analogs | `S/LiveBoard.swift:584, :591` | read with the feed `[code S/ExploreFeed.swift:1220-1223]` | jsonb: `fresh`, `writer_at`, `columns`, `rows` | the analysis line |
| `vehicle_card_face(p_vehicle_ids uuid[])` | up to 200 ids | `S/TradingCard.swift:304` through `:272` | `VehicleBatchRead`: 200 ids a read, 40 ms window, 1 h cache, capacity 2000 `[code S/TradingCard.swift:187-300]` | 29 columns | frame, figure, specs, claims, counts, card number |
| `vehicle_card_foil(p_vehicle_ids uuid[])` | up to 200 ids | `S/CardFoil.swift:178` | own batcher: 40 ms, 200 ids, 3600 s cache, cleared above 2000 `[code S/CardFoil.swift:119-191]` | 24 columns | foil set, ink, cut, parallel, production line |
| `card_cohort(p_vehicle_ids uuid[])` | up to 200 ids | `S/CardDoctrine.swift:438` | `VehicleBatchRead` | 17 columns, 9 decoded | set mark, slab test |
| `card_lot_engagement_read(p_vehicle_ids uuid[])` | up to 200 ids | `S/CardDoctrine.swift:99` | `VehicleBatchRead`; asked only for a live lot `[code S/TradingCard.swift:717-731]` | 16 columns | engagement cells |
| `vehicle_card_production_evidence(p_vehicle_ids uuid[])` | `[vehicle]` | `S/CardProductionEvidence.swift:130` | when the set panel opens | 12 columns | set panel |
| `card_cabinets(p_hours, p_live_ids)` | `p_hours` 720 | `S/CardCabinets.swift:71` | 2 s budget; last answer kept on the phone and believed for 24 h `[code S/CardCabinets.swift:34-59, :68-73]` | 6 rows | the cases board |
| `card_county(p_vehicle_id uuid)` | one id | `S/CardCounty.swift:60` | when the county sheet opens | jsonb | county sheet |
| `card_print_credit(p_design_key, p_frame_key, p_vehicle_id, p_copy_id)` | design key `nuke-frame-2026-v1` | `S/CardPrintImprint.swift:17` | only while the imprint panel is open, or for a linked copy (none exists). At rest the strip prints a notice built into the app `[code S/TradingCard.swift:586-589; S/CardPrintImprint.swift:44]` | 21 columns | the imprint panel |
| `vehicle_identity_artwork_batch(p_vehicle_ids uuid[])` | ids | `S/VehicleIdentityArtwork.swift:223`, used at `S/TradingCard.swift:594-603` | 40 ids a read, 45 s cache, capacity 240; read again every 60 s while the card is mounted | `presentation` jsonb | make mark, model lettering |
| `treemap_models_by_brand` and the table `treemap_refreshes`; `get_make_market_stats(p_make)` only when no model came back; `vehicle_identity_artwork`; `get_field_provenance(p_vehicle_id, p_field)` |  | `S/TradingCard.swift:3651, :3660` | when the make panel opens; `get_field_provenance` only for a zone that shows a recorded field | jsonb | zone panel |

A failed chunk of a batch read is skipped without a message (`catch { continue }`), and its ids are not cached, so they are asked again `[code S/TradingCard.swift:280, :287; S/CardFoil.swift:182]`. A card whose face chunk failed draws the house frame `[code S/TradingCard.swift:360]`.

### 0.2 Rule tables the phone reads directly (PostgREST `.from`)

| Table | Swift read | Columns selected | Filter | Built-in copy used until the read answers |
|---|---|---|---|---|
| `card_state_marks` | `S/CardMarks.swift:122-129` | `state_key, ord, label, symbol, rule, reader, reasoning` | `retired_at is null`, order `ord` | 5 rows `[code S/CardMarks.swift:139-160]` |
| `card_zone_palettes` | `S/CardDoctrine.swift:119-124` | `palette_key, case_key, fill_hex, ink_hex, accent_hex` | not retired | 11 rows: 6 state, 5 band `[code S/CardDoctrine.swift:134-146]` |
| `card_venue_inks` | `S/CardDoctrine.swift:256-260` | `mark_file, ink_hex` | not retired | 14 inks `[code S/CardDoctrine.swift:275-290]` |
| `card_density_steps` | `S/CardDoctrine.swift:318-321` | `step_key, min_pt_per_mm, max_density_rank, compact_analysis, proven_min_pt_per_mm` | none | yes |
| `card_zone_doctrine` | `S/CardDoctrine.swift:330-333` | `zone_key, density_rank, photo_fit` only | none (no retired filter) | 12 ranks `[code S/CardDoctrine.swift:364-372]` |
| `card_frame_zones` | `S/TradingCard.swift:3125-3150` | `frame_key, zone_key, ord, school_element, conversion, reader, reasoning` | not retired, order `ord` | |
| `card_frame_layers` | `S/CardZoneMap.swift:23-29` | `frame_key, layer_key, ord, zone_key, material, x_mm, y_mm, w_mm, h_mm, driven_by, reasoning` | not retired, order `ord` | no rows. The small body, which takes the order of name, art and price from these rows, has a built-in order `[code S/CardCompact.swift:49-66]` |
| `card_foil_sets`, `card_foil_parallels`, `card_foil_inks` | `S/CardFoil.swift:485-492` | gallery only | | |

`CardSettingsRead` reads the state marks, palettes, venue inks, density steps, doctrine and frame layers once per launch, and does not retry a failed or empty read for 600 s `[code S/CardSettingsRead.swift, hold = 600]`. Until a read answers, the first five draw from a built-in copy, and the small body uses a built-in block order in place of the layer rows. `card_frame_zones` has its own cache, with no built-in copy and no hold `[code S/TradingCard.swift:3126-3150]`. The three foil tables are read each time the gallery loads `[code S/CardFoil.swift:483-493]`.

**The phone's own clocks sit on top of every server cadence in these sheets.** A batch answer for a vehicle (face, cohort, engagement, foil) is kept in memory for an hour, and an answer of "no row" is kept the same way; only a failed read is not kept `[code S/TradingCard.swift:184-185, :209-215, :282-288; S/CardFoil.swift:119-191]`. The engagement reader's own comment: "an hour for a card, seconds for a screen following a live lot" `[code S/CardDoctrine.swift:100-102]`. So a card shows a face, a frame, a parallel, a set mark and engagement counts as of the read made when it was mounted, from an answer up to an hour old. It keeps them while it stays mounted; a card mounted again after an hour asks again. The feed row (state, price, band) is read when the feed loads (first open, pull to refresh, retry, a filter change or a case pick). For held live lots it is also read by the closing watch, which reads only while a lot on the feed has under 180 s left or ended less than 900 s ago. Between those reads it does not change `[code S/ExploreFeed.swift:815-837, :1585-1591]`.

### 0.3 The folds and their clocks, in one table

| Stored table | Grain and key | Written by | Clock columns |
|---|---|---|---|
| `market_pulse_live_snapshot` | one row, `id = 1` | `refresh_market_pulse_live_snapshot()` | `built_at`, `build_ms`; payload `synced_at` |
| `classified_asks_live` | one row per vehicle (its newest live ask) | `classified_asks_live_refold_stage(false)` (job 825); `classified_asks_live_refold()` is a wrapper that calls it with `true` | `seen_at`, `listed_at`, `witnessed_at`, `live_until`, `folded_at` |
| `hammer_predictions` | primary key `id`; in practice one row per vehicle, model version and `predicted_at`, which no constraint enforces | scripts outside the database (models 31, 32, 33) | `predicted_at` |
| `vehicle_card_cohort` | one row per vehicle per `as_of`; PK `(vehicle_id, as_of)`; append-only | `card_cohort_fold_run` | `as_of`, `market_quantiles` (FK to the quantile row's `as_of`) |
| `card_market_price_quantiles` | one row per `as_of` | `card_cohort_fold_run` (first step, at most daily) | `as_of` |
| `vehicle_card_face_fold` | one row per vehicle; PK `vehicle_id` | `card_face_fold_run` | `folded_at`, `claim_at` |
| `vehicle_card_claims` | one row per vehicle; PK `vehicle_id` | `card_claims_run` | `observed_at`, `folded_at`, `checked_at` |
| `vehicle_card_numbers` | one row per vehicle; PK `vehicle_id` | `card_numbers_run` | `numbered_at` |
| `card_number_families` | one row per `(make_key, model_key)` | `card_numbers_run` | `updated_at` |
| `card_cabinet_board` | six rows, one per cabinet 0 to 5 | `card_cabinet_board_keep` | `as_of` |
| `card_county_stats` | one row per `(county_fips, make_key)`; `make_key = ''` is all makes | `card_county_fold_run` | `folded_at`, `run_id` |
| `card_county_vehicle_home` | one row per vehicle | `card_county_home_refresh`, two triggers on `vehicles` | `probed_at` |

Sources: `[reg index.md sections 1, 1d]`; `classified_asks_live`, `market_pulse_live_snapshot` and `hammer_predictions` from this study's catalog reads `[live 23:29]`.

---

## 12. Table (a): state -> trigger -> where decided -> recompute cadence

"Where decided" names the thing that holds the rule: a **rule row** (a table whose rows are the rule), a **SQL function** (the rule is in a function body), or **Swift** (the rule is in the app). Where a rule row only supplies words or colours for a decision made elsewhere, it says so.

"Cadence" is the server side. Add the phone's reads on top: the feed row changes only when the feed loads or the closing watch reads (a board answer is reused for 30 s, 15 s in the closing watch); the face, foil, cohort and engagement of a vehicle come from an answer up to an hour old, read when the card was mounted (section 0.2).

### Listing and clock

| State | Trigger | Where decided | Recompute cadence |
|---|---|---|---|
| Live | row from a live board; held end time in the future; no-reserve flag false | Swift (`CardStatePick.key`). Words and symbol: rule row `card_state_marks`. Colours: rule row `card_zone_palettes` state/live | each clock tick on the phone (1 s in the last hour, else 30 s). Inputs: every 15 min (BaT page and snapshot); other houses every 5 min (PCarMarket), 10 (Collecting Cars) or 15 (Bonhams, Broad Arrow, Gooding, Hagerty); eBay Motors every 15 min for the 200 lots that end soonest and every 6 h for the rest; Purple Wave every 2 h |
| No reserve | the same, with slot 9 true (`vehicles.origin_metadata->>'no_reserve'`) | Swift. Flag: SQL functions `market_pulse_live_build` (BaT snapshot), `market_pulse_live` (native rows) and `market_pulse_live_houses` (other houses) | same |
| Final day | live or no reserve with under 24 h left | Swift (`stateCase`). Colours: rule row state/final_day | each tick |
| Ended | held end time has passed on the server clock | Swift. No reader returns it | each tick; lasts until the closing watch's next successful read (every 20 s for 15 min after the end), else until the feed loads again |
| Status unknown | the closing watch's read succeeded and did not return a held lot (or its whole house was off the board), or returned it without a usable cover, title, make or subject | Swift (`reconcileLive`, called only by the closing watch) | every 20 s, only while a lot on the feed has under 180 s left or ended less than 900 s ago |
| For sale | row from the ask board | Swift (the row's kind). Membership: SQL function `classified_ask_finds` over the fold `classified_asks_live` | asks fold every 15 min |
| Clock words (m:ss, Nh Nm, Nd Nh, "Closing", "Status unknown", and "Status unavailable" when the status is unknown) | time left; status unknown | Swift (`ExploreClock.text`, `CardClockText`) | each tick |
| Clock hidden | end passed, or status unknown, or no end time | Swift (`clockRuns`, and the same test on tech and the small body). House at full size and the slab's full label hide the clock only when there is no end time: past the end they print "Closing" beside "Ended" for 15 minutes, then "Status unknown"; with the status unknown they print "Status unavailable" | each tick |

### Price and analysis

| State | Trigger | Where decided | Recompute cadence |
|---|---|---|---|
| Amount (bid) | slot 4 of the board | SQL functions: `market_pulse_live_build` with the native overlay in `market_pulse_live` (BaT); `market_pulse_live_houses` (other houses) | BaT 15 min, overlay admits readings up to 30 min old; other houses on each call, over their own sync |
| Amount withheld (house lot) | the lot's read is older than the house's `bid_max_age`; the card then prints "No price listed" | SQL function `market_pulse_live_houses` with rule row `live_board_houses` | on each call |
| Amount (ask) | `classified_asks_live.current_price` | SQL function | 15 min |
| Label "Current bid", "Opens at", "Asking" | kind; "Opens at" when there are no bids and an opening price; every other live lot reads "Current bid", with or without a bid | Swift | on render |
| Label "Bid on record · age" | the board did not say "no bids", and either the status is unknown, or under 1 h is left and the record's time is known | Swift (`priceLabel`) | each tick |
| "No bids yet", "Amount unavailable", "No price listed" | "No bids yet": the board says no bids and there is no opening price. "No price listed": the row has no amount (a withheld or missing bid, an ask of zero or less). "Amount unavailable": a live lot's amount of zero or less that the board did not call "no bids" | Swift | on render |
| Band present | newest model-31 prediction within 16 days of the end; all of p10, p50, p90; USD; BaT lot | SQL function (builder) for the row; Swift for the USD and completeness tests | band written hourly by launchd `ag.nuke.market-live-bands` on the owner's Mac; each lot is priced once, when a run first sees it; snapshot 15 min, or read at call time for native rows and rows whose band is empty |
| Estimate present | fresh model-32 row (2 h) and the bid has not moved since it | SQL function `live_finish_estimates` (`fresh`); Swift (2 h again, `bidAtEstimate == bid`, BaT, USD) | writer hourly at :45 on the owner's Mac; read by the phone once per feed load; its 2 h and equal-bid tests run again about once a minute |
| Analysis source: estimate, band, sold slice, none | first available, in that order; asks use the sold slice | Swift (`CardAnalysis.make`) | on render |
| Position: below_low, low_half, high_half, above_high | price against low, mid, high | Swift (`Position`). Colours: rule row `card_zone_palettes` band/* | on render |
| No band | no analysis | Swift. The rule row band/no_band is looked up by tech and never drawn: tech prints "No similar-sales band yet" or the short phrase in white, the other frames the phrase in their soft ink, or nothing | on render |
| Verdict sentence | position and source | Swift | on render |
| Ask's sold slice shown | `basis` is `sold` or missing, not thin, 5 or more sales, p25 above 0 and p75 not below p25 | Swift gate over the reader's `position` | asks fold 15 min |
| Low-ask marker | the board grants `low_ask_until`; the phone tests the price, the dates, the ids and both slices again, not the server's evidence tests | SQL function `classified_low_ask_until` grants; Swift can only withhold | on each board read, over the 15 min fold; on render |
| Asking-price comparison ("$X median · N asks") | like-year asked slice: 10 or more asks, not thin, median above 0, dated within 48 h | Swift (`comparableAsks`) over the reader's `position` | asks fold 15 min; on render |
| Ask without a sold slice | "Vs. other asks" (asked basis, 10 or more, not thin); "Few sales, rough guess" (2 or more sales, but thin or under 5); else "No opinion yet" | Swift | on render |
| Hot, cold | never on the printed card | rule rows exist, unread; the server strips its own heat slot | never |

### Dress: score, case, frame

| State | Trigger | Where decided | Recompute cadence |
|---|---|---|---|
| Price case | scored price against the market's sold quantiles | SQL function `card_cohort_fold_run`; rule rows `card_market_price_quantiles`, `card_dress_points` | live lots hourly; asks when dirty, up to 3,000 a run; quantiles daily |
| Age case | model year: before 1975, 25 years or more, under | SQL function; rule row | hourly for live lots, and the 25-year line moves each 1 January for them; an ask keeps its age case until its price, family, listing kind or condition case changes; a missing year counts as under 25 |
| Rarity case | production tier of the selected cited row | SQL functions; rule rows `card_production_rarity_scale`, `card_dress_points` | hourly for live lots; **not** re-scored for an ask when production changes |
| Condition case | the newest `vehicle_condition_scores` row by `computed_at`: percentile 75 or more, or 25 or less; no percentile counts as not witnessed | SQL function; rule row | hourly for live lots; an ask is re-scored when this case changes |
| Engagement case | watchers ranked among live lots of the same price bucket in the same run | SQL function; rule row | hourly; relative to that hour's board |
| Identity case | an ask with no market family | SQL function; rule row | when the ask is dirty |
| Dress tier and cabinet | total points against `min_points` | rule row `card_dress_tiers`, applied by the SQL function | hourly |
| Cohort (the set) | price bucket, decade, body style | SQL function; rule row `card_price_points` | hourly; stored, never printed |
| Frame (earned) | tier's frame list, hash of make and first model word | SQL function; rule row `card_dress_tiers.frames` | hourly; hidden when the cohort row's production inputs are stale |
| Frame (fallback) | no current cohort row: hash of the vehicle id over frame weights | SQL function `vehicle_card_face`; rule row `card_frames.weight` | on each read |
| Frame (override) | a pinned frame, the debug variable, or a nil, unknown or `graded` key | Swift (`TradingCardChoice.frame`) | on render |
| Slab | every test the slab has ([the slab 9.2](cabinets-slab-numbers-claims.md)) | Swift (`CardShowcase.select`). No rule row | on render, for live Tech lots |
| Cabinet on the cases board | raw newest cohort row; 0 when none | SQL function `card_cabinets_count`, kept in `card_cabinet_board` | every 15 min; reader recounts when the board is over 50 min old |

### Rarity and foil

| State | Trigger | Where decided | Recompute cadence |
|---|---|---|---|
| Production tier | one reviewed, eligible, most specific, unconflicted production row | SQL function `vehicle_card_production_evidence`; rule rows `private.card_production_scope_reviews`, `card_production_rarity_scale` | on each read |
| Unrated | no row selected | SQL function | on each read |
| "Tier · n built" line | tier honoured: same vehicle, count > 0, URL parses | Swift gate over the reader | on render |
| Tier glyph | tier | Swift table. Rule row `mark_key` unread | on render |
| Foil set and pattern | model year in a set's range; a parallel's own pattern overrides | SQL function `vehicle_card_foil`; rule rows `card_foil_sets`, `card_foil_parallels` | on each read |
| Ink | make's ink row, else country's, else Silver | SQL function; rule row `card_foil_inks` | on each read |
| Cut | hash of make and first model word | SQL function | on each read |
| Parallel | dress parallel if a current cohort row; else production tier; else unrated | SQL function; rule rows | on each read; dress hourly |
| No foil at all | deleted, no year, or no set covers the year | SQL function (no row) | on each read |
| Shader drawn | parallel is not base or none | Swift | on render |
| Starlight | live lot with time left, on a parallel that is not base or none; 0.4 rising to 1 over the last 72 h | Swift | whenever the photo is drawn again; it has no clock of its own |
| Metal gold or silver | creature and stages only: gold when the parallel's gold is over 0.3 or the production tier is grail or one-off, else silver. Battle's metal is tinted by its ink, tech's is always silver, house and arcane have none | Swift | on render |

### Face, claims, numbers, engagement, sheets

| State | Trigger | Where decided | Recompute cadence |
|---|---|---|---|
| Figure (horsepower) | horsepower on the record, or one stated rating in the listing | SQL function (ladder); Swift prints the HP rung only | fold twice an hour, for as many cars as a run reaches in 25 s ([jobs 10.3](jobs.md)); 18 to 20 h sweep for live cards; computed live on a miss. A change to `vehicles` alone is not a signal |
| Specs | up to 8 of 11 non-blank fields | SQL function; Swift filters | with the face fold, as the horsepower figure: twice an hour, for as many cars as a run reaches in 25 s ([jobs 10.3](jobs.md)); computed live on a miss |
| Counts (photos, seen, VIN) | image count, event count, VIN on file. **No frame prints them**: panel and gallery text only | SQL function | with the face fold, as the horsepower figure; a new event is a signal |
| Seller, title, cylinders, condition, engine claim | the richest, newest listing observation | SQL function `card_claims_run` | every 4 min, then the face fold: near the front of its next run for a live card, only when a run gets that far for any other car ([jobs 10.3](jobs.md)) |
| Claim withdrawn | its observation was superseded or moved | SQL function: each run rechecks the 100 claims checked longest ago; the trigger only logs the removal | within about two days (100 of about 72,900 claims every 4 min), then the next face fold |
| Card number | arrival order within make and model text | SQL function `card_numbers_run` | every 5 min; the job never changes a number once set, a repair run by hand can |
| Card number shown | numbering caught up; `n > 0`; total >= n | SQL function (`caught_up_at`); Swift | on read |
| Engagement cells | the open (or just-closed) lot's thread and page counts | SQL function `card_lot_engagement_read` | on each read |
| Engagement row empty | no thread read, no watchers, no views | Swift (`isEmpty`) | on render |
| Imprint notice | the app's own notice at rest; the design row for the frame while the imprint panel is open | SQL function `card_print_credit`; rule row `card_design_imprints`; Swift fallback text | on read |
| Edition and serial | an exact, issued, non-withdrawn copy | SQL function; the print tables are empty | never today |
| Density step (full, mid, thumb) | the drawn face's width in points per mm | rule rows `card_density_steps` and `card_zone_doctrine.density_rank`, applied in Swift | on layout; rows read once per launch |
| Art fit | the art row's `photo_fit` | rule row, applied in Swift | once per launch |
| County sheet numbers | the car's home county and its stats | SQL functions `card_county`, `card_county_fold_run` | each county at most every 24 h; homes re-probed every 7 days |
| Art photo, page one | the feed row's cover image | Swift (no reader); cover from the board reader | with the board read |
| Row shown in the Cars tab at all | the cover passes the URL tests, the row has a title, and its make and subject are not parts or accessories | Swift (`canShowInBrowse`) | with the board read |
| Art photo from the gate | the second page only; later pages follow the gallery's order. Its use for a slab without a cover cannot run in the Cars tab, where every row has a usable cover | Swift (`CardArtGate`), over `vehicle_images` measurement columns | on demand; 300 s cache for a visitor |
| Photo unavailable, shimmer | no URL, failed load, loading | Swift | on render |
| Face removed | vehicle goes private or is deleted | trigger `card_face_fold_forget` | at once |

---
