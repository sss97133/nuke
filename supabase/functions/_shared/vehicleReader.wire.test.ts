// The real handlers and the real supabase-js client; only the network is a stand-in. A signed-in person with a key asks
// each endpoint for a private car that is not theirs: the answer is the one for a car Nuke does not hold, and nothing
// about the car is read past the access check. A public car is then read with the publishable key, not the service key.
//   deno test --no-check --allow-env --allow-read supabase/functions/_shared/vehicleReader.wire.test.ts
const SERVICE = "test-service-key", PUBLIC = "sb_publishable_test";
Deno.env.set("SUPABASE_URL", "https://db.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", SERVICE);
Deno.env.set("SUPABASE_ANON_KEY", PUBLIC);

type Handler = (request: Request) => Promise<Response>;
const handlers: Record<string, Handler> = {};
const realServe = Deno.serve;
for (const name of ["vehicle-history", "vin-lookup", "vehicle-auction", "signal", "observations", "analysis", "events"]) {
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (a: any, b: any) => { handlers[name] = typeof a === "function" ? a : b; };
  await import(`../api-v1-${name}/index.ts`);
}
Deno.serve = realServe;

const CAR = "49bf7c61-5885-49ed-8190-fe679a75605f", VIN = "1HGCM82633A004352", SIGNAL = "00000000-0000-4000-8000-0000000000c1";
const ME = "00000000-0000-0000-0000-0000000000aa", OTHER = "00000000-0000-0000-0000-0000000000bb";
const SECRET = "private words about this car", RAW = "raw captured words";
const WIRE = { sanitizeOps: false, sanitizeResources: false };
interface Seen { method: string; path: string; key: string | null; select: string; sender: string | null }
/** What the caller sent about the car; `open` when everyone reads it too. */
interface Own { id: string; observed_at: string; kind: string; content_text: string; structured_data: unknown; open: boolean }

async function call(name: string, path: string, isPublic: boolean, init: RequestInit = {}, own: Own[] = []) {
  const seen: Seen[] = [];
  const real = globalThis.fetch;
  globalThis.fetch = (input: string | URL | Request, i?: RequestInit) => {
    const u = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    const headers = new Headers(i?.headers ?? (input instanceof Request ? input.headers : undefined));
    const json = (d: unknown, status = 200) => Promise.resolve(new Response(JSON.stringify(d), { status, headers: { "Content-Type": "application/json", "Content-Range": "0-0/1" } }));
    if (u.host !== "db.test") return json({}, 503);
    seen.push({ method: i?.method ?? "GET", path: u.pathname, key: headers.get("apikey"), select: u.searchParams.get("select") ?? "", sender: u.searchParams.get("submitted_by_user_id") });
    const one = headers.get("accept")?.includes("vnd.pgrst.object");
    const rows = (row: unknown) => json(one ? row : [row]);
    switch (u.pathname) {
      case "/rest/v1/rpc/rate_limit_increment": return json(1);
      case "/rest/v1/rpc/check_api_key_rate_limit":
        return json({ allowed: true, remaining: 9, reset_at: "2026-12-23T00:00:00Z", user_id: ME, scopes: ["read", "write", "events:read:all", "events:write:all"], usage_id: SIGNAL, agent: "api" });
      case "/rest/v1/rpc/finish_api_usage": return json(true);
      case "/rest/v1/api_usage_logs": return json(null, 201);
      case "/rest/v1/rpc/find_vehicle_by_vin": return json(CAR);
      case "/rest/v1/rpc/vehicle_user_has_access": return json(false);
      case "/rest/v1/rpc/text_redact_contact": return json("masked");
      case "/rest/v1/rpc/jsonb_redact_contact":
        return json(JSON.parse(String(i?.body)).p_j.map((x: unknown) => x && { note: "masked data" }));
      case "/rest/v1/comment_discoveries": case "/rest/v1/description_discoveries": return rows({ raw_extraction: { note: RAW } });
      case "/rest/v1/vehicles":
        return rows({ id: CAR, vin: VIN, year: 2003, make: "Honda", model: "Accord", description: SECRET, is_public: isPublic, deleted_at: null, merged_into_vehicle_id: null, owner_id: OTHER, user_id: null, uploaded_by: null, created_by_user_id: null });
      case "/rest/v1/auction_comments": return i?.method === "HEAD" ? json(null) : rows({ id: SIGNAL, comment_text: { note: RAW } });
      case "/rest/v1/analysis_signals": return rows({ id: SIGNAL, vehicle_id: CAR, headline: SECRET });
      case "/rest/v1/observation_sources": return rows({ id: SIGNAL, slug: "shop" });
      case "/rest/v1/vehicle_observations_read": return rows({ id: SIGNAL, kind: "comment", content_text: "masked", structured_data: { note: RAW } });
      case "/rest/v1/vehicle_observations":
        if (u.searchParams.has("submitted_by_user_id")) return json(u.searchParams.get("submitted_by_user_id") === `eq.${ME}` ? own.map(({ open: _open, ...row }) => row) : []);
        if (u.searchParams.has("id")) return json(own.filter((row) => row.open).map(({ id }) => ({ id })));
        return rows({ id: SIGNAL, kind: "comment", content_text: SECRET, structured_data: { note: RAW } });
      default: return json(one ? null : []);
    }
  };
  try {
    const res = await handlers[name](new Request(`https://fn.test/api-v1-${name}${path}`, { ...init, headers: { "X-API-Key": "nk_live_test", "Content-Type": "application/json" } }));
    return { status: res.status, text: await res.text(), seen };
  } finally { globalThis.fetch = real; }
}
const post = (body: unknown): RequestInit => ({ method: "POST", body: JSON.stringify(body) });
const event = { schema_version: "v1", vehicle_ref: { vin: VIN }, event_type: "service", occurred_at: "2026-12-01T00:00:00Z", payload: { summary: "x" } };
/** What a refused caller's request may touch: the key check, usage, and the access check itself. */
const allowed = new Set(["/rest/v1/rpc/rate_limit_increment", "/rest/v1/rpc/check_api_key_rate_limit", "/rest/v1/rpc/finish_api_usage", "/rest/v1/api_usage_logs", "/rest/v1/rpc/find_vehicle_by_vin", "/rest/v1/rpc/vehicle_user_has_access", "/rest/v1/vehicles"]);

