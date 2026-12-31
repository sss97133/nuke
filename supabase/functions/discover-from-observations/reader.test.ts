// The real handler and the real supabase-js client; the network and the model are stand-ins. What the model is sent is what a visitor reads
// of a car a visitor can open, and what the person who asks may read of any other car. The secret key reads no observation.
//   deno test --no-check --allow-env --allow-read supabase/functions/discover-from-observations/reader.test.ts
import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const SERVICE = "sb_secret_test", PUBLIC = "sb_publishable_test";
Deno.env.set("SUPABASE_URL", "https://db.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", SERVICE);
Deno.env.set("SUPABASE_ANON_KEY", PUBLIC);
Deno.env.set("ANTHROPIC_API_KEY", "test");
Deno.env.delete("SUPABASE_SECRET_KEYS");
Deno.env.delete("SUPABASE_PUBLISHABLE_KEYS");

// The model's client keeps the fetch it finds when it is loaded, so the stand-in is there before the handler is.
let network: (input: string | URL | Request, init?: RequestInit) => Promise<Response> = () => Promise.reject(new Error("no network in this test"));
globalThis.fetch = (input: string | URL | Request, init?: RequestInit) => network(input, init);

let handler: (request: Request) => Promise<Response>;
const realServe = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (a: any, b: any) => { handler = typeof a === "function" ? a : b; };
await import("./index.ts");
Deno.serve = realServe;

const OPEN = "00000000-0000-4000-8000-00000000000a", CLOSED = "00000000-0000-4000-8000-00000000000b", ME = "00000000-0000-4000-8000-0000000000aa";
const WIRE = { sanitizeOps: false, sanitizeResources: false };
const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const part = (o: unknown) => b64(new TextEncoder().encode(JSON.stringify(o)));
const body = `${part({ alg: "ES256", typ: "JWT", kid: "k" })}.${part({ sub: ME, role: "authenticated", aud: "authenticated", exp: Math.floor(Date.now() / 1000) + 600 })}`;
const MINE = `${body}.${b64(new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, pair.privateKey, new TextEncoder().encode(body))))}`;
Deno.env.set("SUPABASE_JWKS", JSON.stringify({ keys: [{ ...await crypto.subtle.exportKey("jwk", pair.publicKey), kid: "k", alg: "ES256", use: "sig" }] }));

interface Seen { method: string; path: string; key: string | null; as: string }
async function ask(car: string, bearer: string) {
  const seen: Seen[] = [], prompts: string[] = [];
  network = async (input, init) => {
    const u = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    const headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
    const json = (d: unknown, status = 200) => new Response(JSON.stringify(d), { status, headers: { "Content-Type": "application/json" } });
    if (u.host === "api.anthropic.com") {
      prompts.push(String(init?.body ?? await (input as Request).text()));
      return json({ id: "m", type: "message", role: "assistant", content: [{ type: "text", text: '{"overall_sentiment":"neutral"}' }], usage: { input_tokens: 1, output_tokens: 1 } });
    }
    if (u.host !== "db.test") return json({}, 503);
    const as = (headers.get("authorization") ?? "").replace("Bearer ", "");
    seen.push({ method: init?.method ?? "GET", path: u.pathname, key: headers.get("apikey"), as });
    const who = as === MINE ? "me" : headers.get("apikey") === SERVICE ? "service" : "visitor";
    const row = (words: string) => [{ id: ME, kind: "comment", observed_at: "2026-12-01T00:00:00Z", content_text: words, confidence_score: 1, source: { display_name: "s", category: "forum" } }];
    switch (u.pathname) {
      case "/rest/v1/vehicles": return json(u.searchParams.get("id") === `eq.${OPEN}` ? [{ id: OPEN }] : []);
      case "/rest/v1/vehicle_observations_read":
        return json(u.searchParams.get("vehicle_id") === `eq.${OPEN}` ? row("words of the page") : who === "me" ? row("words of my car") : []);
      case "/rest/v1/vehicle_observations": return json(row("a row only the service key reads"));
      default: return json([]);
    }
  };
  const res = await handler(new Request("https://fn.test/discover-from-observations", {
    method: "POST", headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" }, body: JSON.stringify({ vehicle_id: car, dry_run: true }),
  }));
  return { status: res.status, answer: await res.json(), seen, prompt: prompts.join("\n") };
}
const readers = (seen: Seen[]) => seen.filter((s) => s.path.startsWith("/rest/v1/vehicle_observations")).map((s) => [s.method, s.path, s.key, s.as === MINE ? "me" : s.as === SERVICE ? "service" : "visitor"]);

Deno.test({ name: "a car a visitor can open is read as a visitor, whoever asks", ...WIRE, fn: async () => {
  for (const bearer of [MINE, SERVICE]) {
    const r = await ask(OPEN, bearer);
    assertEquals([r.status, r.answer.observations_analyzed], [200, 1]);
    assert(r.prompt.includes("words of the page") && !r.prompt.includes("only the service key"));
    assertEquals(readers(r.seen), [["GET", "/rest/v1/vehicle_observations_read", PUBLIC, "visitor"]]);
  }
} });
Deno.test({ name: "any other car is read as the person who asks", ...WIRE, fn: async () => {
  const r = await ask(CLOSED, MINE);
  assertEquals([r.status, r.answer.observations_analyzed], [200, 1]);
  assert(r.prompt.includes("words of my car"));
  assertEquals(readers(r.seen), [["GET", "/rest/v1/vehicle_observations_read", PUBLIC, "me"]]);
} });
Deno.test({ name: "the service key stands for nobody: a car no visitor can open gives nothing, and no model is asked", ...WIRE, fn: async () => {
  const r = await ask(CLOSED, SERVICE);
  assertEquals([r.status, r.answer.message, r.prompt], [200, "No observations found for this vehicle", ""]);
  assertEquals(readers(r.seen), [["GET", "/rest/v1/vehicle_observations_read", PUBLIC, "visitor"]]);
} });
