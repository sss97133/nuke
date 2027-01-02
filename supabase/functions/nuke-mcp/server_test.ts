// The server as a client meets it: what is listed is what runs, a login is asked for with a 401, and nobody reaches a car
// that is not theirs.
import { initAdvisorHandlers } from "../mcp-connector/advisor/protocol.ts";
import { createServer, type Login } from "./server.ts";
import { callOwnCar, opensPicture, publicPicture } from "./ownCars.ts";
import { SIGN_IN, TOOLS, WRITES } from "./tools.ts";

function assert(ok: unknown, message: string): asserts ok {
  if (!ok) throw new Error(message);
}
const ME = "10000000-0000-4000-8000-000000000001";
const MY_CAR = "20000000-0000-4000-8000-000000000001";
const THEIR_CAR = "20000000-0000-4000-8000-000000000002";

let login: Login = { ok: false };
const facts: Array<Record<string, unknown>> = [];
const photos: Array<Record<string, unknown>> = [];
const rpcs: Array<[string, Record<string, unknown>]> = [];
const asked: string[] = [];
const notes: string[] = [];
let photoError: { message: string; code?: string } | null = null;
const noReads = { from: () => { throw new Error("no read expected"); } };
initAdvisorHandlers({ sb: () => noReads, callEdgeApi: () => Promise.reject(new Error("no")) } as never);

const deps = {
  login: (_: Request, a: string) => (asked.push(a), Promise.resolve(login)),
  note: (_: Request, o: string) => void notes.push(o),
  rpc: (fn: string, args: Record<string, unknown>) => {
    rpcs.push([fn, args]);
    if (fn === "user_can_edit_vehicle") return Promise.resolve({ data: args.p_user_id === ME && args.p_vehicle_id === MY_CAR, error: null });
    if (fn === "my_cars_for") return Promise.resolve({ data: { total: 1, cars: [{ vehicle_id: MY_CAR, year: 1978, make: "Ford", model: "Bronco", public_page: false }] }, error: null });
    if (fn === "start_my_vehicle_for") return Promise.resolve({ data: { status: "started", vehicle_id: MY_CAR }, error: null });
    return Promise.resolve({ data: null, error: { message: fn } });
  },
  fileFact: (body: Record<string, unknown>) => (facts.push(body), Promise.resolve({ ok: true, data: { observation_id: "o1", duplicate: false } })),
  opensPicture: (url: string) => Promise.resolve(!url.includes("share-page")),
  insertPhoto: (row: Record<string, unknown>) => (photos.push(row), Promise.resolve({ error: photoError })),
};
const serve = createServer(deps);
const as = (scopes: string[], userId: string | undefined = ME): Login => ({ ok: true, caller: { userId, scopes, agent: "claude" } });
const DEFAULT = ["read", "write:observations", "mcp:tools"]; // what the sign-in gives an app that names nothing
const BEARER = { authorization: "Bearer nuke_oauth_" + "a".repeat(64) };
const ARGS: Record<string, Record<string, unknown>> = {
  my_garage: {},
  add_my_car: { car: "1978 Ford Bronco" },
  add_car_fact: { vehicle_id: MY_CAR, kind: "condition", text: "no rust on the floors" },
  add_car_photos: { vehicle_id: MY_CAR, photos: [{ url: "https://example.com/a.jpg" }] },
};

async function send(method: string, params?: unknown, headers: Record<string, string> = {}, more: Record<string, unknown> = { id: 1 }) {
  const res = await serve(new Request("https://x.test/nuke-mcp", {
    method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify({ jsonrpc: "2.0", ...more, method, params }),
  }));
  const text = await res.text();
  return { res, body: text ? JSON.parse(text) : null };
}
const tool = (name: string, args: Record<string, unknown>, headers = {}) => send("tools/call", { name, arguments: args }, headers);
const said = (r: { body: { result: { content: Array<{ text: string }> } } }) => JSON.parse(r.body.result.content[0].text);

