// Synthetic rows. Only the transport is stubbed. No marketplace, writer or production DB access.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { ItemGone } from "./browseApi.ts";
import { buildPlan, chunkFilter, pageUrl } from "./browseBulk.ts";
import { type Cand, privatePage, privateVintage, repeatSlot, sweep, type SweepOptions } from "./browseSweep.ts";

const now = Date.parse("2026-12-13T14:00:00Z");
const at = (hours: number) => new Date(now + hours * 3_600_000).toISOString();
const key = "123456789012", url = "https://www.ebay.com/itm/" + key, id = "v1|" + key + "|0";
const turn = Math.floor(now / 900000);
const page = { id: "page", fetched_at: at(-36), success: true, fetch_method: "ebay_browse_search_page",
  chunk: { y: "1972", fsb: "Private Seller" }, keys: [key] };
const board = {
  vehicle_id: "07784800-0000-4000-8000-000000000001", event_id: "event", observation_id: "observation",
  year: 1972, seen_at: at(-200), witnessed_at: at(-36), live_until: at(150), ends_at: null, url,
};
const event = {
  id: board.event_id, vehicle_id: board.vehicle_id, source_listing_id: key, source_url: url, item_id: id,
  event_type: "listing", event_status: "active", ended_at: null, sold_at: null, src: "ebay-browse-search",
  page: "page", snap: "page", ob: board.observation_id, checked: board.witnessed_at, via: "ebay_browse_search_page",
  opts: ["FIXED_PRICE", "BEST_OFFER"], price_kind: "buy_it_now", fsb: "Private Seller", basis: "ebay For Sale By aspect filter",
  year_basis: "ebay Model Year aspect filter", claim_year: "1972", tier: "1",
};
const cand = (i: number): Cand => ({
  key: String(i), id: "v1|" + i + "|0", cls: "likely_dealer", tier: 9, endsAt: null, live: i,
  area: 3, capture: "one", seller: 0, model: "pair" + i, stockYear: 2026,
});

Deno.test("only the last same-capture dealer repeat can move, after fresh and urgent work", () => {
  const rows = Array.from({ length: 20 }, (_, i) => cand(i));
  const pair = { ...rows[19], model: rows[0].model };
  const pick = (patch: Partial<Cand>) => repeatSlot([...rows.slice(0, 19), { ...pair, ...patch }], 2026);
  assertEquals(pick({}), pair);
  for (const patch of [
    { seller: 1 }, { seller: undefined }, { model: undefined }, { model: "special" }, { area: 2 },
    { stockYear: 2025 }, { stockYear: undefined }, { capture: "other" }, { capture: undefined },
    { tier: 1 }, { cls: "unknown" }, { cls: "likely_private" }, { endsAt: now + 500 }, { live: -1 }, { live: undefined },
  ] as Partial<Cand>[]) assertEquals(pick(patch), undefined);
  const two = [...rows.slice(0, 18), { ...cand(18), model: rows[0].model }, pair];
  assertEquals(repeatSlot(two, 2026), pair);
  assertEquals(repeatSlot(two.slice(0, 19), 2026), undefined);
  assertEquals(repeatSlot(two.map(r => ({ ...r, stockYear: 1991 })), 2026), undefined);
  for (const auction of [{ endsAt: now + 500 }, { capture: undefined }, { live: undefined }]) {
    assertEquals(repeatSlot([...two, { ...cand(20), ...auction }], 2026), undefined);
  }
});

