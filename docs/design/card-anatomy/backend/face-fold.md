# Backend: the face fold

`vehicle_card_face` returns the facts printed on the card: from a stored fold row when the car has one, computed on the spot when it does not. A change to `vehicles` alone does not signal the fold, so a live card can wait 18 to 20 hours to show it, and longer when a run ends before it gets there (10.3, [jobs.md](jobs.md)). The reader's headline ladder has rungs 1 to 10, and the phone prints only a horsepower figure. This sheet gives how every column is chosen, what an empty one means, which zone it fills, the zones the face does not feed, and how the photo in the art window is picked.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:34 AST, and again on 2026-12-31, 04:52 to 05:51 AST, where the text gives that date. The registry dump's times and the labels are in [README.md](README.md).

## 6. The face fold: what `vehicle_card_face` returns, zone by zone

### 6.1 The chain

| Step | What |
|---|---|
| Source rows | `vehicles` (year, model, horsepower, torque, engine_liters, engine_size, engine_type, transmission, transmission_type, transmission_speeds, drivetrain, mileage, color, interior_color, body_style, weight_lbs, trim, canonical_body_style, fuel_type, title_status, vin, vin_confidence, image_count, description); `vehicle_card_claims` (the listing's claims, section 9.5, [cabinets-slab-numbers-claims.md](cabinets-slab-numbers-claims.md)); `vehicle_card_numbers` and `card_number_families` (section 9.3); `vehicle_events` (a count). |
| Writer | `card_face_fold_run(p_batch, p_sweep, p_fill)`; cron job 829 `card-face-fold`, `13,43 * * * *`, called `(1000, 300, 3000)`, `statement_timeout 50s` `[live 23:28]`. It computes rows with `vehicle_card_face_fold_compute(ids)` (service role only) and upserts them with `folded_at = now()` `[reg functions/card_face_fold_run.sql:267-286]`. A second function writes the same table: `vehicle_label_contact_repair(uuid[])` (migration `20261230013500`; service role, run by hand, called by no job). It sets `trim`, `card_make_key`, `card_model_key` and `card_n` and moves `folded_at` back 60 days, so the row waits for its refold. |
| Triggers | `trg_card_face_fold_forget` (AFTER UPDATE OF `is_public`, `deleted_at` ON `vehicles`, when a public, undeleted row stops being so) and `trg_card_face_fold_forget_delete` (AFTER DELETE, when the old row was public). Both run `card_face_fold_forget()`: delete the fold row and remove the id from `card_cabinet_board.live_ids` `[reg index.md section 3; functions/card_face_fold_forget.sql:8-10]`. |
| Stored row | `vehicle_card_face_fold`, one row per vehicle: 23 face columns (every reader column except `vehicle_id`, the three frame columns and the two card-number columns) plus `card_make_key`, `card_model_key`, `card_n`, `folded_at`. About 237,379 rows (planner estimate, 05:27 AST on 2026-12-31). |
| Reader | `vehicle_card_face(p_vehicle_ids uuid[])`, first 200 ids. A fold row is a hit. A miss is computed on the spot by `vehicle_card_face_live` `[reg functions/vehicle_card_face.sql:8-10, :34-39]`. Then it adds the frame (3.5, [cohort-score.md](cohort-score.md)) and the card number (9.3). |
| Swift field | `CardFace` decodes all 29 columns `[code S/TradingCard.swift:23-118]`. Eight are then read by nothing in the app: `frame_name`, `frame_rule`, `condition`, `engine_text`, `title_status`, `fuel`, `interior`, `claim_observation_id`. The condition, engine, title, fuel and interior that print come out of `stats`, which the SQL builds. |
| Zone | see 6.4. |

### 6.2 Which cars have a fold row, and when a row is recomputed

`[reg functions/card_face_fold_run.sql]`

A row is written only for a vehicle that is public, not deleted, publicly readable (`vehicle_publicly_readable`), **and** either in `classified_asks_live` or a "live card" (a cohort row in the last 48 hours) `[:46-52, :254-260]`. The same test deletes a row when a run next works on that vehicle `[:262-263]`. Nothing signals that a car left the asks or that its last cohort row passed 48 hours, so its row stays, and is served, until a claim or an event names the car or the sweep of faces older than 24 hours reaches it, at most 50 a run. In a sample by primary key at 04:53 AST on 2026-12-31, 1,922 of 3,000 stored rows were neither asks nor live cards. Only a car with no stored row is computed at read time.

Each run has a 25 s budget `[:11]`. It is counted from the start of the run, before the reads that find the work, and tested before every chunk of 200, the first one included `[:10-11, :238-252]`. A run whose reads take more than 25 s writes no face: 6 of the 13 runs from 03:43 to 09:43 UTC on 2026-12-31 wrote none. Work is taken in this order:

| Priority | Who | Limit | Lines |
|---|---|---|---|
| -2 | live cards with no fold row | `p_batch` | `:108-120` |
| -1 | live cards whose claims changed, or whose ask row was refolded after the face | `p_batch` | `:125-142` |
| 0 | live faces older than 20 hours | one sweep for this row and row 3, oldest face first: at most `p_sweep` (300) for the two together, cut to what the rest of the run leaves of 1,200, and never under the number of live faces past 20 hours (50 when there are none) | `:205-229` |
| 1 | signals: asks refolded since `asks_at - 10 minutes`; claims that changed or left; vehicles with a new `vehicle_events` row since `events_at - 10 minutes` | `p_batch` each for four lists: refolded asks and changed claims (oldest first), removed claims and cars with a new event (in no order). When the list of asks is cut at 1,000, `asks_at` moves only to the last ask on it. The claims and events lists have no such step: a car past the first 1,000 is not signalled again once the watermark has passed it | `:146-182` |
| 2 | the first fill (only while `filled_at IS NULL`; it reads 2026-12-03T15:31Z `[live 23:34]`, so this arm no longer runs) | `p_fill` | `:186-200` |
| 3 | live faces older than 18 hours | the same sweep as row 0 | `:218-229` |
| 4 | other faces older than 24 hours | 50, and none in a run whose live sweep used its whole limit | `:231-235` |

What recomputes a face when a row lands:

| A row lands in | The face is recomputed | Why |
|---|---|---|
| `classified_asks_live` (refold) | on a live card, near the front of the next run (priority -1). On any other car, only when a run gets as far as priority 1 | signal on `folded_at` |
| `vehicle_card_claims` (changed or removed) | a changed claim on a live card: priority -1. A changed claim on any other car, and every removed claim: priority 1 | signal on `folded_at`; removals through `vehicle_card_claims_removals` `[:66-88]` |
| `vehicle_events` (new row) | priority 1, on every car | signal on `created_at`; it changes the "seen" count |
| `vehicles` (horsepower, mileage, colour, engine text, title, description) | **not by any signal** on `vehicles` `[reading]`. An ask is also re-checked by the ask fold (its 100 oldest rows every 15 minutes), which moves the ask's `folded_at` and so raises the asks signal. Otherwise only the staleness sweep: after 18 to 20 hours for a live card; for the rest, faces past 24 hours at no more than 50 a run, 2,400 a day over about 237,000 rows | the body has no signal on `vehicles.updated_at` |
| `vehicles` (goes private or is deleted) | at once: the row is deleted by trigger | `card_face_fold_forget` |

The two signal watermarks, `card_face_fold_state.asks_at` and `events_at`, advance only when every priority-1 row was finished inside the budget (`sig_done`) `[:248-252, :308-321]`. No run had finished them since 13:07 UTC on 2026-12-30 when read at 05:51 AST the next morning, and every face written from 02:13 to 09:43 UTC was a live card's. So in practice priority 1 and everything after it was not reached. See 10.3 ([jobs.md](jobs.md)).

### 6.3 The rule stands twice

The face is computed by two functions with the same ladder: `vehicle_card_face_live` (called by the reader on a miss) and `vehicle_card_face_fold_compute` (called by the fold). A migration says so in its own header: "the rule stands twice" `[code supabase/migrations/20261230235850_card_headline_cylinders.sql:8]`. They read the listing text differently:

- the live reader calls `viewer_text.vehicle_description(v.id)` `[reg functions/vehicle_card_face_live.sql:22, :40, :48]`;
- the fold reads `v.description` directly `[reg functions/vehicle_card_face_fold_compute.sql:49-50]`.

The two read the same text: `viewer_text.vehicle_description` returns `vehicles.description` unchanged (its body was read at 05:51 AST on 2026-12-31). It exists because the live reader runs as the caller, and the visitor roles cannot select that column; the fold runs as its owner. So a stored face and a live one differ only when a source row changed after the face was stored.

### 6.4 Column by column

Line numbers are [live/functions/vehicle_card_face_live.sql](live/functions/vehicle_card_face_live.sql); the fold's compute function carries the same expressions.

| Column | How the value is chosen | Null (or empty) means | Swift field and filter | Zone |
|---|---|---|---|---|
| `frame_key`, `frame_name`, `frame_rule` | the cohort's frame, else the id-hash frame (3.5, [cohort-score.md](cohort-score.md)); name and rule from `card_frames` | not null while a frame with weight exists | `frameKey` -> `TradingCardChoice.frame` | the whole card |
| `headline_value`, `headline_label`, `headline_basis` | the ladder in 6.5 | all null only when the year is also null | `headline`: **printed only when the label is `HP`** and the ask is not "no engine or transmission" `[code S/TradingCard.swift:409-414]` | `figure` (and `level` on Stages): `tech.level`, `creature.figure`, `battle.figure`, `stages.level` |
| `horsepower`, `torque` | `coalesce(nullif(vehicles.horsepower, 0), stated rating)`; `nullif(vehicles.torque, 0)` `[:56, :97]`. A stored 0 falls through to the rating the listing states | not recorded | `horsepower`, `torque`; torque prints only beside horsepower `[code S/TradingCard.swift:1423, :2388]` | `combo` (Battle), `pt` (Arcane) |
| `stats` | up to 8 of 11 candidates, in order, non-null only (6.6) `[:98-140]` | `[]`: no spec on the record or the listing | `stats`, filtered by `visibleSpec`; `cells(n, claims:)` `[code S/TradingCard.swift:416-444]` | `bar`, `info`, `specs` (`tech.spec_row`) |
| `trim` | `nullif(btrim(vehicles.trim), '')` `[:141]` | not recorded | `kindLine` = trim and body joined `[code S/TradingCard.swift:126-130]` | `info`: Creature's metal strip prints trim, body and weight, at full size only `[code S/TradingCard.swift:1141, :1305-1307, :2939-2942]`. Also the text of the `state` panel (with the body) and the `set` panel (trim alone) `[:694, :3240, :3259]` |
| `body` | `nullif(btrim(vehicles.canonical_body_style), '')` `[:141]` | not recorded | `kindLine`, `kindWords` | `info` on Creature and the `state` panel. The Body spec that prints on other frames comes from `vehicles.body_style` |
| `photos` | `coalesce(vehicles.image_count, 0)` `[:142]` | 0: none counted | `counts`: "Photos n" when > 0 `[code S/TradingCard.swift:174-181]` | **no frame prints it**: text of the `counts` and `art` panels only `[:2311, :3243, :3248-3250]` |
| `seen` | count of the vehicle's `vehicle_events` rows `[:63-67, :142]` | 0 | `counts`: "Seen n" when > 0 | panel only |
| `vin_present`, `vin_confidence` | `nullif(btrim(vin), '') IS NOT NULL`; `vehicles.vin_confidence` `[:143]` | no VIN on file; confidence not recorded | `counts`: "VIN <confidence>" or "VIN on file" | panel only |
| `card_no`, `card_total` | the car's number in its make and model family, and the family's total, only when numbering has caught up (9.3, [cabinets-slab-numbers-claims.md](cabinets-slab-numbers-claims.md)) `[:144-145]` | not numbered; numbering not caught up; or the face was stored before the car got its number and has not been refolded (14 of 3,000 stored faces sampled by primary key at 05:20 AST on 2026-12-31) | `cardNo`, `cardTotal`; `cardNumber` "n/t" only when `n > 0` and `t >= n` `[code S/TradingCard.swift:120-124]` | `set`. With no number the line reads "Catalogue", or the production line alone `[:2870-2884]` |
| `cylinders` | the claim's count, else parsed from `vehicles.engine_type`, else stated in the description `[:146]` | not stated anywhere | `listingFacts`: "Cyl n" unless a printed Engine spec already names the count, or the headline label is `CYL` `[code S/TradingCard.swift:135-148, :450-455]`. The figure prints only `HP`, so on rungs 7 to 9 the count is left out of the facts as if the headline had printed it | `cylinders` |
| `condition` | the claim's condition word `[:146]` | the listing gave none | not read; it reaches the card in `stats` as "Cond" | `bar`, like any other spec |
| `engine_text` | the claim's engine phrase `[:146]` | the listing gave none | not read; it reaches the card in `stats` as "Engine" when the record has none | `bar`, like any other spec |
| `title_status` | `vehicles.title_status`, else the claim's `[:146]` | not stated | not read; the `title` fact is the Title spec of `stats` unless it is a placeholder word `[code S/TradingCard.swift:140-143]`. On an ask whose offer states a title status, it prints only when the two are equal; when the offer states none, it prints unchecked `[:416-421]` | `title` |
| `fuel`, `interior` | `nullif(btrim(fuel_type), '')`, `nullif(btrim(interior_color), '')` `[:147-148]` | not recorded | not read; both reach the card in `stats` | `bar` |
| `claim_observation_id`, `claim_url`, `claim_at`, `claim_trust` | the claim row's observation, its URL, its `observed_at`, its trust `[:149]` | no claim row for this vehicle | zone panel: "Seller's claim", source trust, date `[code S/TradingCard.swift:3430, :3441]` | the source the panel cites for any value with basis `listing`: `seller`, `title`, `cylinders`, a listing spec, a headline read from the listing `[code S/TradingCard.swift:3207-3231]`. It is cited also for values parsed from `vehicles.description`, which do not come from it. `flavor` is not one of them (6.7) |
| `seller_type` | the claim's seller type `[:149]` | the listing gave none | `listingFacts`: "Seller ..." | `seller` |

A stored 0 is treated as not recorded: horsepower and torque of 0 come back null. `photos` and `seen` are the reverse: 0, not null, when nothing is counted. The Swift prints nothing for either. `claims` is a key in the rule rows of Battle, House and Tech; no Swift zone carries it. A listing's own "no answer" word (unspecified, unknown, n/a, na, none, -) is treated as blank on the phone `[code S/TradingCard.swift:150-154, :458-462]`.

### 6.5 The headline ladder

First match wins `[reg functions/vehicle_card_face_live.sql:70-96]`.

| Rung | Condition | Value | Label | Basis |
|---|---|---|---|---|
| 1 | horsepower > 0 on the record | the number | `HP` | `vehicles.horsepower` |
| 1b | no horsepower on the record, and the listing text states one rating | the number | `HP` | `listing.description (stated rating)` |
| 2 | `vehicles.engine_liters > 0` | litres, one decimal | `L` | `vehicles.engine_liters` |
| 3 | the engine phrase read from `vehicles.engine_size` starts with a number 200 to 499 | the three digits | `CI` | `vehicles.engine_size` |
| 4 | `vehicles.engine_size` yields litres | litres | `L` | `vehicles.engine_size` |
| 5 | the engine phrase read from the claim's engine text starts with such a number | the three digits | `CI` | `listing.engine_text` |
| 6 | the claim's engine litres > 0 | litres | `L` | `listing.engine_text` |
| 7 | the claim's cylinder count > 0 | the count | `CYL` | `listing.cylinders` |
| 8 | cylinders parsed from `vehicles.engine_type` | the count | `CYL` | `vehicles.engine_type` |
| 9 | cylinders stated in the description | the count | `CYL` | `listing.description (stated)` |
| 10 | otherwise | the model year | `YR` | `vehicles.year` |

The stated-horsepower parser accepts only a figure the listing states as the engine's rating ("rated at 278 horsepower", "Engine: 454-450 HP", "427CI/400HP"), between 30 and 1500, and only when every such statement in the text names the same number. A statement is refused when "estimat", "report", "approx", "about", "claim", "roughly" or "~" stands in the 40 characters before the word "rated", and one refused or out-of-range statement voids the whole text. After "rated at" the words "approximately", "about" and "roughly" are accepted: "rated at approximately 278 horsepower" gives 278. The other two forms are not tested for such words `[reg functions/card_listing_horsepower.sql:7-31]`. The engine-phrase parser takes litres ("5.7L V8") or cubic inches ("350 ci", "327 V8"; the number needs `ci`, `cid` or `V8` after it, so "350" alone gives nothing), refuses a three-digit number that is the model's own name ("LS 400", "F-350"), and returns nothing when the phrases in the text disagree by more than 0.15 litres `[reg functions/card_listing_engine_phrase.sql:7-23]`.

**The phone prints rungs 1 and 1b only**, both labelled `HP`. The doctrine row for `figure` says "Horsepower only ... Never the year ... With no measured figure the hex is not printed" `[reg rows/card_zone_doctrine.json]`, and the Swift enforces it `[code S/TradingCard.swift:409-414]`. The reader still returns rungs 2 to 10, and a migration dated 2026-12-30 (`20261230235850`) added rungs 8 and 9, the count from `engine_type` and from the description. Those values reach the phone and are not printed in the figure zone.

### 6.6 The specs (`stats`)

A jsonb array of `{label, value, field, basis, source}`; `basis` is `record` or `listing`. Eleven candidates in this order, the first eight non-null kept `[reg functions/vehicle_card_face_live.sql:98-140]`:

| # | Label | Value, first non-blank of | Field | Basis |
|---|---|---|---|---|
| 1 | Engine | `vehicles.engine_size`; `engine_type`; the claim's engine text; "<n> cyl" from the claim; the description's stated engine | `engine_size`, `engine_type`, `engine_text`, `cylinders` or `engine` | `record` for the first two, else `listing` |
| 2 | Trans | `vehicles.transmission`; "<n>-Speed <type>" from `transmission_type`; the description's stated transmission | `transmission` | `record`, or `listing` when only the description has it |
| 3 | Drive | `vehicles.drivetrain`; the description's | `drivetrain` | same |
| 4 | Miles | `vehicles.mileage` when > 0, formatted with commas | `mileage` | `record` |
| 5 | Title | `vehicles.title_status`; the claim's | `title_status` | `record`, else `listing` |
| 6 | Color | `vehicles.color` | `color` | `record` |
| 7 | Cond | the claim's condition | `condition` | `listing` |
| 8 | Inside | `vehicles.interior_color` | `interior_color` | `record` |
| 9 | Fuel | `vehicles.fuel_type` | `fuel_type` | `record` |
| 10 | Body | `vehicles.body_style` | `body_style` | `record` |
| 11 | Weight | `vehicles.weight_lbs` when > 0, "<n> lb" | `weight_lbs` | `record` |

The description is parsed for specs (`card_listing_specs`) only when the record lacks an engine, a transmission, a drivetrain or a cylinder source `[:39-49]`.

Filters the phone applies before printing `[code S/TradingCard.swift:416-456]`:

- On an ask whose offer states a title status, a Title spec prints only when it equals that status. When the offer states none, it prints unchecked.
- On an ask whose condition is "no engine or transmission", Engine, Trans, Cyl, Drive, Fuel and Cond are hidden.
- Miles is dropped when the row carries an odometer note (a rolled or qualified reading).
- Only when a frame makes room for the listing's claims (`cells(n, claims:)`) are the least telling specs dropped first: Drive, Trans, Color, Inside, Fuel, Body `[:437-444]`. Otherwise the first n print.
- A claim a spec already prints is not printed again.

### 6.7 Zones the face does not feed

| Zone (frame-zone key) | Where its value comes from | Source |
|---|---|---|
| `name` | the feed row: the year and the model line cut from the listing title; on Arcane the model line only. The make is used to cut the title and prints in its own zone (`make`, or `type` on Arcane) | `[code S/TradingCard.swift:382-395]` |
| `art` | the feed row's cover image, fitted in the window; see 6.8 | `[code S/ExplorePagerCard.swift:89-106, :118-160]` |
| `credit` | nothing: no frame prints this zone, so no tap opens it. "Photo · <venue>" is a line in the panel's text table. The venue prints under `source` | `[code S/TradingCard.swift:3244]` |
| `move` (price) | the feed row's amount, and the phrase | `[code S/TradingCard.swift:3245]` |
| `move2` | the clock, only when the row has an end time. The place prints under `location`; the compact body alone prints the place under the key `move2` | `[code S/TradingCard.swift:907-924, :1160; S/CardCompact.swift:391-396]` |
| `flavor` | the feed row's `facts` text less anything a spec prints, so on asks only: a live lot's `facts` is "No reserve", which the state mark owns, or empty. On Creature, Stages and Arcane the listing's claims (seller, title, cylinders) print beside it under their own keys. Only the zone's panel falls back to the location | `[code S/TradingCard.swift:482-491, :1081, :1781, :2424, :3254]` |
| `location` | the feed row's `location` (asks only; a live lot's is nil) | `[code S/ExploreFeed.swift:188, :210]` |
| `source` | the feed row's source: the venue's mark, or its name when no mark is known. On House an ask also prints how long ago it was posted or first seen; on House and Tech the qualifiers read from the listing can print under the same key | `[code S/CardMarks.swift:296-308; S/TradingCard.swift:2288-2295, :2899-2911]` |
| `make` | the feed row's make. The mark is the one `vehicle_identity_artwork_batch` returns when it manages the car's artwork; otherwise a wordmark that ships in the app (34, picked by make and model year); otherwise the name as text. Battle prints it as text | `[code S/CardMarks.swift:310-318; S/MakeIdentityView.swift:42-68; S/TradingCard.swift:1471]` |
| `type` (Arcane) | "Vehicle — <make>" | `[code S/TradingCard.swift:3263]` |
| `mana` (Arcane) | the model year in two digits | `[code S/TradingCard.swift:2353-2357]` |
| `cost` (Battle) | a gem with no figure, drawn only at the size that prints `figure`. The year shows in its panel | `[code S/TradingCard.swift:1345, :1403-1418, :3260]` |
| `imprint` | the notice that ships in the app, "Card design © 2026 NUKE LTD"; the strip itself prints "NUKE" and "Digital design". `card_print_credit` is called only when this zone's panel opens, or for a card with a copy id, which only the debug host sets. On the slab's full label the zone prints "ID", the first eight characters of the vehicle id and a barcode of them | `[code S/CardPrintImprint.swift:40; S/TradingCard.swift:586-589, :662-664, :2567, :2583-2594]` |

