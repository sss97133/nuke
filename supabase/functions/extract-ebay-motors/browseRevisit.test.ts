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

type Options = { metadata?: Row; row?: Row; race?: Row; absent?: boolean; fail?: string };

function listing(opts: Options = {}): Row {
  return {
    id: "event", vehicle_id: "vehicle", event_status: "active", event_type: "listing", source_platform: "ebay_motors",
    source_listing_id: key, source_url: `https://ebay.com/itm/truck/${key}?tracking=1`, current_price: 10000,
    identity_check: null, source_suspect: null, vehicle_event_metadata_digest: "a".repeat(64),
    currency_code: "USD", bid_count: null, sold_at: null, ended_at: null, updated_at: past,
    metadata: { item_id: itemId, buying_options: fixed, price_kind: "buy_it_now", currency: "USD",
      observation_id: "original", snapshot_id: "original-page", price_snapshot_id: "older-price",
      source_observed_at: past, ...opts.metadata }, ...opts.row,
  };
}

// Keep the table between invocations. Apply the actual order, limit, guards and patches.
function database(rows: Row[], opts: Options = {}) {
  const writes: Row[] = [], history: Row[] = [];
  let attempts = 0;
  const db = { from(table: string) {
    const filters = new Map<string, unknown>(), more: ((r: Row) => boolean)[] = [];
    const at = (r: Row, k: string) => k.startsWith("metadata->>") ? r.metadata?.[k.slice(11)] ?? null : r[k];
    let list = "", patch: Row | undefined;
    const chain = {
      select() { return chain; },
      eq(k: string, v: unknown) { filters.set(k, v); return chain; },
      is(k: string, v: unknown) { return chain.eq(k, v); },
      neq(k: string, v: unknown) { more.push(r => at(r, k) !== v); return chain; },
      lt(k: string, v: string) { more.push(r => at(r, k) != null && at(r, k) < v); return chain; },
      order(name: string, opts: { ascending: boolean }) {
        assert(opts.ascending && ["updated_at", "metadata->>listing_ends_at"].includes(name));
        list = name;
        return chain;
      },
      limit(n: number) {
        assertEquals(table, "vehicle_events");
        if (opts.fail === "read" && !list) return { error: { message: "read error" } };
        if (opts.absent && !list) return { data: [] };
        const matches = rows.filter(r => Array.from(filters).every(([k, v]) => at(r, k) === v) && more.every(f => f(r)));
        if (list) matches.sort((a, b) => Date.parse(at(a, list)) - Date.parse(at(b, list)));
        const selected = matches.slice(0, n);
        if (!selected.length) return { data: [] };
        if (patch) {
          if (opts.fail === "event") return { error: { message: "event error" } };
          if (opts.fail === "cas") return { data: [] };
          writes.push(patch);
          Object.assign(selected[0], patch);
        }
        return { data: structuredClone(selected) };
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
  return { db, writes, history, get attempts() { return attempts; } };
}

async function run(raw: Row | null = quote, opts: Options = {}) {
  const row = listing(opts);
  const live = structuredClone(row), calls: string[] = [];
  const state = database([live], opts);
  const client = {
    calls: 0, remainingToday: async () => ({ remaining: 100 }),
    getItem(id: string) {
      calls.push(id);
      Object.assign(live, opts.race);
      if (opts.race?.metadata) live.vehicle_event_metadata_digest = "b".repeat(64);
      if (raw instanceof Error) throw raw;
      return Promise.resolve(raw);
    },
  };
  const rep = await revisit(state.db, client as unknown as BrowseClient);
  return { rep, ...state, calls, row };
}

Deno.test("revisit rotates full batches of unsupported and auction quotes before the next change and removal", async () => {
  for (const max of [2, 150]) {
    const blocked = max === 2 ? 2 : 2 * max;
    const rows = Array.from({ length: blocked + 2 }, (_, i) => {
      const id = String(Number(key) + i);
      const r = listing({ row: { id, vehicle_id: "vehicle-" + id, source_listing_id: id,
        source_url: "https://www.ebay.com/itm/" + id, updated_at: new Date(Date.parse(past) + i).toISOString() },
        metadata: { item_id: `v1|${id}|0`, last_checked_at: past, listing_ends_at: future } });
      if (i >= max && i < blocked) Object.assign(r.metadata, {
        buying_options: ["AUCTION"], price_kind: "current_bid", auction_observation_id: "admitted", bid_count: 2,
      });
      return r;
    });
    const before = structuredClone(rows);
    const { db, writes, history } = database(rows);
    const calls: string[] = [];
    const client = {
      calls: 0, remainingToday: async () => ({ remaining: 1000 }),
      async getItem(itemId: string) {
        calls.push(itemId);
        const legacyItemId = itemId.split("|")[1], i = Number(legacyItemId) - Number(key);
        const item = { ...quote, itemId, legacyItemId };
        if (i < max) return { ...item, price: { currency: "CAD", value: "5000" } };
        if (i < blocked) return { ...item, buyingOptions: ["AUCTION", "FIXED_PRICE"], currentBidPrice: usd("15000"), bidCount: 3 };
        if (i === blocked) return item;
        throw new ItemGone(itemId);
      },
    } as unknown as BrowseClient;
    for (let i = 0; i < blocked; i += max) {
      const rep = await revisit(db, client, { max });
      assertEquals([rep.ok, rep.rotated, rep.ingest_matched, rep.landed, history.length], [true, max, 0, 0, 0]);
      assertEquals(calls.slice(i), before.slice(i, i + max).map(r => r.metadata.item_id));
    }
    assertEquals(writes.length, blocked);
    for (let i = 0; i < blocked; i++) {
      assertEquals(Object.keys(writes[i]), ["updated_at"]);
      assert(Date.parse(rows[i].updated_at) > Date.parse(before[blocked + 1].updated_at));
      assertEquals(rows[i], { ...before[i], updated_at: rows[i].updated_at });
    }
    const rep = await revisit(db, client, { max });
    assertEquals(calls.slice(blocked, blocked + 2), before.slice(blocked).map(r => r.metadata.item_id));
    assertEquals([rep.ok, rep.ingest_matched, rep.landed, history.length], [true, 1, 1, 1]);
    assertEquals([history[0].vehicle_id, history[0].value, rows[blocked + 1].event_status],
      [rows[blocked].vehicle_id, 8500, "ended"]);
  }
});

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
      assertEquals([t.writes[0].metadata.source_observed_at, t.writes[0].metadata.last_checked_at], [past, undefined]);
      assertEquals([t.rep.ok, t.history.length, t.rep.ingest_matched, t.writes[0].current_price, t.writes[0].metadata.price_kind],
        [true, 0, 0, null, "unknown"]);
    }
  }
  const metadata = { buying_options: ["AUCTION"], price_kind: "current_bid", auction_observation_id: "bid", current_bid: "10000", bid_count: 2 };
  const bid = await run({ ...quote, buyingOptions: ["AUCTION"], currentBidPrice: usd("12000"), bidCount: 3 }, { metadata });
  assertEquals([bid.history.length, Object.keys(bid.writes[0])], [0, ["updated_at"]]);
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
    { ...quote, itemEndDate: "invalid" }]) {
    const t = await run(raw);
    assertEquals([t.rep.ok, t.rep.rotated, t.history.length, t.writes.length], [false, 0, 0, 0]);
  }
  for (const raw of [{ ...quote, buyingOptions: [] }, { ...quote, buyingOptions: ["BEST_OFFER"] }, { ...quote, currentBidPrice: usd("5") },
    { ...quote, price: { currency: "CAD", value: "5000" } }, { ...quote, price: { value: "5000" } },
    { ...quote, price: { ...usd("200"), convertedFromValue: "100" } }, { ...quote, price: usd("0") },
    { ...quote, price: usd("12oops") }]) {
    const t = await run(raw);
    assertEquals([t.rep.ok, t.rep.rotated, t.attempts, t.writes.length], [true, 1, 0, 1]);
    assertEquals(Object.keys(t.writes[0]), ["updated_at"]);
  }
  for (const row of [{ source_url: "https://ebay.com/itm/456" }, { source_listing_id: "0" }])
    assertEquals((await run(quote, { row })).calls, []);
});