type Overrides = { pages?: unknown[]; auction?: boolean; asks?: unknown[]; events?: unknown[]; links?: unknown[]; snapshots?: unknown[]; fail?: number };
function db(o: Overrides = {}) {
  const calls: any[] = [];
  const rows = Array.from({ length: 40 }, (_, i) => ({
    id: "00000000-0000-4000-8000-" + String(i).padStart(12, "0"), vehicle_id: "other" + i,
    source_listing_id: String(100 + i), opts: ["FIXED_PRICE"], year: "2026", ends: null, page_id: "one",
    observed: at(-2), seller: "dealer", make: "A", model: String(i === 37 ? 0 : i), cls: "likely_dealer",
  }));
  const sb = { from(table: string) {
    const filters: Record<string, unknown> = {};
    let columns = "", limit = 0, signal: AbortSignal | undefined;
    const q: any = {
      select(s: string) { columns = s; return q; },
      limit(n: number) { limit = n; return q; },
      abortSignal(s: AbortSignal) { signal = s; return q; },
      then(resolve: (r: unknown) => void) {
        if (signal) {
          calls.push({ table, columns, limit, filters, signal });
          if (o.fail === calls.length) return resolve({ error: { message: "timeout" } });
          const data = table === "classified_asks_live" ? o.asks ?? [board]
            : filters["eq.listing_url"] ? o.pages ?? [page]
            : table === "listing_page_snapshots" ? o.snapshots ?? []
            : filters["in.vehicle_id"] ? o.events ?? [event] : o.links ?? [event];
          return resolve({ data: data.slice(0, limit) });
        }
        const data = table === "classified_asks_live" ? rows.map(r => ({ event_id: r.id }))
          : table === "vehicle_events" && filters["in.id"] ? rows
          : table === "vehicle_events" && o.auction ? [{ source_listing_id: "84", opts: ["AUCTION"], ends: at(2), tier: "1" }] : [];
        resolve({ data });
      },
    };
    for (const op of ["eq", "in", "gte", "lte", "gt", "is", "order", "not", "neq", "contains"]) {
      q[op] = (name: string, value: unknown) => { filters[op + "." + name] = value; return q; };
    }
    return q;
  } };
  return { sb, calls };
}

Deno.test("private page seek matches bulk storage and cycles the three vintage tiers in priority order", () => {
  const turns = Array.from({ length: 204 }, (_, i) => privatePage(i));
  assertEquals(turns.slice(0, 6).map(p => p.year), [1964, 1974, 1965, 1930, 1966, 1975]);
  assertEquals(new Set(turns.map(p => p.year)).size, 62);
  for (const { year, url } of turns) {
    const years = new Map([[String(year), 20]]);
    const plan = buildPlan(20, "Model Year", years, "For Sale By", years, []);
    assertEquals(url, pageUrl(chunkFilter(plan, plan.chunks[0]), 0));
  }
});

Deno.test("one seller-free page projection, both item URL forms and unique bidirectional links", async () => {
  const { sb, calls } = db();
  assertEquals((await privateVintage(sb, [], now, turn))?.key, key);
  assertEquals(calls.map(c => c.limit), [1, 3, 2, 1, 2]);
  assert(calls.every(c => c.signal === calls[0].signal));
  assertEquals(calls[0].filters["eq.listing_url"], privatePage(turn).url);
  assertEquals(calls[0].filters["order.fetched_at"], { ascending: false });
  assertEquals(calls[0].columns, "id,fetched_at,fetch_method,success,chunk:metadata->chunk,keys:metadata->item_keys");
  assertEquals(calls[1].filters["eq.success"], true);
  assertEquals(calls[1].filters["in.listing_url"], [url, url.replace("www.", "")]);
  assertEquals(calls[2].filters["in.source_listing_id"], [key]);
  assertEquals(calls[3].filters["in.vehicle_id"], [board.vehicle_id]);
  assertEquals(calls[4].filters["in.vehicle_id"], [board.vehicle_id]);
});

Deno.test("a stale, wrong, malformed or missing search page cannot seed reads", async () => {
  for (const patch of [
    { fetched_at: at(-73) }, { fetched_at: at(1) }, { fetched_at: "unknown" }, { id: "" }, { success: false },
    { fetch_method: "ebay_browse_getItem" }, { chunk: { ...page.chunk, fsb: "Dealer" } }, { chunk: { ...page.chunk, y: "1973" } },
    { keys: [] }, { keys: ["bad", key] }, { keys: Array(201).fill(key) }, { keys: null },
  ]) {
    const { sb, calls } = db({ pages: [{ ...page, ...patch }] });
    assertEquals(await privateVintage(sb, [], now, turn), undefined);
    assertEquals(calls.length, 1);
  }
  assertEquals(await privateVintage(db({ pages: [] }).sb, [], now, turn), undefined);
});

