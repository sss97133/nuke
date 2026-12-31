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
for (const name of ["vehicle-history", "vin-lookup", "vehicle-auction", "signal", "observations", "analysis", "events", "vehicles"]) {
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (a: any, b: any) => { handlers[name] = typeof a === "function" ? a : b; };
  await import(`../api-v1-${name}/index.ts`);
}
Deno.serve = realServe;

const CAR = "49bf7c61-5885-49ed-8190-fe679a75605f", VIN = "1HGCM82633A004352", SIGNAL = "00000000-0000-4000-8000-0000000000c1";
const COMMENTS = "00000000-0000-4000-8000-0000000000c2", WORDS = "00000000-0000-4000-8000-0000000000c3";
const ME = "00000000-0000-0000-0000-0000000000aa", OTHER = "00000000-0000-0000-0000-0000000000bb";
const SECRET = "private words about this car", RAW = "raw captured words";
const WIRE = { sanitizeOps: false, sanitizeResources: false };
interface Seen { method: string; path: string; key: string | null; select: string; body: string; sender: string | null }
/** A row the caller sent; `open` when everyone reads it too. */
interface Own { id: string; observed_at: string; kind: string; content_text: string; structured_data: unknown; open: boolean; is_superseded?: boolean }
// The newest rows of the table, of another car: one everyone reads and one the caller sent. No answer about CAR may hold them.
const ELSEWHERE = ["everyone's", "mine"].map((whose) => ({ id: `elsewhere, ${whose}`, observed_at: "2026-12-29T00:00:00Z", kind: "comment", content_text: "of another car",
  structured_data: { note: "of another car" }, open: whose !== "mine", vehicle_id: "00000000-0000-4000-8000-0000000000ca", submitted_by_user_id: whose === "mine" ? ME : null }));
/** Which read of the observations fails: the one everyone gets, the caller's own, or the question which of those everyone reads. */
type Failing = "everyone's" | "own" | "open ones" | null;

