# Backend: cabinets, the slab, card numbers, the county sheet and claims

A car's case is the cabinet number on its newest cohort row, and the slab is decided on the phone with no rule row behind it. When the board was read, 521 live lots sat in a case and 3,129 did not, because the cohort fold scores only the Bring a Trailer board and classified asks. The card number is the car's order of arrival within its make and model text, not a production number. This sheet also gives how the county sheet's figures are computed, and which seller's claims reach the card and when they are withdrawn.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:34 AST, and again on 2026-12-31, 05:01 to 05:54 AST, where the text gives that date. The registry dump's times and the labels are in [README.md](README.md).

## 9. Cabinets and the cases board; the slab; card numbers; the county sheet; claims

### 9.1 Cabinets and the cases board

| Step | What |
|---|---|
| Source rows | The raw newest `vehicle_card_cohort.cabinet` per vehicle. Live lots: `auction_events` with `duplicate_of IS NULL`, an end between now and now + 30 days, on a public, undeleted vehicle. Asks: `classified_asks_live` with `seen_at >= now - p_hours` (clamped 1 to 2160) and `live_until > now`. Labels: `card_dress_tiers` `[reg functions/card_cabinets_count.sql:8-36]`. |
| Fold | `card_cabinet_board_keep()`; cron job 1020 `card-cabinet-board`, `2-59/15 * * * *`, `statement_timeout 60s`. It rewrites the six rows from `card_cabinets_count(720, NULL)`, then strips ids of vehicles that are no longer public `[reg functions/card_cabinet_board_keep.sql:6-22]`. The trigger `card_face_fold_forget` also removes an id the moment its vehicle goes private or is deleted. |
| Stored row | `card_cabinet_board`: `cabinet`, `cabinet_label`, `tier_key`, `asks`, `live_ids uuid[]`, `as_of`. There is no `live` column; the reader returns `cardinality(live_ids)` `[live 23:34]`. |
| Reader | `card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL)`: with the default arguments it returns the board rows whose `as_of` is within 50 minutes, cabinet 0 last; otherwise, or when the board is older, it counts for itself with `card_cabinets_count` (15 s timeout) `[reg functions/card_cabinets.sql:9-17]`. |
| Swift field | `CardCabinet` (`cabinet`, `cabinet_label`, `tier_key`, `live`, `asks`, `live_ids`). Read with a 2 s budget; on a slow or failed read the phone uses the last answer it kept, believed for 24 hours `[code S/CardCabinets.swift:34-59, :68-97]`. |
| Surface | The cases menu in the Cars tab: the walk is cabinet 1, 2, 3, 4, 5, then 0 `[code S/CardCabinets.swift:64]`. Asks of a case are fetched with `classified_ask_board(..., p_cabinet)`; live lots of a case are the feed's lots whose id is in that cabinet's `live_ids` `[code S/CardCabinets.swift:128-131; S/CapturedListings.swift:607-626]`. |

A car's cabinet is the dress tier's cabinet number (3.4, [cohort-score.md](cohort-score.md)). Cabinet 0, "Not shelved yet", is every live lot or ask with no cohort row.

The board at 05:51 AST on 2026-12-31 (`as_of` 09:47 UTC):

| Cabinet | Label | Tier | Asks | Live lot ids |
|---|---|---|---|---|
| 1 | Top case | grail | 8 | 0 |
| 2 | Premium case | premium | 311 | 6 |
| 3 | Foil case | foil | 4,437 | 71 |
| 4 | Open shelf | standard | 16,832 | 209 |
| 5 | Commons | plain | 58,110 | 235 |
| 0 | Not shelved yet | | 552 | 3,129 |

Summed from those rows: 521 live lots sit in a case and 3,129 do not. The population is the board's own: every `auction_events` lot closing within 30 days on a public vehicle, at any house. The cohort fold scores only the Bring a Trailer board and classified asks (3.1, [cohort-score.md](cohort-score.md)), so a lot of another house sits in cabinet 0 unless its vehicle already has a cohort row from an ask or an earlier lot. Of the 521 shelved lots, 499 were Bring a Trailer's and 22 Mecum's (05:54 AST on 2026-12-31). The registry's read at 23:01 AST (board `as_of` 02:47 UTC) had 3,131 live ids and 854 asks in cabinet 0 `[reg rows/card_cabinet_board.json, 23:01]`.

Decided on the phone:

- A live lot in no cabinet's ids is filed in cabinet 0 `[code S/CardCabinets.swift:128-131]`.
- When cabinet 0 holds nothing at all in the read, no lot and no ask, and the feed holds unshelved lots, the phone counts them into it so the walk reaches them `[code S/CardCabinets.swift:135-142]`.
- A cases menu up to 24 hours old is shown when the server is slow `[code S/CardCabinets.swift:34-59]`.

