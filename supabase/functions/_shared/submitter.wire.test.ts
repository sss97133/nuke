// What a person sends lands with their account in submitted_by_user_id, in the insert itself, through every function that
// writes an observation for a signed-in person or a key's person. The real handlers, the real intake behind them and the real
// client library; only the network is a stand-in. Every id, key and token is a disposable test string.
//   deno test --no-check --node-modules-dir=none --allow-env --allow-read supabase/functions/_shared/submitter.wire.test.ts
import { assert, assertEquals } from "jsr:@std/assert@1";
import { accountId, submitterOf } from "./submitter.ts";
import { signProposal } from "../vehicle-agent/scope.ts";

const SECRET = "sb_secret_test_submitter_01", CAR = "0b9f107a-0000-4000-8000-0000000000c1", VIN = "1GCEK14L9EJ147915";
const ME = "0b9f107a-0000-4000-8000-0000000000a1", SOURCE = "0b9f107a-0000-4000-8000-0000000000d1", DRAFT = "0b9f107a-0000-4000-8000-0000000000e1";
// supabase-js starts an auth refresh timer in every client; the timer is the library's, so the sanitizers stand down.
const WIRE = { sanitizeOps: false, sanitizeResources: false };

const b64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const enc = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));
const signer = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const unsigned = `${enc({ alg: "ES256", typ: "JWT", kid: "k1" })}.${enc({ role: "authenticated", sub: ME, exp: Math.floor(Date.now() / 1000) + 600 })}`;
const SESSION = `${unsigned}.${b64url(new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signer.privateKey, new TextEncoder().encode(unsigned))))}`;

const testEnv: Record<string, string | undefined> = {
  SUPABASE_URL: "https://db.test", SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET }),
  SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test_submitter" }),
  SUPABASE_JWKS: JSON.stringify({ keys: [{ ...(await crypto.subtle.exportKey("jwk", signer.publicKey)), kid: "k1", alg: "ES256" }] }),
  SUPABASE_SERVICE_ROLE_KEY: undefined, SUPABASE_ANON_KEY: undefined, ANTHROPIC_API_KEY: undefined,
};
const saved = Object.keys(testEnv).map((name) => [name, Deno.env.get(name)] as const);
for (const [name, value] of Object.entries(testEnv)) value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value);
addEventListener("unload", () => saved.forEach(([name, value]) => (value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value))));

// A client keeps the fetch it finds when it is made, so the stand-in goes in before the functions load.
let network: typeof fetch = () => Promise.reject(new Error("no request is being served"));
globalThis.fetch = ((...args: Parameters<typeof fetch>) => network(...args)) as typeof fetch;
type Handler = (request: Request) => Promise<Response>;
const handlers: Record<string, Handler> = {};
const serve = Deno.serve;
for (const name of ["ingest-observation", "api-v1-events", "api-v1-observations", "api-v1-batch", "vehicle-agent", "agent-chat", "ingest",
  "ingest-receipts-as-observations", "derive-title-ownership"]) {
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (fn: Handler) => { handlers[name] = fn; };
  await import(`../${name}/index.ts`);
}
Deno.serve = serve;

type Row = Record<string, unknown>;
const KEY = { "X-API-Key": "nk_live_disposable" }, SIGNED_IN = { Authorization: `Bearer ${SESSION}` }, SERVICE = { Authorization: `Bearer ${SECRET}` };
const ofPerson = { user_id: ME }, ofAgent = { user_id: null, agent_registration_id: "a1" };
const OURS = "0b9f107a-0000-4000-8000-0000000000d2"; // agent-submission
const SOMEBODY = "0b9f107a-0000-4000-8000-0000000000b2"; // never the caller

