# Backend: the jobs

No trigger recomputes a card value when a bid, a watcher count, a production row or a vehicle spec changes; the recompute waits for a scheduled job or for the next read. All seven card jobs were active when read. The face fold runs out of time: on the morning of 2026-12-31 its two signal watermarks stood 30.6 and 20.6 hours behind, and the check that watches it reported 162 of 19,793 live cards with no stored face. This sheet gives each job's schedule, what it writes, its budget and its last four runs. It also lists the jobs outside the card that feed it, the writers that run outside the database, and the triggers.

Read: code at commit `2f3c49a71`; production on 2026-12-30, 23:28 to 23:34 AST; job budgets at 23:02 AST; the face fold and its check again on 2026-12-31, 05:23 to 05:51 AST. Labels are explained in [README.md](README.md).

## 10. The jobs

### 10.1 Card jobs

`cron.job` read 23:28:48 AST; all seven are active `[live 23:28]`. Budgets are `job_registry` values `[reg index.md section 4, 23:02]`. The last four runs are `cron.job_run_details` rows read at 23:33:50 AST, newest first; times are UTC on 2026-12-31, durations are end minus start `[live 23:33]`.

| Job (id) | Schedule | Calls | Writes | Budget: max runtime, runs/hour | Last four runs |
|---|---|---|---|---|---|
| `card-numbers` (820) | `3-59/5 * * * *` | `card_numbers_run(500)` | `vehicle_card_numbers`, `card_number_families`, `card_number_state` | 9 s, 20 | 03:33 0.36 s; 03:28 0.42 s; 03:23 0.54 s; 03:18 0.95 s; all succeeded |
| `card-claims` (826) | `*/4 * * * *` | `card_claims_run(5000)` | `vehicle_card_claims`, `card_claim_state` (and, by trigger, `vehicle_card_claims_removals`) | 10 s, 23 | 03:32 1.62 s; 03:28 1.05 s; 03:24 0.97 s; 03:20 6.15 s; all succeeded |
| `card-face-fold` (829) | `13,43 * * * *` | `card_face_fold_run(1000, 300, 3000)` | `vehicle_card_face_fold`, `card_face_fold_state`; trims `vehicle_card_claims_removals`, only in a run that finishes its signals `[reg functions/card_face_fold_run.sql:303-306]` | 55 s, 7 | 03:13 **85.42 s**; 02:43 25.24 s; 02:13 25.31 s; 01:43 25.27 s; all succeeded |
| `card-cohort-fold` (835) | `7 * * * *` | `card_cohort_fold_run(3000)` | `vehicle_card_cohort`, `card_market_price_quantiles` | 76 s, 3 | 03:07 10.96 s; 02:07 **48.75 s**; 01:07 7.57 s; 00:07 9.93 s; all succeeded |
| `card-county-fold` (839) | `9 * * * *` | `card_county_fold_run(30000)` | `card_county_stats`, `card_county_vehicle_home` | 83 s, 6 | 03:09 6.67 s; 02:09 16.40 s; 01:09 17.22 s; 00:09 10.75 s; all succeeded |
| `card-cabinet-board` (1020) | `2-59/15 * * * *` | `card_cabinet_board_keep()` | `card_cabinet_board` | 45 s, 4 | 03:32 16.45 s; 03:17 15.21 s; 03:02 10.34 s; 02:47 14.25 s; all succeeded |
| `cron-notice-risk-watch` (836) | `23 * * * *` | `assay_cron_notice_risk()`; `assay_source_species_unlabelled()`; `assay_card_face_live_folds(50, '36 hours', 500)` | nothing; it raises | 32 s, 2 | 09:23 **failed** after 8.33 s on its third statement, the card check; 08:23, 07:23, 06:23 **failed** on the first statement in 1.6 to 2.0 s (read 05:51 AST on 2026-12-31) |

The five folds (`card_numbers_run`, `card_claims_run`, `card_face_fold_run`, `card_cohort_fold_run`, `card_county_fold_run`) each take `pg_try_advisory_xact_lock(hashtext('<its own name>'))` first and return without work when another run holds it `[reg functions/*.sql, grep]`. `card_cabinet_board_keep` takes no lock.

