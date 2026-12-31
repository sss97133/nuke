# Backend: listing state

The phone decides the listing state; no reader returns one. The database supplies an end time, a no-reserve flag and the board the row came from, and two rule tables supply the words, the symbol and the colours for the state the Swift has picked. This sheet holds the Swift that picks each of the six states, the chain behind each input, and how fast each hop moves. The read of the Bring a Trailer page and the build of the board snapshot each run every 15 minutes, and the phone reads the board when the feed loads or while a held lot is about to close.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:29 AST; rule rows at 23:01 AST. Labels are explained in [README.md](README.md).

## 1. Listing state: live, no reserve, final day, ended, for sale, status unknown

### 1.1 Who decides

**The phone decides the listing state.** No reader returns a state. The database supplies inputs (an end time, a no-reserve flag, which board the row came from), and two rule tables supply the words, the symbol and the colours for a state the Swift has already picked.

The decision, in full `[code S/CardMarks.swift:106-116]`:

```swift
if item.liveStatusUnavailable { return statusUnknown }
switch item.kind {
case .classified: return forSale
case .live:
    if let ends = item.endsAt, ends <= now { return ended }
    return item.noReserve ? liveNoReserve : live
}
```

The palette case adds one more state on top `[code S/CardDoctrine.swift:150-155]`:

```swift
let key = CardStatePick.key(item, now: now)
if key == CardStatePick.live || key == CardStatePick.liveNoReserve,
   let ends = item.endsAt, ends.timeIntervalSince(now) < 24 * 3600 { return "final_day" }
return key
```

The comment on `card_state_marks` says "The first row in ord whose rule holds is printed" `[reg index.md section 1]`. Nothing evaluates the `rule` column. It is prose. The order is the Swift code: status unknown, for sale, ended, no reserve, live (`ord` 1, 5, 4, 2, 3). It gives the same answer as the rows in `ord` only because the cases exclude each other. The `rule` and `reasoning` columns are shown as text in the zone panel and nowhere else; `reader` is decoded and never shown `[code S/TradingCard.swift:3386-3409]`.

### 1.2 The six states

Mark rows are `card_state_marks`, palette rows are `card_zone_palettes` with `palette_key = 'state'` `[reg rows/card_state_marks.json, rows/card_zone_palettes.json, 23:01]`.

| State | Trigger (Swift) | Mark row: label, SF Symbol | Palette row: fill, ink, accent | Clock printed |
|---|---|---|---|---|
| `status_unknown` | `item.liveStatusUnavailable` is true | "Status unknown", `questionmark.circle` (ord 1) | `#3A3A3C`, `#FFFFFF`, `#FFD60A` | no, except on house at full size and the slab's full label, which print "Status unavailable" |
| `live_no_reserve` | live lot, end in the future, `noReserve` true | "No reserve", `bolt.fill` (ord 2) | `#B3261E`, `#FFFFFF`, `#FFE066` | yes |
| `live` | live lot, end in the future (or no end time), `noReserve` false | "Live", `dot.radiowaves.left.and.right` (ord 3) | `#B3261E`, `#FFFFFF`, `#FFB4A9` | yes |
| `final_day` (palette only, no mark row) | `live` or `live_no_reserve` with under 24 h left | the mark of the underlying state | `#E8590C`, `#FFFFFF`, `#FFE066`; `gradient` bevel, `texture` mottle, as on live, no reserve and for sale; the phone reads neither column | yes |
| `ended` | live lot whose `endsAt <= now` | "Ended", `flag.checkered` (ord 4) | `#3A3A3C`, `#FFFFFF`, `#AEAEB2` | no, except on house at full size and the slab's full label, which print "Closing" for 15 minutes, then "Status unknown" |
| `for_sale` | the row came from the ask board (`kind == .classified`) | "For sale", `tag` (ord 5) | fill token `venue_ink`, `#FFFFFF`, `#FFFFFF` | no (an ask has no end time) |

