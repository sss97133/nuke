// Run: deno test --node-modules-dir=none --allow-env supabase/functions/ingest-observation/agentCredit.test.ts
// Whose row a fact is: submitted_by_user_id, written in the insert, from the caller's own login. With which agent they
// filed it is read from observer_raw via/user_id/agent (agent_usage_tick). Only a caller with the service key may state
// either: the function is open to anyone signed in. The real handler and the real write guard; only the network is replaced.
import { observationContentHash } from "../_shared/observationContentHash.ts";
const assert = (ok: unknown, message = "assertion failed") => { if (!ok) throw new Error(message); };
const same = (got: unknown, want: unknown, what = "value") => {
  const a = JSON.stringify(got), b = JSON.stringify(want);
  if (a !== b) throw new Error(`${what}: expected ${b}, got ${a}`);
};
const CAR = "10000000-0000-4000-8000-000000000001";
const ME = "20000000-0000-4000-8000-000000000002";
const SOMEONE_ELSE = "30000000-0000-4000-8000-000000000003";
const SECRET = "sb_secret_test_credit_01";

const b64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const enc = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));
const signer = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const jwk = { ...(await crypto.subtle.exportKey("jwk", signer.publicKey)), kid: "k1", alg: "ES256", use: "sig" };
async function login(sub: string) {
  const unsigned = `${enc({ alg: "ES256", typ: "JWT", kid: "k1" })}.${enc({ role: "authenticated", sub, exp: Math.floor(Date.now() / 1000) + 600 })}`;
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signer.privateKey, new TextEncoder().encode(unsigned));
  return `${unsigned}.${b64url(new Uint8Array(signature))}`;
}
const SIGNED_IN = await login(ME), SIGNED_IN_ELSE = await login(SOMEONE_ELSE);

const env: Record<string, string | undefined> = {
  SUPABASE_URL: "https://db.test", SUPABASE_SECRET_KEYS: JSON.stringify({ default: SECRET }), SUPABASE_JWKS: JSON.stringify({ keys: [jwk] }),
  SUPABASE_SERVICE_ROLE_KEY: undefined, SUPABASE_PUBLISHABLE_KEYS: undefined, SUPABASE_ANON_KEY: undefined,
};
const saved = Object.keys(env).map((name) => [name, Deno.env.get(name)] as const);
for (const [name, value] of Object.entries(env)) value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value);
addEventListener("unload", () => saved.forEach(([name, value]) => value === undefined ? Deno.env.delete(name) : Deno.env.set(name, value)));

let handler: (request: Request) => Promise<Response>;
const realServe = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (fn: typeof handler) => { handler = fn; };
await import("./index.ts");
Deno.serve = realServe;

type Row = Record<string, unknown>;
interface Sent { status: number; body: Row; written: Row[] }
const OBSERVED = { vehicle_id: CAR, source_slug: "owner-input", kind: "condition", observed_at: "2026-12-15T12:00:00Z", content_text: "Scuff on the left door" };

/**
 * Send one observation. `stored` is the table: the function looks for an equal content_hash there and adds what it writes.
 * `hidden` keeps the first look from finding it, as when two copies arrive at once and the unique index refuses the second.
 */
