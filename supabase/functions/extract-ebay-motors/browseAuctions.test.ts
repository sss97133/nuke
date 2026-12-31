// Contract tests for the open-auctions action. FIXTURES, not captured eBay data: the summaries are synthetic, shaped on
// the field names of a production Browse search response read 2026-10-20 (itemId, legacyItemId, title, currentBidPrice,
// bidCount, itemEndDate, price, buyingOptions, image, itemLocation). Item ids are invented.
import { assertEquals } from "jsr:@std/assert@1";
import { auctions, itemUrls, liveRow, liveState } from "./browseAuctions.ts";
import { ItemGone } from "./browseApi.ts";
import { mergeReplay, type ReplayEntry, type ReplayStore } from "./auctionReplay.ts";

const NOW = Date.parse("2026-10-20T20:00:00.000Z");
const at = (h: number) => new Date(NOW + h * 3_600_000).toISOString();
const lot = (id: string, o: { title?: string; bids?: number; bid?: string; ends?: string; bin?: string } = {}) => ({
  itemId: `v1|${id}|0`, legacyItemId: id, title: o.title ?? "1969 Chevrolet Camaro", bidCount: o.bids ?? 0,
  currentBidPrice: { value: o.bid ?? "5000.00", currency: "USD" }, itemEndDate: o.ends ?? at(3),
  buyingOptions: o.bin ? ["FIXED_PRICE", "AUCTION"] : ["AUCTION"], ...(o.bin ? { price: { value: o.bin, currency: "USD" } } : {}),
  image: { imageUrl: `https://i.ebayimg.com/images/g/${id}/s-l225.jpg` }, itemLocation: { postalCode: "891**", country: "US" },
  itemWebUrl: `https://www.ebay.com/itm/${id}?hash=x`,
});