/** One request that lands. Returns the observation rows inserted, whole, and the columns any later write of one names. */
async function landed(name: string, headers: Record<string, string>, body: unknown, key: Row = ofPerson) {
  const { status, text, rows, later } = await sent(name, headers, body, key);
  assert(status < 300, `${name} answered ${status} ${text.slice(0, 300)}`);
  assert(rows.length > 0, `${name} wrote no observation: ${text.slice(0, 300)}`);
  return { rows, later };
}
async function sent(name: string, headers: Record<string, string>, body: unknown, key: Row = ofPerson) {
  const rows: Row[] = [], later: string[] = [];
  let turns = 0;
  network = (async (input: string | URL | Request, init?: RequestInit) => {
    const req = new Request(input, init), url = new URL(req.url);
    const written = async () => JSON.parse(await req.text() || "null");
    const one = req.headers.get("accept")?.includes("vnd.pgrst.object");
    const answer = (data: unknown, status = 200) => Response.json(data, { status, headers: { "Content-Range": "0-0/1" } });
    const list = (row: Row) => answer(one ? row : [row]);
    if (url.origin === "https://api.anthropic.com") {
      return answer({ content: turns++ ? [{ type: "text", text: "Booked." }] : [{ type: "tool_use", id: "t1", name: "answer_confirmation",
        input: { observation_id: DRAFT, confirmed: true, owner_answer: "yes, that was it" } }], usage: {} });
    }
    if (url.origin !== "https://db.test") throw new Error(`unexpected request ${req.method} ${url}`);
    if (url.pathname.startsWith("/functions/v1/")) return handlers[url.pathname.split("/")[3]](req);
    switch (url.pathname.replace("/rest/v1/", "")) {
      case "/auth/v1/user": return req.headers.get("authorization") === `Bearer ${SESSION}` ? answer({ id: ME, aud: "authenticated" }) : answer({}, 401);
      case "rpc/check_api_key_rate_limit":
        return answer({ allowed: true, remaining: 9, scopes: ["read", "write", "events:write:all"], usage_id: SOURCE, agent: "claude", ...key });
      case "rpc/find_vehicle_by_vin": return answer(CAR);
      case "rpc/get_vehicle_build_ledger":
        return answer([{ observation_id: DRAFT, observed_at: "2026-12-01T00:00:00Z", content_text: "A payment", structured_data: { needs_owner_confirmation: true, amount_usd: 1 } }]);
      case "vehicles":
        return list({ id: CAR, vin: VIN, year: 1984, make: "Chevrolet", model: "K10", status: "active", is_public: true, deleted_at: null, owner_id: ME, user_id: ME });
      case "observation_sources": if (url.searchParams.get("slug") === "eq.agent-submission") return list({ id: OURS, slug: "agent-submission", base_trust_score: .55, supported_observations: ["condition", "work_record", "ownership"] });
        return list({ id: SOURCE, slug: "owner-input", base_trust_score: .5, supported_observations: ["condition", "work_record", "ownership"] });
      case "user_ai_providers": return list({ api_key_encrypted: btoa("sk-test") });
      case "secure_documents": return list({ id: DRAFT, storage_path: "title.jpg", created_at: "2026-12-01T00:00:00Z" });
      case "receipts": { // only the columns asked for, as the API answers
        const asked = url.searchParams.get("select")?.split(",") ?? [];
        const receipt = { id: DRAFT, vehicle_id: CAR, vendor_name: "Oil filter", total_amount: 12, ...key };
        return list(Object.fromEntries(Object.entries(receipt).filter(([column]) => asked.includes(column))));
      }
      case "vehicle_observations": {
        if (req.method === "GET") return answer(one ? null : []);
        const row = await written();
        if (req.method === "PATCH") later.push(...Object.keys(row));
        else rows.push(...[row].flat());
        return list({ id: DRAFT, ...[row].flat()[0] });
      }
      default: return answer(url.pathname.includes("/rpc/") || one ? null : []);
    }
  }) as typeof fetch;
  const res = await handlers[name](new Request(`https://db.test/functions/v1/${name}`, {
    method: "POST", headers: { "Content-Type": "application/json", ...headers }, body: JSON.stringify(body),
  }));
  return { status: res.status, text: await res.text(), rows, later };
}
const whose = ({ rows }: { rows: Row[] }) => rows.map((row) => row.submitted_by_user_id ?? null);