async function send(token: string | null, more: Row = {}, { stored = [], hidden = false, platform }: {
  stored?: Row[]; hidden?: boolean; platform?: () => Response;
} = {}): Promise<Sent> {
  const written: Row[] = [];
  let looks = 0;
  const realFetch = globalThis.fetch;
  globalThis.fetch = (async (request: string | URL | Request, init?: RequestInit) => {
    const url = new URL(typeof request === "string" ? request : request instanceof URL ? request.href : request.url);
    const method = init?.method ?? (request instanceof Request ? request.method : "GET");
    const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });
    if (url.pathname === "/auth/v1/user" && platform) return platform();
    if (url.pathname.startsWith("/auth/v1/")) return json({}, 404); // no published signing keys: the platform judges the login
    if (url.pathname.endsWith("rpc/rate_limit_increment")) return json(1);
    if (url.pathname.endsWith("/vehicles")) return json([{ id: CAR, is_public: true }]);
    if (url.pathname.endsWith("observation_sources")) return json([{ id: CAR, base_trust_score: .5, supported_observations: ["condition", "comment"] }]);
    if (url.pathname.endsWith("vehicle_observations")) {
      const equal = (hash: unknown) => stored.filter((row) => row.content_hash === hash);
      if (method === "GET") return json(hidden && looks++ === 0 ? [] : equal(url.searchParams.get("content_hash")?.replace(/^eq\./, "")));
      if (method !== "POST") return json([]);
      const row = JSON.parse(String(init?.body)) as Row;
      if (equal(row.content_hash).length) return json({ code: "23505", message: "duplicate key value" }, 409);
      row.id = `40000000-0000-4000-8000-${String(stored.length + 1).padStart(12, "0")}`;
      stored.push(row);
      written.push(row);
      return json([{ id: row.id }], 201);
    }
    return json([]);
  }) as typeof fetch;
  try {
    const res = await handler!(new Request("https://fn.test/ingest-observation", {
      method: "POST", headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "Content-Type": "application/json" },
      body: JSON.stringify({ ...OBSERVED, ...more }),
    }));
    return { status: res.status, body: await res.json(), written };
  } finally {
    globalThis.fetch = realFetch;
  }
}

/** File one observation and return the row the function wrote. */
async function filed(token: string | null, observer_raw?: unknown, more: Row = {}): Promise<Row> {
  const sent = await send(token, { ...more, observer_raw });
  assert(sent.status === 200 && sent.body.success === true, `${sent.status} ${JSON.stringify(sent.body)}`);
  same(sent.written.length, 1, "rows written");
  return sent.written[0];
}
const WIRE = { sanitizeOps: false, sanitizeResources: false };

Deno.test("the connector's word for who filed it, and with which agent, is kept, and the row is that person's", WIRE, async () => {
  for (const via of ["mcp-connector", "api-v1-events"]) {
    const row = await filed(SECRET, { via, user_id: ME, agent: "claude" });
    same(row.observer_raw, { via, user_id: ME, agent: "claude" }, via);
    same(row.submitted_by_user_id, ME, `${via}: whose row`);
  }
});

Deno.test("anyone signed in may file: the row is theirs, and they may not say another person or an agent filed it", WIRE, async () => {
  for (const [what, observer, kept] of [
    ["a made-up filing", { via: "mcp-connector", user_id: SOMEONE_ELSE, agent: "claude" }, {}],
    ["an agent alone", { agent: "claude", note: "kept" }, { note: "kept" }],
    ["somebody else, by either name", { user_id: SOMEONE_ELSE, submitted_by_user_id: SOMEONE_ELSE, note: "kept" }, { note: "kept" }],
    // The live floor's offer names its sender; the login says it now.
    ["the live floor's offer", { user_id: ME, channel: "live-floor" }, { channel: "live-floor" }],
    ["nothing to drop", { channel: "live-floor" }, { channel: "live-floor" }],
    ["no observer", undefined, undefined],
    ["not an object", "a string", "a string"],
  ] as const) {
    const row = await filed(SIGNED_IN, observer, { submitted_by_user_id: SOMEONE_ELSE });
    same(row.observer_raw, kept, what);
    same(row.submitted_by_user_id, ME, `${what}: whose row`);
  }
});

Deno.test("the service key names the person in the body, or through the two carriers; otherwise the row is nobody's", WIRE, async () => {
  const whose = async (observer: unknown, more?: Row) => (await filed(SECRET, observer, more)).submitted_by_user_id;
  same(await whose({ on_behalf_of: ME }, { submitted_by_user_id: ME }), ME, "the body");
  same(await whose({ via: "mcp-connector", user_id: SOMEONE_ELSE }, { submitted_by_user_id: ME }), ME, "the body goes before the carrier");
  same(await whose({ via: "mcp-connector", user_id: ME }, { submitted_by_user_id: "service-role" }), ME, "no account in the body");
  for (const [what, observer, more] of [
    ["no person at all", undefined, {}],
    ["an agent's own key", { via: "mcp-connector", user_id: "agent:a1" }, {}],
    ["another sender's user_id", { via: "agent-chat", user_id: ME }, {}],
    ["not an account", undefined, { submitted_by_user_id: "service-role" }],
  ] as const) {
    assert(!("submitted_by_user_id" in await filed(SECRET, observer, more)), `${what}: the row got a person`);
  }
});