const cases: [string, string, string, RequestInit?][] = [
  ["history", "vehicle-history", `/${VIN}`],
  ["dossier", "vehicle-history", `/${VIN}?view=dossier`],
  ["dossier by id", "vehicle-history", `/${CAR}?view=dossier`],
  ["auction", "vehicle-auction", `/${VIN}`],
  ["signal by id", "signal", `?vehicle_id=${CAR}`],
  ["signal by vin", "signal", `?vin=${VIN}`],
  ["observations by id", "observations", `?vehicle_id=${CAR}`],
  ["observations by vin", "observations", `?vin=${VIN}`],
  ["analysis", "analysis", `?vehicle_id=${CAR}`],
  ["analysis history", "analysis", `/history?vehicle_id=${CAR}&widget=x`],
  ["analysis refresh", "analysis", "", post({ action: "refresh", vehicle_id: CAR })],
  ["events", "events", `?vin=${VIN}`],
];
for (const [label, name, path, init] of cases) {
  Deno.test(`a stranger's private car is not found: ${label}`, WIRE, async () => {
    const r = await call(name, path, false, init);
    const past = r.seen.filter((s) => !allowed.has(s.path)).map((s) => s.path);
    if (r.status !== 404 || r.text.includes(SECRET) || r.text.includes("Accord") || past.length) throw new Error(`${r.status} ${r.text.slice(0, 200)} read ${past}`);
  });
}
Deno.test("a stranger's private car answers a VIN lookup as a car Nuke does not hold", WIRE, async () => {
  const r = await call("vin-lookup", `/${VIN}`, false);
  const past = r.seen.filter((s) => !allowed.has(s.path) && !/vin|nhtsa|decode/.test(s.path)).map((s) => s.path);
  if (r.text.includes(SECRET) || r.text.includes(CAR) || past.length) throw new Error(`${r.status} ${r.text.slice(0, 300)} read ${past}`);
});
Deno.test("only a person tied to the car marks its signals, even on a public car", WIRE, async () => {
  for (const action of ["acknowledge", "dismiss"]) {
    const r = await call("analysis", "", true, post({ action, signal_id: SIGNAL }));
    if (r.status !== 404 || r.seen.some((s) => s.method === "PATCH")) throw new Error(`${action}: ${r.status} ${r.text}`);
  }
});
Deno.test("an events write to a stranger's private car lands nothing", WIRE, async () => {
  const r = await call("events", "", false, post(event));
  if (r.status !== 404 || !r.text.includes("vehicle_not_found") || r.seen.some((s) => s.path.endsWith("vehicle_observations"))) throw new Error(`${r.status} ${r.text.slice(0, 300)}`);
});
Deno.test("a public car's observations are read with the publishable key and the masked text", WIRE, async () => {
  for (const [name, path] of [["vehicle-history", `/${VIN}`], ["observations", `?vehicle_id=${CAR}`], ["events", `?vin=${VIN}`], ["vin-lookup", `/${VIN}`]]) {
    const r = await call(name, path, true);
    const reads = r.seen.filter((s) => /^\/rest\/v1\/vehicle_observations(_read)?$/.test(s.path));
    if (r.status !== 200 || !reads.length) throw new Error(`${name}: ${r.status} ${r.text.slice(0, 200)}`);
    for (const s of reads) {
      if (s.sender === `eq.${ME}`) continue; // their own rows, the one thing asked for with the service key
      if (s.key !== PUBLIC) throw new Error(`${name} read observations with the service key`);
      if (/content_text/.test(s.select) && s.path !== "/rest/v1/vehicle_observations_read") throw new Error(`${name} asked for raw text`);
    }
  }
});
Deno.test("a person reads back what they sent about a car that is not theirs: unmasked, once, in its place, and nobody else's", WIRE, async () => {
  const mine = (id: string, day: string, open: boolean): Own =>
    ({ id, observed_at: `2026-12-${day}T00:00:00Z`, kind: "comment", content_text: `mine ${id}`, structured_data: { note: `mine ${id}` }, open });
  const own = [mine("m3", "20", false), mine("m2", "15", true), mine("m1", "10", false)];
  for (const [name, path] of [["events", `?vin=${VIN}`], ["observations", `?vehicle_id=${CAR}`]]) {
    const r = await call(name, path, true, {}, own), body = JSON.parse(r.text);
    const rows = (body.events ?? body.data) as { id?: string; event_id?: string; payload?: unknown; structured_data?: unknown }[];
    const got = rows.map((row) => [row.event_id ?? row.id, JSON.stringify(row.payload ?? row.structured_data)]);
    const want = [["m3", '{"note":"mine m3"}'], ["m1", '{"note":"mine m1"}'], [SIGNAL, '{"note":"masked data"}']];
    if (r.status !== 200 || JSON.stringify(got.toSorted()) !== JSON.stringify(want.toSorted())) throw new Error(`${name}: ${r.status} ${r.text.slice(0, 600)}`);
    if (got.findIndex(([id]) => id === "m3") > got.findIndex(([id]) => id === "m1")) throw new Error(`${name}: not newest first`);
    if ((body.count ?? body.pagination.total) !== 3) throw new Error(`${name} counts ${body.count ?? body.pagination.total}`);
    if (r.seen.some((s) => s.sender !== null && s.sender !== `eq.${ME}`)) throw new Error(`${name} asked for somebody else's rows`);
  }
  const later = JSON.parse((await call("observations", `?vehicle_id=${CAR}&page=2`, true, {}, own)).text);
  if (later.data.length !== 1 || later.pagination.total !== 3) throw new Error(`page 2: ${JSON.stringify(later).slice(0, 300)}`);
});
Deno.test("a public car's description is masked in a VIN lookup", WIRE, async () => {
  const r = await call("vin-lookup", `/${VIN}`, true);
  if (JSON.parse(r.text).data.description !== "masked") throw new Error(r.text.slice(0, 300));
});
Deno.test("captured data is masked for a stranger in every endpoint that returns it", WIRE, async () => {
  for (const [name, path, times] of [["vehicle-history", `/${VIN}`, 1], ["observations", `?vehicle_id=${CAR}`, 1], ["events", `?vin=${VIN}`, 1], ["vin-lookup", `/${VIN}`, 3], ["vehicle-auction", `/${VIN}`, 2]] as const) {
    const r = await call(name, path, true);
    if (r.status !== 200 || r.text.includes(RAW) || r.text.split("masked data").length - 1 !== times) throw new Error(`${name}: ${r.status} ${r.text.slice(0, 600)}`);
    if (r.seen.filter((s) => s.path.endsWith("jsonb_redact_contact")).length !== 1) throw new Error(`${name} did not mask in one call`);
  }
});
