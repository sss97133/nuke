<!-- evidence:start -->
Measured 2027-01-02 06:34 UTC from the live database by [`scripts/data/readme-stats.mjs`](../scripts/data/readme-stats.mjs), run daily by [`update-stats.yml`](../.github/workflows/update-stats.yml). Read-only. The unit is the lot, never a prediction row: a model's grade for a lot is its last prediction before the lot's close, against the lot's winning bid in `auction_events`. The close is the scheduled one where live frames hold it, else the final one, else the one the predictor believed (`predicted`). Models with no graded lot are not listed.

| Model | Sold lots graded, of lots ended | Median absolute error | Bias (mean signed error) | Hammer inside its stated band | Close: scheduled / final / predicted |
|---|---|---|---|---|---|
| 33 | 5,854 of 8,899 | 13.9% | −0.4% | 4,595 of 5,854 = 78.5% (80% band) | 5,378 / 476 / 0 |
| 32 | 6,012 of 9,120 | 15.6% | +0.7% | 4,863 of 6,012 = 80.9% (80% band) | 5,466 / 546 / 0 |
| 31 | 7,301 of 10,867 | 26.8% | +25.4% | 5,654 of 7,301 = 77.4% (80% band) | 6,213 / 1,088 / 0 |
| 30 | 489 of 980 | 30.7% | +16.2% | 365 of 489 = 74.6% (80% band) | 30 / 459 / 0 |
| 24 | 809 of 1,144 | 24.4% | −12.2% | 210 of 809 = 26.0% (50% band) | 32 / 274 / 503 |
| 13 | 11 of 14 | 13.1% | −16.9% | 2 of 11 = 18.2% (band width unknown) | 0 / 0 / 11 |

- **Lots predicted:** 14,277 distinct lots, in 358,684 of 379,384 prediction rows; 20,700 rows are not keyed to a lot yet (`hammer_predictions`, distinct `auction_event_id`).
- **Lots graded:** 9,627 distinct sold lots, and 20,476 model-lot grades in all, because a lot priced by more than one model is graded once for each (`v_prediction_lot_grades`, horizon `last`, with a hammer; the table is `prediction_accuracy`).
- **Stacks:** 67 registered, 65 at status measured; 6 at coverage 0.9 or above; mean coverage 0.29 (`v_stacks`). Order book SA v4: coverage 0.67, 12 of 18 needs present, 0 partial, 6 missing; status showable.
- **Thesis vein V012 v1** (cited by S03; `vein_ledger`, status active): 68,957 distinct buyers, the top 1% took 14% of lots, 39 won 50 or more (discovery run, as of 2026-09-30). Runs that can grade it: 0 of 1 (`vein_runs`).
- **Live-lot reader replay** (cited from PR #771, 2026-10-07; a replay, not a view, so not recomputed here): 2 minutes before the scheduled close the hammer sat inside its 80% band on 257 of 311 lots the live collector followed (closes 2026-10-05 to 06) = 82.6%. Not out-of-sample: the band's shape was chosen after seeing these lots.
<!-- evidence:end -->