// ---- fakes --------------------------------------------------------------------------------------------------------
type Op = { op: string; args: unknown[] };
interface World {
  persist?: boolean;
  reads?: { table: string; count: number }[];
  failScalar?: boolean;
  failEpisode?: boolean;
  deleted?: string[];                                     // vehicle ids that are deleted
  snapshots: string[];                                    // item keys with a stored capture
  vehicles: any[];                                        // vehicles rows (listing_url, platform_source, ...)
  episodes?: any[];                                       // auction-format listing episodes past their end
  rpcs: { name: string; args: any }[];
  updates: { table: string; patch: any }[];
}
function fakeSb(w: World) {
  const run = (table: string, ops: Op[]) => {
    const has = (op: string, col?: string) => ops.find((o) => o.op === op && (col === undefined || o.args[0] === col));
    const inList = (has("in", "listing_url")?.args[1] ?? []) as string[];
    if (has("in")) w.reads?.push({ table, count: (has("in")!.args[1] as any[]).length });
    if (ops.some((o) => o.op === "update")) {
      const patch = ops.find((o) => o.op === "update")!.args[0] as any;
      w.updates.push({ table, patch });
      if (w.failEpisode && table === "vehicle_events") return { data: null, error: { message: "episode unavailable" } };
      if (w.persist && table === "vehicle_events") {
        const row = w.episodes?.find(e => e.id === has("eq", "id")?.args[1]);
        if (row) Object.assign(row, patch);
      }
      return { data: [{ id: "ev1" }], error: null };
    }
    if (table === "listing_page_snapshots") return { data: w.snapshots.map((k) => ({ listing_url: `https://www.ebay.com/itm/${k}` })).filter((r) => inList.includes(r.listing_url)), error: null };
    if (table === "vehicles" && has("in", "id")) return { data: (has("in", "id")!.args[1] as string[]).map((id) => ({ id, deleted_at: w.deleted?.includes(id) ? "2026-03-10T00:00:00Z" : null })), error: null };
    if (table === "vehicles" && has("maybeSingle")) return { data: { id: has("eq", "id")!.args[1], deleted_at: "2026-03-10T00:00:00Z" }, error: null };
    if (table === "vehicles" && has("in", "listing_url")) return { data: w.vehicles.filter((v) => inList.includes(v.listing_url)), error: null };
    if (table === "vehicles" && has("eq", "sale_status")) return { data: w.vehicles.filter((v) => v.sale_status === "auction_live" && v.platform_source === "ebay-motors"), error: null };
    if (table === "vehicle_events" && has("in", "source_listing_id")) return { data: (w.episodes ?? []).filter(e => ((has("in", "source_listing_id")?.args[1] ?? []) as string[]).includes(e.source_listing_id)), error: null };
    if (table === "vehicle_events" && has("contains")) return { data: w.episodes ?? [], error: null };
    if (table === "vehicle_events" && has("eq", "source_listing_id")) return { data: w.persist
      ? (w.episodes ?? []).filter(e => e.source_listing_id === has("eq", "source_listing_id")?.args[1])
      : [{ id: "ev1", metadata: {}, sold_at: null, ended_at: null }], error: null };
    return { data: [], error: null };
  };
  const builder = (table: string) => {
    const ops: Op[] = [];
    const b: any = new Proxy({}, {
      get: (_t, p: string) => p === "then"
        ? (res: any, rej: any) => Promise.resolve(run(table, ops)).then(res, rej)
        : (...args: unknown[]) => { ops.push({ op: p, args }); return b; },
    });
    return b;
  };
  return {
    from: (t: string) => builder(t),
    rpc: async (name: string, args: any) => { w.rpcs.push({ name, args });
      if (w.failScalar && name === "upsert_live_auction_vehicles") return { data: null, error: { message: "scalar unavailable" } };
      if (w.persist && name === "upsert_live_auction_vehicles") for (const row of args.p_rows) {
        const own = w.vehicles.find(v => v.listing_url === row.listing_url);
        if (own) Object.assign(own, row, { high_bid: row.sale_price });
      }
      return { data: name === "end_live_auctions_absent" ? 1 : (args.p_rows?.length ?? 0), error: null }; },
  };
}
function fakeClient(pages: any[][], o: { remaining?: number; total?: number; items?: Record<string, any> } = {}) {
  const c: any = {
    calls: 0, searches: [] as number[], items: [] as string[],
    remainingToday: async () => { c.calls++; return { remaining: o.remaining ?? 4000, limit: 5000, resetAt: null }; },
    search: async (q: { offset: number; filter: string; sort: string }) => {
      c.calls++; c.searches.push(q.offset);
      assertEquals([q.filter, q.sort], ["buyingOptions:{AUCTION}", "endingSoonest"]);
      const i = q.offset / 200;
      const total = o.total ?? pages.length * 200;     // each fixture page stands for a full page of 200
      return { total, itemSummaries: pages[i] ?? [], next: i + 1 < pages.length ? "next" : null };
    },
    getItem: async (id: string) => { c.calls++; c.items.push(id); if (o.items?.[id]) return o.items[id]; throw new ItemGone(id); },
  };
  return c;
}
const held = (id: string, extra: Record<string, unknown> = {}) => ({
  id: `veh-${id}`, listing_url: `https://ebay.com/itm/${id}`, platform_source: "ebay-motors", sale_status: "available", auction_status: null,
  high_bid: null, auction_end_date: null, origin_metadata: { import_source: "ingest", import_date: "2026-10-19" }, title: "1969 Chevrolet Camaro",
  year: 1969, make: "Chevrolet", model: "Camaro", ...extra,
});
const world = (w: Partial<World>): World => ({ snapshots: [], vehicles: [], rpcs: [], updates: [], ...w });
const admitted = async (_sb: any, input: any) => ({ observationId: "observation-fixture", snapshotId: "snapshot-fixture", observedAt: input.observedAt });
const noReplay = { load: async () => [], retain: async () => [], summary: async () => { throw Error("no queued fixture"); }, merge: async () => ({ pending: 0, overflow: 0 }) };
const open = { take: async () => null };                  // a ledger with room left today

