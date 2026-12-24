// The real handler; only the network is synthetic.
import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";

const base = "https://fixture.supabase.test", key = "sb_secret_bonhams_fixture";
Deno.env.set("SUPABASE_URL", base);
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: key }));

let handler!: (req: Request) => Promise<Response>;
const serve = Deno.serve;
Deno.serve = ((cb: typeof handler) => { handler = cb; }) as unknown as typeof Deno.serve;
try { await import("./index.ts"); } finally { Deno.serve = serve; }

const held: Promise<unknown>[] = [], logged: string[] = [];
// deno-lint-ignore no-explicit-any
(globalThis as any).EdgeRuntime = { waitUntil: (work: Promise<unknown>) => { held.push(work); } };
console.error = (...args: unknown[]) => { logged.push(args.map(String).join(" ")); };

let calls: { url: URL; authorization: string | null }[] = [], sourceStatus = 200;
let gate: Promise<void> = Promise.resolve();
globalThis.fetch = async (input, init) => {
  const req = new Request(input as RequestInfo, init), url = new URL(req.url);
  calls.push({ url, authorization: req.headers.get("authorization") });
  await gate;
  if (url.hostname === "api01.bonhams.com") return Response.json({ found: 0, hits: [] }, { status: sourceStatus });
  if (url.pathname === "/functions/v1/extract-bonhams") return Response.json({ received: 0 });
  throw new Error(`unexpected fetch ${url}`);
};

const ask = (body: unknown, auth = `Bearer ${key}`) => {
  calls = []; held.length = 0; logged.length = 0; sourceStatus = 200; gate = Promise.resolve();
  return handler(new Request(`${base}/functions/v1/extract-bonhams-typesense`, {
    method: "POST", headers: { "content-type": "application/json", ...(auth ? { authorization: auth } : {}) }, body: JSON.stringify(body),
  }));
};
const relandAnswer = { success: true, mode: "reland", asked: 1, found: 0, lander: { received: 0 } };

Deno.test("without the flag the caller gets the mode's own answer", async () => {
  for (const flag of [{}, { background: false }, { background: "true" }]) {
    const res = await ask({ mode: "reland", ids: ["1-2"], ...flag });
    assertEquals([res.status, await res.json(), held.length], [200, relandAnswer, 0]);
  }
  const missing = await ask({ mode: "reland" });
  assertEquals([missing.status, await missing.json()], [400, { success: false, error: "ids required" }]);
  // `null` is valid JSON and has always ended in the 500 answer.
  assertEquals((await ask(null)).status, 500);
});

Deno.test("with the flag: 202 first, then the same work with the caller's authorization", async () => {
  let open!: () => void;
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  gate = new Promise((r) => { open = r; });
  const res = await answer;
  assertEquals([res.status, await res.json()], [202, { success: true, accepted: true, background: true, mode: "reland" }]);
  assert(!calls.some((c) => c.url.pathname === "/functions/v1/extract-bonhams"));
  open();
  await Promise.all(held);
  assertEquals(calls.filter((c) => c.url.pathname === "/functions/v1/extract-bonhams").map((c) => c.authorization), [`Bearer ${key}`]);
  assertEquals(logged, []);
});

Deno.test("a failure after the 202 is logged under the fixed marker", async () => {
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  sourceStatus = 502;
  assertEquals((await answer).status, 202);
  await Promise.all(held);
  assertEquals(logged, ["[background-run] failed after 202 extract-bonhams-typesense HTTP 502: Typesense HTTP 502"]);
});

Deno.test("a body its mode refuses and a refused caller are answered, never accepted", async () => {
  for (const body of [{ mode: "nope" }, { mode: "reland" }, { mode: "reland", ids: ["x"] }, { mode: "art_land", department: "mot-car" }]) {
    const plain = await ask(body), flagged = await ask({ ...body, background: true });
    assertEquals([plain.status, flagged.status, held.length], [400, 400, 0]);
    assertEquals(await flagged.json(), await plain.json());
  }
  const refused = await ask({ mode: "reland", ids: ["1-2"], background: true }, "");
  assertEquals([refused.status, held.length], [401, 0]);
});

Deno.test("every mode the handler serves can be asked for in the background", async () => {
  const source = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const served = [...source.matchAll(/if \(mode === "(\w+)"\)/g)].map((m) => m[1]).sort();
  const listed = [...source.match(/const MODES = \[([^\]]+)\]/)![1].matchAll(/"(\w+)"/g)].map((m) => m[1]).sort();
  assertEquals(listed, served);
});