Two readers of "which case is this car in" use different rows: the cases board and the `p_cabinet` filter use the raw newest cohort row; the card's own set mark uses the row only when its production inputs are current (3.7, [cohort-score.md](cohort-score.md)).

### 9.2 The slab (the graded case)

The slab is not a tier and has no rule row. **The phone decides it**, in `CardShowcase.select` `[code S/CardShowcase.swift:18-49]`. A lot earns it only when every one of these holds:

| Test | Input |
|---|---|
| live, status known, lot id equals the vehicle id, an https link | feed row |
| `endsAt > now` and `ingestedAt <= now` | feed row |
| `face.frameKey == "tech"` | `vehicle_card_face` |
| a cohort row for this vehicle with `as_of >= ingestedAt` and within 48 hours | `card_cohort` |
| `points.identity == "resolved"`, `points.engagement == "top_quartile"`, `points.condition != "witnessed_bottom"` | `card_cohort.points` |
| an engagement row with `watchers > 0`, a `page_basis` starting "the live listing's page", both read stamps after ingest, not in the future, the older within 48 hours | `card_lot_engagement_read` |
| `bidders >= 2`, `bids >= bidders`, `comments > 0` | same |
| cabinet 1 with tier `grail`; or cabinet 2 with tier `premium` and a production tier of rare, ultra, grail or one-off | `card_cohort`, `vehicle_card_foil` |

The phone asks for the cohort and engagement rows for this test only when the lot is live and its frame is `tech` `[code S/ExplorePagerCard.swift:464-476]`.

The label prints UNGRADED because no Swift sets `TradingCardPrint.grade` `[code S/TradingCard.swift:376-379, :2558, :2638]`. Activating a formula alone would change nothing on the card: the reader `nuke_vehicle_grade_read(p_vehicle_id)` exists in production and no client calls it, and the one formula row is a draft (`nuke_grade/v1-draft`, 05:11 AST on 2026-12-31). One line of the slab's label is the cabinet label in capitals, or "FRAME PREVIEW" when the slab was put on by hand `[code S/TradingCard.swift:2573]`. The card's frame picker is one setting for the whole app (`nuke.card.frame.v2`), not behind a debug flag: picking the slab puts every card in it, and the rule above runs only while the picker is on "By rule" `[code S/ExplorePagerCard.swift:337-340, :1053-1062; S/ExploreBrowseGrid.swift:321-327]`.

### 9.3 Card numbers

| Step | What |
|---|---|
| Source rows | `vehicles`: `id`, `created_at`, `make`, `model`, `deleted_at`. |
| Writer | `card_numbers_run(p_batch integer DEFAULT 5000)`; cron job 820 `card-numbers`, `3-59/5 * * * *`, called with 500, `statement_timeout 45s`, `lock_timeout 5s` `[live 23:28]`. Advisory lock. It walks `vehicles` in `(created_at, id)` order past the watermark in `card_number_state` `[reg functions/card_numbers_run.sql:13-27]`. `vehicle_label_contact_repair(uuid[])` also writes both tables (service role, run by hand). |
| Rule | `make_key`, `model_key` = the lowercased, trimmed make and model text (null for a deleted vehicle). `n = family total + row_number() OVER (PARTITION BY make_key, model_key ORDER BY created_at, id)` `[:19-21, :35-40]`. |
| Stored rows | `vehicle_card_numbers (vehicle_id, make_key, model_key, n, numbered_at)`, inserted `ON CONFLICT (vehicle_id) DO NOTHING`; `card_number_families (make_key, model_key, total)`, `total = greatest(old, new)` `[:41-49]`. The face fold copies `card_make_key`, `card_model_key`, `card_n` onto its row. |
| Reader | `vehicle_card_face`: `card_no` = the car's `n`; `card_total` = the family's current `total`; both only when `card_number_state.caught_up_at IS NOT NULL` `[reg functions/vehicle_card_face.sql:18, :23-24]`. |
| Swift field | `cardNo`, `cardTotal`; `cardNumber` "n/t" only when `n > 0` and `t >= n` `[code S/TradingCard.swift:120-124]`. |
| Zone | `set`: at full size the six printed frames print "Catalogue #<n>", with the production line after it when there is one. On Creature, Battle, Stages and Arcane the number drops when the two do not fit on one line. With no number the line reads "Catalogue", or the production line alone `[code S/TradingCard.swift:2869-2884]`. The panel prints "Catalogue n/t" `[:3257-3259]`. The slab uses the `set` zone for its grade box and prints no number `[:2549-2564, :2629-2647]`. The compact body holds code for "n/t" `[code S/CardCompact.swift:444]` and cannot print it with today's rows: `set` has rank 7, which only the full size prints. The Swift comment: "Never present the growing catalogue as a production run". |