Deno.test("a verdict from the public share page has no person, whatever it says", WIRE, async () => {
  const row = await filed(null, { via: "mcp-connector", user_id: ME, note: "kept" }, { source_slug: "shop", kind: "comment",
    structured_data: { kind_detail: "professional_review" }, submitted_by_user_id: ME });
  assert(!("submitted_by_user_id" in row), "an anonymous verdict got a person");
  same(row.observer_raw, { note: "kept" }, "its claims");
  same((await send(null)).status, 401, "anything else without a login");
});

Deno.test("one judgement lets the row in and says whose it is; a sender that cannot be established lands nothing", WIRE, async () => {
  // Without signing keys the platform judges the login: here it vouches for it once and then stops answering, or never answers.
  Deno.env.delete("SUPABASE_JWKS");
  try {
    for (const [what, vouches, status, whose, times] of [["vouched for once", 1, 200, [ME], 1], ["never", 0, 401, [], 1]] as const) {
      let asked = 0;
      const sent = await send(SIGNED_IN, {}, { platform: () => asked++ < vouches ? Response.json({ id: ME }) : new Response("{}", { status: 500 }) });
      same([sent.status, sent.written.map((row: Row) => row.submitted_by_user_id ?? null), asked], [status, whose, times], what);
    }
  } finally {
    Deno.env.set("SUPABASE_JWKS", env.SUPABASE_JWKS!);
  }
});

Deno.test("the agent is no part of what was observed, the person is: sent again by their other agent, it is the same observation", WIRE, async () => {
  const hash = async (observer: unknown) => (await filed(SECRET, observer)).content_hash;
  // The rows the connector filed before are found again: their hash is of {via, user_id}, in that order.
  const before = await observationContentHash({ ...OBSERVED, observer_raw: { via: "mcp-connector", user_id: ME } });
  same(await hash({ via: "mcp-connector", user_id: ME }), before, "before it named the agent");
  same(await hash({ via: "mcp-connector", user_id: ME, agent: "claude" }), before, "Claude");
  same(await hash({ via: "mcp-connector", user_id: ME, agent: "cursor" }), before, "Cursor");
  assert(await hash({ via: "mcp-connector", user_id: SOMEONE_ELSE, agent: "claude" }) !== before, "two people's observations became one");
  const event = await hash({ via: "api-v1-events", user_id: ME, agent: "claude" });
  same(await hash({ via: "api-v1-events", user_id: ME, agent: "cursor" }), event, "an event sent again by the other agent");
  assert(await hash({ via: "api-v1-events", user_id: SOMEONE_ELSE, agent: "claude" }) !== event, "two people's events became one");
  // Nobody's row keeps the hash it always had, whatever its sender says about itself.
  same(await hash(undefined), await observationContentHash(OBSERVED), "no observer");
  same(await hash({ via: "agent-chat", agent: "a" }), await observationContentHash({ ...OBSERVED, observer_raw: { via: "agent-chat", agent: "a" } }), "another sender's");
  assert(await hash({ via: "agent-chat", agent: "a" }) !== await hash({ via: "agent-chat", agent: "b" }), "another sender's hash changed");
});

Deno.test("the same words from two people are two rows, and each is answered with their own", WIRE, async () => {
  for (const observer_raw of [undefined, "a string", { note: "same" }]) {
    const stored: Row[] = [];
    const nobodys = await send(SECRET, { observer_raw }, { stored });
    const mine = await send(SIGNED_IN, { observer_raw }, { stored });
    const theirs = await send(SIGNED_IN_ELSE, { observer_raw }, { stored });
    const ids = [nobodys, mine, theirs].map((sent) => sent.body.observation_id);
    same([new Set(ids).size, stored.length], [3, 3], "three rows");
    for (const hidden of [false, true]) {
      for (const [token, id] of [[SIGNED_IN, ids[1]], [SIGNED_IN_ELSE, ids[2]], [SECRET, ids[0]]] as const) {
        const again = await send(token, { observer_raw }, { stored, hidden });
        same([again.status, again.body.duplicate, again.body.observation_id, again.written.length], [200, true, id, 0], hidden ? "two copies at once" : "sent again");
      }
    }
  }
});