Deno.test("ten tools, each with a title, a hint that matches what it does, and a name the directory accepts", async () => {
  const { body } = await send("tools/list");
  const list = body.result.tools as typeof TOOLS;
  assert(list.length === 10 && new Set(list.map((t) => t.name)).size === 10, `${list.length} tools`);
  for (const t of list) {
    assert(t.title && t.title === t.annotations.title, `${t.name} title`);
    assert(t.name.length <= 64 && t.description.length > 40, `${t.name} name and description`);
    assert(t.annotations.readOnlyHint === !WRITES.has(t.name), `${t.name} readOnlyHint`);
    assert(t.annotations.destructiveHint === false, `${t.name} deletes and replaces nothing`);
  }
  for (const gone of ["execute_sql", "accounting_books", "submit_observation"]) assert(!list.some((t) => t.name === gone), gone);
});

Deno.test("without a login every car tool answers 401 with the sign-in's address, and nothing runs", async () => {
  rpcs.length = facts.length = photos.length = 0;
  for (const name of SIGN_IN) {
    const { res } = await tool(name, ARGS[name]);
    assert(res.status === 401, `${name}: ${res.status}`);
    assert(res.headers.get("www-authenticate")?.includes('resource_metadata="https://nuke.ag/.well-known/oauth-protected-resource/mcp"'), name);
  }
  assert(rpcs.length + facts.length + photos.length === 0, "nothing ran");
  // a public tool is never sent to sign in
  const open = await tool("budget_options", { budget_usd: -1 });
  assert(open.res.status === 200 && open.body.result.isError === true, "a public tool answers");
});

Deno.test("with the permissions an app gets by default, every tool that is listed runs", async () => {
  login = as(DEFAULT);
  for (const name of SIGN_IN) {
    const r = await tool(name, ARGS[name], BEARER);
    assert(r.res.status === 200 && !r.body.result.isError, `${name}: ${r.res.status} ${JSON.stringify(r.body)}`);
  }
  assert(rpcs.every(([, a]) => (a.p_user ?? a.p_user_id) === ME), "every question to the database names the person of the login");
});

Deno.test("a login that may only read cannot add, and a key of no person is refused", async () => {
  facts.length = photos.length = 0;
  login = as(["read", "mcp:tools"]);
  for (const name of WRITES) {
    const { res } = await tool(name, ARGS[name], BEARER);
    assert(res.status === 403 && res.headers.get("www-authenticate")?.includes("insufficient_scope"), `${name}: ${res.status}`);
  }
  assert((await tool("my_garage", {}, BEARER)).res.status === 200, "it can still read");
  login = { ok: true, caller: { scopes: DEFAULT } };
  for (const name of SIGN_IN) assert((await tool(name, ARGS[name], BEARER)).res.status === 403, `${name} for a key of no person`);
  assert(facts.length + photos.length === 0, "nothing was written");
});

Deno.test("another person's car is refused before anything is sent, whatever the arguments say", async () => {
  facts.length = photos.length = 0;
  login = as(DEFAULT);
  for (const id of [THEIR_CAR, "not-a-car", undefined]) {
    for (const name of ["add_car_fact", "add_car_photos"]) {
      const r = await tool(name, { ...ARGS[name], vehicle_id: id, user_id: THEIR_CAR, submitted_by_user_id: THEIR_CAR }, BEARER);
      assert(r.body.result.isError && said(r).error.includes("my_garage"), `${name} on ${id}`);
    }
  }
  assert(facts.length + photos.length === 0, "nothing was written");
});