const HAGERTY = "https://www.hagerty.com/marketplace/auction/1984-Chevrolet-K10/x1y2z3";
const event = { schema_version: "1.0", event_type: "service", vehicle_ref: { vin: VIN }, occurred_at: "2026-12-01T10:00:00Z", payload: { summary: "Oil and filter" } };
const observation = { vehicle_id: CAR, source_id: SOURCE, kind: "condition", structured_data: { note: "x" } };
const batch = { vehicles: [{ vin: VIN, observations: [observation, { ...observation, kind: "specification" }] }], options: { update_existing: true, skip_duplicates: false } };

Deno.test("the caller's own login or key is the person; only the service key may name one", () => {
  for (const kind of ["user", "api_key"]) {
    assertEquals(submitterOf({ kind, userId: ME.toUpperCase() }, { submitted_by_user_id: SOURCE }), ME, kind);
  }
  assertEquals(submitterOf({ kind: "api_key", userId: null }, { submitted_by_user_id: ME }), null, "an agent's own key names nobody");
  assertEquals(submitterOf({ kind: "anonymous" }, { submitted_by_user_id: ME }), null, "nobody");
  assertEquals(submitterOf({ kind: "service_role" }, { submitted_by_user_id: ME }), ME, "the service key");
  assertEquals(submitterOf({ kind: "service_role" }, { observer_raw: "mcp-connector" }), null, "an observer that is no object");
  assertEquals([undefined, null, "", "service-role", "agent:a1", `${ME} `, 1].map(accountId), Array(7).fill(null), "not accounts");
});

Deno.test("the events API: the key is in the row from the first write, and no later write sets it", WIRE, async () => {
  const event1 = await landed("api-v1-events", KEY, event);
  assertEquals([whose(event1), event1.later], [[ME], ["confidence_score"]]);
  assertEquals(whose(await landed("api-v1-events", KEY, event, ofAgent)), [null], "an agent's own key");
  assertEquals(whose(await landed("api-v1-events", SERVICE, event)), [null], "the service key");
});

Deno.test("the observations and batch APIs: each row lands with the key's person", WIRE, async () => {
  for (const [name, body, n] of [["api-v1-observations", observation, 1], ["api-v1-batch", batch, 2]] as const) {
    assertEquals(whose(await landed(name, KEY, body)), Array(n).fill(ME), `${name}, a person's key`);
    assertEquals(whose(await landed(name, SIGNED_IN, body)), Array(n).fill(ME), `${name}, a login`);
    assertEquals(whose(await landed(name, KEY, body, ofAgent)), Array(n).fill(null), `${name}, an agent's own key`);
    assertEquals(whose(await landed(name, SERVICE, body)), Array(n).fill(null), `${name}, the service key`);
  }
});

Deno.test("the observations and batch APIs: a caller cannot borrow a trusted source, or file with a read-only key", WIRE, async () => {
  for (const [name, body] of [["api-v1-observations", observation], ["api-v1-batch", batch]] as const) {
    const from = async (headers: Record<string, string>, key?: Row) => (await landed(name, headers, body, key)).rows.map((r) => [r.source_id, (r.extraction_metadata as Row).claimed_source ?? null]);
    for (const got of [await from(KEY), await from(SIGNED_IN), await from(KEY, ofAgent)]) for (const row of got) assertEquals(row, [OURS, "owner-input"], name);
    for (const row of await from(SERVICE)) assertEquals(row, [SOURCE, null], `${name}, the service key`);
    const readOnly = await sent(name, KEY, body, { ...ofPerson, scopes: ["read", "mcp:tools"] });
    assertEquals([readOnly.status, readOnly.rows.length], [403, 0], `${name}, a read-only key`);
  }
});