### 10.2 What the last runs show

- **`card-face-fold`**: all four runs stopped at the function's own 25 s budget with work left. The reads that find the work took the whole budget in the 03:13 run, so it wrote no face: the lifetime count `folded` read 2,059,639 before it (23:01 AST) and after it (23:34 AST). The newest run took 38.9 s by the function's own clock (`card_face_fold_state.last_run_ms` 38,899 `[live 23:34]`) and 85.42 s in the cron row, against a 50 s statement timeout, and is recorded as succeeded. Why the cron row is longer than the function's clock and the timeout: unknown.
- **`card-cohort-fold`**: the 02:07 run took 48.75 s against a 50 s timeout, and started 8 s late. The other three took 8 to 11 s.
- **`cron-notice-risk-watch`**: from 21:23 UTC on 2026-12-30 to 08:23 UTC on 2026-12-31 every run failed on the job's **first** statement with "cron notice risk: 1 job(s) can stall the pg_cron launcher: 1035 fold-ownership-periods" (raised by `assay_cron_notice_risk()`). The statements run in order, so the third, the card check `assay_card_face_live_folds`, was not reached. The 09:23 UTC run reached it, and it raised: "162 of 19793 live cards have no fold (allowed 50), 124 were folded more than 36:00:00 ago (allowed 500; oldest fold 2026-12-08 21:51:00)" (UTC). So the check runs again, and it fails.
- The other four jobs ran well inside their budgets.

### 10.3 The face fold's signal watermarks are stuck

`card_face_fold_state`, read at 05:51 AST (09:51 UTC) on 2026-12-31:

| Field | Value |
|---|---|
| `asks_at` | 2026-12-30T03:07:00Z, 30.7 hours before this read |
| `events_at` | 2026-12-30T13:07:00Z, 20.7 hours before this read |
| `last_run_at` | 2026-12-31T09:43:00Z |
| `last_run_ms` | 25,755 |
| `last_due` | 3,153 |
| `folded` (lifetime) | 2,064,039 |
| `dropped` (lifetime) | 35,125 |
| `filled_at` | 2026-12-03T15:31:00Z |

Both watermarks had the same values at 23:01 and 23:34 AST the evening before `[reg rows/card_face_fold_state.json]`. `events_at` is the start of the last run that finished its signals. `asks_at` is older because that run's list of asks was cut at 1,000: the value is the `folded_at` of the last ask on it. At 05:21 AST on 2026-12-31, 43,775 asks had been refolded since. The watermarks advance only when a run finishes every signal row inside its 25 s budget (6.2, [face-fold.md](face-fold.md)). They are not advancing, so each run re-reads signals over a window that grows by half an hour each run. `[reading]` That is why the runs end at the budget. The older map saw every failure of this job as the same statement timeout inside the `vehicle_events` signal read, with 4 of 95 runs failing in 48 hours `[older map]`.

What it means for the card: only the first priorities are reached. In the 13 runs from 03:43 to 09:43 UTC on 2026-12-31 the fold wrote 4,400 faces, all on live cards, and six of the runs wrote none. A live card with no face is first in line but waits out such a run: 162 of 19,793 had none at 09:23 UTC. The 20-hour refresh starves too: 124 live faces were older than 36 hours, the oldest from 2026-12-08. Not reached at all: refolded asks that are not live cards, changed claims on cars that are not live cards, removed claims and new events on every car, and the 18-hour and 24-hour sweeps (6.2, [face-fold.md](face-fold.md)). A card with no stored face still prints: the reader computes it on the spot.

The check that would raise on this, `assay_card_face_live_folds(50, '36 hours', 500)`, raises when more than 50 live cards have no fold or more than 500 were folded over 36 hours ago `[reg functions/assay_card_face_live_folds.sql:13-40]`. It raised between 10:23 and 19:23 UTC on 2026-12-30, for example "275 of 19,340 live cards have no fold (allowed 50), 392 were folded more than 24:00:00 ago" `[older map]`, was not reached from 21:23 UTC, and raised again at 09:23 UTC on 2026-12-31 (10.2).