Deno.test("a fact and a photo carry the person of the login and only what was said", async () => {
  facts.length = photos.length = 0;
  login = as(DEFAULT);
  await tool("add_car_fact", { ...ARGS.add_car_fact, happened_on: "2026-12-01", owner_confirmed: true, confidence_score: 1, source_slug: "imessage" }, BEARER);
  const f = facts[0] as { observer_raw: { user_id: string; agent: string }; structured_data: unknown; confidence_score: number; observed_at: string; source_slug: string };
  assert(f.observer_raw.user_id === ME && f.observer_raw.agent === "claude" && f.source_slug === "agent-submission", "who said it");
  assert(f.confidence_score === 0.5 && f.observed_at === "2026-12-01" && JSON.stringify(f.structured_data) === '{"day_given":true}', JSON.stringify(f));
  await tool("add_car_photos", { vehicle_id: MY_CAR, photos: [{ url: "https://example.com/a%20b.jpg", taken_at: "nonsense", caption: " front " }] }, BEARER);
  assert(photos[0].user_id === ME && photos[0].documented_by_user_id === ME && photos[0].file_name === "a b.jpg" && photos[0].caption === "front" && !("taken_at" in photos[0]), JSON.stringify(photos[0]));
  for (const bad of [{ kind: "bid" }, { text: " " }, { happened_on: "2026-02-31" }, { happened_on: "yesterday" }, { happened_on: "2015-13" }, { happened_on: "1492" }]) {
    const r = await tool("add_car_fact", { ...ARGS.add_car_fact, ...bad }, BEARER);
    assert(r.body.result.isError, `refused: ${JSON.stringify(bad)}`);
  }
  assert(facts.length === 1, "a refused fact is not sent");
  facts.length = 0;
  for (let i = 0; i < 2; i++) { await tool("add_car_fact", ARGS.add_car_fact, BEARER); await new Promise((r) => setTimeout(r, 5)); }
  assert(JSON.stringify(facts[0]) === JSON.stringify(facts[1]) && /^\d{4}-\d\d-\d\d$/.test(String(facts[0].observed_at)), "the same words sent again are the same fact");
});

Deno.test("a photo already there counts as saved; one the database refuses does not", async () => {
  const caller = { userId: ME, scopes: DEFAULT };
  photoError = { message: "duplicate key", code: "23505" };
  const again = await callOwnCar("add_car_photos", ARGS.add_car_photos, caller, deps);
  photoError = { message: "secret table detail" };
  const no = await callOwnCar("add_car_photos", ARGS.add_car_photos, caller, deps);
  photoError = null;
  assert(!again.isError && JSON.parse(again.content[0].text).photos[0].already_there, "already there");
  assert(no.isError && !no.content[0].text.includes("secret"), "the database's words stay inside");
});

Deno.test("only public https pictures", () => {
  assert(publicPicture("https://cdn.example.com/a.jpg?x=1") === "https://cdn.example.com/a.jpg?x=1", "public");
  for (const u of ["http://example.com/a.jpg", "https://localhost/a", "https://10.0.0.1/a", "https://2130706433/a", "https://[::1]/a", "https://db.internal/a", "https://u:p@example.com/a", "https://example.com:8443/a", "file:///etc/passwd", "https://example.com/%E0%A4%A", "x", null]) {
    assert(publicPicture(u) === null, String(u));
  }
});

Deno.test("an ended login is sent to sign in on any method; a busy one is told to wait", async () => {
  login = { ok: false, status: 401, error: "ended" };
  for (const m of ["initialize", "tools/list"]) assert((await send(m, {}, BEARER)).res.headers.get("www-authenticate")?.includes("invalid_token"), m);
  login = { ok: false, status: 429, error: "busy" };
  const busy = await send("tools/list", {}, BEARER);
  assert(busy.res.status === 429 && !busy.res.headers.get("www-authenticate"), "wait");
});