- On the state plate (creature, battle, stages, arcane), on tech and on the small body the clock prints only when `hasClock && endsAt > now && !liveStatusUnavailable` `[code S/TradingCard.swift:2790-2825, clockRuns; :2741-2775; :2022; S/CardCompact.swift:332-344]`. House at full size (`S/TradingCard.swift:2250`) and the slab's full label (`:2613`) test only `hasClock`, so "Closing" stands beside "Ended" there `[reading]`.
- The fill token `venue_ink` resolves in Swift to the venue's ink (`card_venue_inks`, matched by the venue logo's file name) or, when the venue has no ink row, the make's foil ink, mixed with black by 0.3 `[code S/TradingCard.swift:2790-2825; S/CardDoctrine.swift:159-163, :267-272]`.
- "No reserve" is also carried as the feed row's `facts` text `[code S/ExploreFeed.swift:188]`.
- `now` is `ServerClock`, set from the HTTP `Date` header of the board read `[code S/LiveBoard.swift:344-359]`.

### 1.3 The chain for each input

**(a) A Bring a Trailer lot**

| Step | What |
|---|---|
| Source rows | `vehicles` (one row per vehicle, key `id`): `sale_status`, `auction_end_date`, `high_bid`, `sale_price`, `platform_source`, `origin_metadata` jsonb (`no_reserve`, `currency`), `updated_at`, `created_at`. Written by the edge function `sync-live-auctions`, cron job 488, `1-59/15 * * * *`, body `{"action":"sync","platform":"bat"}` `[live 23:28]`. The function's source was not read. |
| Fresher source | `vehicle_observations` rows with `extraction_method = 'bat_public_live_v1'` and `source_identifier LIKE 'public-live:%'`, not superseded, ingested in the last 30 minutes, joined to `auction_events_canonical` (`source = 'bat'`) `[live 23:29, prosrc of market_pulse_live]`. |
| Fold | `refresh_market_pulse_live_snapshot()`, cron job 577, `3-59/15 * * * *`, `statement_timeout 90s`. It calls `market_pulse_live_build()` and upserts the one row of `market_pulse_live_snapshot` `[live 23:28]`. |
| Stored row | `market_pulse_live_snapshot (id = 1)`: when read, `built_at` 2026-12-31 03:18:00 UTC, `build_ms` 5384, 499 lots, payload `synced_at` 03:17:34 UTC `[live 23:29]`. Read again on 2026-12-31: built 05:03:00 AST in 2,583 ms, 499 lots. |
| Reader | `market_pulse_live()`: takes the snapshot (or builds one if the row is missing), keeps only lots with `ends_at > now()`, overlays native rows, drops a snapshot lot when a native read under 30 minutes old no longer says it is live, replaces slot 0 with the canonical vehicle id where an identity link applies, strips slot 17 (`heat`) `[live 23:29, prosrc]`. |
| Swift field | Positional slots through `BoardContract`: slot 5 `ends_at` -> `LiveAuction.endsAtDate` -> `ExploreFeedItem.endsAt`; slot 9 `no_reserve` -> `noReserve`; row kind `.live` `[code S/LiveBoard.swift, S/BoardContract.swift, S/ExploreFeed.swift:177-204]`. |
| Zone or layer | zone `state` (state plate: mark, symbol, palette, clock). Frame layers carrying it: `tech.state_plate` (13.5, 3.9, 34 x 4.6 mm), `battle.phase_tab`, `creature.stage_tab` `[reg rows/card_frame_layers.json, 23:01]`. The clock is zone `move2` where it is printed apart: `house.clock` and the slab's full label. Creature prints it on its stage tab; its second move prints the location `[code S/TradingCard.swift:1100-1102, :1155-1163]`. |

Where each input comes from in the builder `[live 23:28, prosrc of market_pulse_live_build]`:

- A lot is on the board when `v.is_public AND v.deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND v.sale_status = 'auction_live' AND v.auction_end_date > now()` and it is a Bring a Trailer record (`platform_source = 'bringatrailer'`, or a BaT listing URL with matching `origin_metadata` and an active `vehicle_events` episode). A guard drops a record that inherited the next lot's deadline.
- `ends_at = v.auction_end_date::timestamptz`. In a native overlay row it is `auction_events_canonical.auction_end_date`.
- `no_reserve = COALESCE((v.origin_metadata->>'no_reserve')::boolean, false)`. A missing flag reads as false: "has a reserve" and "not recorded" are the same value on the board.
- A native row is admitted only `WHERE outcome = 'live' AND NOT has_terminal AND sale_status = 'auction_live' AND ends_at > now()`.

