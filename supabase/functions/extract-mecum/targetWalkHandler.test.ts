// The real handler over in-memory tables behind PostgREST's HTTP: how many requests a run makes, where its places are
// stored, and what a lot whose page address another vehicle holds leaves behind.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_mecum_walk_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: key }));

let tables: Record<string, any[]> = {}, log: string[] = [], rpcs: { fn: string; args: any }[] = [], index: any[] | ((params: string) => any) = []; // index: what Mecum's lot index answers
const get = (r: any, col: string) => col.split(/->>?/).reduce((v, k) => v?.[k], r);
const list = (v: string) => [...v.slice(1, -1).matchAll(/"((?:[^"\\]|\\.)*)"|([^,]+)/g)].map((m) => m[1] ?? m[2]);
const same = (v: any, lit: string) => lit === "null" ? v == null : v != null && String(v) === lit;

globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const req = new Request(input, init), url = new URL(req.url);
  if (url.pathname.startsWith("/auth/")) return Response.json({ message: "no user" }, { status: 401 });
  if (url.hostname.endsWith(".algolia.net")) {
    const params = decodeURIComponent(JSON.parse(await req.text()).requests[0].params);
    return Response.json({ results: [typeof index === "function" ? index(params) : { hits: index, nbHits: index.length }] });
  }
  if (!url.pathname.startsWith("/rest/v1/")) throw new Error(`unexpected request ${req.method} ${req.url}`);
  const path = url.pathname.slice("/rest/v1/".length);
  const body = req.method === "GET" ? null : JSON.parse(await req.text() || "null");
  log.push(`${req.method} ${path}`);
  if (path.startsWith("rpc/")) { rpcs.push({ fn: path.slice(4), args: body }); return Response.json(null); }
  const table = tables[path] ??= [];
  const one = !!req.headers.get("accept")?.includes("vnd.pgrst.object");
  const refuse = (index: string) => Response.json({ code: "23505", message: `duplicate key value violates unique constraint "${index}"` }, { status: 409 });
  const answer = (rows: any[]) => !one ? Response.json(rows) : rows.length === 1 ? Response.json(rows[0])
    : Response.json({ code: "PGRST116", message: "not one row", details: `The result contains ${rows.length} rows` }, { status: 406 });
  if (req.method === "POST") {
    const row = { id: crypto.randomUUID(), ...(Array.isArray(body) ? body[0] : body) };
    if (path === "import_queue" && table.some((r) => r.listing_url === row.listing_url)) return refuse("import_queue_listing_url_key");
    table.push(row);
    return answer([row]);
  }
  let rows = table.filter((r) => [...url.searchParams].every(([col, raw]) => {
    if (["select", "order", "limit", "offset", "columns", "on_conflict"].includes(col)) return true;
    const [, op, val] = raw.match(/^(not\.is|eq|neq|in|is|gte|gt|lte)\.(.*)$/s) ?? [];
    if (!op) throw new Error(`unsupported filter ${path} ${col}=${raw}`);
    const v = get(r, col);
    return op === "in" ? list(val).includes(String(v)) : op === "not.is" ? !same(v, val) : op === "neq" ? v != null && !same(v, val)
      : op === "gte" ? v != null && String(v) >= val : op === "lte" && typeof v === "string" ? v <= val : op === "gt" ? v > (typeof v === "string" ? val : Number(val)) : op === "lte" ? v <= Number(val) : same(v, val);
  }));
  if (req.method === "PATCH") {
    if (path === "vehicles" && body.listing_url && table.some((r) => !rows.includes(r) && r.listing_url === body.listing_url)) return refuse("idx_vehicles_listing_url_unique");
    for (const r of rows) Object.assign(r, body);
    return answer(rows);
  }
  if (path === "source_targets") rows.sort((a, b) => a.id - b.id);
  if (url.searchParams.has("limit")) rows = rows.slice(0, Number(url.searchParams.get("limit")));
  const named = [...(url.searchParams.get("select") ?? "").matchAll(/(\w+):([^,]+)/g)]; // select=day:raw_data->sale->>run_day
  return answer(!named.length ? rows : rows.map((r) => ({ ...r, ...Object.fromEntries(named.map(([, as, col]) => [as, get(r, col) ?? null])) })));
}) as typeof fetch;