Deno.test("the car's agent and the owner's chat: what the person confirms is theirs", WIRE, async () => {
  const confirm = await signProposal({ v: 1, id: DRAFT, user_id: ME, vehicle_id: CAR, model: "m", exp: Date.now() + 60_000, writer: "ingest_observation",
    summary: "", args: { kind: "condition", summary: "Scuff on the left door", fields: {}, confidence: "high" } }, SECRET);
  assertEquals(whose(await landed("vehicle-agent", SIGNED_IN, { vehicle_id: CAR, confirm })), [ME], "vehicle-agent");
  assertEquals(whose(await landed("agent-chat", SIGNED_IN, { messages: [{ role: "user", content: "yes" }], context: { vehicle_id: CAR } })), [ME], "agent-chat");
});

Deno.test("a receipt or a title filed for someone: the row is theirs", WIRE, async () => {
  const filed = async (key: Row) => whose(await landed("ingest-receipts-as-observations", SERVICE, { batch_size: 1 }, key));
  assertEquals([await filed(ofPerson), await filed(ofAgent)], [[ME], [null]], "a receipt with an owner, and one without");
  assertEquals(whose(await landed("derive-title-ownership", { ...SERVICE, "x-nuke-internal": SECRET }, { user_id: ME })), [ME], "a title");
});

Deno.test("a pasted listing: a signed-in person's words are theirs, a feed's quote of a platform's page is nobody's", WIRE, async () => {
  const typed = { vin: VIN, year: 1984, make: "Chevrolet", model: "K10", condition: "Runs well", enrich: false };
  const condition = async (headers: Record<string, string>, body: Row) => {
    const { rows } = await landed("ingest", headers, body);
    return rows.filter((row) => row.kind === "condition").map((row) => [row.submitted_by_user_id ?? null, row.content_hash]);
  };
  const [[mine, hash]] = await condition(SIGNED_IN, typed);
  assertEquals(mine, ME, "typed by a signed-in person");
  const [[nobody, otherHash]] = await condition(SERVICE, typed);
  assertEquals(nobody, null, "the service key");
  assert(hash !== otherHash, "one person's words became another's row");
  const link = { ...typed, url: HAGERTY }, who = async (headers: Record<string, string>, body: Row) => (await condition(headers, body)).map(([id]) => id);
  assertEquals(await who(SIGNED_IN, link), [ME], "typed beside a link");
  assertEquals(await who(SERVICE, link), [null], "a feed's quote of the page");
  assertEquals(await who(SERVICE, { ...link, user_id: ME }), [null], "a feed's quote for somebody");
  assertEquals(await who(SERVICE, { ...typed, user_id: ME }), [ME], "words our own server passes on for somebody");
});

Deno.test("a pasted listing: whoever the body names, the row is the caller's, and a login that has ended files nothing", WIRE, async () => {
  const typed = { vin: VIN, year: 1984, make: "Chevrolet", model: "K10", condition: "Runs well", enrich: false, user_id: SOMEBODY };
  const mine = { Authorization: `Bearer ${SESSION}` };
  for (const headers of [mine, { Authorization: `bearer ${SESSION}` }, { apikey: SESSION }] as Record<string, string>[]) {
    for (const body of [typed, { batch: [typed], user_id: SOMEBODY }]) {
      const { rows } = await landed("ingest", headers, body);
      assertEquals(whose({ rows: rows.filter((row) => row.kind === "condition") }), [ME], `${Object.keys(headers)} ${headers.Authorization?.slice(0, 6)}`);
    }
  }
  const [head, , signature] = SESSION.split(".");
  const ended = `${head}.${enc({ role: "authenticated", sub: ME, exp: Math.floor(Date.now() / 1000) - 60 })}.${signature}`;
  const { status, rows } = await sent("ingest", { Authorization: `Bearer ${ended}` }, typed);
  assertEquals([status, rows.length], [401, 0], "a login that has ended");
});