function replayFixture(count = 3) {
  const summaries = Array.from({ length: count }, (_, i) => lot(String(700000000000 + i), { bids: i + 1, bid: String(1000 + i), ends: at(3 + i) }));
  const w = world({ persist: true, vehicles: summaries.map((s, i) => held(s.legacyItemId, { id: `00000000-0000-4000-8000-${String(i + 1).padStart(12, "0")}` })) });
  w.episodes = w.vehicles.map((v, i) => ({ id: `event-${i}`, vehicle_id: v.id, source_listing_id: summaries[i].legacyItemId,
    source_url: v.listing_url, event_status: "active", metadata: {}, ended_at: null, sold_at: null }));
  let queue: ReplayEntry[] = [];
  const preserved = new Map<string, any>();
  const store: ReplayStore = {
    load: async () => queue,
    retain: async (page, candidates) => candidates.map(c => {
      const e = { ...c, snapshotId: `11111111-1111-4111-8111-${String(preserved.size + 1).padStart(12, "0")}`,
        sha256: "a".repeat(64), readAt: page.readAt, pageUrl: page.url, method: page.method };
      preserved.set(e.snapshotId, page.items.find(s => s.legacyItemId === e.key)); return e;
    }),
    summary: async e => preserved.get(e.snapshotId),
    merge: async (adds, acks) => { const m = mergeReplay(queue, adds, acks); queue = m.entries; return { pending: queue.length, overflow: m.overflow }; },
  };
  const admissions: any[] = [];
  const writer = async (_sb: any, input: any) => { admissions.push(input); return { observationId: `obs-${admissions.length}`, snapshotId: `snapshot-${admissions.length}`, observedAt: input.observedAt }; };
  return { w, summaries, store, writer, admissions, preserved, queue: () => queue };
}

