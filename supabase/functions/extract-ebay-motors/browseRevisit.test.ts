// Exercise revisit and the real keyed event writer. Only the API and PostgREST transport are fixtures.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { ItemGone, type BrowseClient } from "./browseApi.ts";
import { emptyReport, landItem, revisit } from "./browseSweep.ts";

const key = "123456789012", itemId = `v1|${key}|0`;
const fixed = ["FIXED_PRICE", "BEST_OFFER"];
const past = "2020-01-02T00:00:00.000Z", future = "2099-12-01T00:00:00.000Z";
const usd = (value: string) => ({ value, currency: "USD" });
const cad = (value: string, own: string) => ({ ...usd(value), convertedFromCurrency: "CAD", convertedFromValue: own });
const quote = { itemId, legacyItemId: key, buyingOptions: fixed, price: usd("8500.00") };
type Row = Record<string, any>;

async function run(raw: Row | null = quote, opts: {
  metadata?: Row; row?: Row; race?: Row; absent?: boolean; fail?: string;
} = {}) {
  const row: Row = {
    id: "event", vehicle_id: "vehicle", event_status: "active", event_type: "listing", source_platform: "ebay_motors",
    source_listing_id: key, source_url: `https://ebay.com/itm/truck/${key}?tracking=1`, current_price: 10000,
    identity_check: null, source_suspect: null, vehicle_event_metadata_digest: "a".repeat(64),
    currency_code: "USD", bid_count: null, sold_at: null, ended_at: null, updated_at: past,
    metadata: { item_id: itemId, buying_options: fixed, price_kind: "buy_it_now", currency: "USD",
      observation_id: "original", snapshot_id: "original-page", price_snapshot_id: "older-price",
      source_observed_at: past, ...opts.metadata }, ...opts.row,
  };
  const writes: Row[] = [], history: Row[] = [], calls: string[] = [];
  let live = { ...row }, attempts = 0;
  const client = {
    calls: 0, remainingToday: async () => ({ remaining: 100 }),
    getItem(id: string) {
      calls.push(id);
      live = { ...live, ...opts.race };
      if (opts.race?.metadata) live.vehicle_event_metadata_digest = "b".repeat(64);
      if (raw instanceof Error) throw raw;
      return Promise.resolve(raw);
    },
  };
  const db = { from(table: string) {
    const filters = new Map<string, unknown>();
    let list = false, patch: Row | undefined;
    const chain = {
      select() { return chain; },
      eq(k: string, v: unknown) { filters.set(k, v); return chain; },
      is(k: string, v: unknown) { return chain.eq(k, v); },
      order() { list = true; return chain; },
      limit() {
        assertEquals(table, "vehicle_events");
        if (opts.fail === "read" && !list) return { error: { message: "read error" } };
        if (opts.absent && !list) return { data: [] };
        for (const [k,v] of filters) {
          if ((k === "metadata" ? JSON.stringify(live[k]) : live[k]) !== v) return { data: [] };
        }
        if (patch) {
          if (opts.fail === "event") return { error: { message: "event error" } };
          if (opts.fail === "cas") return { data: [] };
          writes.push(patch);
        }
        return { data: [structuredClone(live)] };
      },
      update(p: Row) { patch = p; return chain; },
      insert(p: Row) {
        attempts++;
        assertEquals(table, "vehicle_price_history");
        if (opts.fail === "history") return { error: { message: "history error" } };
        history.push(p); return { error: null };
      },
    };
    return chain;
  } };
  const rep = await revisit(db, client as unknown as BrowseClient);
  return { rep, writes, history, calls, row, attempts };
}

Deno.test("revisit binds an actual fixed reduction to the selected episode and its source clock", async () => {
  const { rep, writes, history, row, calls } = await run();
  assertEquals([rep.ok, rep.ingest_matched, calls, writes.length, history.length], [true, 1, [itemId], 1, 1]);
  const m = writes[0].metadata;
  assertEquals([writes[0].current_price, m.price_before, m.price_original.amount], [8500, 10000, 8500]);
  assertEquals([m.observation_id, m.snapshot_id, m.price_snapshot_id], ["original", "original-page", null]);
  assertEquals([m.source_observed_at, m.price_changed_at, m.last_checked_at], Array(3).fill(history[0].as_of));
  assertEquals([history[0].price_type, history[0].value, history[0].source, history[0].proof_url, history[0].vehicle_id],
    ["asking", 8500, "ebay_motors", row.source_url, row.vehicle_id]);
  assert(!("extraction_method" in writes[0]) && !("event_status" in writes[0]));
  const same = await run({ ...quote, price: usd("10000") });
  assertEquals([same.history.length, same.writes[0].metadata.price_snapshot_id], [0, "older-price"]);
});

