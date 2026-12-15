// Run: deno test --node-modules-dir=none --allow-env supabase/functions/ingest-observation/agentCredit.test.ts
// Who filed a fact, and with which agent, is read from observer_raw via/user_id/agent (agent_usage_tick). Only a caller
// with the service key may state it: the function is open to anyone signed in. The real handler and the real write guard;
// only the network is replaced.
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
const unsigned = `${enc({ alg: "ES256", typ: "JWT", kid: "k1" })}.${enc({ role: "authenticated", sub: ME, exp: Math.floor(Date.now() / 1000) + 600 })}`;
const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signer.privateKey, new TextEncoder().encode(unsigned));
const SIGNED_IN = `${unsigned}.${b64url(new Uint8Array(signature))}`;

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

/** File one observation and return the row the function wrote. */
async function filed(token: string, observer_raw: unknown): Promise<Record<string, unknown>> {
  const rows: Record<string, unknown>[] = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (async (request: string | URL | Request, init?: RequestInit) => {
    const url = new URL(typeof request === "string" ? request : request instanceof URL ? request.href : request.url);
    const method = init?.method ?? (request instanceof Request ? request.method : "GET");
    const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });
    if (url.pathname.endsWith("observation_sources")) return json([{ id: CAR, base_trust_score: .5, supported_observations: ["condition"] }]);
    if (url.pathname.endsWith("vehicle_observations")) {
      if (method !== "POST") return json([]);
      rows.push(JSON.parse(String(init?.body)));
      return json([{ id: CAR }], 201);
    }
    return json([]);
  }) as typeof fetch;
  try {
    const res = await handler!(new Request("https://fn.test/ingest-observation", {
      method: "POST", headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ vehicle_id: CAR, source_slug: "owner-input", kind: "condition", observed_at: "2026-12-15T12:00:00Z",
        content_text: "Scuff on the left door", ...(observer_raw === undefined ? {} : { observer_raw }) }),
    }));
    const body = await res.json();
    assert(res.status === 200 && body.success === true, `${res.status} ${JSON.stringify(body)}`);
    same(rows.length, 1, "rows written");
    return rows[0];
  } finally {
    globalThis.fetch = realFetch;
  }
}
const WIRE = { sanitizeOps: false, sanitizeResources: false };

Deno.test("the connector's word for who filed it, and with which agent, is kept", WIRE, async () => {
  for (const via of ["mcp-connector", "api-v1-events"]) {
    same((await filed(SECRET, { via, user_id: ME, agent: "claude" })).observer_raw, { via, user_id: ME, agent: "claude" }, via);
  }
});

Deno.test("anyone signed in may file, and may not say another person or an agent filed it", WIRE, async () => {
  same((await filed(SIGNED_IN, { via: "mcp-connector", user_id: SOMEONE_ELSE, agent: "claude" })).observer_raw, { user_id: SOMEONE_ELSE }, "a made-up filing");
  same((await filed(SIGNED_IN, { agent: "claude", note: "kept" })).observer_raw, { note: "kept" }, "an agent alone");
  // What the web sends today is not touched.
  same((await filed(SIGNED_IN, { user_id: ME, channel: "live-floor" })).observer_raw, { user_id: ME, channel: "live-floor" }, "the live floor's offer");
  same((await filed(SIGNED_IN, undefined)).observer_raw, undefined, "no observer");
  same((await filed(SIGNED_IN, "a string")).observer_raw, "a string", "not an object");
});

Deno.test("the agent is no part of what was observed: sent again by another agent, it is the same observation", WIRE, async () => {
  const hash = async (observer: unknown) => (await filed(SECRET, observer)).content_hash;
  const before = await hash({ via: "mcp-connector", user_id: ME }); // as the connector sent it before it named the agent
  same(await hash({ via: "mcp-connector", user_id: ME, agent: "claude" }), before, "Claude");
  same(await hash({ via: "mcp-connector", user_id: ME, agent: "cursor" }), before, "Cursor");
  assert(await hash({ via: "mcp-connector", user_id: SOMEONE_ELSE, agent: "claude" }) !== before, "two people's observations became one");
  // The events API sent no observer before it named the agent: an event sent again after that day is still the same one.
  same(await hash({ via: "api-v1-events", user_id: ME, agent: "claude" }), await hash(undefined), "an event first sent before");
  // Any other sender's use of the word stays in its hash, as it was.
  assert(await hash({ via: "agent-chat", agent: "a" }) !== await hash({ via: "agent-chat", agent: "b" }), "another sender's hash changed");
});