The print-credit reader returns the design row (`card_design_imprints`: issuer mark NUKE, rights holder NUKE LTD, publication year 2026, one row per frame) always, and the copy, edition and serial columns only for an exact, issued, non-withdrawn copy `[reg functions/card_print_credit.sql:27-47]`. The three print tables (`private.card_print_editions`, `card_print_runs`, `card_print_copies`) held 0 rows at 23:03 AST `[reg index.md section 5]`, so no card can print a serial today.

### 6.8 The art window: which photo, how it is placed, when a photo is refused

No reader returns "the card's photo". The phone chooses it. `vehicle_card_images`, which the layer rows name as the art's driver, is called only by the web (`nuke_frontend/src/services/vehicleCardImages.ts`, `supabase/functions/feed-query/index.ts`); no Swift calls it `[git grep]`.

| Step | What |
|---|---|
| Source rows, page one | The feed row's cover: board slot 8 for a lot (`LiveAuction.imageUrl`), the ask row's image for an ask `[code S/LiveBoard.swift:44, :108; S/ExploreFeed.swift:186]`. Slot 8 is `vehicles.primary_image_url`. The live sync sets it to the picture on the auction page each time it writes the lot, and keeps the old value when the page gives none `[code supabase/functions/sync-live-auctions/index.ts:1212]`. It is a column of the vehicle, so another writer can change it between syncs. The Swift comment: "Anchor page one to the current offer. The vehicle gallery may include another sale or owner." `[code S/ExplorePagerCard.swift:1180-1182]` |
| Source rows, measured art | `vehicle_images` (one row per image; key `id`, FK `vehicle_id`): `image_url`, `bbox` (x1, y1, x2, y2, each 0 to 1), `pixel_width`, `pixel_height`, `people_present`, `view_class`, `shot_type`, `is_sensitive`, `is_primary`, `position`, `created_at`. The measurement columns are written by `scripts/card-art/detect-vehicle-frame.py`, run by hand: no scheduled job, GitHub Actions job or database function writes them. Almost nothing is measured: at 05:20 AST on 2026-12-31, 1 of 15,910 photos of 437 live lots (up to 40 a lot) and 5 of 5,981 photos of 400 asks had been. |
| Reader | a direct table read, not an RPC: `vehicle_images` when signed in, `vehicle_images_public` when not `[code S/VehicleImageLoader.swift:57]`. Filters: `vehicle_image_gallery_eligible = true`, not a document, not a duplicate, not superseded, `image_url` not null, `is_sensitive` not true, `shot_type = 'whole_vehicle'`, `people_present = false`; order `is_primary` first, then `position`, then `created_at`; limit 12. Cached 300 s for a visitor, not cached when signed in `[code S/CardArtGate.swift:195-222; S/VehicleDetailView.swift:101-107]`. |
| Swift | `CardArtGate.judge` (a verdict per photo) and `CardArtGate.choose` (the best one) `[code S/CardArtGate.swift:62-119]`. |
| Zone or layer | zone `art`: the `art` window layer of every frame, with the foil layer over it (8.7, [zone-rules.md](zone-rules.md)). |

