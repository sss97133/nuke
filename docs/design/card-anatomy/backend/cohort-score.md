# Backend: the cohort score, the case and the frame

Six axes give a car points, and the total picks its case, its list of frames and its foil parallel. Only lots on the Bring a Trailer board and asks are scored, by a job that runs hourly; a car with no current cohort row gets its frame from a hash of its id. The highest possible total is 14 for a live lot and 13 for an ask, and a total of 8 and up is the Top case. This sheet holds the exact condition and points of every case on every axis, the frame pick, what makes a car re-score, and the gate that can hide a stored score from the card.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:29 AST; rule rows at 23:01 AST. The function bodies' time and the labels are in [README.md](README.md).

## 3. The cohort score: six axes -> points -> case, frame, parallel

### 3.1 The chain

| Step | What |
|---|---|
| Source rows | Live lots: every element of `market_pulse_live()->'auctions'` (slot 0 id, slot 4 bid, slot 13 band median, slot 16 band sales count). Asks: `classified_asks_live` rows with `seen_at > now - 720 hours AND live_until > now` that are "dirty" (3.6). Then `vehicles` (year, make, model, `canonical_body_style`; `deleted_at IS NULL`), `auction_events_canonical` (watchers), `vehicle_card_scarcity` (rarity), `vehicle_condition_scores` (condition). |
| Rule rows | `card_market_price_quantiles` (newest row), `card_price_points` (13 buckets), `card_dress_points` (26 rows), `card_dress_tiers` (5 rows). |
| Writer | `card_cohort_fold_run(p_asks integer DEFAULT 1500)`; cron job 835 `card-cohort-fold`, `7 * * * *`, called with 3000, `statement_timeout 50s` `[live 23:28]`. Advisory lock: a second caller returns `{'skipped':'locked'}` `[reg functions/card_cohort_fold_run.sql:14]`. Returns `{live, asks, written, quantiles_as_of, ms}` `[:246-247]`. |
| Stored row | `vehicle_card_cohort`, one row per vehicle per `as_of`, append-only: `listing_kind`, `price`, `price_basis`, `price_bucket`, `market_quantiles`, `decade`, `body`, `cohort_key`, `cohort_label`, `produced`, `rarity_tier`, `production_url`, `watchers`, `engagement_case`, `condition_case`, `identity_case`, `points` jsonb, `points_total`, `dress_tier`, `cabinet`, `frame_key`, `parallel_tier`, `own_price`, `own_price_basis` `[:235-243]`. About 382,150 rows (the catalog's estimate, 04:58 AST on 2026-12-31). |
| Readers | `card_cohort(p_vehicle_ids)`, `vehicle_card_face` (frame) and `vehicle_card_foil` (parallel) all read through `card_cohorts_with_current_production` (3.7). `classified_ask_finds` (its `p_cabinet` filter) and `card_cabinets_count` read the raw newest row instead `[live 23:29; reg functions/card_cabinets_count.sql:8-11]`. The raw table is also read by `card_cohort` itself (for `set_since`), `card_zone_readiness`, `card_county_fold_run`, `card_county_home_refresh`, `card_face_fold_run`, `assay_card_face_live_folds` and the view `card_production_demand`. |
| Swift field | `CardCohort`: `vehicleId`, `cohortKey`, `cohortLabel`, `cabinet`, `cabinetLabel`, `dressTier`, `pointsTotal`, `points` (each axis's `case` only), `asOf` `[code S/CardDoctrine.swift:415-434]`. Not decoded: `price`, `price_basis`, `frame_key`, `parallel_key`, `rarity_tier`, `produced`, `production_url`, `set_since`. |
| Zone or layer | The frame of the whole card (through `vehicle_card_face.frame_key`); the foil parallel (through `vehicle_card_foil.parallel_key`); the set mark, which prints the cabinet number in a chamfered badge `[code S/CardPrintKit.swift:235-260]`; the slab test (section 9.2, [cabinets-slab-numbers-claims.md](cabinets-slab-numbers-claims.md)). `cohortLabel`, `cohortKey` and `pointsTotal` are decoded and never printed `[code S/CardDoctrine.swift:413-434; no other use in the folder]`. |

Only lots on the Bring a Trailer board and asks are scored. A lot at another house gets no cohort row unless the same car is also on the Bring a Trailer board or in `classified_asks_live` `[reading of :43-55]`: 7 of 1,388 such lots had one at 04:56 AST on 2026-12-31, and all 7 cars were also on the Bring a Trailer board.

### 3.2 The price that is scored is not the price on the card

`[reg functions/card_cohort_fold_run.sql:43-55, :76-81]`

| Kind | `price` (scored and bucketed) | `price_basis` |
|---|---|---|
| live, band median present and resting on 5 or more sales | the band median (model 31's `predicted_hammer`) | `'market_pulse_live band_p50 (<n> similar sales)'` |
| live, otherwise, bid > 0 | the current bid | `'market_pulse_live current_bid'` |
| live, no bid | NULL | `'none'` |
| ask | `classified_asks_live.current_price` | `'classified_asks_live current_price (<platform>)'`, or `'none'` when the price is NULL |

So a live lot with a band is scored on what similar cars sold for, not on its bid.

The price bucket is the `card_price_points` row with `price >= lo AND (hi IS NULL OR price < hi)` `[:179]`: `u5k` "Under $5k", `k5_10`, `k10_15`, `k15_20`, `k20_30`, `k30_50`, `k50_75`, `k75_100`, `k100_150`, `k150_250`, `k250_500`, `k500_1m`, `m1_plus` "$1M+" `[reg rows/card_price_points.json, 23:01]`.

### 3.3 The six axes: exact conditions

Points are looked up by inner joins on `card_dress_points (axis, case_key)` `[:200-205]`. A case with no row would drop the car from the run `[reading]`.

**Price** `[:166-169]`. Thresholds are the newest `card_market_price_quantiles` row. Read at 23:01 AST: `as_of` 2026-12-30T12:07:00Z, n 473,746 sold cars (one price each: the first non-zero of sale price, winning bid, high bid, Bring a Trailer sold price, asking price and current value), p50 25,000, p75 50,600, p90 99,000, p97 211,200, p99 440,000 `[reg rows/card_market_price_quantiles.json]`. The view does not check or convert currency, so US dollars is an assumption.

| Case | Points | Condition | With the newest row |
|---|---|---|---|
| `no_price` | 0 | `price IS NULL` | |
| `below_p50` | 0 | `price < p50` | under 25,000 |
| `p50_p75` | 1 | `price >= p50` | 25,000 to under 50,600 |
| `p75_p90` | 2 | `price >= p75` | 50,600 to under 99,000 |
| `p90_p97` | 3 | `price >= p90` | 99,000 to under 211,200 |
| `p97_p99` | 4 | `price >= p97` | 211,200 to under 440,000 |
| `p99_plus` | 5 | `price >= p99` | 440,000 and up |

The same job adds a new quantile row when the newest is over a day old; the earlier rows stay, and each cohort row names the one it was scored against (`market_quantiles`): `percentile_disc(ARRAY[0.5,0.75,0.9,0.97,0.99])` over `clean_vehicle_prices WHERE is_sold AND best_price > 0` `[:21-30]`. `clean_vehicle_prices` is a materialized view refreshed by job 147, `45 1-23/6 * * *` `[live 23:28]`. 26 quantile rows exist, the oldest from 2026-12-04 `[reg rows/card_market_price_quantiles.json]`.

**Age** `[:170-172]`. Input: `vehicles.year`.

| Case | Points | Condition |
|---|---|---|
| `pre_1975` | 2 | `year < 1975` |
| `classic_25` | 1 | `extract(year FROM now) - year >= 25` (and year 1975 or later) |
| `under_25` | 0 | otherwise, or `year IS NULL` |

**Rarity** `[:126-154, :173]`. Input: `vehicle_card_scarcity(chunk)`, 200 ids a read, asked only for vehicles that match a reviewed production scope. Case = `coalesce(tier, 'unrated')`.

| Case | Points | Cited production count |
|---|---|---|
| `one_off` | 5 | 1 |
| `grail` | 4 | 2 to 99 |
| `ultra` | 3 | 100 to 999 |
| `rare` | 2 | 1,000 to 9,999 |
| `uncommon` | 1 | 10,000 to 99,999 |
| `common` | 0 | 100,000 and up |
| `unrated` | 0 | no selected production row |

**Condition** `[:156-160, :174-176]`. Input: the newest `vehicle_condition_scores.percentile_within_ymm` for the vehicle, by `computed_at`. The listing's claims (`vehicle_card_claims.condition`) are not an input. The basis text the fold stores on the row is `'vehicle_condition_scores (photo readings); seller claims excluded'` `[:195]`; the fold does not test how a score was made (see below the table).

| Case | Points | Condition |
|---|---|---|
| `witnessed_top` | 1 | percentile >= 75 |
| `witnessed_bottom` | -2 | percentile <= 25 |
| `not_witnessed` | 0 | no row, a row with no percentile (1,574 of the 1,577 rows), or between 25 and 75 |

`vehicle_condition_scores` holds about 1,577 rows in all (catalog estimate) `[live 23:29]`. No SQL function writes it `[live 23:29]`. In the repository, three edge functions name it (`compute-vehicle-valuation`, `nlq-sql`, `extract-bonhams`) and one writes it: `extract-bonhams` upserts **a seller's own 100-point assessment** as the vehicle's one row, with `computation_version = 'bonhams-mph-100pt-v1'` and `descriptor_summary.self_reported = true`, and sets no percentile `[code supabase/functions/extract-bonhams/index.ts:474-485; supabase/functions/extract-bonhams/lotPage.ts:736-752]`. The fold reads only `percentile_within_ymm` and tests neither `computation_version` nor how the score was made, so the words "photo readings; seller claims excluded" are a label the fold writes, not a test it runs `[reading]`. The percentile's writer is `yono/condition_spectrometer.py` (`save_condition_score`, lines 943-1000): the place of the car's score on a normal curve with the mean and spread of the same year, make and model (`condition_distributions`). It is NULL when the group has no stored distribution, which needs at least 3 scored cars, or no spread. The score behind it is summed from `image_condition_observations`. The script is started by hand or through the vision server; no GitHub Actions job or cron job names it. 3 rows carry a percentile, all computed on 2026-03-14 (UTC); none of those 3 cars is an ask or has a cohort row (04:57 AST on 2026-12-31), so the condition axis moves no card today.

**Engagement** `[:112-124, :183-186]`. Input: `nullif(watchers, 0)` of the vehicle's `auction_events_canonical` row with `source = 'bat'` that is open (`outcome = 'live'` or the end is in the future), newest end first. Only for live lots. The body's comment: "never vehicles.bat_watchers: a relisted car keeps its first listing's counts there".

| Case | Points | Condition |
|---|---|---|
| `none` | 0 | not a live lot, or no watcher count |
| `top_quartile` | 1 | `percent_rank() >= 0.75` |
| `bottom_quartile` | -1 | `percent_rank() <= 0.25` |
| `middle` | 0 | between |

The rank is `percent_rank() OVER (PARTITION BY kind, bucket_key, (watchers IS NULL) ORDER BY watchers)`: a lot is ranked only against the other live lots **in the same price bucket in the same run**. The quartile is relative to who else is on the board that hour, so a lot's case can change with no change in its own watchers. `[reading]` A lot alone in its bucket has `percent_rank` 0 and so reads `bottom_quartile`.

**Identity** `[:177]`.

| Case | Points | Condition |
|---|---|---|
| `unresolved` | -1 | an ask whose `classified_asks_live.family_id` is NULL |
| `resolved` | 0 | every live lot, and an ask with a family |

`[reading of the rule rows]` The highest possible total is 14 for a live lot (5 + 2 + 5 + 1 + 1 + 0) and 13 for an ask, which cannot earn engagement. The lowest is -3 for either kind.

Each axis is stored on the row as `points -> '<axis>' -> {case, points, basis}`; rarity also stores `url` `[:190-197]`.

### 3.4 Total -> case, frame list, parallel, ornament

`card_dress_tiers t WHERE t.min_points <= total ORDER BY t.min_points DESC LIMIT 1` `[:211-212]`. Rows `[reg rows/card_dress_tiers.json, 23:01]`:

| Total | `tier_key` | Cabinet | Label | Frames | `parallel_tier` -> parallel | Ornament |
|---|---|---|---|---|---|---|
| 8 and up | `grail` | 1 | Top case | `[tech]` | `ultra` -> Gold | `gold` |
| 6 to 7 | `premium` | 2 | Premium case | `[tech]` | `rare` -> Ink refractor | `bevel_metal` |
| 4 to 5 | `foil` | 3 | Foil case | `[stages, battle]` | `uncommon` -> Refractor | `bevel` |
| 2 to 3 | `standard` | 4 | Open shelf | `[house, creature]` | `common` -> Base | `keyline` |
| under 2 | `plain` | 5 | Commons | `[house]` | `plain` -> none | `none` |

`ornament` is read by nothing: no function body and no Swift names it.

The cohort (the car's set) is `cohort_key = concat_ws('|', bucket or 'no_price', decade or 'no_year', lower(body) or 'no_body')` and `cohort_label = concat_ws(' · ', bucket label or 'No price', decade, body)`, where decade is `(year / 10 * 10) || 's'` and body is `initcap(lower(canonical_body_style))` `[:164, :209, :215-216]`. Example of the shape, built from the rule rows and not from a cohort row that was read: `k20_30|1960s|coupe`, "$20–30k · 1960s · Coupe" (the `k20_30` label is "$20–30k" `[reg rows/card_price_points.json]`).

### 3.5 The frame pick

**Inside the tier's list** `[:208]`:

```sql
t.frames[1 + ((hashtext(lower(coalesce(p.make,'')) || '|' || split_part(lower(coalesce(p.model,'')), ' ', 1))::bigint & 2147483647)
              % cardinality(t.frames))::int]
```

Every car of one make and first model word gets the same frame within a tier. The result is stored as `vehicle_card_cohort.frame_key`.

**The reader** `[reg functions/vehicle_card_face.sql:40-54]`: `coalesce(cfr.key, b.key)`, where `cfr` is the `card_frames` row for the current cohort row's `frame_key` (not retired) and `b.key` is the fallback below. The body's comment: "The frame is the card's earned dress ... when it has one; the hash pick only for a car the cohort fold has not reached."

**The fallback, for a car with no current cohort row** `[reg functions/vehicle_card_face.sql:12-16, :29-33; vehicle_card_face_live.sql:13-18, :28, :154-156]`: frames with `retired_at IS NULL AND weight > 0`, ordered by key, with a running sum of `weight`; `h = hashtext(vehicle_id::text)::bigint & 2147483647`; the frame is the first whose running sum is greater than `h % total`. With the live `card_frames` rows `[reg rows/card_frames.json, 23:01]`:

| `h % 9` | Frame | Weight |
|---|---|---|
| 0, 1 | battle | 2 |
| 2, 3 | creature | 2 |
| 4 | house | 1 |
| 5, 6 | stages | 2 |
| 7, 8 | tech | 2 |

`arcane` has weight 0 and is never picked by rule. `graded` (the slab) has no row in `card_frames`, `card_frame_layers`, `card_frame_zones` or `card_design_imprints`.

**The phone** `[code S/TradingCard.swift:348-362]`:

```swift
let pin = ProcessInfo.processInfo.environment["NUKE_DEBUG_CARD_FRAME"] ?? pinned
if pin == classic { return nil }
if let f = TradingCardFrame(rawValue: pin) { return f }
if pin == rule, showcase { return .graded }
guard let frame = face?.frameKey.flatMap(TradingCardFrame.init(rawValue:)), frame != .graded else { return .house }
return frame
```

So: a pinned frame (stored under `nuke.card.frame.v2`, or the environment variable) replaces the rule; the slab is drawn when the phone's own showcase test passes; a nil face, a null or unknown key, or `graded` from the server falls back to `.house` `[code S/TradingCard.swift:348-362]`.

### 3.6 What makes a car re-score

A new row is written only when something differs from the vehicle's newest row `[:218-233]`: no previous row, or a different `cohort_key`, `dress_tier`, `price`, `points_total`, `watchers`, `engagement_case`, `produced`, `rarity_tier`, `production_url`, `identity_case`, `listing_kind` or `condition_case`. The body's comment: "a new watcher count or engagement case is a new row, even at the same score."

| Card | Reconsidered | So a new row lands when |
|---|---|---|
| Live lot on the Bring a Trailer board | every run, hourly; all of them are loaded `[:43-55]` | the bid moved (when the band has under 5 sales), a new model-31 row moved the median, the watcher count moved, the quartile moved, production evidence changed, the year crossed an age line, the band went above or below 5 sales, the condition case changed, a corrected year or body style moved its cohort, the listing changed from an ask to a live lot, or the daily quantiles or a rule row moved its points or case. A corrected make or model writes no row unless it changes the production evidence, because `frame_key` is not compared: the stored frame stays |
| Ask | only when "dirty" `[:58-93]`: no cohort row yet, or `current_price` differs from the last row's price, or the identity case changed, or the last row was not an ask, or the condition case changed. Never-folded first, then oldest row, then newest listing. At most `p_asks` a run (3000; the body clamps to 0..5000) | it had no row yet, or one of those four things changed |

`[reading]` What does **not** re-score an ask: a change to its production evidence, its year, its body style, its make or its model, a new day's market quantiles, or a change to a rule row. None is in the dirty test. So two asks at the same price can hold different points when they were scored on different days. See 3.7 for what that does to the card.

`[reading]` The age line moves on its own: `extract(year FROM now) - year >= 25` turns over each 1 January (UTC). Live lots pick it up within the hour. An ask does not until it is dirty for another reason.

### 3.7 The gate between the stored row and the card: `card_cohorts_with_current_production`

`[reg functions/card_cohorts_with_current_production.sql:6-27]`

It returns a vehicle's newest cohort row only when:

1. the vehicle is public, not deleted, not merged, and not a non-vehicle item, and
2. the row's `produced`, `rarity_tier` and `production_url` equal what `vehicle_card_scarcity` answers **now**.

When the production evidence has changed since the row was written, the row is hidden. Then:

- `card_cohort` returns no row: the set mark loses its cabinet number (it then prints the production tier's symbol, or an information icon when no tier is honoured), and the slab test fails.
- `vehicle_card_face` falls back to the id-hash frame `[reg functions/vehicle_card_face.sql:47]`.
- `vehicle_card_foil` falls back to the production tier for the parallel `[reg functions/vehicle_card_foil.sql:50]`.

A live lot heals at the next hourly run. `[reading]` An ask does not, because production is not in its dirty test (3.6): it stays without its earned frame and parallel until its price, identity or condition changes. Affected rows were not counted (scanning the cohort table was out of bounds).

Meanwhile `classified_ask_finds` (`p_cabinet`) and `card_cabinets_count` read the raw newest row `[live 23:29; reg functions/card_cabinets_count.sql:8-11]`. So the cases board can file a car in a case whose dress the card itself does not wear.

`card_cohort` also returns `set_since`: the earliest `as_of` of the unbroken run of rows with the current `cohort_key` `[reg functions/card_cohort.sql:15-18]`. The phone does not decode it.

---
