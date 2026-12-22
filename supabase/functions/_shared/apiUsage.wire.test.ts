// The real api-v1-events and api-v1-business-data functions with the real client library; only the network is replaced, by
// a stand-in that records every call. Nothing leaves the process: any other address throws. Every key and token below is a
// disposable test string. What is checked is what the usage row and the fact say about a call made with a key, and that
// business-data's move onto the shared sign-in (2026-12-15: it had its own, which skipped the limiter) lets nobody new in.
//   deno test --node-modules-dir=none --allow-env --allow-read supabase/functions/_shared/apiUsage.wire.test.ts
import { assert, assertEquals } from "jsr:@std/assert@1";

// supabase-js starts an auth refresh timer in every client; the timer is the library's, so the sanitizers stand down.
const WIRE = { sanitizeOps: false, sanitizeResources: false };
const SECRET = "sb_secret_test_usage_01";
const MANAGER = "0b9f107a-0000-4000-8000-0000000000a1";
const STRANGER = "0b9f107a-0000-4000-8000-0000000000f9";
const SHOP = "0b9f107a-0000-4000-8000-0000000000c5";
const VEHICLE = "0b9f107a-0000-4000-8000-0000000000c1";
const OBSERVATION = "0b9f107a-0000-4000-8000-0000000000e1";
const USAGE = "0b9f107a-0000-4000-8000-0000000000b1";
const VIN = "1GCEK14L9EJ147915";

const testEnv: Record<string, string | undefined> = {
  SUPABASE_URL: "https://db.test",
  SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET }),
  SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test_usage_01" }),
  SUPABASE_SERVICE_ROLE_KEY: undefined, SUPABASE_ANON_KEY: undefined,
};
const saved = Object.keys(testEnv).map((n) => [n, Deno.env.get(n)] as const);
for (const [n, v] of Object.entries(testEnv)) v === undefined ? Deno.env.delete(n) : Deno.env.set(n, v);
addEventListener("unload", () => saved.forEach(([n, v]) => (v === undefined ? Deno.env.delete(n) : Deno.env.set(n, v))));

// business-data builds its client when it loads, and a client keeps the fetch it finds then: the stand-in goes in first.
let network: typeof fetch = () => Promise.reject(new Error("no request is being served"));
globalThis.fetch = ((...args: Parameters<typeof fetch>) => network(...args)) as typeof fetch;

type Handler = (request: Request) => Promise<Response>;
async function served(load: () => Promise<unknown>): Promise<Handler> {
  const serve = Deno.serve;
  let handler: Handler | undefined;
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (fn: Handler) => { handler = fn; };
  try { await load(); } finally { Deno.serve = serve; }
  assert(handler, "the function serves nothing");
  return handler;
}
const events = await served(() => import("../api-v1-events/index.ts"));
const business = await served(() => import("../api-v1-business-data/index.ts"));

interface Seen { method: string; path: string; query: URLSearchParams; body: Record<string, unknown> | null }
const allowed = (person: string, scopes = ["read"], agent = "api") =>
  ({ allowed: true, remaining: 9, reset_at: "2026-12-15T15:00:00Z", scopes, user_id: person, usage_id: USAGE, agent });