let handler!: (req: Request) => Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import(new URL("./index.ts", import.meta.url).href); // by URL: index.ts has type errors of its own
(Deno as any).serve = serve;

async function run(body: Record<string, unknown> = {}) {
  log = []; rpcs = [];
  const res = await handler(new Request(`${base}/functions/v1/extract-mecum`, {
    method: "POST", headers: { Authorization: `Bearer ${key}`, apikey: key, "Content-Type": "application/json" },
    body: JSON.stringify({ action: "batch_from_targets", limit: 40, ...body }),
  }));
  return { status: res.status, body: await res.json() };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const lotUrl = (id: number) => `https://www.mecum.com/lots/${id}/a-car/`;
const targets = (from: number, n: number) => Array.from({ length: n }, (_, i) => ({ id: from + i, source_slug: "mecum", listing_url: lotUrl(from + i) }));
const settled = (ts: any[]) => ts.map((t) => ({ id: `q${t.id}`, listing_url: t.listing_url, status: "complete", extractor_version: "mecum-targets:1" }));
const places = () => Object.fromEntries(tables.source_walk_cursors.map((r) => [r.walk, [r.pass, r.last_page]]));

test("the first run starts at the last target queued, a settled run is under 90 requests, and the next goes on from its places", async () => {
  const ts = targets(1000, 2000), queue = settled(ts);
  (queue[1500] as any).raw_data = { target_id: 2500 };
  tables = { source_targets: ts, import_queue: queue, source_walk_cursors: [] };
  const first = await run();
  assertEquals([first.status, places()], [200, { targets_new: [0, 2900], targets_lap: [0, 1] }], JSON.stringify(first.body));
  await run();
  assertEquals(places(), { targets_new: [0, 2999], targets_lap: [0, 1199] });
  const third = await run();
  assertEquals([third.body.walk.looked_up, places()], [400, { targets_new: [0, 2999], targets_lap: [0, 1599] }]);
  // 1 queue read, 1 place read, 3 page reads, 40 chunks x 2 lookups, 1 save
  assertEquals(log.length, 86, log.join("\n"));
});

test("after_id reads from there and moves no place", async () => {
  const ts = targets(1000, 600);
  tables = { source_targets: ts, import_queue: settled(ts), source_walk_cursors: [
    { source_slug: "mecum", walk: "targets_new", pass: 0, last_page: 1599 }, { source_slug: "mecum", walk: "targets_lap", pass: 2, last_page: 1100 }] };
  const r = await run({ after_id: 1050 });
  assertEquals([r.status, places()], [200, { targets_new: [0, 1599], targets_lap: [2, 1100] }], JSON.stringify(r.body));
});

test("a lot whose address another vehicle holds is filed for a relink once; neither vehicle is written, merged or deleted", async () => {
  const url = lotUrl(1152908), OWN = "11111111-1111-4111-8111-111111111111", HOLDER = "22222222-2222-4222-8222-222222222222";
  const post = { __typename: "Lot", title: "1965 Ford Mustang Fastback", content: "" };
  const html = `<script>self.__next_f.push([1,${JSON.stringify(`5:{"post":${JSON.stringify(post)},"isLandingPage":false}`)}])</script>`;
  const car = { year: 1965, make: "Ford", model: "Mustang", status: null, deleted_at: null, merged_into_vehicle_id: null };
  const vehicles = [{ id: OWN, listing_url: lotUrl(1098531), ...car }, { id: HOLDER, listing_url: url, ...car }];
  const event = { id: "e1", source_url: url, source_platform: "mecum", metadata: { orphan_claim: {} } };
  tables = {
    vehicles: structuredClone(vehicles), vehicle_events: [event], source_targets: [], source_walk_cursors: [],
    listing_page_snapshots: [{ id: "s1", platform: "mecum", listing_url: url, success: true, fetch_method: "direct", html }],
    import_queue: [{ id: "q1", listing_url: url, status: "pending", extractor_version: "mecum-reverify:1", vehicle_id: OWN, raw_data: { event_id: "e1", claim: {} } }],
  };
  const r = await run({ limit: 1 });
  const q = tables.import_queue[0];
  assertEquals([r.body.held, r.body.failed, q.status], [1, 0, "revision"], JSON.stringify([r.body, q]));
  assertEquals(tables.vehicles, vehicles);
  assertEquals(rpcs.filter((c) => c.fn.includes("merge_into")), []);
  const item = rpcs.find((c) => c.fn === "record_revision_item");
  assertEquals(JSON.stringify(item?.args).includes(HOLDER) && JSON.stringify(item?.args).includes("relink"), true, JSON.stringify(item));
});

test("a lot read for its stated result takes it, notes that none came, or is left to the car now at the lot's address", async () => {
  const url = lotUrl(1187871), CAR = "33333333-3333-4333-8333-333333333333", OTHER = "44444444-4444-4444-8444-444444444444";
  const post = { __typename: "Lot", title: "1965 Ford Mustang Fastback", content: "" };
  const html = `<script>self.__next_f.push([1,${JSON.stringify(`5:{"post":${JSON.stringify(post)},"isLandingPage":false}`)}])</script>`;
  const sale = { sale_key: "kansas-city-2026", auction_name: "Kansas City 2026", sale_starts_on: "2026-12-03", sale_ends_on: "2026-12-05", run_day: "2026-12-05", lot_number: "S1", lot_statuses: [], roster_first_seen_at: "2026-11-01T00:00:00Z" };
  const read = async (hits: any[], more: any[] = []) => {
    index = hits;
    tables = {
      vehicles: [{ id: CAR, listing_url: url, year: 1965, make: "Ford", model: "Mustang", status: "active", deleted_at: null, merged_into_vehicle_id: null }], source_targets: [], source_walk_cursors: [],
      vehicle_events: [{ id: "e1", vehicle_id: CAR, source_platform: "mecum", source_listing_id: "S1", source_url: url, event_status: "upcoming", sold_at: null, ended_at: "2026-12-05T00:00:00+00:00", metadata: { sale_key: "kansas-city-2026" } }],
      listing_page_snapshots: [{ id: "s1", platform: "mecum", listing_url: url, success: true, fetch_method: "direct", html }],
      import_queue: [{ id: "q1", listing_url: url, status: "pending", priority: 110, extractor_version: "mecum-upcoming:1", vehicle_id: CAR, raw_data: { sale } }, ...more],
    };
    const r = await run({ limit: 1 }), q = tables.import_queue[0], e = tables.vehicle_events[0];
    return [q.status, Object.keys(q.raw_data).sort().join(), e.event_status, e.final_price ?? null, r.body.failed];
  };
  const sold = { permalink: "/lots/1187871/a-car/", sold: 1, bid_goes_on: 0, highest_bid_or_price: 88000 };
  assertEquals(await read([sold]), ["complete", "result_read,sale", "sold", 88000, 0]);
  assertEquals(await read([]), ["complete", "result_missed_at,sale", "listed", null, 0]);
  const moved = { ...sold, permalink: "/lots/1187871/another-car/" };
  assertEquals(await read([moved], [{ id: "q2", listing_url: "https://www.mecum.com/lots/1187871/another-car/", status: "complete", vehicle_id: OTHER, raw_data: {} }]), ["skipped", "sale", "upcoming", null, 0]);
  assertEquals(await read([moved], [{ id: "q2", listing_url: "https://www.mecum.com/lots/1187871/another-car/", status: "complete", vehicle_id: CAR, raw_data: {} }]), ["complete", "result_read,sale", "sold", 88000, 0]);
});

test("the roster pass and the few-minutes run queue stated results and settle the withdrawn marks", async () => {
  const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10), epoch = (d: string) => Date.parse(d) / 1000;
  const sale = `Test Sale|${epoch(day(-1))}|${epoch(day(5))}`, term = { name: sale, slug: "test-sale" };
  const lot = (id: number, words: string, run: string, more: any = {}) => ({ permalink: `/lots/${id}/${words}/`, lot_number_meta: `F${id}`, sold: 0, bid_goes_on: 0, highest_bid_or_price: 0, hammer_price_meta: 0, taxonomies: { auction_tax: [term], run_date: [{ name: run }], division_tax: [], lot_status: [] }, ...more });
  const lots = [lot(1, "1976-yamaha-yz125x", day(4)), lot(3, "a-car", day(-1), { sold: 1, highest_bid_or_price: 5000 })];
  index = (params) => {
    if (params.includes('facets=["taxonomies.auction_tax.name"]')) return { facets: { "taxonomies.auction_tax.name": { [sale]: lots.length } } };
    if (params.includes('facets=["taxonomies.run_date.name"]')) return { facets: { "taxonomies.run_date.name": Object.fromEntries(lots.map((l) => [l.taxonomies.run_date[0].name, 1])) } };
    const hits = lots.filter((l) => params.includes(`run_date.name:"${l.taxonomies.run_date[0].name}"`));
    return { nbHits: hits.length, hits };
  };
  const url = (id: number, words = "a-car") => `https://www.mecum.com/lots/${id}/${words}/`, read = new Date().toISOString();
  const row = (id: string, u: string, car: string, run: string, n: string) => ({ id, listing_url: u, vehicle_id: car, status: "complete", priority: 100, locked_by: "extract-mecum:upcoming", processed_at: read, extractor_version: "mecum-upcoming:1",
    raw_data: { sale: { sale_key: "test-sale", run_day: run, lot_number: n, lot_statuses: [], roster_first_seen_at: read } } });
  const event = (id: string, u: string, car: string, run: string, metadata: any = {}) => ({ id, vehicle_id: car, source_platform: "mecum", source_url: u, event_status: "upcoming", ended_at: `${run}T00:00:00+00:00`, metadata: { sale_key: "test-sale", ...metadata } });
  const fresh = () => tables = {
    import_queue: [row("q1", url(1, "1976-yamaha-yz125"), "c1", day(4), "F1"), row("q2", url(2), "c2", day(4), "F2"), row("q3", url(3), "c3", day(-1), "F3")],
    vehicle_events: [event("e1", url(1, "1976-yamaha-yz125"), "c1", day(4), { withdrawn_at: "2026-12-20T06:07:00Z" }), event("e2", url(2), "c2", day(4)), event("e3", url(3), "c3", day(-1))],
    observation_sources: [{ id: "s", slug: "mecum" }], source_census: [],
  };
  const state = () => [tables.import_queue.find((r) => r.id === "q3").priority, tables.import_queue.find((r) => r.id === "q3").status, ...tables.vehicle_events.map((e) => !!e.metadata.withdrawn_at)];
  fresh();
  const pass = await run({ action: "enumerate_upcoming" });
  assertEquals([pass.status, pass.body.results.queued, pass.body.withdrawn, pass.body.census_written], [200, 1, { cars: 3, marked: 1, cleared: 1 }, true], JSON.stringify(pass.body));
  assertEquals(state(), [110, "pending", false, true, false]);
  assertEquals(tables.import_queue.filter((r) => r.listing_url === url(1, "1976-yamaha-yz125x")).length, 1); // the new address is on the list to be read
  fresh();
  const few = await run({ action: "queue_results", days: 3 });
  assertEquals([few.status, few.body.results, state()], [200, { waiting: 1, stated: 1, queued: 1, cut: [] }, [110, "pending", true, false, false]], JSON.stringify(few.body));
});
