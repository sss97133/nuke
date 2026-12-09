<!-- evidence:start -->
Measured 2026-12-09 06:44 UTC from the live database by [`scripts/data/readme-stats.mjs`](../scripts/data/readme-stats.mjs), run daily by [`update-stats.yml`](../.github/workflows/update-stats.yml). Read-only. The unit is the lot, never a prediction row: a model's grade for a lot is its last prediction before the lot's close, against the lot's winning bid in `auction_events`. The close is the scheduled one where live frames hold it, else the final one, else the one the predictor believed (`predicted`). Models with no graded lot are not listed.

| Model | Sold lots graded, of lots ended | Median absolute error | Bias (mean signed error) | Hammer inside its stated band | Close: scheduled / final / predicted |
|---|---|---|---|---|---|
| 33 | 3,715 of 5,850 | 14.9% | −1.3% | 2,875 of 3,715 = 77.4% (80% band) | 3,511 / 204 / 0 |
| 32 | 3,848 of 6,013 | 16.5% | +0.5% | 3,086 of 3,848 = 80.2% (80% band) | 3,574 / 274 / 0 |
| 31 | 5,539 of 8,392 | 26.7% | +22.7% | 4,307 of 5,539 = 77.8% (80% band) | 4,715 / 824 / 0 |
| 30 | 489 of 980 | 30.7% | +16.2% | 365 of 489 = 74.6% (80% band) | 30 / 459 / 0 |
| 24 | 808 of 1,143 | 24.5% | −12.2% | 210 of 808 = 26.0% (50% band) | 31 / 274 / 503 |
| 13 | 11 of 14 | 13.1% | −16.9% | 2 of 11 = 18.2% (band width unknown) | 0 / 0 / 11 |

- **Lots predicted:** 11,219 distinct lots, in 259,722 of 294,330 prediction rows; 34,608 rows are not keyed to a lot yet (`hammer_predictions`, distinct `auction_event_id`).
- **Lots graded:** 7,459 distinct sold lots, and 14,410 model-lot grades in all, because a lot priced by more than one model is graded once for each (`v_prediction_lot_grades`, horizon `last`, with a hammer; the table is `prediction_accuracy`).
- **Stacks:** 66 registered, 65 at status measured; 3 at coverage 0.9 or above; mean coverage 0.16 (`v_stacks`). Order book SA v3: coverage 0.50, 9 of 18 needs present, 3 partial, 6 missing; status showable.
- **Thesis vein V012 v1** (cited by S03; `vein_ledger`, status active): 68,957 distinct buyers, the top 1% took 14% of lots, 39 won 50 or more (discovery run, as of 2026-09-30). Runs that can grade it: 0 of 1 (`vein_runs`).
- **Live-lot reader replay** (cited from PR #771, 2026-10-07; a replay, not a view, so not recomputed here): 2 minutes before the scheduled close the hammer sat inside its 80% band on 257 of 311 lots the live collector followed (closes 2026-10-05 to 06) = 82.6%. Not out-of-sample: the band's shape was chosen after seeing these lots.
<!-- evidence:end -->