**Whether a row is shown in the Cars tab at all** is the first gate, and it is Swift `[code S/ExploreFeed.swift:107-130]`: the cover must be an https URL with a host and a file name, not `.html`, `.htm` or `.pdf`, and not the listing link itself. A cover stored under another vehicle's key is refused, except on a Bring a Trailer lot whose board id was resolved to a canonical vehicle. It also refuses a URL that carries a user name or password, a row with no title or titled "classified listing", a row whose make is "Parts and Automobilia", and a subject that contains "sunglasses" or ends in "engine cover" `[:107-139]`. The comment: "No gallery substitution: an image from another sale is not this offer's cover."

**How the photo is placed** `[code S/ExplorePagerCard.swift:118-160; S/CardArtGate.swift:165-172]`: fitted on both axes inside the art opening and never enlarged past one point per pixel (`scale = min(1, opening.width / pixels.width, opening.height / pixels.height)`); the frame's stock shows around it. The file's header: "A gate crop describes source composition, not permission to zoom the fetched bitmap." This is the one-across card. A grid cell draws the photo at width 600, also whole on the stock while `photo_fit` is `fit`, with no limit of one point per pixel `[code S/ExploreBrowseGrid.swift:334-342; S/DesignSystem.swift:508-590]`.

| What the window shows | When |
|---|---|
| the photo, fitted on the stock | the image loaded |
| a shimmer | loading |
| symbol `car.side`; "Photo unavailable" is read aloud, not printed | no URL. In the Cars tab page one always has one, because a row without an https cover is dropped first |
| symbol `photo.badge.exclamationmark`; "Photo unavailable" is read aloud on the one-across card and printed in a grid cell | the load failed |

