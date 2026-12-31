# Backend: not covered, and unknown

The functions that put a bid, an end time and the no-reserve flag onto `vehicles` were not read. The number of asks hidden by the stale-production gate is unknown. The first list names what was not read. The second names what was looked at and stayed unknown.

Read: the limits below apply to the reads whose commit, date and times are in [README.md](README.md).

## 15. Not covered, and unknown

Not read:

- The edge function `sync-live-auctions` and the house sync functions: how a bid, an end time and the no-reserve flag get onto `vehicles`.
- The full body of `classified_ask_finds` (80,505 characters): only its `p_cabinet` handling. The shape of an ask's `position` is from the Swift decode.
- `classified_asks_live_refold_stage`, `classified_asks_live_compute`, `market_pulse_live_identity_candidates`, `heat_of`, `bid_curve_v31`, the definitions of `clean_vehicle_prices` and `auction_events_canonical`.
- The comment and event ingest jobs that move `thread_read_at` and `page_read_at`.
- The writers of `vehicle_production_data` and `private.card_production_scope_reviews`.
- Swift, for this family: the frame bodies, the zone panel, the small body and the two `.metal` shaders. They were read for [our card](../ours/README.md). Not read in full for either: `CardEmblem`, `CardPrintedFace`, `ExploreCardSize`, `ExploreBrowseGrid` and most of `ExploreCardDrill`. The definitions of `vehicle_images_public` and `vehicle_image_gallery_eligible` were not read.
- `v_job_health`, `job_governor_ledger`, `job_assay_readings`: health statements about them come from an earlier reading the same evening, labelled `[older map]`.

Unknown:

- The exact minute of the model-31 band writer: its plist is not in the repository. The hours are from the repository's notes and the times of its rows (10.5, [jobs.md](jobs.md)). The other writer (models 32 and 33) left rows at 03:46 and 04:32 AST on 2026-12-31. `live_finish_estimates` was not called (it scans `vehicles`).
- When `yono/condition_spectrometer.py`, the one writer of the condition percentile, last ran.
- Why the newest `card-face-fold` cron row lasted 85.42 s against a 50 s statement timeout and a function clock of 38.9 s.
- How many asks are hidden by the stale-production gate (3.7, [cohort-score.md](cohort-score.md)), and how many cars in all the county sheet counts as "Live now" after their lot ended; only a sample was read (9.4, [cabinets-slab-numbers-claims.md](cabinets-slab-numbers-claims.md)). Both would need a scan of `vehicle_card_cohort`, which was out of bounds.
- Whether a card served from the fold differs from the same card computed live (6.3, [face-fold.md](face-fold.md)) on any real vehicle.