### 10.4 What the catalog says about health

Not re-read in this study (a 24-hour read of run history was out of bounds); from an earlier reading, about 21:00 to 22:00 AST `[older map]`:

- `v_job_health`, at about 01:15 UTC on 2026-12-31, showed five of the seven card jobs as `unchecked` and two as `failed`: `card-face-fold`, whose last run had timed out, and `cron-notice-risk-watch`. At 01:51 UTC `card-face-fold` read `unchecked` again. `unchecked` means it ran without an error and nothing has checked what it produced. `job_assay_readings` has no row for any card job, so none can read `passed`.
- 48 hours of runs to about 01:10 UTC 12-31: card-numbers 568 runs, 0 failed; card-claims 711, 0; card-face-fold 95, 4 failed; card-cohort-fold 48, 0; card-county-fold 48, 0; card-cabinet-board 90, 0 (since 12-30 03:12 UTC); cron-notice-risk-watch 46, 41 failed.
- The job governor has enforced since 2026-12-16. It paused `card-numbers` and `card-claims` on 2026-12-21 (05:45 to 06:39 UTC) and `card-cabinet-board` on 2026-12-30 (03:45 to 04:09 UTC, for runs per hour).
- Schedules in production differ from the last migration that set them: the repository's last `card-cohort-fold` schedule is `7,37 * * * *` and `card-county-fold` is `9,23,39,53 * * * *`; production runs each once an hour.
- `vehicle_card_cohort` is append-only with no retention: 493 MB with indexes, about 382,149 rows (05:27 AST on 2026-12-31).

`job_registry` texts that no longer match the bodies `[reg index.md section 4]`: `card-cohort-fold` purpose says "the 72-hour window" (the body uses 720 hours); `card-county-fold` purpose says "each at most every 6 hours" (the body: 24 hours); `card-face-fold`'s budget basis was measured at "every 10 min" (it now runs twice an hour), and its purpose says it computes "through vehicle_card_face_live" (the body calls `vehicle_card_face_fold_compute`); `card-claims` purpose says "newest" (the body keeps the richest first); `cron-notice-risk-watch`'s basis is "169 runs, 169 failed", and its purpose names only the first of its three checks. `done_checks` and `stack_needs` hold no row that names a card object `[reg index.md, 23:02]`.

### 10.5 Jobs the card depends on that are not card jobs

`[live 23:28]`

| Job (id) | Schedule | What it does | Feeds |
|---|---|---|---|
| `sync-live-auctions` (488) | `1-59/15 * * * *` | edge function, Bring a Trailer page -> `vehicles` | state, price |
| `refresh-market-pulse-live` (577) | `3-59/15 * * * *` | `refresh_market_pulse_live_snapshot()` | the board snapshot |
| `sync-live-pcarmarket` (894), `sync-live-cc` (893), `sync-live-bonhams` (895), `sync-live-broad-arrow` (896), `sync-live-gooding` (897) | `2-59/5`, `8-59/10`, `6-59/15`, `11-59/15`, `14-59/15` | each house's lots -> `vehicles` | state, price of house lots |
| `ebay-motors-auctions` (652), `ebay-motors-auctions-pass` (653); `sync-live-hagerty` (1040); `sync-live-purplewave` (since `20261231223000`); `poll-listing-feeds` (419); the Mecum jobs (544, 548, 938, 1046) | `8-59/15`, `3 */6 * * *`; `5-59/15`; `*/15`; `13-59/15`; `7 */6 * * *`, `3-59/5`, `47 8 * * *`, `1-59/15` | eBay Motors, Hagerty, Purple Wave and Mecum lots -> `vehicles`. Since `20261231235500` `sync-live-purplewave` also reads what the closed lots sold for -> `vehicle_events` -> `vehicles`. The Cars & Bids reader has been off since 2026-10-18 | state, price of house lots |
| `classified-asks-live-fold` (825) | `7-59/15 * * * *` | `classified_asks_live_refold_stage(false)` | asks; the ask's position |
| `refresh-clean-vehicle-prices` (147) | `45 1-23/6 * * *` | refreshes the materialized view | the price quantiles |
| `grade-closed-hammer-predictions` (727) | `5 */6 * * *` | grades closed predictions | not the card |

