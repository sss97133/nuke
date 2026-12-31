// Run: deno test supabase/functions/sync-live-auctions/pcarEpisodeState.test.ts
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { projectPcarBids } from "./pcarEpisodeState.ts";

const slug = "1989-porsche-911-1797966116650278941", url = `https://pcarmarket.com/auction/${slug}`;
const ends = "2099-01-06T19:52:00+00:00", t1 = "2098-12-31T03:22:10.000Z", t2 = "2098-12-31T03:27:10.000Z";
// fa0f2617: the row once held the car's earlier lot, whose 79,250 is still in high_bid. Its car's row says 79,250 too.
const event = (over: Record<string, unknown> = {}) => ({ id: "fa0f", vehicle_id: "car", source_platform: "pcarmarket", source_url: url, event_type: "auction",
  event_status: "active", current_price: null, high_bid: 79250, bid_count: 3, currency_code: "USD", ended_at: ends, sold_at: null, final_price: null,
  metadata: { reserve_status: "Reserve" }, updated_at: "2026-12-30T23:49:38Z", ...over });
const lot = (over: Record<string, unknown> = {}) => ({ url, current_bid: 10000, bid_count: 4, currency: "USD", auction_end_date: ends,
  raw_data: { synced_at: t1, basta_item_id: "item_1" }, ...over }) as any;
const later = () => Date.now() + 60_000;
const run = async (events: any[], lots: any[], deadline = later()) => {
  const db = fakeVehicleDb([{ id: "car", high_bid: 79250, listing_url: "https://pcarmarket.com/auction/1989-porsche-911-carrera-7" }], { events });
  const out = await projectPcarBids(db.client, lots, deadline);
  return { out, db, writes: db.writes.map((w) => [w.table, w.id]) };
};

Deno.test("the board's bid replaces an earlier lot's on the lot's own event, with the board's currency and read time", async () => {
  const e = event();
  const { out, writes, db } = await run([e], [lot()]);
  assertEquals([out.updated, writes], [1, [["vehicle_events", "fa0f"]]]);
  assertEquals([e.current_price, e.high_bid, e.bid_count, e.currency_code, e.updated_at], [10000, 10000, 4, "USD", t1] as any);
  assertEquals(e.metadata, { reserve_status: "Reserve", source_observed_at: t1, board_item_id: "item_1" } as any);
  assertEquals(db.vehicles[0].high_bid, 79250);   // the car row is the board upsert's
});

Deno.test("a board without a bid or without a currency writes nothing: the stored bid stays", async () => {
  for (const [over, counted] of [[{ current_bid: null, bid_count: 0 }, "no_bid"], [{ currency: null }, "no_currency"]] as const) {
    const e = event();
    const { out, writes } = await run([e], [lot(over)]);
    assertEquals([(out as any)[counted], writes, e.current_price, e.high_bid], [1, [], null, 79250]);
  }
});

Deno.test("an address without an event is counted, and another lot's event is not touched", async () => {
  const { out, writes } = await run([event({ source_url: "https://pcarmarket.com/auction/1989-porsche-911-carrera-7" })], [lot()]);
  assertEquals([out.no_event, out.updated, writes], [1, 0, []]);
});

Deno.test("two open events on one address: neither is chosen", async () => {
  const { out, writes } = await run([event(), event({ id: "twin" })], [lot()]);
  assertEquals([out.ambiguous, writes], [1, []]);
});

Deno.test("a stated result, a passed close or a contradicted event is never written over", async () => {
  for (const over of [{ event_status: "sold", sold_at: "2026-12-30T00:00:00Z", final_price: 90000 }, { event_status: "reserve_not_met" }, { final_price: 90000 },
    { sold_at: "2026-12-30T00:00:00Z" }, { ended_at: "2026-12-30T00:00:00Z" }, { ended_at: null }, { identity_check: "mismatch" }, { duplicate_of_event_id: "x" }, { event_type: "listing" }]) {
    const { out, writes } = await run([event(over)], [lot()]);
    assertEquals([out.updated, writes], [0, []], JSON.stringify(over));
  }
  const closed = await run([event()], [lot({ auction_end_date: "2026-12-30T00:00:00Z" })]);
  assertEquals(closed.writes, []);
});

Deno.test("the same bid again is not written, a moved one is, and an older read never replaces a newer", async () => {
  const e = event();
  await run([e], [lot()]);
  assertEquals((await run([e], [lot({ raw_data: { synced_at: t2 } })])).out.unchanged, 1);
  assertEquals([(await run([e], [lot({ current_bid: 12000, bid_count: 5, raw_data: { synced_at: t2 } })])).out.updated, e.current_price, e.updated_at], [1, 12000, t2] as any);
  assertEquals([(await run([e], [lot({ raw_data: { synced_at: t1 } })])).out.updated, e.current_price], [0, 12000] as any);
});

Deno.test("a result that lands between the read and the write wins", async () => {
  const e = event();
  const db = fakeVehicleDb([], { events: [e] }), from = db.client.from;
  let reads = 0;
  const client = { from: (t: string) => { if (++reads === 2) Object.assign(e, { event_status: "sold", final_price: 90000, updated_at: t2 }); return from(t); } };
  const out = await projectPcarBids(client, [lot()], later());
  assertEquals([out.updated, out.deferred, e.current_price, e.final_price], [0, 1, null, 90000] as any);
});

Deno.test("past its time the rest waits, and a failed read is reported without throwing", async () => {
  assertEquals((await run([event()], [lot()], Date.now() - 1)).out.deferred, 1);
  const out = await projectPcarBids({ from: () => { throw new Error("down"); } }, [lot()], later());
  assertEquals(out.errors, ["down"]);
});