/** One request against the stand-in network. `limiter` is what check_api_key_rate_limit answers. */
async function call(handler: Handler, request: Request, limiter?: Record<string, unknown>) {
  const seen: Seen[] = [];
  network = (async (input: string | URL | Request, init?: RequestInit) => {
    const req = new Request(input, init);
    const url = new URL(req.url);
    const raw = req.method === "GET" || req.method === "HEAD" ? "" : await req.text();
    seen.push({ method: req.method, path: url.pathname, query: url.searchParams, body: raw ? JSON.parse(raw) : null });
    const json = (data: unknown, status = 200, headers = {}) => new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json", ...headers } });
    if (url.origin !== "https://db.test") throw new Error(`unexpected request ${req.method} ${url}`);
    switch (url.pathname) {
      case "/auth/v1/user":
        return req.headers.get("authorization") === "Bearer session-of-manager" ? json({ id: MANAGER, aud: "authenticated" }) : json({ message: "invalid" }, 403);
      case "/rest/v1/rpc/check_api_key_rate_limit": return json(limiter ?? { allowed: false, error: "invalid_key" });
      case "/rest/v1/rpc/finish_api_usage": return json(true);
      case "/rest/v1/rpc/rate_limit_increment": return json(1);
      case "/rest/v1/vehicles": return json([{ id: VEHICLE, vin: VIN, status: "active", is_public: true, deleted_at: null }]);
      case "/rest/v1/rpc/vehicle_user_has_access": return json(false);
      case "/rest/v1/vehicle_observations": return json([]);
      case "/functions/v1/ingest-observation": return json({ success: true, observation_id: OBSERVATION, duplicate: false });
      case "/rest/v1/organization_contributors": return json(url.searchParams.get("user_id") === `eq.${MANAGER}` ? [{ organization_id: SHOP }] : []);
      case "/rest/v1/telegram_technicians": return json([{ id: "t1", display_name: "A technician" }], 200, { "content-range": "0-0/1" });
      default: throw new Error(`unexpected request ${req.method} ${url.pathname}`);
    }
  }) as typeof fetch;
  const res = await handler(request);
  return { res, body: await res.json().catch(() => null), seen };
}
const to = (seen: Seen[], path: string) => seen.filter((s) => s.path.endsWith(path));
const finished = (seen: Seen[]) => to(seen, "/finish_api_usage").map((s) => [s.body!.p_usage_id, s.body!.p_outcome, s.body!.p_action, s.body!.p_resource_id]);
const KEY = { "X-API-Key": "nk_live_disposable" };

const event = (headers: Record<string, string>) =>
  new Request("https://fn.test/api-v1-events", {
    method: "POST", headers: { "Content-Type": "application/json", ...headers },
    body: JSON.stringify({ schema_version: "1.0", event_type: "service", vehicle_ref: { vin: VIN }, occurred_at: "2026-12-01T10:00:00Z",
      payload: { summary: "Oil and filter" }, observer_raw: { agent: "grok" }, agent: { id: "grok", version: "v9" } }),
  });

Deno.test("an event filed with a key names the key's agent and person, not the ones the caller writes; its row says what was made", WIRE, async () => {
  const { res, body, seen } = await call(events, event(KEY), allowed(MANAGER, ["events:write:all"], "claude"));
  assertEquals([res.status, body.observation_id], [201, OBSERVATION]);
  const [filed, ...more] = to(seen, "/functions/v1/ingest-observation");
  assertEquals(more.length, 0);
  assertEquals(filed.body!.observer_raw, { via: "api-v1-events", user_id: MANAGER, agent: "claude" });
  assertEquals(to(seen, "/check_api_key_rate_limit").map((s) => s.body!.p_endpoint), ["events"]);
  assertEquals(finished(seen), [[USAGE, "done", "create", OBSERVATION]]);
  assertEquals(to(seen, "/rest/v1/api_usage_logs").length, 0, "the call was written a second time");
});

Deno.test("a key without the right to write events: refused as before, and its row says failed", WIRE, async () => {
  const { res, seen } = await call(events, event(KEY), allowed(MANAGER, ["read", "write"]));
  assertEquals(res.status, 403);
  assertEquals(to(seen, "/functions/v1/ingest-observation").length, 0);
  assertEquals(finished(seen), [[USAGE, "failed", null, null]]);
});

Deno.test("the service key files an event for nobody's agent and opens no usage row", WIRE, async () => {
  const { res, seen } = await call(events, event({ Authorization: `Bearer ${SECRET}` }));
  assertEquals(res.status, 201);
  assertEquals("observer_raw" in to(seen, "/functions/v1/ingest-observation")[0].body!, false);
  assertEquals(seen.filter((s) => /usage/.test(s.path)).length, 0);
});

