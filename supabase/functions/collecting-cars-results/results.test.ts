import { assertEquals } from "jsr:@std/assert@1";
import { ccTime, slugOfLot, soldEventRow, unsoldEventRow, validDoc, vehicleRow } from "./results.ts";

const doc = { auctionId: 95159, slug: "1956-chevrolet-bel-air", priceSold: 80000, currencyCode: "aud", currentBid: 80000, noBids: 31,
  dtAuctionEndedUTC: "2026-12-09 05:59:18", dtSoldUTC: "2026-12-09 05:59:18", priceNormalisedUSD: 52608, lotType: "car",
  title: "1956 Chevrolet Bel Air", makeName: "Chevrolet", modelName: "Bel Air", productYear: "1956" };

Deno.test("house clock is UTC without a zone mark", () => {
  assertEquals(ccTime("2026-12-09 05:59:18"), "2026-12-09T05:59:18.000Z");
  assertEquals(ccTime("garbage"), null);
});

Deno.test("a shown price is a verified sale in the house currency", () => {
  const r = soldEventRow(doc, "00000000-0000-0000-0000-000000000001", "2026-12-09T15:00:00.000Z", "run");
  assertEquals([r.event_status, r.final_price, r.currency_code, r.price_verification, r.sold_at, r.source_listing_id],
    ["sold", 80000, "AUD", "verified", "2026-12-09T05:59:18.000Z", "collectingcars.com/for-sale/1956-chevrolet-bel-air"]);
});

Deno.test("a hidden price is a sale without a price and is never verified", () => {
  const r = soldEventRow({ ...doc, isSoldPriceHidden: true }, "00000000-0000-0000-0000-000000000001", "2026-12-09T15:00:00.000Z", "run");
  assertEquals([r.event_status, r.final_price, r.price_verification], ["sold", null, null]);
});

Deno.test("only car lots with an identity and a clock are taken", () => {
  assertEquals(validDoc(doc), true);
  assertEquals(validDoc({ ...doc, lotType: "plate" }), false);
  assertEquals(validDoc({ ...doc, slug: "bad slug" }), false);
  assertEquals(validDoc({ ...doc, dtSoldUTC: null, dtAuctionEndedUTC: null }), false);
});

Deno.test("a never-seen lot gets an ended vehicles row with no sale claim", () => {
  const v = vehicleRow(doc, "2026-12-09T15:00:00.000Z");
  assertEquals([v.sale_status, v.sale_price, v.year, v.platform_source], ["ended", null, 1956, "collecting-cars"]);
});

Deno.test("unsold: slug parse and a not-sold row without a price", () => {
  assertEquals(slugOfLot("https://collectingcars.com/for-sale/2003-bmw-e46-m3-csl-29"), "2003-bmw-e46-m3-csl-29");
  assertEquals(slugOfLot("https://example.com/for-sale/x"), null);
  const row = unsoldEventRow({ vehicle_id: "v", source_listing_id: null, source_url: "https://collectingcars.com/for-sale/a-b",
    ended_at: "2026-11-10T08:00:00Z", current_price: 5000, high_bid: null, bid_count: 3, currency_code: "GBP" }, "2026-12-09T00:00:00Z", "run");
  assertEquals(row.event_status, "unsold");
  assertEquals(row.final_price, null);
  assertEquals(row.high_bid, 5000);
  assertEquals(row.price_kind, "high_bid_unsold");
});