`card_zone_doctrine.photo_fit` on the `art` row (`fit` today) sets one value, whether the photo is shown whole; the ground around it is the frame's stock whatever the row says `[code S/CardDoctrine.swift:404-409]`. It is the one doctrine column besides the rank that can change a print, and today it can change only the grid cells: the one-across card always fits the whole photo `[code S/ExplorePagerCard.swift:119-158]`, and the slab sets it to whole itself `[code S/TradingCard.swift:2712]`.

**The gate** `[code S/CardArtGate.swift:62-101]`. A photo is rejected, with the reason kept, when:

| Reason | Test |
|---|---|
| "not measured" | `people_present`, `shot_type`, `pixel_width` or `pixel_height` is null. The header: "people_present NULL is not 'no people'" |
| "people in frame" | `people_present` is true |
| "no vehicle in frame", "detail shot", "vehicle cut by the frame edge" | `shot_type` is `no_vehicle`, `detail`, `partial_vehicle` |
| "no vehicle box" | `bbox` missing, inverted or outside 0 to 1 |
| "vehicle touches the frame edge" | the box is within 1% of any edge |
| "too little resolution for the window" | the crop, `fill` or `fit`, is under 480 source pixels wide `[:90, :98]` |
| "no pixel size" | a stored width or height of 0 |