Deno.test("the protocol: version, notification, unknown method and tool, batch, other verbs, stream", async () => {
  login = as(DEFAULT);
  const v = async (protocolVersion?: string) => (await send("initialize", { protocolVersion })).body.result.protocolVersion;
  assert(await v("2025-03-26") === "2025-03-26" && await v("2025-06-18") === "2025-06-18" && await v("1999-01-01") === "2025-06-18", "version");
  const n = await send("notifications/initialized", undefined, {}, {});
  assert(n.res.status === 202 && n.body === null, "notification");
  assert((await send("resources/list")).body.error.code === -32601, "unknown method");
  for (const name of ["execute_sql", "constructor", "__proto__", 7]) assert((await send("tools/call", { name })).body.error.code === -32602, String(name));
  asked.length = 0;
  await tool("a tool somebody made up", {}, BEARER);
  assert(asked[0] === "unknown_tool", "a made-up name is not written to the log");
  const batch = await serve(new Request("https://x.test/", { method: "POST", body: "[{}]" }));
  assert(batch.status === 400, "batch");
  for (const method of ["GET", "DELETE"]) assert((await serve(new Request("https://x.test/", { method }))).status === 405, method);
  const sse = await serve(new Request("https://x.test/", { method: "POST", headers: { accept: "application/json, text/event-stream" }, body: '{"jsonrpc":"2.0","id":1,"method":"ping"}' }));
  assert((await sse.text()).startsWith("event: message\ndata: {") && sse.headers.get("cache-control") === "no-store", "stream");
});

Deno.test("a year or a month is kept as said, and no day is made up", async () => {
  login = as(DEFAULT); facts.length = 0;
  for (const happened_on of ["2015", "2015-03"]) await tool("add_car_fact", { ...ARGS.add_car_fact, happened_on }, BEARER);
  const kept = facts.map((f) => f.structured_data as Record<string, unknown>);
  assert(kept[0].reported_date === "2015" && kept[0].date_precision === "year" && kept[1].reported_date === "2015-03" && kept[1].date_precision === "month" && kept.every((k) => k.day_given === false), JSON.stringify(kept));
  assert(facts.every((f) => f.observed_at === new Date().toISOString().slice(0, 10)), "the day it was said");
});

Deno.test("a share page is not a photo: nothing is stored and the person gets the Nuke link", async () => {
  login = as(DEFAULT); photos.length = 0;
  const r = await tool("add_car_photos", { vehicle_id: MY_CAR, photos: [{ url: "https://example.com/share-page" }] }, BEARER);
  assert(r.body.result.isError && photos.length === 0 && /add_photos_page/.test(said(r).photos[0].why), JSON.stringify(said(r)));
  assert(said(await tool("my_garage", {}, BEARER)).cars[0].add_photos_page === `https://nuke.ag/capture?car=${MY_CAR}`, "my_garage carries the link");
});

Deno.test("what an address opens: a picture, a page, a redirect to a picture, a redirect inside", async () => {
  const at = (answers: Record<string, [number, Record<string, string>]>) => ((u: string) => {
    const [status, headers] = answers[u] ?? [404, {}];
    return Promise.resolve(new Response(null, { status, headers }));
  }) as unknown as typeof fetch;
  const A = "https://example.com/a", B = "https://cdn.example.com/b.jpg";
  assert(await opensPicture(A, at({ [A]: [200, { "content-type": "image/jpeg" }] })), "a picture");
  assert(!await opensPicture(A, at({ [A]: [200, { "content-type": "text/html" }] })), "a page");
  assert(await opensPicture(A, at({ [A]: [302, { location: B }], [B]: [206, { "content-type": "image/png" }] })), "a redirect");
  assert(!await opensPicture(A, at({ [A]: [302, { location: "https://10.0.0.1/b.jpg" }], "https://10.0.0.1/b.jpg": [200, { "content-type": "image/png" }] })), "inside");
  assert(!await opensPicture(A, at({ [A]: [302, { location: A }] })), "a loop ends");
});

Deno.test("only the signed-in owner's private car is looked up by its year, make and model", async () => {
  rpcs.length = 0; login = as(DEFAULT);
  await tool("value_asset", { asset_id: THEIR_CAR }, BEARER).catch(() => null);
  assert(rpcs.length === 1 && rpcs[0][0] === "my_cars_for" && rpcs[0][1].p_user === ME, "asked about the login's own garage");
  rpcs.length = 0;
  await tool("value_asset", { asset_id: MY_CAR }).catch(() => null);
  assert(rpcs.length === 0, "a visitor's question reads no garage");
});
