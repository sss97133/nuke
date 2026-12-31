// The connector gives no stored model estimate, and no deal score, which is the ask set against that estimate.
// Measured 2026-12-31 on public cars with a trusted sale: vehicles.nuke_estimate (v1) misses the sale by 25 to 42% at the
// median, nuke_estimate_current (v2) by 34%, a third of the cars by more than half. The fields stay in the answers as null;
// the columns and their rows are untouched. Values worked out from confirmed sales (value_asset) are not concerned.
export const WITHHELD_ESTIMATE = { nuke_estimate: null, nuke_estimate_confidence: null, deal_score: null };
export const WITHHELD_NOTE = "The stored model estimate is not given: it misses recorded sales by about a third at the median.";