An eligible photo gets a treatment: `fill` when a 1:1 crop around the vehicle box plus a 6% margin fits inside the photo, else `fit`. `choose` ranks eligible photos by: enough resolution at the size the phone decodes (request width 1080, decode limit 1280), then `fill` before `fit`, then view (front three-quarter, rear three-quarter, unknown, front or rear, side), then gallery order `[code S/CardArtGate.swift:19-31, :107-122]`. The treatment and the crop only rank the candidates. The card draws neither: `CardArtPhoto` (`S/CardPrintImprint.swift:357-428`), the one view that would, is used nowhere in the app or its tests.

**Where the gate's choice is used** `[code S/ExplorePagerCard.swift:89-106, :1183-1204]`:

- Page one: only when the card is drawn as the slab (`displayFrame == .graded`) and the listing has no usable cover. Then the phone reads the 12 candidates, takes the gate's pick, loads it, and uses it only if the delivered pixels have the measured shape within 2 pixels (`matchesMeasurement`).
- Page two onward (after the first swipe loads the reel): the gate's pick among photos not already shown comes next, then the gallery in its own order; sensitive photos are left out.
- On every other card, page one is the listing's cover, fitted, whatever the gate would say about it.
- In the Cars tab the first case cannot happen: a row without an https cover is dropped before the feed is built. So page one is always the listing's cover, and on page two onward the gate has a pick only for a measured photo, which is almost none today.

The zone gate's `art` check asks the same two questions in SQL (`art_frame_not_read`, `whole_vehicle_photo_without_people`), and no client calls it (8.9, [zone-rules.md](zone-rules.md)).

---
