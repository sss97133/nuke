# Backend: engagement

The counts printed on the card and the quartile that scores it are two separate reads, with different readers and different clocks. The printed counts are computed each time a card asks, for a lot at any house that is open or ended within the last 72 hours. The scored case uses watchers only, is computed hourly, and covers only open Bring a Trailer lots. This sheet gives the source of every count, what each of the two read stamps means, and how the quartile is ranked.

Read: code at commit `2f3c49a71`; function bodies and rule rows from the registry dump. The date, the times and the labels are in [README.md](README.md).

## 7. Engagement: watchers, bidders, bids, comments, read stamps

There are two separate uses of engagement, with different readers and different clocks.

### 7.1 The numbers printed on the card

| Step | What |
|---|---|
| Source rows | `auction_events_canonical` (one row per lot episode): `page_views`, `watchers`, `total_bids`, `unique_bidders`, `comments_count`, `updated_at`, `outcome`, `auction_end_date`, `source_url`. `auction_comments` (one row per comment or bid): `comment_type` (`bid`, `question`, `seller_response`, other), `author_username`, `posted_at`, `created_at`, `auction_event_id`, `vehicle_id`, `source_url`. A row counts when it is filed under the lot's event, or when it has no event, is filed under this vehicle and its URL carries the lot's listing slug. |
| Fold | none. Computed on each call. |
| Reader | `card_lot_engagement_read(p_vehicle_ids uuid[])`, first 200 ids, 16 columns `[reg functions/card_lot_engagement_read.sql]`. |
| Swift field | `CardLotEngagement` decodes all 16 `[code S/CardDoctrine.swift:18-51]`. Asked only for a live lot `[code S/TradingCard.swift:717-731]`. |
| Zone or layer | `engagement`: a layer row only for `tech.engagement_row` (3.4, 71.6, 56.2 x 8.8 mm). Creature, battle, stages and the slab draw the same four cells, arcane prints them as one line of words, and house and the small body print none. The doctrine gives the zone density rank 3, capacity 2 lines and 4 figures, absence `yield` (it gives its room to `specs`) `[reg rows/card_zone_doctrine.json]`. |

**Which lot** `[:45-63]`: the vehicle's own `auction_events_canonical` event, or one filed under another vehicle whose `source_url` equals this vehicle's listing URL. Kept when open (`outcome = 'live'` or the end is in the future) or ended within the last 72 hours. Open first, newest end first.

**Each column**

| Column | Source | Lines |
|---|---|---|
| `bids` | count of the lot's `auction_comments` with `comment_type = 'bid'`; when the lot has no comment rows, the event's `total_bids` | `:65-93` |
| `bids_24h` | bids with `posted_at` in the last 24 hours | |
| `bidders` | distinct `author_username` among the bids; else the event's `unique_bidders` | |
| `comments` | count of non-bid comment rows; else the event's `comments_count` | |
| `comments_24h` | non-bid comments posted in the last 24 hours | |
| `questions` | comments with `comment_type = 'question'` | |
| `seller_replies` | comments with `comment_type = 'seller_response'` | |
| `last_posted_at` | `max(posted_at)`: the newest comment's own time | |
| `thread_read_at` | `max(created_at)` of the comment rows: when the newest stored comment was written. A read that found nothing new does not move it |  |
| `views` | `nullif(page_views, 0)` of the event | `:36-41` |
| `watchers` | `nullif(watchers, 0)` of the event | |
| `watch_rate` | `round(watchers / views, 4)` | `:101` |
| `page_read_at` | the event's `updated_at` | `:36-41` |
| `page_basis` | "the live listing's page (auction_events_canonical), as of page_read_at", or "the closed lot's final page read (auction_events_canonical, closed within 72 hours), as of page_read_at"; null when the event has no page count | `:102-106` |
| `discussion_auction` | jsonb, only when exactly one open, live event with the same URL is filed under a different eligible public vehicle | `:20-34` |

The fallback never reaches the printed cells: with no comment rows `thread_read_at` is null, and the phone then prints "–" for bids, bidders and comments.

A zero is never returned for the page counts: `nullif(..., 0)` turns it into null, and the phone prints "–" for a missing cell and leaves it out of the words line `[code S/CardDoctrine.swift:58-69; S/TradingCard.swift:2886-2890]`.

**What the phone prints** `[code S/CardDoctrine.swift:54-69]`: four cells. Bids (sub-line "+N 24h"), Bidders, Comments (sub-line "N Q" for questions), Watching (sub-line "<watch rate> of views"). The row counts as empty when `threadReadAt`, `watchers` and `views` are all nil.

**The two read stamps** are different clocks, and the card should say which it shows:

- `thread_read_at`: when the newest stored comment was written into the database. Bids, bidders and comments are no newer than the last read of the thread, which this stamp does not show when that read found nothing new.
- `page_read_at`: when the lot's event row was last updated. Watchers and views are no newer than this. It is the event row's `updated_at`, which any writer of that row moves, not strictly a page read `[reading]`.

How often either moves depends on the comment and event ingest jobs, which were not traced.

### 7.2 The quartile that scores the card

This is the engagement **axis** of the dress score (3.3, [cohort-score.md](cohort-score.md)). It is a different read from 7.1:

| | The printed numbers (7.1) | The scored case (3.3) |
|---|---|---|
| Function | `card_lot_engagement_read` | `card_cohort_fold_run` |
| When | each time a card asks | hourly |
| Lot chosen | open, or ended within 72 hours; any house | open only; `source = 'bat'` only |
| Field | bids, bidders, comments, watchers, views | watchers only |
| Stored | no | `vehicle_card_cohort.watchers`, `engagement_case`, and `points->'engagement'` with its basis text |

The case: `none` when the card is not a live lot or has no watcher count; else `top_quartile` at `percent_rank() >= 0.75`, `bottom_quartile` at `<= 0.25`, `middle` between, ranked among the live lots in the same price bucket in the same run `[reg functions/card_cohort_fold_run.sql:183-186]`. A lot alone in its price bucket has rank 0 and scores `bottom_quartile`. The stored basis reads, for example, "<n> watching (the open lot's page, auction_events_canonical) against open lots in <bucket label>" `[:194]`.

The phone decodes `points.engagement` and uses it in exactly one place: the slab test requires `top_quartile` `[code S/CardShowcase.swift]`.

### 7.3 Stale rule text

The `card_frame_zones` row `*`/`engagement` names its reader as `card_lot_engagement` with `vehicles.bat_views, bat_watchers` `[reg rows/card_frame_zones.json]`. The live reader the phone calls is `card_lot_engagement_read`, and it reads `auction_events_canonical`, never those two columns. `card_lot_engagement` still exists as a wrapper without `discussion_auction`; no client calls it `[reg index.md section 2c]`.

---