Deno.test("held snapshot debt converges in unused slots without any additional Browse calls or invented capture clocks", async () => {
  const f = replayFixture();
  const first = await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxPages: 1, maxItems: 0, maxSnapshots: 1,
    now: () => NOW, ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals([first.auctions.snapshots_admitted, first.auctions.replay.pending], [1, 2]);
  for (const expected of [1, 0]) {
    const noSource = fakeClient([], { remaining: 0 });
    const result = await auctions(fakeSb(f.w), noSource, { maxItems: 0, maxSnapshots: 1,
      now: () => NOW + 60_000, ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    assertEquals([noSource.searches.length, noSource.items.length, result.auctions.replay.admitted, result.auctions.replay.pending], [0, 0, 1, expected]);
  }
  assertEquals(f.admissions.map(p => p.summary.legacyItemId), f.summaries.map(s => s.legacyItemId));
  assertEquals(f.admissions.every(p => p.observedAt === new Date(NOW).toISOString()), true);
  assertEquals(f.admissions.every(p => p.sourceCapture?.snapshot_id && p.sourceCapture.fetched_at === p.observedAt), true);
  assertEquals(f.preserved.size, 3); // Delivery never deletes retained source history.
  const again = await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { now: () => NOW + 120_000,
    replayStore: f.store, snapshotWriter: f.writer, ledger: open });
  assertEquals([again.auctions.snapshots_admitted, f.queue().length, f.admissions.length], [0, 0, 3]);
});

Deno.test("zero admission budget retains pending native state; failed admission retries the same capture", async () => {
  const f = replayFixture(1);
  const queued = await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 0, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals([queued.auctions.snapshots_admitted, f.queue().length], [0, 1]);
  const failed = await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { maxSnapshots: 1, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: async () => { throw Error("canonical door unavailable"); } });
  assertEquals([failed.ok, failed.auctions.replay.admitted, f.queue().length], [false, 0, 1]);
  const retried = await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { maxSnapshots: 1, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals([retried.auctions.replay.admitted, f.queue().length], [1, 0]);
});

Deno.test("admitted evidence stays queued until episode and scalar projections succeed", async () => {
  for (const failure of ["failEpisode", "failScalar"] as const) {
    const f = replayFixture(1);
    await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 0, now: () => NOW,
      ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    f.w[failure] = true;
    await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { maxSnapshots: 1, now: () => NOW,
      ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    assertEquals(f.queue().length, 1);
    f.w[failure] = false;
    await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { maxSnapshots: 1, now: () => NOW,
      ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    assertEquals(f.queue().length, 0);
    assertEquals(f.w.vehicles[0].high_bid, 1000);
    // A projected episode is reused; scalar retry does not create another observation.
    if (failure === "failScalar") assertEquals(f.admissions.length, 1);
  }
});

Deno.test("a lot whose only episode is on a deleted vehicle is not read again, written or captured; it is filed", async () => {
  const f = replayFixture(1), id = f.w.episodes![0].vehicle_id;
  f.w.vehicles = []; f.w.deleted = [id];
  const client = fakeClient([f.summaries]);
  const r = await auctions(fakeSb(f.w), client, { now: () => NOW, ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals([client.items, f.admissions.length, r.auctions.unheld.vintage + r.auctions.unheld.other, r.auctions.held_elsewhere], [[], 0, 0, 1]);
  assertEquals(f.w.rpcs.filter((c) => c.name === "record_revision_item").map((c) => [c.args.p_vehicle_id, c.args.p_detail.reason]), [[id, "lot_on_deleted_vehicle"]]);
});

Deno.test("replay ownership reads are batched for the bounded 200 candidate window", async () => {
  const f = replayFixture(200);
  await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 0, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  f.w.reads = [];
  await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { maxSnapshots: 0, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals(f.w.reads.filter(r => r.table === "vehicle_events").length, 2);
  // Four by listing URL, two for the deleted check on the episodes' vehicles.
  assertEquals(f.w.reads.filter(r => r.table === "vehicles").length, 6);
  assertEquals(f.w.reads.every(r => r.count <= 100), true);
  assertEquals(f.queue().length, 200);
});

Deno.test("a newer scalar clock fences replay even with a stale episode", async () => {
  for (const field of ["source_observed_at", "last_sync"]) {
    const f = replayFixture(1);
    await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 0, now: () => NOW,
      ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    f.w.vehicles[0].origin_metadata[field] = at(1);
    const result = await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { now: () => NOW,
      ledger: open, replayStore: f.store, snapshotWriter: f.writer });
    assertEquals([result.auctions.replay.obsolete, f.admissions.length, f.queue().length], [1, 0, 0]);
  }
});

Deno.test("native page archival reserves time for current evidence admission", async () => {
  const f = replayFixture(1);
  const store = { ...f.store, retain: async (_p: any, _c: any, deadline: number) => {
    assertEquals(deadline <= Date.now() + 8000, true);
    throw Error("archive stage deadline");
  } };
  const result = await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 1, now: () => NOW,
    ledger: open, replayStore: store, snapshotWriter: f.writer });
  assertEquals([result.auctions.replay.retention_failed, f.admissions.length], [1, 1]);
});

Deno.test("queued snapshots never steal identity, overwrite a newer source read or reopen terminal lots", async () => {
  const f = replayFixture();
  await auctions(fakeSb(f.w), fakeClient([f.summaries]), { maxItems: 0, maxSnapshots: 0, now: () => NOW,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  f.w.episodes![0].vehicle_id = "00000000-0000-4000-8000-000000000099";
  f.w.episodes![1].metadata.source_observed_at = at(1);
  f.w.episodes![2].event_status = "sold"; // Terminal even though native end is well outside closing window.
  const result = await auctions(fakeSb(f.w), fakeClient([], { remaining: 0 }), { now: () => NOW + 2 * 3_600_000,
    ledger: open, replayStore: f.store, snapshotWriter: f.writer });
  assertEquals([result.auctions.replay.identity_refused, result.auctions.replay.obsolete, result.auctions.replay.terminal_or_expired], [1, 1, 1]);
  assertEquals([f.admissions.length, f.queue().length, f.preserved.size], [0, 0, 3]);
});

// ---- the live state ---------------------------------------------------------------------------------------------------
Deno.test("a bid is the high bid; with no bid the current price is the opening price and high_bid stays empty", () => {
  assertEquals(liveState(lot("100000000001", { bids: 14, bid: "3827.60" })).highBid, 3827);   // whole dollars, never rounded up
  const none = liveState(lot("100000000002", { bids: 0, bid: "9500.00", bin: "18000.00" }));
  assertEquals([none.highBid, none.bidCount, none.currency, none.buyItNow], [null, 0, "USD", "18000.00"]);
});

Deno.test("the live row keeps the vehicle's own URL and metadata, and is null when nothing the writer compares changed", () => {
  const s = lot("100000000001", { bids: 3, bid: "7100.00", ends: at(5) });
  const r = liveRow(held("100000000001"), s, at(0))!;
  assertEquals([r.listing_url, r.sale_status, r.auction_status, r.sale_price, r.auction_end_date, r.platform_source],
    ["https://ebay.com/itm/100000000001", "auction_live", "active", 7100, at(5), "ebay-motors"]);
  const om = r.origin_metadata as any;
  assertEquals([om.import_source, om.currency, om.bid_count, om.current_bid_kind, om.external_id], ["ingest", "USD", 3, "high_bid", "100000000001"]);
  assertEquals(liveRow(held("100000000001", { sale_status: "auction_live", auction_status: "active", high_bid: 7100, auction_end_date: at(5), origin_metadata: { ...om, auction_observation_id: "held-observation" } }), s, at(0)), null);
  assertEquals(liveRow(held("100000000001", { sale_status: "auction_live", auction_status: "active", high_bid: 7000, auction_end_date: at(5) }), s, at(0))?.sale_price, 7100);
});

// ---- a run ------------------------------------------------------------------------------------------------------------
Deno.test("a partial pass writes held lots' live state and ends nothing, even a held live lot past its end", async () => {
  const w = world({
    snapshots: ["100000000001", "100000000009"],
    vehicles: [
      held("100000000001"),
      { ...held("100000000009"), sale_status: "auction_live", auction_end_date: at(-2) },   // past its end, not on page 1
    ],
  });
  const client = fakeClient([[lot("100000000001", { bids: 2, bid: "4100.00" })], [lot("100000000003")]]);
  const rep = await auctions(fakeSb(w), client, { replayStore: noReplay, maxPages: 1, maxItems: 0, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([rep.auctions.complete, rep.auctions.pages_read, rep.auctions.held_rows], [false, 1, 1]);
  assertEquals(w.updates.filter((u) => u.table === "live_board_houses"), []);   // a partial pass moves no clock
  assertEquals(w.rpcs.map((r) => r.name), ["upsert_live_auction_vehicles"]);
  assertEquals(w.rpcs[0].args.p_rows.map((r: any) => [r.listing_url, r.sale_price]), [["https://ebay.com/itm/100000000001", 4100]]);
  assertEquals(w.updates.length, 1);                                   // admitted episode state, no listing episode ended
  assertEquals(w.updates[0].patch.event_status, undefined); // existing status preserved
  assertEquals(rep.calls, 1);                                          // the two rate-limit reads are not Browse calls
});

Deno.test("ended is written only after a complete pass: absent and past its end, both spellings kept, no outcome", async () => {
  const w = world({
    snapshots: ["100000000001"],
    vehicles: [
      held("100000000001", { sale_status: "auction_live", auction_status: "active", high_bid: 4100, auction_end_date: at(3), origin_metadata: { bid_count: 2, currency: "USD", current_bid: "4100.00", current_bid_kind: "high_bid", buy_it_now: null, buying_options: ["AUCTION"], auction_observation_id: "held-observation" } }),
      { ...held("100000000008"), sale_status: "auction_live", auction_end_date: at(6) },      // absent, still before its end: stays
      { ...held("100000000009"), sale_status: "auction_live", auction_end_date: at(-2) },     // absent and past its end: ends
    ],
    episodes: [{ vehicle_id: "veh-100000000009", source_listing_id: "100000000009", source_url: "https://www.ebay.com/itm/100000000009", metadata: { listing_ends_at: at(-2) } }],
  });
  const client = fakeClient([[lot("100000000001", { bids: 2, bid: "4100.00" })], [lot("100000000002", { ends: at(30) })]]);
  const rep = await auctions(fakeSb(w), client, { replayStore: noReplay, maxPages: 5, maxItems: 0, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([rep.auctions.complete, rep.auctions.pages_read, rep.auctions.unchanged], [true, 2, 1]);
  assertEquals(w.updates.filter((u) => u.table === "live_board_houses").map((u) => u.patch), [{ last_full_read_at: new Date(NOW).toISOString(), last_full_read_lots: [w.vehicles[0].id] }]);
  const end = w.rpcs.find((r) => r.name === "end_live_auctions_absent")!;
  assertEquals(end.args.p_platform, "ebay-motors");
  const keep = new Set(end.args.p_live_urls as string[]);
  for (const u of [...itemUrls("100000000001"), ...itemUrls("100000000002"), "https://ebay.com/itm/100000000008"]) assertEquals(keep.has(u), true, u);
  assertEquals(keep.has("https://ebay.com/itm/100000000009"), false);
  assertEquals(rep.auctions.ended_vehicles, 1);
  assertEquals(rep.auctions.ended_episodes, 1);
  const patch = w.updates[0].patch;
  assertEquals([patch.event_status, patch.metadata.removal.basis], ["ended", "absent_from_complete_auction_pass"]);
  for (const k of ["sold_at", "sold_price", "sale_price", "final_price", "outcome"]) assertEquals(k in patch, false, k);
});

Deno.test("the call budget stops the action: the floor caps searches, a partial pass ends nothing", async () => {
  const w = world({ vehicles: [{ ...held("100000000009"), sale_status: "auction_live", auction_end_date: at(-2) }] });
  const pages = Array.from({ length: 18 }, (_, i) => [lot(String(200000000000 + i))]);
  const client = fakeClient(pages, { remaining: 103 });
  const rep = await auctions(fakeSb(w), client, { replayStore: noReplay, maxPages: 20, maxItems: 0, floor: 100, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([client.searches.length, rep.auctions.complete, rep.calls], [3, false, 3]);
  assertEquals(rep.stopped?.startsWith("budget"), true);
  assertEquals(w.rpcs.some((r) => r.name === "end_live_auctions_absent"), false);
});

Deno.test("the daily cap stops the action: each Browse call is counted in the day's ledger before it is made", async () => {
  let count = 398;                                        // two calls left of 400 today
  const keys: string[] = [];
  const sb: any = { ...fakeSb(world({})), rpc: async (name: string, args: any) => {
    assertEquals(name, "rate_limit_increment"); keys.push(args.p_key); return { data: ++count, error: null }; } };
  const pages = Array.from({ length: 18 }, (_, i) => [lot(String(500000000000 + i))]);
  const client = fakeClient(pages);
  const rep = await auctions(sb, client, { replayStore: noReplay, maxPages: 20, maxItems: 0, dailyCap: 400, now: () => NOW });
  assertEquals([client.searches.length, rep.auctions.complete], [2, false]);
  assertEquals(rep.stopped?.startsWith("daily cap"), true);
  assertEquals(keys[0], "ebay-auctions:browse:2026-10-20");   // the Pacific day eBay's quota runs on
});

Deno.test("under the floor nothing is called", async () => {
  const client = fakeClient([[lot("100000000001")]], { remaining: 90 });
  const rep = await auctions(fakeSb(world({})), client, { floor: 100, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([client.searches.length, client.items.length, rep.stopped?.startsWith("quota")], [0, 0, true]);
});

Deno.test("max_calls caps landings; first slot closes soonest and remaining slots prefer vintage", async () => {
  const page = [
    lot("300000000001", { title: "2019 Dodge Charger", ends: at(1) }),
    lot("300000000002", { title: "1972 Ford Bronco", ends: at(2) }),
    lot("300000000003", { title: "1965 Ford Mustang", ends: at(4) }),
    lot("300000000004", { title: "1966 Ford Mustang", ends: at(0.2) }),   // Still open inside 30 minutes: eligible.
  ];
  const client = fakeClient([page]);
  const rep = await auctions(fakeSb(world({})), client, { maxPages: 1, maxItems: 5, maxCalls: 3, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals(client.items, ["v1|300000000004|0", "v1|300000000002|0"]);   // 1 search + 2 getItem = the cap
  assertEquals([rep.calls, rep.auctions.unheld.vintage, rep.auctions.unheld.other], [3, 3, 1]);
  assertEquals(rep.auctions.left, { vintage: 1, other: 1 });
});

Deno.test("a modern auction closing in20minutes receives one existing discovery slot", async () => {
  const page = [lot("300000000011", { title: "1972 Ford Bronco", ends: at(2) }),
    lot("300000000012", { title: "2022 Ford Bronco", ends: at(1 / 3) }),
    lot("300000000013", { title: "1965 Ford Mustang", ends: at(4) }),
    lot("300000000014", { title: "2023 Ford Bronco", ends: at(-1) })];
  const client = fakeClient([page]);
  await auctions(fakeSb(world({})), client, { maxPages: 1, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals(client.items, ["v1|300000000012|0", "v1|300000000011|0"]);
  assertEquals(new Set(client.items).size, 2);
});

Deno.test("a lot that closes before getItem returns is not landed", async () => {
  const s = lot("300000000031", { title: "2022 Ford Bronco", ends: at(0.01) });
  const client = fakeClient([[s]], { items: { [s.itemId]: { ...s, itemEndDate: at(-1) } } });
  const w = world({});
  const result = await auctions(fakeSb(w), client, { now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([client.items.length, result.landed, result.blips, result.auctions.landed_live, result.errors.length], [1, 0, 0, 0, 0]);
});

Deno.test("an invalid getItem end cannot admit an apparently open summary", async () => {
  const s = lot("300000000041", { title: "2022 Ford Bronco", ends: at(1) });
  const client = fakeClient([[s]], { items: { [s.itemId]: { ...s, itemEndDate: "invalid" } } });
  const result = await auctions(fakeSb(world({})), client, { now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([result.landed, result.blips, result.auctions.landed_live, result.errors.length], [0, 0, 0, 0]);
});

Deno.test("held evidence remains first and a lot expiring during it is never fetched", async () => {
  let clock = NOW;
  const w = world({ vehicles: [held("300000000051")] });
  const client = fakeClient([[lot("300000000052", { title: "2022 Ford Bronco", ends: at(0.1) }),
    lot("300000000051", { bids: 4, ends: at(3) })]]);
  let captures = 0;
  const result = await auctions(fakeSb(w), client, { now: () => clock, ledger: open,
    snapshotWriter: async (_sb, input) => { captures++; clock += 30 * 60_000; return admitted(_sb, input); } });
  assertEquals([captures, result.auctions.written_live, client.items.length, result.auctions.land_attempts], [1, 1, 0, 0]);
});

Deno.test("a getItem changed to fixed-price only cannot land as an auction", async () => {
  const s = lot("300000000061", { title: "2022 Ford Bronco", ends: at(1) });
  const client = fakeClient([[s]], { items: { [s.itemId]: { ...s, buyingOptions: ["FIXED_PRICE"] } } });
  const result = await auctions(fakeSb(world({})), client, { now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([result.landed, result.blips, result.auctions.landed_live], [0, 0, 0]);
});

Deno.test("earliest vintage is selected once and second slot retains vintage priority", async () => {
  const client = fakeClient([[lot("300000000021", { title: "1965 Ford Mustang", ends: at(0.1) }),
    lot("300000000022", { title: "2022 Ford Bronco", ends: at(0.2) }),
    lot("300000000023", { title: "1972 Ford Bronco", ends: at(4) })]]);
  await auctions(fakeSb(world({})), client, { now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals(client.items, ["v1|300000000021|0", "v1|300000000023|0"]);
});

Deno.test("a lot linked to another source's vehicle is never written or landed", async () => {
  const w = world({ snapshots: ["400000000001"], vehicles: [] });              // captured, but its vehicle is a BaT row under the VIN
  const client = fakeClient([[lot("400000000001", { bids: 5, bid: "22000.00" })]]);
  const rep = await auctions(fakeSb(w), client, { replayStore: noReplay, maxPages: 1, maxItems: 2, now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([rep.auctions.held_elsewhere, rep.auctions.written_live, client.items.length], [1, 0, 0]);
  assertEquals(w.rpcs.length, 0);
});

Deno.test("a count-only or sub-dollar change requires a retained admission before projection", async () => {
  const s = lot("100000000001", { bids: 2, bid: "4100.10" });
  const initial = liveRow(held("100000000001"), s, at(0))!;
  const v = held("100000000001", { sale_status: "auction_live", auction_status: "active", high_bid: 4100,
    auction_end_date: at(3), origin_metadata: { ...(initial.origin_metadata as any), auction_observation_id: "old" } });
  for (const next of [lot("100000000001", { bids: 3, bid: "4100.10" }), lot("100000000001", { bids: 2, bid: "4100.20" })]) {
    const w = world({ vehicles: [v] });
    const rep = await auctions(fakeSb(w), fakeClient([[next]]), { maxItems: 0, now: () => NOW, ledger: open,
      snapshotWriter: async () => { throw new Error("admission unavailable"); } });
    assertEquals(w.rpcs.some(r => r.name === "upsert_live_auction_vehicles"), false);
    assertEquals(rep.ok, false);
    assertEquals(rep.auctions.unchanged, 0);
    assertEquals(rep.errors.some(e => e.includes("admission unavailable")), true);
  }
});

Deno.test("a complete pass confirms the unchanged lot, never one whose new bid was deferred or refused", async () => {
  const stored = (id: string) => {
    const row = liveRow(held(id), lot(id, { bids: 2, bid: "4100.00" }), at(-6))!;
    return held(id, { sale_status: "auction_live", auction_status: "active", high_bid: 4100, auction_end_date: at(3),
      origin_metadata: { ...(row.origin_metadata as any), auction_observation_id: "old" } });
  };
  const same = "100000000001", moved = "100000000002";
  for (const o of [{ maxSnapshots: 0 }, { snapshotWriter: async () => { throw new Error("admission unavailable"); } }]) {
    const w = world({ vehicles: [stored(same), stored(moved)] });
    const rep = await auctions(fakeSb(w), fakeClient([[lot(same, { bids: 2, bid: "4100.00" }), lot(moved, { bids: 3, bid: "4600.00" })]]),
      { replayStore: noReplay, maxItems: 0, now: () => NOW, ledger: open, snapshotWriter: admitted, ...o });
    assertEquals([rep.auctions.complete, rep.auctions.unchanged, rep.auctions.written_live], [true, 1, 0]);
    assertEquals(w.updates.filter((u) => u.table === "live_board_houses").map((u) => u.patch.last_full_read_lots), [[`veh-${same}`]]);
  }
});

Deno.test("snapshot admission cap counts deferred changes and only projects admitted provenance", async () => {
  const ids = ["100000000001", "100000000002"];
  const w = world({ vehicles: ids.map(id => held(id)) });
  const rep = await auctions(fakeSb(w), fakeClient([ids.map(id => lot(id))]), { maxItems: 0, maxSnapshots: 1,
    now: () => NOW, ledger: open, snapshotWriter: admitted });
  assertEquals([rep.auctions.snapshots_admitted, rep.auctions.snapshots_deferred, rep.auctions.written_live], [1, 1, 1]);
  const meta = w.rpcs.find(r => r.name === "upsert_live_auction_vehicles")!.args.p_rows[0].origin_metadata;
  assertEquals([meta.auction_observation_id, meta.auction_snapshot_id, meta.source_observed_at], ["observation-fixture", "snapshot-fixture", at(0)]);
});

Deno.test("a shared car's eBay episode gets canonical state without rewriting its PCarMarket vehicle", async () => {
  const id = "800885752134", vehicleId = "73562607-cf9e-418f-8a6c-65b156bb762f";
  const w = world({ snapshots: [id], episodes: [{ vehicle_id: vehicleId, source_listing_id: id,
    source_url: itemUrls(id)[1], event_status: "active", metadata: {}, ended_at: null, sold_at: null }],
    vehicles: [{ ...held(id), id: vehicleId, listing_url: "https://www.pcarmarket.com/auction/1984-911-cab", platform_source: "pcarmarket" }] });
  let observed: any;
  const rep = await auctions(fakeSb(w), fakeClient([[lot(id, { bids: 7, bid: "42100.25" })]]), {
    maxItems: 0, now: () => NOW, ledger: open, snapshotWriter: async (sb, input) => { observed = input; return admitted(sb, input); },
  });
  assertEquals([observed.vehicleId, observed.url], [vehicleId, itemUrls(id)[1]]);
  assertEquals([rep.auctions.held_elsewhere, rep.auctions.snapshots_admitted, rep.auctions.written_episodes], [1, 1, 1]);
  assertEquals(w.rpcs.some(r => r.name === "upsert_live_auction_vehicles"), false);
  assertEquals(w.updates.filter((u) => u.table === "vehicle_events").map(u => [u.table, u.patch.current_price, u.patch.bid_count, u.patch.metadata.currency]), [["vehicle_events", 42100.25, 7, "USD"]]);
  assertEquals(w.vehicles[0].listing_url, "https://www.pcarmarket.com/auction/1984-911-cab");
});

Deno.test("unknown or zero bids do not write opening prices as current episode bids", async () => {
  for (const bidCount of [0, undefined]) {
    const id = "800885752134", s = { ...lot(id), bidCount };
    const w = world({ vehicles: [held(id)] });
    await auctions(fakeSb(w), fakeClient([[s]]), { maxItems: 0, now: () => NOW, ledger: open, snapshotWriter: admitted });
    assertEquals(w.updates[0].patch.current_price, null);
    assertEquals(w.updates[0].patch.bid_count, bidCount ?? null);
  }
});