Deno.test("only eight distinct keys per slice and three uncaptured candidates; a later lap advances", async () => {
  const keys = Array.from({ length: 17 }, (_, i) => String(100 + i));
  const found = new Set<string>();
  for (let i = 0; i < 3; i++) {
    const { sb, calls } = db({ pages: [{ ...page, keys: [...keys, ...keys] }], links: [] });
    await privateVintage(sb, [], now, turn + 20 * i);
    const urls: string[] = calls[1].filters["in.listing_url"];
    assertEquals(new Set(urls).size, 16);
    for (const u of urls) found.add(u.split("/").pop()!);
    assertEquals(calls[2].filters["in.source_listing_id"].length, 3);
    assertEquals(calls.length, 3);
  }
  assertEquals(found.size, keys.length);
});

Deno.test("three unlinked keys cannot permanently hide a fourth unread ask on a short page", async () => {
  const keys = ["101", "102", "103", key];
  let selected = 0;
  for (let i = 0; i < keys.length; i++) {
    const { sb, calls } = db({ pages: [{ ...page, keys }] });
    const got = await privateVintage(sb, [], now, turn + 20 * i);
    const requested: string[] = calls[2].filters["in.source_listing_id"];
    assertEquals(requested.length, 3);
    assertEquals(got?.key, requested.includes(key) ? key : undefined);
    if (got) selected++;
  }
  assertEquals(selected, 3);
});

Deno.test("stale, duplicate, scheduled, captured, suspect and non-declared asks cannot displace a read", async () => {
  const refused = async (o: Overrides, queue: Cand[] = []) =>
    assertEquals(await privateVintage(db(o).sb, queue, now, turn), undefined, JSON.stringify(o));
  for (const patch of [
    { live_until: at(1) }, { ends_at: at(-1) }, { seen_at: at(-721) }, { witnessed_at: at(-73) }, { witnessed_at: at(1) },
    { year: 1969 }, { observation_id: null }, { observation_id: "prior" }, { url: "other" }, { event_id: "prior" },
  ]) await refused({ asks: [{ ...board, ...patch }] });
  for (const patch of [
    { event_status: "ended" }, { ended_at: at(-1) }, { sold_at: at(-1) }, { ends: "unknown" }, { checked: at(-2) },
    { source_listing_id: "other" }, { item_id: "v1|1|0" }, { source_url: "other" }, { src: "ebay-browse-api" },
    { via: "ebay_browse_getItem" }, { page: "other" }, { conflict: true }, { identity_check: "mismatch" },
    { source_suspect: ["vehicle_id"] }, { fsb: null, cls: "likely_private" }, { basis: "guess" }, { year_basis: "title" },
    { tier: "2" }, { opts: ["FIXED_PRICE", "AUCTION"] }, { price_kind: "current_bid" }, { bid_count: 1 }, { bids: "1" },
    { current_bid: "1" }, { auction_snapshot: "proof" }, { auction_observation: "quote" }, { capture_kind: "auction" },
  ]) await refused({ events: [{ ...event, ...patch }] });
  await refused({ events: [event, { ...event, source_listing_id: "other" }] });
  await refused({ events: [event, ...Array(16).fill({ vehicle_id: "other" })] });
  await refused({ links: [event, { ...event, vehicle_id: "other" }] });
  await refused({ links: [] });
  await refused({ links: [{ ...event, id: "changed" }] });
  await refused({ events: [{ ...event, page: "older", snap: "older", stamp: "unrelated" }] });
  await refused({ snapshots: [{ listing_url: "unexpected" }] });
  await refused({ snapshots: Array(3).fill({ listing_url: url }) });
  for (const listing_url of [url, url.replace("www.", "")]) await refused({ snapshots: [{ listing_url }] });
  for (const overlap of [{ key }, { id }, { vehicleId: board.vehicle_id }]) await refused({}, [{ ...cand(0), ...overlap }]);
});