What the body means for a number `[reading]`:

- A number is the car's arrival order in Nuke among cars with the same make and model text. It is a catalogue number, not a production number.
- `card_numbers_run` never changes a number once written (`DO NOTHING`). `vehicle_label_contact_repair(uuid[])` can: when a car's make or model text held a phone number or an email address, it gives the car the next number of its corrected family, or deletes the number when make or model is then blank `[code supabase/migrations/20261230013500_*.sql:192-213]`. The total grows as cars arrive, so "58/102" becomes "58/103".
- The keys are raw text, not canonical ids: "Mercedes-Benz 280SL" (699 cars) and "Mercedes-Benz 280 SL" (97) are different families (05:01 AST on 2026-12-31).
- A car whose make or model was blank, or that was deleted, when the walk passed it gets no number, and the walk does not come back for it.

State at 05:51 AST on 2026-12-31: `numbered` 1,770,207; `caught_up_at` 2026-12-09T03:35Z; `last_run_at` 09:48Z; watermark 09:45:21Z. `numbered` counts vehicles walked `[reg functions/card_numbers_run.sql:53]`, not numbers given: `vehicle_card_numbers` holds about 1,369,111 rows (planner estimate).

### 9.4 The county sheet

| Step | What |
|---|---|
| Source rows | `vehicle_location_observations` (`vehicle_id`, `county_fips`, `county_name`, `region_code`, `postal_code`, `source_platform`, `source_type`, `confidence`, `observed_at`); `auction_events` (sold lots); the newest `vehicle_card_cohort.listing_kind`. |
| Folds | `card_county_home_refresh(1000, false)`: one home county per vehicle into `card_county_vehicle_home`. It seeds vehicles with a cohort row in the last 24 hours (7 days in the run of the 00:xx UTC hour) and re-probes rows older than 7 days `[reg functions/card_county_home_refresh.sql:63, :95]`. `card_county_fold_run(p_budget_ms)`: cron job 839 `card-county-fold`, `9 * * * *`, called with 30000, `statement_timeout 55s`. It refolds counties whose all-makes row is missing or older than **24 hours**, 150 counties a run in chunks of 25, deleting and re-inserting each county's rows `[reg functions/card_county_fold_run.sql:19-24, :55, :74, :89-93, :143-149]`. |
| Triggers | `trg_sync_card_county_vehicle_home_attrs` (AFTER UPDATE OF `make`, `is_public`, `deleted_at`, `status` ON `vehicles`) and `trg_sync_card_county_vehicle_home_del` (AFTER DELETE): keep `make_key` and `is_public_active` on the home row `[reg index.md section 3; functions/sync_card_county_vehicle_home_attrs.sql:8-23]`. |
| Stored rows | `card_county_stats (county_fips, make_key, located, sold_12m, sold_p25, sold_p50, sold_p75, live_now, asks_now, zips, folded_at, run_id)`; `make_key = ''` is every make; `zips` only on that row. |
| Reader | `card_county(p_vehicle_id uuid)` -> jsonb with keys `vehicle_id`, `county_fips`, `county_name`, `region_code`, `zip`, `located_by`, `located_kind`, `located_at`, `make`, `all_makes`, `same_make` `[reg functions/card_county.sql:21-35]`. |
| Swift field | decoded in `S/CardCounty.swift:10-60`. |
| Surface | the sheet the `location` zone opens: the county outline, ZIPs shaded by located cars, and a table of Cars located, Sold 12 months, Median sale, Middle half, Live now and For sale now, for every make and for the car's make; above it, when the card's amount is in US dollars, a band that sets the amount against the county's sales `[code S/CardCounty.swift:137-225]`. The compact card's location label uses zone key `move2` and never opens this sheet `[code S/CardCompact.swift:392; S/CardMarks.swift:55]`. |

How the home is chosen `[reg functions/card_county.sql:11-19]`: a location observation with a five-digit county code, `confidence >= 0.5` and `source_type <> 'sighting'`; a listing's own place before a photo's GPS (`ORDER BY (source_type = 'exif')`), then the newest. A ZIP is taken only from a non-EXIF row: "a photo's GPS gives the county only, never its ZIP".

How each stat is computed `[reg functions/card_county_fold_run.sql:96-149]`:

| Stat | Rule |
|---|---|
| `located` | public, active vehicles whose home is the county |
| `sold_12m`, `sold_p25/p50/p75` | their `auction_events` rows with `outcome = 'sold'`, `gross_price > 0`, `duplicate_of IS NULL`, ended in the last 365 days, `lot_category` null, car or motorcycle; `percentile_cont` of `gross_price`, rounded |
| `live_now`, `asks_now` | located vehicles whose **newest cohort row** has `listing_kind` `live` or `ask` |
| `zips` | located cars per ZIP, all-makes row only |

