// The real handler, mode land, over in-memory tables behind PostgREST's HTTP, Bonhams' index and the lander.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_bonhams_land_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: key }));

const keys: Record<string, string[]> = { source_walk_cursors: ["source_slug", "walk"], source_walk_page_tries: ["source_slug", "walk", "pass", "page"] };
let tables: Record<string, any[]> = {}, calls: number[] = [], failCall = 0;
globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const req = new Request(input, init), url = new URL(req.url);
  if (url.pathname.startsWith("/auth/")) return Response.json({ message: "no user" }, { status: 401 });
  if (url.hostname === "api01.bonhams.com") {
    const page = Number(url.searchParams.get("page"));
    return Response.json({ found: 200, hits: page > 4 ? [] : Array.from({ length: 50 }, (_, i) => ({ document: { id: `${page}-${i}`, title: "1965 Ford Mustang Fastback", slug: "a", auctionId: "1", lotId: `${page}${i}` } })) });
  }
  if (url.pathname.endsWith("/extract-bonhams")) {
    const n = (await req.json()).lots.length;
    calls.push(n);
    return calls.length === failCall ? new Response("", { status: 546 }) : Response.json({ success: true, received: n, created: 0, updated: n, rejected: 0, failed: 0, not_attempted: 0 });
  }
  const path = url.pathname.slice("/rest/v1/".length), table = tables[path];
  if (!table) throw new Error(`unexpected request ${req.method} ${req.url}`);
  const rows = table.filter((r) => [...url.searchParams].every(([c, v]) => !v.startsWith("eq.") || String(r[c]) === v.slice(3)));
  if (req.method === "GET") {
    if (!req.headers.get("accept")?.includes("vnd.pgrst.object")) return Response.json(rows);
    return rows.length === 1 ? Response.json(rows[0]) : Response.json({ code: "PGRST116", message: "not one row", details: `The result contains ${rows.length} rows` }, { status: 406 });
  }
  if (req.method === "DELETE") { tables[path] = table.filter((r) => !rows.includes(r)); return new Response(null, { status: 204 }); }
  const body = await req.json();
  if (req.method === "PATCH") for (const r of rows) Object.assign(r, body);
  else {
    const held = table.find((r) => keys[path].every((k) => r[k] === body[k]));
    held ? Object.assign(held, body) : table.push(body);
  }
  return new Response(null, { status: 201 });
}) as typeof fetch;

let handler!: (req: Request) => Promise<Response>;
const serve = Deno.serve;
(Deno as any).serve = (h: any) => { handler = h; return {}; };
await import("./index.ts");
(Deno as any).serve = serve;

async function run(failing = 0) {
  calls = []; failCall = failing;
  const res = await handler(new Request(`${base}/functions/v1/extract-bonhams-typesense`, {
    method: "POST", headers: { Authorization: `Bearer ${key}`, apikey: key, "Content-Type": "application/json" }, body: JSON.stringify({ mode: "land", batch_size: 100 }),
  }));
  return { status: res.status, body: await res.json() };
}
const place = () => { const c = tables.source_walk_cursors[0]; return [c.pass, c.last_page, c.total_pages]; };
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

test("a stopped call on the second page keeps the place on the first; three such tries leave the page behind with its lots", async () => {
  tables = { source_walk_cursors: [{ source_slug: "bonhams", walk: "typesense_land", pass: 7, last_page: 1, total_pages: 4 }], source_walk_page_tries: [] };
  const first = await run(3);
  assertEquals([first.status, first.body.success, calls, place()], [200, false, [25, 25, 25, 25], [7, 2, 4]], JSON.stringify(first.body));
  assertEquals(tables.source_walk_page_tries.map((r) => [r.pass, r.page, r.tries, r.lot_ids.length, r.last_error, r.skipped_at]), [[7, 3, 1, 50, "HTTP 546", undefined]]);
  await run(1);
  await run(1);
  assertEquals([place(), tables.source_walk_page_tries[0].tries], [[7, 2, 4], 3]);
  const last = await run();
  assertEquals([last.body.success, last.body.skipped_pages, place()], [true, [3], [7, 4, 4]], JSON.stringify(last.body));
  assertEquals(tables.source_walk_page_tries.map((r) => [r.page, !!r.skipped_at]), [[3, true]]);
});

test("two clean pages move the place by two and leave no row behind", async () => {
  tables = { source_walk_cursors: [{ source_slug: "bonhams", walk: "typesense_land", pass: 7, last_page: 1, total_pages: 4 }], source_walk_page_tries: [] };
  const r = await run();
  assertEquals([r.body.success, r.body.cursor, place(), tables.source_walk_page_tries], [true, "advanced", [7, 3, 4], []], JSON.stringify(r.body));
});