Deno.test("pick the newest eligible ask, including a re-sighting of a prior page, and skip captured keys", async () => {
  const other = { ...board, vehicle_id: "other", seen_at: at(-50), url: url + "1", event_id: "other" };
  const row = { ...event, id: "other", vehicle_id: "other", source_listing_id: key + "1", item_id: "v1|" + key + "1|0",
    source_url: other.url, page: "prior", snap: "prior", stamp: page.id };
  const both = { pages: [{ ...page, keys: [key, key, key + "1"] }], asks: [board, other], events: [row, event], links: [event, row] };
  assertEquals((await privateVintage(db(both).sb, [], now, turn))?.key, key + "1");
  const { sb, calls } = db({ ...both, snapshots: [{ listing_url: other.url }], asks: [board], events: [event], links: [event] });
  assertEquals((await privateVintage(sb, [], now, turn))?.key, key);
  assertEquals(calls[2].filters["in.source_listing_id"], [key]);
  const duplicate = { ...both, links: [event, { ...event, vehicle_id: "changed" }], asks: [board], events: [event] };
  assertEquals(await privateVintage(db(duplicate).sb, [], now, turn), undefined);
  const sameCar = { ...both, links: [event, { ...row, vehicle_id: event.vehicle_id }], asks: [board], events: [event] };
  assertEquals(await privateVintage(db(sameCar).sb, [], now, turn), undefined);
});

async function drive(o: Overrides, opts: SweepOptions = {}, response?: object) {
  const { sb, calls } = db(o), sent: string[] = [];
  let searches = 0;
  const client: any = {
    calls: 0, remainingToday: async () => { client.calls++; return { remaining: 4600 }; },
    aspectRefinements: async () => { client.calls++; return [{ localizedAspectName: "Year" }]; },
    search: async () => {
      client.calls++;
      return { itemSummaries: searches++ ? [] : Array(2).fill({ itemId: "v1|42|0", buyingOptions: ["AUCTION"], itemEndDate: at(2) }) };
    },
    getItem: async (itemId: string) => {
      client.calls++; sent.push(itemId);
      if (itemId === id && response) return { itemId, buyingOptions: ["FIXED_PRICE"], ...response };
      throw new ItemGone(itemId);
    },
  };
  const saved = Date.now;
  Date.now = () => now;
  try {
    const report = await sweep(sb, client, { maxItems: 40, fromHeld: 200, maxSearchPages: 1, ...opts });
    return { report, sent, searches, calls: client.calls, optional: calls.length };
  } finally { Date.now = saved; }
}

Deno.test("one exchange at the same budget, no lost fresh auction, fallback on any lookup failure", async () => {
  const baseline = await drive({ asks: [] });
  assertEquals(baseline.report.private_held, "none");
  assertEquals(baseline.sent, ["v1|42|0", ...Array.from({ length: 39 }, (_, i) => "v1|" + (100 + i) + "|0")]);
  const result = await drive({});
  assertEquals([result.report.ok, result.report.private_held, result.searches, result.calls, result.sent.length], [true, "selected", 4, 47, 40]);
  assertEquals(result.sent[0], "v1|42|0");
  assertEquals(result.sent, baseline.sent.map(k => k === "v1|137|0" ? id : k));
  assertEquals(new Set(result.sent).size, 40);
  assertEquals((await drive({ snapshots: [{ listing_url: url }] })).sent, baseline.sent);
  for (const fail of [1, 2, 3, 4, 5]) {
    const r = await drive({ fail });
    assertEquals([r.report.ok, r.report.private_held, r.sent, r.calls], [true, "unavailable", baseline.sent, baseline.calls]);
  }
  const withAuction = await drive({ auction: true }, { maxItems: 42 });
  assertEquals([withAuction.optional, withAuction.sent.at(-1), withAuction.sent.length], [0, "v1|84|0", 42]);
  for (const opts of [{ dryRun: true }, { tiers: [1] }, { maxItems: 19 }, { maxItems: 42 }, { fromHeld: 0 }]) {
    assertEquals((await drive({}, opts)).optional, 0);
  }
});

Deno.test("changed detail cannot enter the writer or trigger another call", async () => {
  for (const response of [{ itemId: "v1|999|0" }, { legacyItemId: "123" }, { buyingOptions: ["AUCTION"] },
    { currentBidPrice: {} }, { bidCount: 2 }, { itemEndDate: at(-1) }]) {
    const r = await drive({}, {}, response);
    assertEquals(r.report.errors, [key + ": held detail no longer matches an open fixed ask"]);
    assertEquals(r.calls, 47);
  }
});