Deno.test("auction, mixed Buy It Now, opening quote and absent bids never enter asking history", async () => {
  for (const buyingOptions of [["AUCTION"], ["FIXED_PRICE", "AUCTION"]]) {
    for (const bidCount of [0, 2, null]) {
      const t = await run({ ...quote, buyingOptions, bidCount, currentBidPrice: bidCount == null ? null : usd("1500") });
      assertEquals([t.rep.ok, t.history.length, t.rep.ingest_matched, t.writes[0].current_price, t.writes[0].metadata.price_kind],
        [true, 0, 0, null, "unknown"]);
    }
  }
  const metadata = { buying_options: ["AUCTION"], price_kind: "current_bid", auction_observation_id: "bid", current_bid: "10000", bid_count: 2 };
  const bid = await run({ ...quote, buyingOptions: ["AUCTION"], currentBidPrice: usd("12000"), bidCount: 3 }, { metadata });
  assertEquals([bid.history.length, bid.writes[0].current_price, bid.writes[0].metadata.auction_observation_id], [0, undefined, "bid"]);
  const admitted = await run({ ...quote, buyingOptions: ["AUCTION"] }, { metadata: { ...metadata, price_kind: "buy_it_now" } });
  assertEquals(admitted.writes[0].current_price, undefined);
  const switched = await run(quote, { metadata: { ...metadata, capture_kind: "auction_bid_snapshot", source_read_at: past } });
  assertEquals([switched.writes[0].metadata.capture_kind, switched.writes[0].metadata.source_read_at], [null, null]);
  assertEquals([switched.history.length, switched.writes[0].metadata.auction_observation_id], [0, null]);
});

Deno.test("converted listings compare seller money including the original search page baseline", async () => {
  const raw = { ...quote, price: cad("7750.55", "12000") };
  const baseline = { amount: 12000, currency: "CAD", converted: true };
  for (const metadata of [{}, { price_original: baseline }, { page: { price_original: baseline } },
    { price_original: { ...baseline, amount: 15000, currency: "EUR" } }]) {
    const t = await run(raw, { metadata });
    assertEquals([t.rep.ok, t.history.length, t.writes[0].metadata.price_changed_at ?? null], [true, 0, null]);
    assertEquals(t.writes[0].metadata.price_original, baseline);
  }
  const cut = await run(raw, { metadata: { page: { price_original: { ...baseline, amount: 13000 } } } });
  assertEquals([cut.history[0].value, cut.writes[0].metadata.price_original_before], [7750.55, 13000]);
  assert(cut.history[0].notes.includes("CAD 12000"));
  assertEquals((await run(quote, { metadata: { price_original: baseline } })).history.length, 0);
});

Deno.test("invalid identity, ambiguous amounts and unsupported formats cannot refresh a quote", async () => {
  for (const raw of [new Error("eBay unavailable"), null, { ...quote, itemId: `v1|${key}|2` }, { ...quote, legacyItemId: "9" },
    { ...quote, itemWebUrl: "https://www.ebay.com/itm/123" }, { ...quote, itemWebUrl: `https://www.ebay.com/itm/${key}?var=9` },
    { ...quote, buyingOptions: [] }, { ...quote, buyingOptions: ["BEST_OFFER"] }, { ...quote, currentBidPrice: usd("5") },
    { ...quote, price: { currency: "CAD", value: "5000" } }, { ...quote, price: { value: "5000" } },
    { ...quote, price: { ...usd("200"), convertedFromValue: "100" } }, { ...quote, price: usd("0") },
    { ...quote, price: usd("12oops") }, { ...quote, itemEndDate: "invalid" }]) {
    const t = await run(raw);
    assertEquals([t.rep.ok, t.history.length, t.writes.length], [false, 0, 0]);
  }
  for (const row of [{ source_url: "https://ebay.com/itm/456" }, { source_listing_id: "0" }])
    assertEquals((await run(quote, { row })).calls, []);
});

