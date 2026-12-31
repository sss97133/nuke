import assert from "node:assert/strict";
import test from "node:test";
import { catalogTerms, closedInDealWindow, preserveCatalogRow, queuePrice, soldSinceRead } from "./batCatalogTerms.mjs";

const closed = { active: false, timestamp_end: 1796670771, sold_text_timestamp: 1796670771,
  currency: "USD", current_bid: 59500, sold_text: "Sold for USD $63,000 <span> on 12/7/2026 </span>" };
const read = (update = {}) => catalogTerms({ ...closed, ...update });

test("report the later result separately from the auction price and closing day", () => {
  const x = read();
  assert.equal(x.final_bid, 59500);
  assert.equal(x.listing_status, "sold");
  assert.equal(x.sale_price, null);
  assert.equal(x.sale_date, null);
  assert.equal(x.auction_end_date, "2026-12-07");
  assert.deepEqual(x.evidence, { reported_sale_usd: 63000, basis: "different_amounts" });
  assert.equal(queuePrice(x), null);
});

test("qualified dollar closing evidence keeps both amounts, including low bids", () => {
  for (const n of [10, 300, 2400, 59500, 18500000]) {
    const x = read({ sold_text: "Sold for USD $" + n.toLocaleString("en-US"), current_bid: String(n) });
    assert.equal(x.sale_price, n);
    assert.equal(x.final_bid, n);
    assert.equal(x.sale_date, "2026-12-07");
    assert.equal(queuePrice(x), n);
    assert.equal(x.evidence.basis, "matching_amounts");
  }
  assert.equal(read({ current_bid: 63000 }).sale_price, 63000);
});

test("a bid, withdrawal, active lot and malformed or conflicting result never set a sale amount", () => {
  const bid = read({ sold_text: "Bid to USD $59,500" });
  assert.deepEqual([bid.listing_status, bid.sale_price, bid.final_bid], ["ended", null, 59500]);
  assert.equal(queuePrice(bid), 59500);
  for (const s of ["Withdrawn by BaT", "Bid to USD $59,500", "Not Sold for USD $59,500",
    "Sold for USD $5,9500", "Sold for USD $59500.99", "Sold for CAD $59,500",
    "Sold for USD $59,500 Sold for USD $58,000", "Sold for USD $59,500 <script>", "", null]) {
    const x = read({ sold_text: s });
    assert.equal(x.sale_price, null);
    assert.equal(x.sale_date, null);
    assert.equal(x.evidence.reported_sale_usd, null);
  }
  for (const changes of [{ currency: null }, { currency: "GBP" }, { active: true }, { active: null },
    { current_bid: -1 }, { current_bid: true }, { current_bid: 0 }, { current_bid: 63000.5 },
    { timestamp_end: 1e15 }, { sold_text_timestamp: 1796670771 + 86400 }]) {
    const x = read({ current_bid: 63000, ...changes });
    assert.equal(x.sale_price, null);
    assert.equal(x.sale_date, null);
  }
  assert.equal(read({ current_bid: 4e9, sold_text: "Sold for USD $4,000,000,000" }).sale_price, null);
});

test("non-USD catalog amounts never enter dollar fields", () => {
  const x = read({ currency: "EUR", sold_text: "Sold for EUR €59,500" });
  assert.equal(x.listing_status, "sold");
  assert.equal(x.final_bid, null);
  assert.equal(x.sale_price, null);
  assert.equal(queuePrice(x), null);
});

test("an ambiguous revisit must not clear, downgrade or silently replace known sale terms", () => {
  const sale = read({ current_bid: 63000 });
  assert.ok(preserveCatalogRow(sale, read()));
  assert.ok(preserveCatalogRow(sale, read({ sold_text: "Bid to USD $59,500" })));
  assert.ok(preserveCatalogRow(sale, read({ sold_text: "Sold for USD $59,500" })));
  assert.ok(preserveCatalogRow({ final_bid: 5500 }, read({ currency: "GBP" })));
  assert.equal(preserveCatalogRow({ final_bid: 59500, listing_status: "ended" }, read()), false);
  assert.equal(preserveCatalogRow({ final_bid: 63000 }, sale), false);
  assert.equal(preserveCatalogRow(null, sale), false);
});

test("a lot sold after its reserve was not met is read again; one stored sold, still unsold or in euros is not", () => {
  const row = (slug, update) => { const { evidence, ...terms } = read(update);
    return { bat_listing_url: `https://bringatrailer.com/listing/${slug}/`, ...terms, raw_data: { catalog_result: evidence } }; };
  const rows = [row("later-sale"), row("same-price", { current_bid: 63000 }), row("stored-sold"), row("no-lot-row"),
    row("still-unsold", { sold_text: "Bid to USD $59,500 <span> on 12/7/2026 </span>" }),
    row("in-euros", { currency: "EUR", sold_text: "Sold for EUR €63,000 <span> on 12/7/2026 </span>" })];
  const lot = (slug, outcome) => ({ source_url: `https://bringatrailer.com/listing/${slug}`, outcome });
  const lots = [lot("later-sale", "reserve_not_met"), lot("same-price", "bid_to"), lot("stored-sold", "sold"),
    lot("stored-sold", "reserve_not_met"), lot("still-unsold", "reserve_not_met"), lot("in-euros", "reserve_not_met")];
  assert.deepEqual(soldSinceRead(rows, lots).map((r) => r.bat_listing_url.split("/")[4]), ["later-sale", "same-price"]);
});

test("the catalog is read back past BaT's 72 h deal window", () => {
  const close = closed.timestamp_end * 1000, h = 3_600_000;
  assert.equal(closedInDealWindow(closed, close + 72 * h), true);
  assert.equal(closedInDealWindow(closed, close + 97 * h), false);
  assert.equal(closedInDealWindow({}, close), false);
});
