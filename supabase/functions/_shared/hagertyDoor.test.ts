// The two real handlers that meet Hagerty through another function: extract-vehicle-data-ai's own fetch, and the import queue in a stop.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertMatch } from "jsr:@std/assert@1";
import { isHagertyUrl } from "./hagertyDoor.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_hagerty_door_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: key }));
Deno.env.set("FIRECRAWL_API_KEY", "fixture");
const LOT = "https://www.hagerty.com/marketplace/auction/2023-Jeep-Wrangler/1e3e85a6-bc72-4e94-afcc-81ad4184d47c";
const refusedAt = (hoursAgo: number) => `Hagerty refused ${new Date(Date.now() - hoursAgo * 3_600_000).toISOString()} (HTTP 403): no request for 24 hours`;

let lastSyncError: string | null = null, importer: any = {}, site: () => Response, asked: string[] = [], other: string[] = [], queue: any[] = [], patches: any[] = [];
globalThis.fetch = (async (input: any, init?: any) => {
  const req = new Request(input, init), at = new URL(req.url);
  if (isHagertyUrl(req.url)) { asked.push(req.headers.get("user-agent") ?? ""); return site(); }
  if (at.hostname !== "fixture.supabase.test") { other.push(at.hostname); return new Response("", { status: 500 }); }
  if (at.pathname === "/functions/v1/extract-hagerty-listing") return Response.json(importer, { status: 500 });
  if (at.pathname === "/rest/v1/live_auction_sources") return Response.json({ id: "src", last_sync_error: lastSyncError });
  if (at.pathname === "/rest/v1/rpc/live_auction_board_sync") { lastSyncError = (await req.json()).p_error; return Response.json({}); }
  if (at.pathname.startsWith("/rest/v1/rpc/claim_import_queue")) return Response.json(queue);
  if (at.pathname === "/rest/v1/import_queue" && req.method === "PATCH") { patches.push(await req.json()); return Response.json([]); }
  return Response.json([]);
}) as typeof fetch;

const handlers: Record<string, (r: Request) => Promise<Response>> = {};
const serve = Deno.serve;
for (const name of ["extract-vehicle-data-ai", "process-import-queue"]) {
  (Deno as any).serve = (h: any) => { handlers[name] = h; return {}; };
  await import(`../${name}/index.ts`);
}
(Deno as any).serve = serve;
const call = (name: string, body: unknown) => handlers[name](new Request(`${base}/functions/v1/${name}`, { method: "POST",
  headers: { Authorization: `Bearer ${key}`, apikey: key, "Content-Type": "application/json" }, body: JSON.stringify(body) }));
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

test("extract-vehicle-data-ai: its own fetch of a Hagerty page uses the door", async () => {
  importer = { success: false, error: "Page fetched (direct) but no __NEXT_DATA__ present" }; // not a stop: it falls through to its own fetch
  site = () => new Response("no", { status: 403 });
  const first = await call("extract-vehicle-data-ai", { url: LOT });
  assertEquals([first.status, asked, other], [503, ["NukeListingCollector/1.0 (+https://nuke.ag)"], []]);
  assertMatch((await first.json()).error, /^allowance_deferred: Hagerty refused /);
  assertMatch(lastSyncError!, /^Hagerty refused /); // the refusal it met stops the others
  asked = [];
  assertEquals([(await call("extract-vehicle-data-ai", { url: LOT })).status, asked, other], [503, [], []]);
});

test("import queue: a Hagerty stop costs no attempt", async () => {
  importer = { success: false, error: `allowance_deferred: ${refusedAt(1)}` };
  queue = [{ id: "q1", listing_url: LOT, attempts: 5, raw_data: {} }];
  patches = [];
  const res = await call("process-import-queue", { batch_size: 1 });
  assertEquals((await res.json()).results?.[0]?.status, "deferred");
  const row = patches.at(-1);
  assertEquals([row.status, row.attempts, row.locked_by, Date.parse(row.next_attempt_at) > Date.now() + 7_000_000], ["pending", 4, null, true]);
  importer = { success: false, error: "Fetch failed: HTTP 500" }; // any other failure still counts
  await call("process-import-queue", { batch_size: 1 });
  assertEquals([patches.at(-1).status, patches.at(-1).attempts], ["failed", 5]);
});

Deno.test("hagerty.com is known by its host, not by text in the address", () => {
  assertEquals(["https://www.hagerty.com/marketplace", "https://hagerty.com/x", "https://example.org/?u=hagerty.com", "https://nothagerty.com/", "x"].map(isHagertyUrl),
    [true, true, false, false, false]);
});