The phone picks which sold band to print: the same make's when it has 5 or more sales, else every make's when that has 5 or more `[code S/CardCounty.swift:50-56]`.

`[reading]` `live_now` and `asks_now` have no test that the lot is still open. A cohort row is never withdrawn when a lot ends, so a car whose last scored state was a live lot keeps counting as "Live now". The same holds for `asks_now`. In a sample by primary key of 3,000 located cars at 05:22 AST on 2026-12-31, 66 counted as "Live now" and 8 of them had a lot still open; 2,934 counted as "For sale now" and 979 of them were still open asks.

### 9.5 Claims: what the listing says

| Step | What |
|---|---|
| Source rows | `vehicle_observations` with `kind = 'listing'`: `structured_data`, `content_text`, `extraction_method`, `extraction_metadata`, `source_url`, `observed_at`, `ingested_at`, `is_superseded`, and `confidence_score`, which becomes the trust; the rule table `vehicle_observation_private_shapes`. For eBay search rows also `vehicle_events.metadata`. |
| Writer | `card_claims_run(p_batch integer DEFAULT 10000)`; cron job 826 `card-claims`, `*/4 * * * *`, called with 5000, `statement_timeout 45s` `[live 23:28]`. Advisory lock. It walks listing observations past `(watermark_at, watermark_id)` that were ingested at least 2 minutes ago `[reg functions/card_claims_run.sql:20, :30-47]`. |
| Stored row | `vehicle_card_claims`, one row per vehicle: `observation_id`, `source_url`, `observed_at`, `trust`, `cylinders`, `condition`, `engine_text`, `engine_text_liters`, `title_status`, `seller_type`, `folded_at`, `checked_at`. About 72,953 rows (planner estimate, 05:27 AST on 2026-12-31). |
| Trigger | `trg_log_vehicle_card_claims_removal` (AFTER DELETE, per statement) records each removed vehicle in `vehicle_card_claims_removals`, which the face fold reads as a signal `[reg index.md section 3; functions/log_vehicle_card_claims_removal.sql:8-11]`. |
| Reader | none of its own. The face fold and `vehicle_card_face_live` join it; `classified_ask_finds` names it. |
| Swift field | through `vehicle_card_face`: `cylinders`, `condition`, `engineText`, `titleStatus`, `sellerType`, `claimObservationId`, `claimURL`, `claimAt`, `claimTrust`. |
| Zone | `seller`, `title`, `cylinders`, and the Cond, Engine and Title specs. Not `flavor`: it prints the feed row's own `facts` text (6.7, [face-fold.md](face-fold.md)). |

Every claim comes only from observations whose `extraction_method` is `html_parse`, `ebay_browse_api_v1` or `ebay_browse_search_v1` `[:149]`. What is taken from one `[reg functions/card_claims_run.sql:108-153]`:

| Claim | Source |
|---|---|
| `cylinders` | `structured_data.cylinders` when a number 1 to 16; else eBay's "Number of Cylinders" |
| `title_status` | eBay's "Vehicle Title", 2 to 60 characters, except unspecified, n/a, na, none, --; eBay item rows only |
| `seller_type` | eBay's "For Sale By", 2 to 40 characters, with the same exceptions; eBay item rows only |
| `condition` | eBay search rows: the page's condition when it is new, certified pre-owned, or for parts or not working; eBay item rows: the raw condition mapped to those three; `html_parse` rows: `structured_data.condition` when it is new, like new, excellent, good, fair or salvage |
| `engine_text`, `engine_text_liters` | `card_listing_engine_phrase(text, model)` |

Which observation wins, per vehicle `[:154-185]`: the richest (score `2 x cylinders + condition + 2 x engine + title + seller`), then the newest `observed_at`. An existing claim is replaced only by a richer one, or an equally rich one that is not older. Superseded observations, observations with no vehicle and private shapes are excluded.

Withdrawal `[:86-97]`: each run re-checks the 100 claims checked longest ago and deletes a claim whose observation was superseded or moved to another vehicle. The delete fires the removal trigger, and the face is refolded.

Every claim is a seller's word. It carries its observation id, URL, date and trust to the card, and it never moves the dress score: condition points come only from `vehicle_condition_scores` (3.3, [cohort-score.md](cohort-score.md)).

State at 05:44 AST on 2026-12-31: `walked` 1,087,185; `folded` 122,797; `caught_up_at` 2026-12-03T10:44Z; `last_run_at` 09:44Z; watermark 09:42:00Z.

---
