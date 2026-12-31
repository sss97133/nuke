# Backend: price, band and position

The amount on the card comes from the feed row; its label, its analysis line and its position against the range are chosen in Swift. Only a Bring a Trailer lot can have a similar-sales band, and a finish estimate is used before the band while it is within 2 hours and the bid has not moved since. This sheet gives the source rows, the reader and the Swift test for each of these, the words printed when the amount is missing, and the conditions of the low-ask marker. The price that buckets a car's cohort is a different value from the price printed (2.8).

Read: code at commit `2f3c49a71`; production at 23:28 to 23:29 AST. The date, the registry dump's times and the labels are in [README.md](README.md).

## 2. Price: amount, label, band, position, own price

### 2.1 The amount

| Step | Bring a Trailer lot | Other house | Ask |
|---|---|---|---|
| Source rows | `vehicles.high_bid`, `sale_price` (job 488); native overlay: `auction_events_canonical.high_bid` | `vehicles.high_bid`, `sale_price`, `origin_metadata` (`currency`, `bid_count`, `current_bid_kind`) | `vehicle_events` ask episode |
| Fold | snapshot, every 15 minutes | none | `classified_asks_live.current_price`, every 15 minutes |
| Reader value | slot 4 `current_bid` = `COALESCE(v.high_bid, v.sale_price)` when `platform_source = 'bringatrailer'`, else `v.high_bid` | slot 4 `current_bid` = `COALESCE(v.high_bid, v.sale_price)`, **set NULL when `lot_read_at < now() - bid_max_age`**; slot 15 `opening_price` when `current_bid_kind = 'opening_price'`; slot 13 `currency` | board row `asking_price` (the Swift property is `ask`) |
| Swift field | `ExploreFeedItem.amount`, `currency` (from the board's `bid_units`), `noBidsYet` | `amount`, `currency` (slot 13), `noBidsYet`, `openingPrice` (slot 15), `house` (slot 12), `bidCount` (slot 14) | `amount = row.ask > 0 ? row.ask : nil` |
| Zone | price zone (`move` in the frames, `price` in the doctrine) | same | same |

Sources: `[live 23:28-23:29, prosrc of market_pulse_live_build and market_pulse_live_houses]`; `[code S/ExploreFeed.swift:177-229]`.

Frame layers that carry the price zone `[reg rows/card_frame_layers.json]`: `creature.move` (5.6, 46.6, 51.8 x 8.6 mm), `creature.cost` (5.6, 48.5, 3.2 x 3.2 mm), `battle.skill_panel`, `arcane.rules_box`, `stages.ladder`, `tech.market_panel` (zone key `analysis`). The house frame has no layer row with a price zone key. At full size every frame is drawn from Swift literals, and the layer boxes only draw the zone map. The small body does read the rows: it orders its name, art and price blocks by the `y_mm` and `ord` of the frame's `name`, `art` and `move` rows, and uses a built-in order when one is missing (house has no `move` row) `[code S/CardCompact.swift:49-66, :121-147]`.

The phone converts no currency, and only US dollars print a dollar sign `[code S/LiveHouses.swift:116-125]`.

### 2.2 The label (the price's basis as printed)

Chosen in Swift. No reader returns a label.

| Label | When | Source |
|---|---|---|
| "Current bid" | every live lot that is not at its opening price: with a bid, with no bids yet and no opening price, or with the bid missing or withheld | `[code S/ExploreFeed.swift:187]` |
| "Opens at" | live lot the board says has no bids, and it has an opening price | `[code S/ExploreFeed.swift:187; S/TradingCard.swift:464-468]` |
| "Asking" | every ask | `[code S/ExploreFeed.swift:208]` |
| "Bid on record · <how long ago>" | live lot with status unknown; or a live lot with under one hour left (this also holds after the end has passed). The age is from slot 6 `updated_at`: `vehicles.updated_at` on a snapshot or house row, the time the live frame was received on a native row | `[code S/ExploreFeed.swift:1498-1506]` |

`priceLabel`, in full `[code S/ExploreFeed.swift:1498-1506]`:

```swift
guard item.kind == .live, !item.noBidsYet else { return item.amountLabel }
if item.liveStatusUnavailable {
    return item.recordUpdatedAt.map { "Bid on record · " + ExploreAnalytics.ago($0, now: now) } ?? "Bid on record"
}
guard let ends = item.endsAt else { return item.amountLabel }
guard ends.timeIntervalSince(now) < 3600, let at = item.recordUpdatedAt else { return item.amountLabel }
return "Bid on record · " + ExploreAnalytics.ago(at, now: now)
```

On a snapshot or house row, slot 6 `updated_at` is `vehicles.updated_at`: the record's last write by any writer, not the time the venue's page was read `[live 23:28, prosrc of market_pulse_live_build]`. The phone's comments say the same: "the bid on the card is no newer than this" `[code S/ExploreFeed.swift:60-61]`, and of the board's `synced_at`, "the last record write by any writer, not the source read time (which the board does not carry)" `[code S/LiveBoard.swift:299-301]`.

### 2.3 When the amount is absent

| What prints | When | Source |
|---|---|---|
| "No bids yet" | live lot, amount empty or zero, board says no bids, no opening price | `[code S/ExploreFeed.swift:92-98]` |
| the words "Opens at" and the opening price, under the label "Opens at" (the words print twice) | live lot, no bids, opening price present: 990 of 1,265 eBay lots on the houses board at 05:42 AST on 2026-12-31 | `[code S/ExploreFeed.swift:92-98]`; `[live 05:42]` |
| "Amount unavailable" | live lot whose amount is zero or less while the board did not say "no bids" (no lot at 05:12 AST on 2026-12-31) | `[code S/ExploreFeed.swift:92-98]`; `[live 23:29, houses prosrc]` |
| "No price listed" | the row has no amount: an ask of zero or less, or a live lot whose bid is missing or withheld. This is what a house lot prints when the server withheld a bid older than `live_board_houses.bid_max_age` (32 eBay lots at 05:12 AST on 2026-12-31) | `[code S/TradingCard.swift:464-467, :947; S/ExploreFeed.swift:208]`; `[live 23:29, houses prosrc]` |

### 2.4 The similar-sales band (Bring a Trailer lots only)

| Step | What |
|---|---|
| Source rows | `hammer_predictions` rows with `model_version = 31`: `predicted_low`, `predicted_hammer`, `predicted_high`, `price_tier`, `comp_count`, `predicted_at`. |
| Writer | `scripts/market/live-bands.mjs` (`MODEL_VERSION = 31`, line 27), run outside the database from a local BaT archive that is not in git `[code scripts/market/live-bands.mjs:1-30]`. No `cron.job` row runs it, no SQL function inserts into `hammer_predictions` `[live 23:29]`, and no GitHub Actions file schedules it. It runs hourly under launchd `ag.nuke.market-live-bands` on the owner's Mac, at :40 by the repository's notes `[docs/ledger/2026-09-30_bat-data-coverage-audit.md:67; code scripts/market/ag.nuke.market-live-finish.plist:9]`; its own plist is not in the repository. A lot is priced once, when a run first sees it, and is not priced again `[code scripts/market/live-bands.mjs:64-80]`. |
| Fold | The snapshot builder takes, per lot, the newest model-31 row with `predicted_at > auction_end_date - 16 days` `[live 23:28, prosrc of market_pulse_live_build]`. Every 15 minutes. `market_pulse_live` also reads model 31 at call time for native rows and for rows whose band is empty. |
| Reader | `market_pulse_live()` slots 12 to 16: `band_p10`, `band_p50`, `band_p90`, `band_tier`, `band_comps`. |
| Swift field | `LiveAuction.band`, only when p10, p50 and p90 are all present; dropped when the lot's currency is not USD `[code S/LiveBoard.swift:57, :134-141]` -> `ExploreFeedItem.band`. |
| Zone or layer | zone `analysis`: `tech.market_panel` (3.4, 58.8, 56.2 x 12 mm); the band block on creature, battle and arcane; the ladder and verdict on stages; the line under the art on house, in the make's ink; the bar alone at the smallest step `[code S/TradingCard.swift:2037-2116, :2830-2867]`. |

`market_pulse_live_houses()` has no band slots. A lot at another house never has a band `[live 23:29]`; `[code S/LiveHouses.swift:1-20]`.

### 2.5 The finish estimate (preferred over the band when fresh)

| Step | What |
|---|---|
| Source rows | `hammer_predictions` rows with `model_version = 32` (`predicted_hammer`, `predicted_low`, `predicted_high`, `confidence_score`, `current_bid`, `notes` with `grade`, `sentence`, `comps_through`), and `live_finish_checks` (`checked_at`). |
| Writer | `scripts/market/live-finish.mjs` with `live-finish.py`, on the owner's Mac under launchd `ag.nuke.market-live-finish`, minute 45 of every hour `[code scripts/market/ag.nuke.market-live-finish.plist:13-23]`. Write rule: a row at first sight, when the bid changed since the lot's last model-32 row, or when the lot crossed a horizon (120, 72, 48, 24, 12, 6, 3, 1 h, 10 min) `[code scripts/market/live-finish.mjs:17-21]`. Its output shows it running: the newest model-32 row was 04:32 AST and `fresh` was true at 04:57 AST on 2026-12-31. |
| Reader | `live_finish_estimates(p_vehicle_ids uuid[])`: `fresh` is true only when the newest model-32 row is within 2 hours; model 33 is switched off in the reader (`false AS ok33`). Returns `{as_of, writer_at, fresh, model, writers, columns, rows, analogs}`; `columns` = `vehicle_id, estimate, low, high, grade, coverage, sentence, estimated_at, bid_at_estimate, comps_through, model, factors` `[live 23:28, prosrc]`. |
| Swift field | `FinishEstimate`; `currentEstimate` accepts it only when the board is `fresh`, `writerAt` and `estimatedAt` are each within 2 hours, the lot has a positive bid, **`bidAtEstimate == bid`**, the lot is not a house lot and the currency is USD `[code S/LiveBoard.swift:399-462]`. |
| Zone | `analysis`: lead "Est. $X", range low to high, called the "80% range" `[code S/CardMarks.swift:167-225]`. |

The estimate is dropped when the bid the phone holds changes (a feed load or a closing-watch read), and comes back only when the feed is loaded again after the hourly writer has re-estimated at the new bid `[reading of S/LiveBoard.swift:435-462]`.

### 2.6 Which source the analysis line uses, and the position

All of this is Swift `[code S/CardMarks.swift:167-216; S/CardDoctrine.swift:168-202]`.

| Card | First choice | Second choice | Else |
|---|---|---|---|
| live lot | estimate (`estimate > 0`, `low > 0`, `high >= low`): lead "Est. $X", low, high, mid = estimate | band (`p10 > 0`, `p90 >= p10`): lead "<comps> sales" or "Sold range", low = p10, high = p90, mid = p50 | no analysis |
| ask | the sold part of the ask's cohort: lead "<n> sales", low = p25, high = p75, mid = p50 ("middle half") |  | no analysis; the card prints "$X median · N asks" when a like-year asking-price slice exists, else "Vs. other asks", "Few sales, rough guess" or "No opinion yet" |
| status unknown | no analysis | | |

Position of the price against the range, and the palette row it picks (`card_zone_palettes`, `palette_key = 'band'`):

| Position | Rule (Swift) | Accent |
|---|---|---|
| `below_low` | price < low | `#64D2FF` |
| `low_half` | low <= price < mid | `#5AC8FA` |
| `high_half` | mid <= price <= high | `#FFD60A` |
| `above_high` | price > high | `#FF9F0A` |
| none | no bid, or inside the range with no median | the `low_half` accent, and the lead in place of a verdict |
| `no_band` | no analysis at all | `#8E8E93` in the row, looked up by tech and never drawn |

On light stock (creature, arcane, the stages verdict) the accent is mixed half with black.

The verdict sentence is built in Swift from the position: "Bid below the estimate's 80% range", "Bid above the estimate's 80% range", "Bid inside the range, under the estimate", "Bid inside the range, over the estimate", and for a band or sold slice "<Bid or Ask> under the low end of <n> similar sales", "over the high end of", "between the low end and the median of", "between the median and the high end of" `[code S/CardDoctrine.swift:189-202]`. With no analysis the Tech panel prints the price rail's phrase or "No similar-sales band yet" `[code S/TradingCard.swift:2037-2116]`.

Three palette rows are never asked for: `band/hot`, `band/cold` and `cell/stock`; a fourth, `band/no_band`, is looked up by tech and never drawn. The heat rows: `band/hot` (`#FF453A`, "Within 120 hours of the close, the bid is 1.25x or more of where similar lots sat at this hour") and `band/cold` (`#64D2FF`, 0.8x or less) `[reg rows/card_zone_palettes.json]`. The server computes heat as slot 17 of the snapshot (`heat_of(current_bid, band_p50, band_tier, ends_at, now())`, thresholds from `heat_thresholds()`: hot 1.25, cold 0.8, max 120 hours) and `market_pulse_live` strips that slot before it answers `[live 23:28-23:29]`. The phone still holds the heat formula `[code S/LiveBoard.swift:163-178]`, but no release build calls it (`showsHeatVerdict = false`, `:1994`).

### 2.7 An ask's similar-sales position

| Step | What |
|---|---|
| Source rows | `classified_asks_live`: `family_id`, `sold_positioned`, `asked_positioned`, `position_share`, `card` jsonb, computed in the 15-minute fold `[live 23:29]`. |
| Reader | `classified_ask_finds` returns each row with a `position` object. Its body was not read in full; the shape below is from the Swift decode. |
| Swift field | `AskPosition`: `basis`, `family_id`, `family`, a `sold` slice (`n`, `p25`, `p50`, `p75`, `thin`, `year_from`, `year_to`, `as_of`) and an `asked` slice (`n`, `at_or_below`, ...) `[code S/CapturedListings.swift:189-263]`. |
| Gate (Swift) | The sold slice prints only when `basis` is `sold` or missing, it is not thin, `n >= 5` (`ExploreAnalytics.minSales`), `p25 > 0` and `p75 >= p25`. A low-ask card (`basis` = `asked`) therefore never has an analysis line `[code S/ExplorePriceRail.swift:159-168; S/ExplorePages.swift:69]`. |
| Zone | `analysis`. |

The **low-ask marker** is granted by the server and re-tested on the phone. The board row carries `low_ask_until` `[code S/CapturedListings.swift:353, :406; S/ExploreFeed.swift:222]`. It is granted by `classified_low_ask_until`, which `classified_ask_finds` calls on every read when the row's share is in the lowest tenth, both slices are placed and it was witnessed within 72 hours. It returns the earliest of `live_until`, the witness plus 72 h and each slice's `as_of` plus 168 h. Tests only the server makes: an ask of at least 100, card ids, price and year equal to the row, a cover image, screened Facebook rows, the eBay price kind, model evidence for three model families, and Craigslist wording (bodies read 05:03 AST on 2026-12-31). The phone's own comment: "Local rendering can withhold an expired or incomplete comparison, never grant it" `[code S/CardShowcase.swift:92-94]`. The phone shows the marker only while `low_ask_until > now` and every one of these holds `[code S/CardShowcase.swift:87-121]`: the row is an ask with a known status, a model year, a vehicle id and an https link; the price kind is asking, buy-it-now or missing; its price is positive and not a placeholder (1, 123, 1234, 12345, 123456); it was witnessed within 72 hours and has not expired; the position's basis is `asked` and its family id is a UUID; the asked slice has `n >= 10` and `at_or_below <= n / 10`; the sold slice has `n >= 5`; both slices are not thin, cover exactly the ask's model year, have p25 <= p50 <= p75 and are dated within 7 days; the family name is not empty; and the price is under both lower quartiles. `showsLowAsk` adds that no sampled ask is at or below this price (`at_or_below == 0`).

### 2.8 Own price

`card_cohort_fold_run` writes `vehicle_card_cohort.own_price` and `own_price_basis` on every cohort row: the current bid for a live lot (`'market_pulse_live current_bid'`), the ask for a classified (`'classified_asks_live current_price (<platform>)'`) `[reg functions/card_cohort_fold_run.sql:43-55, :76-81]`. Nothing reads them. The column's own comment says "Reader: none at call time" `[reg index.md section 1d]`. The price the card prints always comes from the feed row.

`vehicle_card_cohort.price` is a different thing: the price that buckets the cohort. For a live lot it is model 31's predicted hammer when the band rests on 5 or more sales, else the bid (section 3.2, [cohort-score.md](cohort-score.md)). `card_cohort` returns `price` and `price_basis`; the phone does not decode either `[code S/CardDoctrine.swift:415-434]`.

---