Outside the database, on the owner's Mac under launchd `[code scripts/market/*.plist]`:

| Writer | Schedule | Writes | Feeds |
|---|---|---|---|
| model 31, `scripts/market/live-bands.mjs` | hourly, `ag.nuke.market-live-bands`; its plist is not in the repository `[code docs/ledger/2026-09-30_bat-data-coverage-audit.md:67]`. Its rows landed at about :32 past the hour (23:32, 00:32, 01:32 and 05:32 AST, 2026-12-30 to 31) | `hammer_predictions` | the band; the scored price of a live lot |
| model 32, `scripts/market/live-finish.mjs` + `.py` | minute 45 of each hour | `hammer_predictions`, `live_finish_checks` | the estimate |
| model 33, `scripts/market/live-finish-33.py` | same job, after model 32 | `hammer_predictions` | nothing: the reader has it switched off |

These are a single point outside the database. A lot's band is priced once, when a run first sees the lot, from the sales before it, and is never priced again `[code scripts/market/live-bands.mjs:63]`; so it does not move while the job runs either. When the Mac is asleep or a job is unloaded, new lots get no band and no estimate is written. An estimate drops off the card after 2 hours (the reader's freshness test). A band already written stays: the builder accepts any model-31 row predicted later than 16 days before the lot's end `[reading of the two bodies]`.

### 10.6 Triggers

Six triggers on public card tables and on `vehicles` `[reg index.md section 3, read 22:58]`. A seventh, `validate_card_print_copy` (BEFORE INSERT ON `private.card_print_copies`), guards the print tables, which are empty:

| Trigger | On | Does |
|---|---|---|
| `trg_card_frame_layers_zone_check` | BEFORE INSERT OR UPDATE ON `card_frame_layers` | refuses a layer whose zone is not a zone of its frame or of `*`, or whose frame is not in `card_frames` |
| `trg_log_vehicle_card_claims_removal` | AFTER DELETE ON `vehicle_card_claims`, per statement | logs removed vehicles for the face fold |
| `trg_card_face_fold_forget` | AFTER UPDATE OF `is_public`, `deleted_at` ON `vehicles`, `WHEN (old.is_public IS TRUE AND old.deleted_at IS NULL AND NOT (new.is_public IS TRUE AND new.deleted_at IS NULL))` | deletes the fold row, and removes the id from `card_cabinet_board.live_ids`, when a public car stops being public `[reg functions/card_face_fold_forget.sql:8-10]` |
| `trg_card_face_fold_forget_delete` | AFTER DELETE ON `vehicles`, `WHEN (old.is_public IS TRUE)` | same |
| `trg_sync_card_county_vehicle_home_attrs` | AFTER UPDATE OF `make`, `is_public`, `deleted_at`, `status` ON `vehicles` | keeps the county home row's make and public flag |
| `trg_sync_card_county_vehicle_home_del` | AFTER DELETE ON `vehicles` | same |

No trigger recomputes a card value when a bid, a watcher count, a production row or a vehicle spec changes. Every such recompute waits for a scheduled job or for the next read.

Objects that exist in production and in no migration on main `[reg index.md section 6]`: the table `vehicle_card_claims_removals`; the functions `log_vehicle_card_claims_removal` and `sync_card_county_vehicle_home_attrs`; the triggers `trg_log_vehicle_card_claims_removal` and the two county sync triggers. (`card_cabinets_count` is on main: migration `20261230041500` makes it by renaming `card_cabinets`.) Of the 118 migration files that match a word search for `card_`, 109 are absent from `supabase_migrations.schema_migrations`, whose newest version is 20261223112615; at least 24 of the 118 name no printed-card object. That table is not a record of what a deploy applied: objects from absent files are live.

---
