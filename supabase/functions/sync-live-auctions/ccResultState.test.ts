import { assertEquals } from "jsr:@std/assert@1";
import { CC_NOT_SOLD_WAIT_MS, ccNotSoldRow, settleCcNotSold } from "./ccResultState.ts";

const url = "https://collectingcars.com/for-sale/1965-ford-cortina-mk1";
const end = "2026-12-08T19:30:45.000Z", now = Date.parse(end) + CC_NOT_SOLD_WAIT_MS + 60_000;
const event = { id: "ev-1", vehicle_id: "veh-1", source_url: url, source_listing_id: "collectingcars.com/for-sale/1965-ford-cortina-mk1",
  event_type: "auction", event_status: "active", ended_at: "2026-12-08T19:30:00+00:00", sold_at: null, identity_check: null,
  source_suspect: null, metadata: { auction_id: "95125", source_observed_at: "2026-12-08T19:30:08.263Z" } };
// Retained production field values (observation 1b7182d9, 2026-12-09); ids are fixture ids.
const notSold = { id: "obs-ns", vehicle_id: "veh-1", source_identifier: "collecting-cars-result:95125:not_sold", source_url: url,
  observed_at: end, is_superseded: false, structured_data: { auction_outcome: "not_sold", sale_status: "not_sold", sale_price: null,
    final_bid: 22250, currency: "EUR", bid_count: 46, auction_end_date: end, auction_id: "95125", basis: "absent from the house's sold index 12 h after the close",
    final_bid_read_at: "2026-12-08T19:30:08.263629+00:00" } };
const sold = { ...notSold, id: "obs-s", source_identifier: "collecting-cars-result:95125:sold",
  structured_data: { ...notSold.structured_data, auction_outcome: "sold", sale_price: 25000 } };

Deno.test("a held not-sold result folds into the active episode as unsold, high bid unverified and cited", () => {
  const plan = ccNotSoldRow(event, [notSold], now, "run-1");
  if ("skip" in plan) throw Error(plan.skip);
  const r = plan.row as any;
  assertEquals([r.event_status, r.price_kind, r.sale_outcome, r.high_bid, r.high_bid_currency, r.source_listing_id],
    ["unsold", "high_bid_unsold", undefined, 22250, "EUR", event.source_listing_id]);
  assertEquals([r.final_price, r.sold_at, r.price_verification, r.ended_at], [undefined, undefined, undefined, undefined]);
  assertEquals(r.metadata.cc_not_sold.observation_id, "obs-ns");
  assertEquals(plan.observedAt, end);
});

Deno.test("a sold result for the same auction wins; another auction's result never applies", () => {
  assertEquals(ccNotSoldRow(event, [notSold, sold], now, "r"), { skip: "sold_result" });
  assertEquals(ccNotSoldRow({ ...event, metadata: { auction_id: "1" } }, [notSold], now, "r"), { skip: "no_result" });
  assertEquals(ccNotSoldRow(event, [{ ...notSold, vehicle_id: "veh-2" }], now, "r"), { skip: "no_result" });
});

Deno.test("waits 72 h after the close; refuses settled, suspect, mismatched or off-clock rows", () => {
  assertEquals(ccNotSoldRow(event, [notSold], Date.parse(end) + 3_600_000, "r"), { skip: "waiting" });
  for (const e of [{ ...event, event_status: "sold" }, { ...event, sold_at: end }, { ...event, identity_check: "mismatch" },
    { ...event, source_suspect: ["vehicle_id"] }, { ...event, source_url: url + "-2" }, { ...event, ended_at: "2026-12-01T00:00:00Z" }])
    assertEquals(ccNotSoldRow(e, [notSold], now, "r"), { skip: "refused" });
  assertEquals(ccNotSoldRow(event, [notSold, { ...notSold, id: "dup" }], now, "r"), { skip: "refused" });
  assertEquals(ccNotSoldRow(event, [{ ...notSold, structured_data: { ...notSold.structured_data, sale_price: 1 } }], now, "r"), { skip: "refused" });
});

Deno.test("the fold writes through the keyed episode writer with the result clock, bounded", async () => {
  const q = (data: any) => { const c: any = new Proxy({}, { get: (_t, k) => k === "then" ? (r: any) => r({ data, error: null }) : k === "maybeSingle" ? () => c : () => c }); return c; };
  const db = { from: (t: string) => q(t === "observation_sources" ? { id: "src" } : t === "vehicle_events" ? [event] : [notSold]) };
  const calls: any[] = [];
  const realNow = Date.now; Date.now = () => now;
  try {
    const out = await settleCcNotSold(db, now + 10_000, 15, async (_db: any, row: any, policy: any) => { calls.push([row, policy]); return { action: "updated", id: "ev-1" }; });
    assertEquals([out.candidates, out.settled, out.errors.length], [1, 1, 0]);
    assertEquals([calls[0][1].writer, calls[0][1].sourceObservedAt, calls[0][1].compactMetadataCas], ["sync-live-auctions:cc-result-settle", end, true]);
  } finally { Date.now = realNow; }
});