**(b) A lot at another house**

| Step | What |
|---|---|
| Source rows | `vehicles`, written per house by its own sync job: `sync-live-pcarmarket` (894, `2-59/5`), `sync-live-cc` (893, `8-59/10`), `sync-live-bonhams` (895, `6-59/15`), `sync-live-broad-arrow` (896, `11-59/15`), `sync-live-gooding` (897, `14-59/15`). `sync-live-auctions-houses` (628) is inactive `[live 23:28]`. Read on 2026-12-31 at 05:11 AST: `ebay-motors-auctions` (652, `8-59/15`, the 200 lots that end soonest) and `ebay-motors-auctions-pass` (653, `3 */6`, the whole list), which carry 1,267 of the 1,388 house lots; `sync-live-hagerty` (1040, `5-59/15`) with `sync-live-hagerty-check` (1041, `10-59/15`); Purple Wave through `poll-listing-feeds` (419, `13-59/15`, feed interval 120 min). Since `20261231223000` `sync-live-purplewave` (`*/15`) reads its whole list and that feed only adds its cars. |
| Rule rows | `live_board_houses` (9 rows, 05:12 AST on 2026-12-31): `house`, `label`, `host_pattern`, `enabled`, `bid_max_age`, `last_full_read_at`, `last_full_read_lots` (the vehicle ids of the last full read) `[live 23:29]`. |
| Fold | none. The reader computes on every call. |
| Reader | `market_pulse_live_houses()`: lots of enabled houses with `sale_status = 'auction_live'` and `auction_end_date > now()`. A house is on the board when `last_full_read_at > now() - 30 minutes` or its newest `updated_at` is within 6 hours. Lots of a house that is off the board are not returned `[live 23:29, prosrc]`. |
| Swift field | `S/LiveHouses.swift:47-63`: lots of a house with `on_board == false` are dropped; `house`, `currency`, `bid_count`, `opening_price`, `read_at` decoded. Same `ExploreFeedItem.from(_ lot:)`. A lot both reads return is shown once, as the Bring a Trailer row `[code S/ExploreFeed.swift:1226-1236, joinHouses]` in the Cars tab, `[code S/LiveHouses.swift:106-113]` on the Live board. |
| Zone | same `state` zone. |

**(c) An ask**

