<!-- evidence:start -->
Measured 2026-12-29 06:36 UTC from the live database by [`scripts/data/readme-stats.mjs`](../scripts/data/readme-stats.mjs), run daily by [`update-stats.yml`](../.github/workflows/update-stats.yml). Read-only. The unit is the lot, never a prediction row: a model's grade for a lot is its last prediction before the lot's close, against the lot's winning bid in `auction_events`. The close is the scheduled one where live frames hold it, else the final one, else the one the predictor believed (`predicted`). Models with no graded lot are not listed.

| Model | Sold lots graded, of lots ended | Median absolute error | Bias (mean signed error) | Hammer inside its stated band | Close: scheduled / final / predicted |
|---|---|---|---|---|---|
| 33 | 5,550 of 8,441 | 13.9% | −0.7% | 4,360 of 5,550 = 78.6% (80% band) | 5,109 / 441 / 0 |
| 32 | 5,708 of 8,662 | 15.7% | +0.5% | 4,623 of 5,708 = 81.0% (80% band) | 5,197 / 511 / 0 |
| 31 | 7,028 of 10,506 | 26.7% | +24.9% | 5,439 of 7,028 = 77.4% (80% band) | 5,976 / 1,052 / 0 |
| 30 | 489 of 980 | 30.7% | +16.2% | 365 of 489 = 74.6% (80% band) | 30 / 459 / 0 |
| 24 | 809 of 1,144 | 24.4% | −12.2% | 210 of 809 = 26.0% (50% band) | 32 / 274 / 503 |
| 13 | 11 of 14 | 13.1% | −16.9% | 2 of 11 = 18.2% (band width unknown) | 0 / 0 / 11 |

- **Lots predicted:** 13,812 distinct lots, in 342,839 of 368,410 prediction rows; 25,571 rows are not keyed to a lot yet (`hammer_predictions`, distinct `auction_event_id`).
- **Lots graded:** 9,296 distinct sold lots, and 19,595 model-lot grades in all, because a lot priced by more than one model is graded once for each (`v_prediction_lot_grades`, horizon `last`, with a hammer; the table is `prediction_accuracy`).
- **Stacks:** 66 registered, 65 at status measured; 3 at coverage 0.9 or above; mean coverage 0.15 (`v_stacks`). Order book SA v3: coverage 0.56, 10 of 18 needs present, 2 partial, 6 missing; status showable.
- **Thesis vein V012 v1** (cited by S03; `vein_ledger`, status active): 68,957 distinct buyers, the top 1% took 14% of lots, 39 won 50 or more (discovery run, as of 2026-09-30). Runs that can grade it: 0 of 1 (`vein_runs`).
- **Live-lot reader replay** (cited from PR #771, 2026-10-07; a replay, not a view, so not recomputed here): 2 minutes before the scheduled close the hammer sat inside its 80% band on 257 of 311 lots the live collector followed (closes 2026-10-05 to 06) = 82.6%. Not out-of-sample: the band's shape was chosen after seeing these lots.
<!-- evidence:end -->