const technicians = (headers: Record<string, string>) => new Request("https://fn.test/functions/v1/api-v1-business-data/technicians", { headers });

Deno.test("business data: a manager's key or session reads their own business, and a keyed call is a usage row", WIRE, async () => {
  const keyed = await call(business, technicians(KEY), allowed(MANAGER));
  assertEquals([keyed.res.status, keyed.body.total ?? keyed.body.data?.length], [200, 1]);
  assertEquals(to(keyed.seen, "/telegram_technicians").map((s) => s.query.get("business_id")), [`eq.${SHOP}`]);
  assertEquals(to(keyed.seen, "/check_api_key_rate_limit").map((s) => s.body!.p_endpoint), ["business-data"]);
  assertEquals(finished(keyed.seen), [[USAGE, "done", "technicians", null]]);
  assertEquals(keyed.seen.filter((s) => s.path.endsWith("/api_keys")).length, 0, "the function still stamps the key itself");

  const session = await call(business, technicians({ Authorization: "Bearer session-of-manager" }));
  assertEquals(session.res.status, 200);
  assertEquals(to(session.seen, "/telegram_technicians").map((s) => s.query.get("business_id")), [`eq.${SHOP}`]);
});

Deno.test("business data: anyone else is refused before a business row is read", WIRE, async () => {
  const cases: Array<[string, Request, Record<string, unknown> | undefined, number]> = [
    ["nobody", technicians({}), undefined, 401],
    ["a key that is not one", technicians(KEY), { allowed: false, error: "invalid_key" }, 401],
    ["a revoked key", technicians(KEY), { allowed: false, error: "key_inactive" }, 401],
    ["an expired key", technicians(KEY), { allowed: false, error: "key_expired" }, 401],
    ["a spent key", technicians(KEY), { allowed: false, error: "rate_limit_exceeded", retry_after: 60 }, 429],
    ["a person who manages no business", technicians(KEY), allowed(STRANGER), 403],
    ["the service key, which is no person", technicians({ Authorization: `Bearer ${SECRET}` }), undefined, 403],
    ["a session that does not check out", technicians({ Authorization: "Bearer made-up" }), undefined, 401],
  ];
  for (const [who, request, limiter, status] of cases) {
    const { res, seen } = await call(business, request, limiter);
    assertEquals(res.status, status, who);
    assertEquals(to(seen, "/telegram_technicians").length, 0, `${who} reached the business's rows`);
    if (status === 429) assertEquals(res.headers.get("Retry-After"), "60");
    if (limiter?.allowed) assertEquals(finished(seen), [[USAGE, "failed", null, null]], who);
  }
});

Deno.test("every API function that signs callers in reports how the call ended", async () => {
  const functions = new URL("../", import.meta.url);
  const missing: string[] = [];
  let wrapped = 0;
  for await (const dir of Deno.readDir(functions)) {
    if (!dir.isDirectory || !dir.name.startsWith("api-v1-")) continue;
    const source = await Deno.readTextFile(new URL(`${dir.name}/index.ts`, functions)).catch(() => "");
    // The limiter opens a row for each call it lets in; a function that checks keys another way leaves it open for good.
    if (/import[^;]*\bauthenticateRequest\b[^;]*from "\.\.\/_shared\/apiKeyAuth\.ts"/.test(source)) missing.push(`${dir.name} imports authenticateRequest from apiKeyAuth.ts, not apiUsage.ts`);
    if (!/from "\.\.\/_shared\/apiUsage\.ts"/.test(source)) continue;
    if (/Deno\.serve\(reportUsage\(/.test(source)) wrapped++;
    else missing.push(`${dir.name} does not wrap its handler in reportUsage`);
  }
  assertEquals(missing, []);
  assert(wrapped >= 16, `only ${wrapped} functions report their calls`);
});