Deno.test("event races, missing episode, clock locks, write failures and stale clocks suppress dependent history", async () => {
  for (const race of [{ id: "replacement" }, { sold_at: past }, { ended_at: past }, { event_status: "sold" },
    { current_price: 9500 }, { bid_count: 1 }, { currency_code: "CAD" }, { identity_check: "mismatch" }, { source_suspect: ["held"] },
    { source_url: "https://www.ebay.com/itm/456" }, { vehicle_event_metadata_digest: null }, { metadata: { other: true } }, { updated_at: future }, { metadata: { source_observed_at: future } }]) {
    const t = await run(quote, { race });
    assertEquals([t.writes.length, t.history.length, t.rep.ingest_matched], [0, 0, 0]);
  }
  for (const metadata of [{ clock_locked_by_supersession: true }, { last_checked_at: future }, { source_observed_at: future }])
    assertEquals((await run(quote, { metadata })).writes.length, 0);
  for (const fail of ["read", "event", "cas", "history", "missing"]) {
    const t = await run(quote, { fail, absent: fail === "missing" });
    assertEquals(t.attempts, fail === "history" ? 1 : 0);
    assertEquals([t.rep.ok, t.writes.length, t.history.length, t.rep.ingest_matched],
      [["cas", "missing"].includes(fail), fail === "history" ? 1 : 0, 0, 0]);
  }
});

Deno.test("only a bound terminal observation ends the listing, never a sale or a price change", async () => {
  for (const raw of [new ItemGone(itemId), { ...quote, itemEndDate: past }]) {
    const t = await run(raw);
    assertEquals([t.rep.landed, t.writes[0].event_status, t.writes[0].sold_at, t.history.length], [1, "ended", undefined, 0]);
    assertEquals((await run(raw, { fail: "cas" })).rep.landed, 0);
  }
  assertEquals((await run(new ItemGone("wrong"))).writes.length, 0);
  assertEquals((await run(quote, { metadata: { listing_ends_at: past } })).writes.length, 0);
  assertEquals((await run(quote, { row: { event_status: "sold" } })).calls.length, 0);
});

Deno.test("an ambiguous baseline cannot pass an old proof to a new quote or invent a repeat reduction", async () => {
  const page = { price_original: { currency: "USD", amount: 15000, converted: false } };
  const t = await run(quote, { metadata: { page, price_changed_at: past, last_seen_snapshot_id: "search" } });
  assertEquals([t.attempts, t.writes[0].metadata.price_changed_at, t.writes[0].metadata.last_seen_snapshot_id], [0, null, null]);
  const replay = await run(quote, { row: { current_price: 8500 }, metadata: { ...t.writes[0].metadata,
    last_checked_at: past, source_observed_at: past } });
  assertEquals([replay.rep.ok, replay.attempts, replay.writes.length], [true, 0, 1]);
  const next = await run({ ...quote, price: usd("8000"), buyingOptions: ["FIXED_PRICE"] }, {
    row: { current_price: 8500 }, metadata: { ...replay.writes[0].metadata, last_checked_at: past, source_observed_at: past },
  });
  assertEquals([next.history[0].value, next.writes[0].metadata.price_before], [8000, 8500]);
});

Deno.test("initial landing also requires a successful episode before appending an ask", async () => {
  for (const result of ["updated", "failed", "skipped"]) {
    const rep = emptyReport("sweep");
    let attempts = 0, updates = 0;
    const db = { from(table: string) {
      let updating = false;
      const chain = {
        select() { return chain; }, eq() { return chain; }, not() { return chain; }, is() { return chain; },
        maybeSingle() { return { data: { id: table, supported_observations: ["listing"] } }; },
        update() { updating = true; updates++; return chain; },
        limit() {
          assertEquals(table, "vehicle_events");
          if (updating && result === "failed") return { error: { message: "event error" } };
          if (updating && result === "skipped") return { data: [] };
          return { data: [{ id: "event", vehicle_id: "vehicle", metadata: null }] };
        },
        insert() { assertEquals(table, "vehicle_price_history"); attempts++; return { error: null }; },
      };
      return chain;
    } };
    await landItem(db, quote, rep, past, { source: "ebay-firecrawl", snapshotId: "page", lookup: async () => new Set() });
    assertEquals([updates, attempts], [1, result === "updated" ? 1 : 0], rep.errors.join(", "));
    assertEquals(rep.errors.length, result === "failed" ? 1 : 0, rep.errors.join(", "));
  }
});
