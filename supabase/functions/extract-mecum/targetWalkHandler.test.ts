// The real handler over in-memory tables behind PostgREST's HTTP: how many requests a run makes, where its places are
// stored, and what a lot whose page address another vehicle holds leaves behind.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_mecum_walk_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: key }));

let tables: Record<string, any[]> = {}, log: string[] = [], rpcs: { fn: string; args: any }[] = [];
const get = (r: any, col: string) => col.split(/->>?/).reduce((v, k) => v?.[k], r);
const list = (v: string) => [...v.slice(1, -1).matchAll(/"((?:[^"\\]|\\.)*)"|([^,]+)/g)].map((m) => m[1] ?? m[2]);
const same = (v: any, lit: string) => lit === "null" ? v == null : v != null && String(v) === lit;

globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const req = new Request(input, init), url = new URL(req.url);
  if (url.pathname.startsWith("/auth/")) return Response.json({ message: "no user" }, { status: 401 });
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
    const [, op, val] = raw.match(/^(not\.is|eq|neq|in|is|gt|lte)\.(.*)$/s) ?? [];
    if (!op) throw new Error(`unsupported filter ${path} ${col}=${raw}`);
    const v = get(r, col);
    return op === "in" ? list(val).includes(String(v)) : op === "not.is" ? !same(v, val) : op === "neq" ? v != null && !same(v, val)
      : op === "gt" ? v > Number(val) : op === "lte" ? v <= Number(val) : same(v, val);
  }));
  if (req.method === "PATCH") {
    if (path === "vehicles" && body.listing_url && table.some((r) => !rows.includes(r) && r.listing_url === body.listing_url)) return refuse("idx_vehicles_listing_url_unique");
    for (const r of rows) Object.assign(r, body);
    return answer(rows);
  }
  if (path === "source_targets") rows.sort((a, b) => a.id - b.id);
  if (url.searchParams.has("limit")) rows = rows.slice(0, Number(url.searchParams.get("limit")));
  return answer(rows);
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