Deno.test("rotation requires an acknowledged update on the original unlocked listing", async () => {
  const unsupported = { ...quote, price: { currency: "CAD", value: "5000" } };
  for (const opts of [{ absent: true }, { fail: "cas" }, { fail: "event" }, { fail: "read" },
    { metadata: { clock_locked_by_supersession: true } }, { metadata: { source_observed_at: future } },
    { race: { current_price: 9500 } }, { race: { metadata: { newer: true } } }, { race: { sold_at: past } },
    { race: { source_suspect: ["held"] } }, { race: { identity_check: "mismatch" } }]) {
    const t = await run(unsupported, opts);
    assertEquals([t.rep.ok, t.rep.rotated, t.writes.length, t.attempts],
      [opts.fail !== "event" && opts.fail !== "read", 0, 0, 0]);
  }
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
  for (const buyingOptions of [fixed, ["AUCTION"]]) {
    const expired = await run({ ...quote, buyingOptions }, { metadata: { listing_ends_at: past } });
    assertEquals([expired.rep.ok, expired.rep.landed, expired.attempts, Object.keys(expired.writes[0])],
      [false, 0, 0, ["updated_at"]]);
  }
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
        in(col: string) { assertEquals([table, col], ["vehicles", "id"]); return { data: [{ id: "vehicle" }] }; },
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

// A search summary already has a vehicle. Only later does getItem expose a seller-typed identifier.
// Use the real map, observation and episode writers with an invented check-digit-valid VIN.
const exampleVin = "1ABCD12E3FG100001";
async function linkedItem(opts: { holders?: string[]; vin?: string; replay?: boolean; fault?: string; source?: string } = {}) {
  const rep = emptyReport("sweep");
  const observations: Row[] = [], receipts: Row[] = [], evidence: Row[] = [], prices: Row[] = [], events: Row[] = [];
  let lookups = 0, vehicleReads = 0;
  const db = {
    rpc(fn: string, args: Row) {
      assertEquals(fn, "record_revision_item");
      receipts.push(args);
      if (opts.fault === "queue") return { error: { message: "queue unavailable" } };
      return { data: opts.fault === "empty" ? null : "revision-id" };
    },
    from(table: string) {
      let inserted = false;
      const chain = {
        select() { return chain; }, eq() { return chain; }, not() { return chain; }, is() { return chain; },
        in(col: string, values: string[]): any {
          if (table === "vehicles" && col === "id") return { data: values.map((id) => ({ id })) };   // the linked vehicle is live
          assertEquals([table, col, values], ["vehicles", "vin", [exampleVin]]);
          return chain;
        },
        or(filter: string) { assertEquals(filter, "status.is.null,status.neq.merged"); return chain; },
        limit(n: number) {
          if (table === "vehicles") {
            lookups++;
            assertEquals(n, 3);
            if (opts.fault === "lookup") return { error: { message: "lookup unavailable" } };
            return { data: (opts.holders ?? ["other"]).map((id) => ({ id })) };
          }
          if (table === "us_states") return { data: [] };
          assertEquals(table, "vehicle_events");
          return { data: [{ id: "event", vehicle_id: "vehicle", metadata: null }] };
        },
        maybeSingle() {
          if (table === "vehicles") { vehicleReads++; return { data: { id: "vehicle" } }; }
          if (table === "vehicle_observations") return { data: inserted || opts.replay ? { id: "observation" } : null };
          assertEquals(table, "observation_sources");
          return { data: { id: "source", supported_observations: ["listing"] } };
        },
        insert(row: Row) {
          if (table === "vehicle_observations") { observations.push(row); inserted = true; }
          else { assertEquals(table, "vehicle_price_history"); prices.push(row); }
          return chain;
        },
        upsert(rows: Row[]) { assertEquals(table, "field_evidence"); evidence.push(...rows); return chain; },
        update(row: Row) { assertEquals(table, "vehicle_events"); events.push(row); return chain; },
      };
      return chain;
    },
  };
  const raw = { ...quote, localizedAspects: [{ name: "VIN", value: opts.vin ?? exampleVin }, { name: "Year", value: "1993" }] };
  await landItem(db, raw, rep, past, { source: opts.source, snapshotId: "page", lookup: async () => new Set() });
  return { rep, observations, receipts, evidence, prices, events, lookups, vehicleReads };
}

Deno.test("a previously linked item keeps the source's claim and price, with no identity transfer or field promotion", async () => {
  for (const replay of [false, true]) {
    const t = await linkedItem({ holders: ["vehicle", "other", "third"], replay });
    assertEquals(t.rep.errors, []);
    assertEquals([t.lookups, t.rep.landed, t.rep.linked_vin_conflicts, t.rep.vin_conflicts, t.rep.linked_by_vin], [1, 1, 1, 1, undefined]);
    assertEquals([t.vehicleReads, t.evidence, t.rep.places], [0, [], undefined]);
    assertEquals(t.observations.length, replay ? 0 : 1);
    if (!replay) {
      assertEquals(t.observations[0].vehicle_id, "vehicle");
      assertEquals(t.observations[0].structured_data, { year: 1993, vin: exampleVin });
    }
    assertEquals(t.receipts, [{
      p_url: `https://www.ebay.com/itm/${key}`, p_missing: ["identity_match"], p_reason: "duplicate_key", p_next_action: "relink",
      p_raised_by: "extract-ebay-motors", p_vehicle_id: "vehicle", p_snapshot_id: "page",
      p_detail: { reason: "listing_identifier_held_elsewhere", holders: ["other", "third"], observation_id: "observation", listing_id: key },
    }]);
    assertEquals([t.events[0].metadata.observation_id, t.prices[0].vehicle_id, t.prices[0].value], ["observation", "vehicle", 8500]);
  }
});

Deno.test("a missing lookup or revision receipt stays visible without promoting the disputed fields", async () => {
  for (const fault of ["lookup", "queue", "empty"]) {
    const t = await linkedItem({ fault });
    assertEquals(t.rep.errors.length, 1);
    assert(t.rep.errors[0].includes(fault === "lookup" ? "linked vin lookup" : "linked vin revision"));
    assertEquals([t.receipts.length, t.observations.length, t.events.length, t.vehicleReads, t.evidence.length],
      [fault === "lookup" ? 0 : 1, 1, 1, 0, 0]);
  }
});

Deno.test("own VIN and no other holder stay eligible, weak claims and archived replays retain existing behavior", async () => {
  for (const opts of [{ holders: ["vehicle"] }, { holders: [] }, { vin: "1ABCD12E0FG100001" }, { source: "ebay-firecrawl" }]) {
    const t = await linkedItem(opts);
    assertEquals(t.rep.errors, []);
    assertEquals([t.receipts, t.lookups, t.vehicleReads], [[], opts.holders ? 1 : 0, 1]);
    assertEquals(t.evidence.map((r) => r.field_name), opts.vin ? ["year"] : ["year", "vin"]);
  }
});

Deno.test("an ad eBay answers with a past end, on its api.ebay.com address, is ended on eBay's own day", async () => {
  // the shape getItem returned on 2026-12-31 for an ad two months past its end: HTTP 200, itemWebUrl on api.ebay.com
  const web = `https://api.ebay.com/itm/1998-Ford-F-150-/${key}`;
  const gone = await run({ ...quote, itemWebUrl: web, itemEndDate: past }, { metadata: { listing_ends_at: past } });
  assertEquals([gone.rep.ok, gone.rep.landed, gone.writes.length], [true, 1, 1]);
  assertEquals([gone.writes[0].event_status, gone.writes[0].ended_at, gone.writes[0].metadata.removal.basis], ["ended", past, "revisit"]);
  const other = await run({ ...quote, itemWebUrl: "https://api.ebay.com/itm/truck/999999999999", itemEndDate: past });
  assertEquals([other.rep.ok, other.writes.length], [false, 0]);
  // the same number with a later end was renewed: it stays open and takes the new end
  const renewed = await run({ ...quote, itemWebUrl: web, itemEndDate: future }, { metadata: { listing_ends_at: past } });
  assertEquals([gone.rep.renewed, renewed.rep.renewed], [0, 1]);
  assertEquals([renewed.rep.ok, renewed.rep.landed, renewed.writes[0].event_status, renewed.writes[0].metadata.listing_ends_at],
    [true, 0, undefined, future]);
});

Deno.test("ads past their stored end are revisited before the oldest-checked ones", async () => {
  const make = (n: number, updated: string, ends: string) => {
    const id = String(Number(key) + n);
    return listing({ row: { id, vehicle_id: "vehicle-" + id, source_listing_id: id, source_url: "https://www.ebay.com/itm/" + id, updated_at: updated },
      metadata: { item_id: `v1|${id}|0`, source: "ebay-browse-search", listing_ends_at: ends } });
  };
  const rows = [make(0, past, future), make(1, "2021-01-01T00:00:00.000Z", "2020-06-02T00:00:00.000Z"), make(2, "2022-01-01T00:00:00.000Z", "2020-06-01T00:00:00.000Z")];
  const { db } = database(rows), calls: string[] = [];
  const client = { calls: 0, remainingToday: async () => ({ remaining: 100 }),
    async getItem(id: string) { calls.push(id.split("|")[1]); throw new ItemGone(id); } } as unknown as BrowseClient;
  const rep = await revisit(db, client, { max: 3, concurrency: 1 });
  assertEquals([calls, rep.landed], [[rows[2].id, rows[1].id, rows[0].id], 3]);
});

Deno.test("an answer without an end neither fails nor ends the ad, and the ad does not come first again the next day", async () => {
  const stuck = listing({ metadata: { source: "ebay-browse-search", listing_ends_at: past } });
  const other = listing({ row: { id: "2", vehicle_id: "vehicle-2", source_listing_id: "123456789013", source_url: "https://www.ebay.com/itm/123456789013" },
    metadata: { item_id: "v1|123456789013|0", source: "ebay-browse-search", listing_ends_at: "2020-03-01T00:00:00.000Z" } });
  const { db } = database([stuck, other]), calls: string[] = [];
  const client = { calls: 0, remainingToday: async () => ({ remaining: 100 }),
    async getItem(id: string) { calls.push(id); return { ...quote, itemId: id, legacyItemId: id.split("|")[1], itemEndDate: undefined }; } } as unknown as BrowseClient;
  const rep = await revisit(db, client, { max: 1 });
  assertEquals([stuck.event_status, stuck.ended_at, rep.landed, rep.rotated], ["active", null, 0, 1]);
  assertEquals(rep.errors, [`${key}: scheduled end passed without a new end`]);
  await revisit(db, client, { max: 1 });
  assertEquals(calls, [itemId, "v1|123456789013|0"]);
});