| Step | What |
|---|---|
| Source rows | `vehicle_events` ask episodes of the sources in `classified_ask_sources` (not read in this study). |
| Fold | `classified_asks_live_refold_stage(false)`, cron job 825, `7-59/15 * * * *` `[live 23:28]`. Table comment: "per vehicle, its newest live classified ask under classified_ask_sources ... Public rows only. Written only by classified_asks_live_refold()" `[live 23:29]`. |
| Stored row | `classified_asks_live` (about 86,500 rows by the catalog's estimate at 05:21 AST on 2026-12-31): `vehicle_id`, `event_id`, `source_platform`, `current_price`, `seen_at`, `listed_at`, `witnessed_at`, `live_until`, `family_id`, `position_share`, `card` jsonb, `folded_at` `[live 23:29]`. |
| Reader | `classified_ask_board(...)` = `classified_ask_board_scoped(NULL x6, ...)` = `classified_ask_finds(false, false, ...)` (plpgsql, 80,505 characters; only its `p_cabinet` handling was read) `[live 23:28-23:29]`. |
| Swift field | `ExploreFeedItem.from(_ row: AskRow)`: `kind = .classified`, `endsAt = nil`, `askExpires = live_until` `[code S/ExploreFeed.swift:206-229]`. |
| Zone | `state`: every ask is `for_sale`. |

**(d) Status unknown**

| Step | What |
|---|---|
| Trigger | The closing watch's board read succeeded and did not return a live lot the feed still holds. `reconcileLive` keeps the held card and sets `liveStatusUnavailable = true`. Only that watch does this; a feed load never does. The refreshed row replaces the held one only when it passes `canShowInBrowse` (cover URL, title, make, subject). `covers` splits the held lots in two, Bring a Trailer or all other houses together, so a house that drops off the board turns all its held cards to status unknown `[code S/ExploreFeed.swift:107-139, :292-304, :834-861]`. |
| Server part | none. No row, column or reader says "unknown". The mark row's own `reader` text says so: "the feed row (ExploreFeedItem.liveStatusUnavailable)" `[reg rows/card_state_marks.json]`. |
| What else it turns off | the clock (house at full size and the slab's full label print "Status unavailable" instead), the analysis line (`CardAnalysis.make` returns nil), the price rail and its phrase; the price label becomes "Bid on record · <ago>" `[code S/CardMarks.swift:167-216; S/TradingCard.swift:472-478; S/ExploreFeed.swift:1498-1506]`. |

**(e) Ended**

No board reader returns an ended lot, and no card reader returns a result: `market_pulse_live` and `market_pulse_live_houses` both filter `ends_at > now()` `[live 23:29]`. `card_lot_engagement_read` still answers for a lot that ended in the last 72 hours. "Ended" exists only on the phone, between the moment the held `endsAt` passes on `ServerClock` and the closing watch's next successful read (every 20 s, for 15 minutes after the end). `[reading]` What happens at that read: the board omits the lot, so `reconcileLive` turns the card to `status_unknown`; if the venue extended the close and the sync has caught up, the board returns it with a later `ends_at` and it turns back to `live`. The card never shows a hammer price or "sold": the `ended` mark's own rule says "An auction lot whose ends_at has passed and whose result is not on the row yet" `[reg rows/card_state_marks.json]`.

### 1.4 How fast each hop moves

| Hop | Cadence | Source |
|---|---|---|
| Bring a Trailer page -> `vehicles` | every 15 minutes (job 488) | `[live 23:28]` |
| `vehicles` -> snapshot | every 15 minutes (job 577); the build took 5.4 s at 23:18 AST and 2.6 s at 05:03 AST | `[live 23:28, 23:29]` |
| native overlay | on each call; admits observations ingested in the last 30 minutes | `[live 23:29]` |
| other houses -> `vehicles` | 5 minutes (PCarMarket), 10 (Collecting Cars), 15 (Bonhams, Broad Arrow, Gooding, Hagerty); eBay Motors 15 minutes for the 200 lots that end soonest and 6 hours for the rest; Purple Wave 15 minutes since `20261231223000`, 2 hours before; the reader computes on call | `[live 23:28]`, and 05:11 AST on 2026-12-31 |
| asks -> `classified_asks_live` | every 15 minutes (job 825) | `[live 23:28]` |
| phone board cache | 30 s; 15 s inside the closing watch | `[code S/LiveBoard.swift:344; S/ExploreFeed.swift:812-837]` |
| phone closing watch | loops every 20 s, and re-reads the board only when a held live lot has under 180 s left or is up to 900 s past its end | `[code S/ExploreFeed.swift:812-837, :1585-1591]` |
| phone clock tick | 1 s when the lot has between -900 s and 3600 s left, else 30 s, shortened so that a tick lands exactly on the one-hour mark | `[code S/ExploreFeed.swift:1577-1582]` |
| state mark and palette | re-evaluated on each tick of that schedule | `[code S/CardMarks.swift:272-287]` |

Two comments in the phone say "the board is rebuilt every 2 minutes" `[code S/ExploreFeed.swift:814, :1493]`. The live jobs say 15 minutes for both the page read and the snapshot `[live 23:28]`.

Clock words, decided in Swift `[code S/ExploreFeed.swift:1561-1568]`: 900 s or more past the end -> "Status unknown"; past the end -> "Closing"; under an hour -> `m:ss`; under a day -> `Nh Nm`; else `Nd Nh`. The state mark turns to "Ended" the moment the end passes, while this function would say "Closing" for the next 15 minutes; the state plate hides the clock once the end has passed, so the two do not print together there. `S/CardCompact.swift:338, :344` and `S/TradingCard.swift:2024` carry the same guard; `S/TradingCard.swift:2254` (house) and `:2614` (the slab's label) do not, so "Ended" and "Closing" print together there. With the status unknown the clock text is "Status unavailable" (`:548`).

---