async function call(name: string, path: string, isPublic: boolean, init: RequestInit = {}, own: Own[] = [], everyones = 1, failing: Failing = null) {
  const seen: Seen[] = [];
  const real = globalThis.fetch;
  globalThis.fetch = (input: string | URL | Request, i?: RequestInit) => {
    const u = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    const headers = new Headers(i?.headers ?? (input instanceof Request ? input.headers : undefined));
    const json = (d: unknown, status = 200) => Promise.resolve(new Response(JSON.stringify(d), { status, headers: { "Content-Type": "application/json", "Content-Range": "0-0/1" } }));
    if (u.host !== "db.test") return json({}, 503);
    seen.push({ method: i?.method ?? "GET", path: u.pathname, key: headers.get("apikey"), select: u.searchParams.get("select") ?? "", body: String(i?.body ?? ""), sender: u.searchParams.get("submitted_by_user_id") });
    const one = headers.get("accept")?.includes("vnd.pgrst.object");
    const rows = (row: unknown) => json(one ? row : [row]);
    // The observations as PostgREST answers for them: the rows the key may read, by the filters and in the order of the request, at most 1,000 an answer. A
    // total asked for as estimated stops at 1,001 (the planner's figure here), and an offset past the total is refused. An address over 8 KB is refused too.
    const observations = (content_text: string) => {
      const others = Array.from({ length: everyones }, (_, i) =>
        ({ id: i ? `other ${i}` : SIGNAL, observed_at: new Date(Date.UTC(2026, 11, 12) - i * 60_000).toISOString(), kind: "comment", content_text, structured_data: { note: RAW }, open: true }));
      const held = (row: Own, sender: string | null) => ({ ...row, vehicle_id: CAR, submitted_by_user_id: sender });
      // deno-lint-ignore no-explicit-any
      const table: any[] = [...others.map((row) => held(row, null)), ...own.map((row) => held(row, ME)), ...ELSEWHERE]
        .map((row) => ({ ...row, source_id: SIGNAL, is_superseded: (row as Own).is_superseded ?? false }));
      const kept = table.filter((row) => row.open || headers.get("apikey") === SERVICE).filter((row) =>
        ["vehicle_id", "submitted_by_user_id", "source_id", "kind", "is_superseded", "id"].every((column) => {
          const asked = u.searchParams.get(column), value = String(row[column]);
          return !asked || asked === `eq.${value}` || (asked.startsWith("in.(") && asked.slice(4, -1).split(",").includes(value));
        }));
      for (const by of (u.searchParams.get("order") ?? "").split(",").filter(Boolean).reverse()) {
        const [column, way] = by.split("."), down = way === "desc" ? -1 : 1;
        kept.sort((a, b) => a[column] < b[column] ? -down : a[column] > b[column] ? down : 0);
      }
      const from = Number(u.searchParams.get("offset") ?? 0), some = kept.slice(from, from + Math.min(Number(u.searchParams.get("limit") ?? 1000), 1000));
      const counted = /count=(\w+)/.exec(headers.get("prefer") ?? "")?.[1], total = counted === "estimated" ? Math.min(kept.length, 1001) : kept.length;
      if (u.href.length > 8000) return json({ message: "address too long" }, 414);
      if (failing === (u.searchParams.has("submitted_by_user_id") ? "own" : u.searchParams.has("id") ? "open ones" : "everyone's")) return json({ message: "the read failed" }, 500);
      if (counted && from > total) return json({ message: `An offset of ${from} was requested, but there are only ${total} rows.` }, 416);
      return Promise.resolve(new Response(JSON.stringify(some.map(({ open: _open, ...row }) => row)), { headers: { "Content-Type": "application/json", "Content-Range": `${from}-${from + some.length - 1}/${counted ? total : "*"}` } }));
    };
    switch (u.pathname) {
      case "/rest/v1/rpc/rate_limit_increment": return json(1);
      case "/rest/v1/rpc/check_api_key_rate_limit":
        return json({ allowed: true, remaining: 9, reset_at: "2026-12-23T00:00:00Z", user_id: ME, scopes: ["read", "write", "events:read:all", "events:write:all"], usage_id: SIGNAL, agent: "api" });
      case "/rest/v1/rpc/finish_api_usage": return json(true);
      case "/rest/v1/api_usage_logs": return json(null, 201);
      case "/rest/v1/rpc/find_vehicle_by_vin": return json(CAR);
      case "/rest/v1/rpc/vehicle_user_has_access": return json(false);
      case "/rest/v1/rpc/public_words_read":
        // deno-lint-ignore no-explicit-any
        return json(JSON.parse(String(i?.body)).p_items.map((x: any) => x.words && (typeof x.words === "string" ? "masked" : { note: "masked data" })));
      case "/rest/v1/comment_discoveries": return rows({ id: COMMENTS, raw_extraction: { note: RAW } });
      case "/rest/v1/description_discoveries": return rows({ id: WORDS, raw_extraction: { note: RAW } });
      case "/rest/v1/vehicles":
        return rows({ id: CAR, vin: VIN, year: 2003, make: "Honda", model: "Accord", description: SECRET, is_public: isPublic, deleted_at: null, merged_into_vehicle_id: null, owner_id: OTHER, user_id: null, uploaded_by: null, created_by_user_id: null });
      case "/rest/v1/auction_comments": return i?.method === "HEAD" ? json(null) : rows({ id: SIGNAL, comment_text: { note: RAW } });
      case "/rest/v1/analysis_signals": return rows({ id: SIGNAL, vehicle_id: CAR, headline: SECRET });
      case "/rest/v1/observation_sources": return rows({ id: SIGNAL, slug: "shop" });
      case "/rest/v1/vehicle_observations_read": return observations("masked");
      case "/rest/v1/vehicle_observations": return observations(SECRET);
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
const mine = (id: string, day: string, open: boolean): Own =>
  ({ id, observed_at: `2026-12-${day}T00:00:00Z`, kind: "comment", content_text: `mine ${id}`, structured_data: { note: `mine ${id}` }, open });
const OWN = [mine("m3", "20", false), mine("m2", "15", true), mine("m1", "10", false)];
/** The rows of an answer: which, and what they say. */
function said(text: string): string[] {
  const body = JSON.parse(text), rows = (body.events ?? body.data.observations ?? body.data) as { id?: string; event_id?: string; payload?: unknown; structured_data?: unknown }[];
  return rows.map((row) => `${row.event_id ?? row.id} ${JSON.stringify(row.payload ?? row.structured_data)}`);
}
Deno.test("a person reads back what they sent about a car that is not theirs: unmasked, once, in its place, and nobody else's", WIRE, async () => {
  // Newest first. What everyone reads comes masked, the caller's own row among it: it is everyone's answer that holds it.
  const want = ['m3 {"note":"mine m3"}', 'm2 {"note":"masked data"}', `${SIGNAL} {"note":"masked data"}`, 'm1 {"note":"mine m1"}'];
  for (const [name, path] of [["events", `?vin=${VIN}`], ["observations", `?vehicle_id=${CAR}`], ["vehicle-history", `/${VIN}`]]) {
    const r = await call(name, path, true, {}, OWN), body = JSON.parse(r.text);
    if (r.status !== 200 || JSON.stringify(said(r.text)) !== JSON.stringify(want)) throw new Error(`${name}: ${r.status} ${r.text.slice(0, 600)}`);
    if ((body.count ?? body.pagination.total) !== want.length) throw new Error(`${name} counts ${body.count ?? body.pagination.total}`);
    if (r.seen.some((s) => s.sender !== null && s.sender !== `eq.${ME}`)) throw new Error(`${name} asked for somebody else's rows`);
  }
  // A VIN lookup answers with the newest row of each kind: the caller's own when it is newer, as they wrote it.
  for (const [sent, id, note, held] of [[OWN, "m3", "mine m3", 4], [OWN.slice(1), "m2", "masked data", 3], [[], SIGNAL, "masked data", 1]] as const) {
    const { intelligence, counts } = JSON.parse((await call("vin-lookup", `/${VIN}`, true, {}, [...sent])).text).data, newest = intelligence.observations.comment;
    if (newest.id !== id || newest.structured_data.note !== note || counts.observations !== held) throw new Error(`vin-lookup: ${JSON.stringify({ intelligence, counts }).slice(0, 400)}`);
  }
});
Deno.test("the caller's own rows follow the kind, the limit, the page and the superseded rows asked for", WIRE, async () => {
  const own = [{ ...mine("m5", "28", false), kind: "listing" }, { ...mine("m4", "25", false), is_superseded: true }, ...OWN];
  const newest = ['m3 {"note":"mine m3"}', 'm2 {"note":"masked data"}'], replaced = 'm4 {"note":"mine m4"}', listing = 'm5 {"note":"mine m5"}';
  for (const [name, path, want, total] of [
    ["observations", `?vehicle_id=${CAR}&kind=listing`, [listing], 1],
    ["vehicle-history", `/${VIN}?kind=listing`, [listing], 1],
    ["events", `?vin=${VIN}&limit=3`, [listing, ...newest], 3],
    ["events", `?vin=${VIN}&limit=3&include_superseded=true`, [listing, replaced, newest[0]], 3],
  ] as const) {
    const r = await call(name, path, true, {}, own), body = JSON.parse(r.text);
    if (r.status !== 200 || JSON.stringify(said(r.text)) !== JSON.stringify(want) || (body.count ?? body.pagination.total) !== total) throw new Error(`${name}${path}: ${r.status} ${r.text.slice(0, 600)}`);
  }
  // A page or a size below one is the first page and one row; the largest page holds 100, and one that is no number the usual 50.
  for (const [asked, page, limit] of [["page=0&limit=-5", 1, 1], ["page=1&limit=500", 1, 100], ["page=x&limit=x", 1, 50]] as const) {
    for (const [name, path] of [["observations", `?vehicle_id=${CAR}&`], ["vehicle-history", `/${VIN}?`]]) {
      const r = await call(name, path + asked, true, {}, own, 130), { pagination } = JSON.parse(r.text);
      if (r.status !== 200 || said(r.text).length !== limit || pagination.page !== page || pagination.limit !== limit) throw new Error(`${name}, ${asked}: ${r.status} ${r.text.slice(0, 300)}`);
    }
  }
  const { intelligence, counts } = JSON.parse((await call("vin-lookup", `/${VIN}`, true, {}, own)).text).data;
  if (intelligence.observations.comment.id !== "m3" || intelligence.observations.listing.id !== "m5" || counts.observations !== 5) throw new Error(`vin-lookup: ${JSON.stringify({ intelligence, counts }).slice(0, 400)}`);
});
Deno.test("a read that fails is said, never an answer with the rest", WIRE, async () => {
  for (const failing of ["everyone's", "own", "open ones"] as const) {
    for (const [name, path] of [["events", `?vin=${VIN}`], ["observations", `?vehicle_id=${CAR}`], ["vehicle-history", `/${VIN}`]]) {
      const r = await call(name, path, true, {}, OWN, 1, failing);
      if (r.status !== 500 || !JSON.stringify(JSON.parse(r.text)).includes("the read failed") || r.text.includes("mine")) throw new Error(`${name}, ${failing} read down: ${r.status} ${r.text.slice(0, 300)}`);
    }
    // A VIN lookup is the whole car: it answers with the rest and says, by null, that its observations are not known. Never none, never a part.
    const r = await call("vin-lookup", `/${VIN}`, true, {}, OWN, 1, failing), { data } = JSON.parse(r.text);
    if (r.status !== 200 || data.make !== "Honda" || data.counts.observations !== null || data.intelligence.observations !== null || r.text.includes("mine")) throw new Error(`vin-lookup, ${failing} read down: ${r.status} ${r.text.slice(0, 600)}`);
  }
  const none = JSON.parse((await call("vin-lookup", `/${VIN}`, true, {}, [], 0)).text).data;
  if (none.counts.observations !== 0 || JSON.stringify(none.intelligence.observations) !== "{}") throw new Error(`a car without observations: ${JSON.stringify(none).slice(0, 400)}`);
});
Deno.test("pages hold their size and each row once, however many a person sent about a car that is not theirs", WIRE, async () => {
  const id = (i: number) => `${String(i).padStart(8, "0")}-0000-4000-8000-000000000000`;
  // 2,405 sent, every tenth of them everyone's as well: more than two answers hold, more than an estimate counts, and more ids than one address holds.
  const own = Array.from({ length: 2405 }, (_, i): Own =>
    ({ id: id(i), observed_at: new Date(Date.UTC(2026, 11, 30) - i * 60_000).toISOString(), kind: "comment", content_text: "mine", structured_data: { note: `mine ${i}` }, open: i % 10 === 0 }));
  const LIMIT = 100, OTHERS = 130, total = own.length + OTHERS, pages = Math.ceil(total / LIMIT);
  for (const [name, path] of [["observations", `?vehicle_id=${CAR}&`], ["vehicle-history", `/${VIN}?`]]) {
    const got: string[] = [];
    for (let page = 1; page <= pages; page++) {
      const r = await call(name, `${path}limit=${LIMIT}&page=${page}`, true, {}, own, OTHERS);
      if (r.status !== 200) throw new Error(`${name}, page ${page}: ${r.status} ${r.text.slice(0, 300)}`);
      const { data, pagination } = JSON.parse(r.text), rows = (data.observations ?? data) as { id: string; observed_at: string }[];
      if (pagination.total !== total || pagination.pages !== pages) throw new Error(`${name}, page ${page}: ${JSON.stringify(pagination)}`);
      if (page < pages && rows.length !== LIMIT) throw new Error(`${name}, page ${page} holds ${rows.length}`);
      if (rows.some((row, i) => i > 0 && row.observed_at > rows[i - 1].observed_at)) throw new Error(`${name}, page ${page} is not newest first`);
      got.push(...rows.map((row) => row.id));
    }
    const want = [...own.map((row) => row.id), SIGNAL, ...Array.from({ length: OTHERS - 1 }, (_, i) => `other ${i + 1}`)];
    if (got.length !== want.length || new Set(got).size !== want.length || want.some((w) => !got.includes(w))) throw new Error(`${name} hands out ${got.length} rows, ${new Set(got).size} different, of ${want.length}`);
  }
});
Deno.test("a public car's description is the database's answer in a VIN lookup and in the car's own record, and a private car's is not told", WIRE, async () => {
  for (const [name, path] of [["vin-lookup", `/${VIN}`], ["vehicles", `/${CAR}`]]) {
    const r = await call(name, path, true);
    if (r.status !== 200 || JSON.parse(r.text).data.description !== "masked") throw new Error(`${name}: ${r.status} ${r.text.slice(0, 300)}`);
  }
  const r = await call("vehicles", `/${CAR}`, false);
  if (r.status !== 403 || r.text.includes(SECRET) || r.text.includes("Accord")) throw new Error(`${r.status} ${r.text.slice(0, 300)}`);
});
Deno.test("a stranger gets the database's answer in every endpoint that returns captured words, asked once and with the row they stand in", WIRE, async () => {
  const row = `vehicle_observations ${SIGNAL}`, car = `vehicles ${CAR}`, comments = `comment_discoveries ${COMMENTS}`, words = `description_discoveries ${WORDS}`;
  for (const [name, path, times, named] of [
    ["vehicle-history", `/${VIN}`, 1, [row]], ["observations", `?vehicle_id=${CAR}`, 1, [row]], ["events", `?vin=${VIN}`, 1, [row]],
    ["vin-lookup", `/${VIN}`, 3, [car, comments, words, row]], ["vehicle-auction", `/${VIN}`, 2, [comments, `auction_comments ${SIGNAL}`]], ["vehicles", `/${CAR}`, 0, [car]],
  ] as const) {
    const r = await call(name, path, true);
    if (r.status !== 200 || r.text.includes(RAW) || r.text.split("masked data").length - 1 !== times) throw new Error(`${name}: ${r.status} ${r.text.slice(0, 600)}`);
    const asked = r.seen.filter((s) => s.path.endsWith("/public_words_read"));
    if (asked.length !== 1 || asked[0].key !== SERVICE) throw new Error(`${name} did not ask once with the service key`);
    // deno-lint-ignore no-explicit-any
    const rows = JSON.parse(asked[0].body).p_items.map((i: any) => `${i.relation} ${i.id}`);
    if (rows.join() !== named.join()) throw new Error(`${name} named ${rows}`);
  }
});
