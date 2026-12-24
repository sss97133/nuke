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

const { outcomeOf } = await import("./runReceipt.ts");
const held: Promise<unknown>[] = [], logged: string[] = [];
// deno-lint-ignore no-explicit-any
(globalThis as any).EdgeRuntime = { waitUntil: (work: Promise<unknown>) => { held.push(work); } };
console.error = (...args: unknown[]) => { logged.push(args.map(String).join(" ")); };

let calls: { url: URL; authorization: string | null }[] = [], sourceStatus = 200;
// The extraction_runs table, as PostgREST would answer for it.
// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;
let runs: Row[] = [], refuseWrite = "", lander: Row = { success: true, received: 0 }, landerStatus = 200;
async function runsTable(req: Request, url: URL): Promise<Response> {
  if (req.method === refuseWrite) return Response.json({ message: "table refused" }, { status: 503 });
  const row = await req.json();
  if (req.method === "POST") { runs.push({ ...row }); return Response.json([{ id: row.id }], { status: 201 }); }
  assertEquals([req.method, url.searchParams.get("source")], ["PATCH", "eq.extract-bonhams-typesense"]);
  const hit = runs.filter((r) => `eq.${r.id}` === url.searchParams.get("id"));
  hit.forEach((r) => Object.assign(r, row));
  return Response.json(hit.map(({ id }) => ({ id })));
}
let gate: Promise<void> = Promise.resolve();
globalThis.fetch = async (input, init) => {
  const req = new Request(input as RequestInfo, init), url = new URL(req.url);
  calls.push({ url, authorization: req.headers.get("authorization") });
  if (url.pathname === "/rest/v1/extraction_runs") return await runsTable(req, url);
  await gate;
  if (url.hostname === "api01.bonhams.com") return Response.json({ found: 0, hits: [] }, { status: sourceStatus });
  if (url.pathname === "/functions/v1/extract-bonhams") return Response.json(lander, { status: landerStatus });
  throw new Error(`unexpected fetch ${url}`);
};

const ask = (body: unknown, auth = `Bearer ${key}`) => {
  calls = []; held.length = 0; logged.length = 0; sourceStatus = 200; gate = Promise.resolve();
  runs = []; refuseWrite = ""; lander = { success: true, received: 0 }; landerStatus = 200;
  return handler(new Request(`${base}/functions/v1/extract-bonhams-typesense`, {
    method: "POST", headers: { "content-type": "application/json", ...(auth ? { authorization: auth } : {}) }, body: JSON.stringify(body),
  }));
};
const relandAnswer = { success: true, mode: "reland", asked: 1, found: 0, lander: { success: true, received: 0 } };

Deno.test("without the flag the caller gets the mode's own answer", async () => {
  for (const flag of [{}, { background: false }, { background: "true" }]) {
    const res = await ask({ mode: "reland", ids: ["1-2"], ...flag });
    assertEquals([res.status, await res.json(), held.length, runs.length], [200, relandAnswer, 0, 0]);
  }
  const missing = await ask({ mode: "reland" });
  assertEquals([missing.status, await missing.json()], [400, { success: false, error: "ids required" }]);
  // `null` is valid JSON and has always ended in the 500 answer.
  assertEquals((await ask(null)).status, 500);
});

Deno.test("with the flag: an open receipt, the 202, then the same work and a completed receipt", async () => {
  let open!: () => void;
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  gate = new Promise((r) => { open = r; });
  lander = { success: true, received: 3, created: 1, updated: 2, elapsed_ms: 40 };
  const res = await answer, { receipt_id, ...said } = await res.json();
  assertEquals([res.status, said], [202, { success: true, accepted: true, background: true, mode: "reland" }]);
  assertEquals([runs.length, runs[0].id, runs[0].status, runs[0].source], [1, receipt_id, "running", "extract-bonhams-typesense"]);
  assert(!calls.some((c) => c.url.pathname === "/functions/v1/extract-bonhams"));
  open();
  await Promise.all(held);
  assertEquals(calls.filter((c) => c.url.pathname === "/functions/v1/extract-bonhams").map((c) => c.authorization), [`Bearer ${key}`]);
  const [row] = runs;
  assertEquals([row.status, row.error_message, row.vehicles_created, row.vehicles_updated], ["completed", null, 1, 2]);
  assertEquals(row.metadata, { contract: "background_run_v1", mode: "reland", http_status: 200,
    result: { success: true, asked: 1, found: 0, landed: { received: 3, created: 1, updated: 2 } } });
  assert(row.completed_at >= row.started_at);
  assertEquals(logged, []);
});

Deno.test("a failure after the 202 closes the receipt as failed and is logged", async () => {
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  sourceStatus = 502;
  assertEquals((await answer).status, 202);
  await Promise.all(held);
  assertEquals([runs[0].status, runs[0].error_message, runs[0].vehicles_created], ["failed", "HTTP 502: Typesense HTTP 502", null]);
  assertEquals(logged, ["[background-run] failed after 202 extract-bonhams-typesense HTTP 502: Typesense HTTP 502"]);
});

Deno.test("no receipt, no work", async () => {
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  refuseWrite = "POST";
  const res = await answer;
  assertEquals([res.status, await res.json()], [500, { success: false, error: "run receipt not opened: table refused" }]);
  assertEquals([held.length, calls.filter((c) => c.url.pathname !== "/rest/v1/extraction_runs").length], [0, 0]);
});

Deno.test("a receipt that cannot be closed stays running and is logged", async () => {
  const answer = ask({ mode: "reland", ids: ["1-2"], background: true });
  refuseWrite = "PATCH";
  assertEquals((await answer).status, 202);
  await Promise.all(held);
  assertEquals([runs[0].status, logged], ["running", [`[background-run] failed after 202 extract-bonhams-typesense run receipt not closed (${runs[0].id}, completed): table refused`]]);
});

Deno.test("an answer that says success over a refused landing, cursor or census closes as failed", async () => {
  const good = { success: true, created: 2, updated: 1 };
  const close = async (body: unknown) => { const o = await outcomeOf(Response.json(body)); return [o.status, o.error_message]; };
  assertEquals(await close({ success: true, lander: [good, { error: "HTTP 504" }], cursor_write: "moved" }), ["failed", '1 of 2 landing calls failed: {"error":"HTTP 504"}']);
  assertEquals(await close({ success: true, lander: [], cursor_write: "failed: lock timeout" }), ["failed", "cursor write failed: lock timeout"]);
  assertEquals(await close({ success: true, lander: [good], sales: 2, census_written: false }), ["failed", "census not written"]);
  assertEquals(await close({ success: true, lander: [], sales: 0, census_written: false }), ["completed", null]);
  assertEquals(await close({ success: false, backoff: true, upstream_status: 429 }), ["failed", 'HTTP 200: {"success":false,"backoff":true,"upstream_status":429}']);
  const roster = await outcomeOf(Response.json({ success: true, sales: [{ sale: 31000, refused: "short read" }, { sale: 31001, sold: 4, updated: 3 }] }));
  assertEquals([roster.status, roster.vehicles_created, roster.result.sales], ["completed", null, { reports: 2, refused: 1, sold: 4, updated: 3 }]);
});

Deno.test("a body its mode refuses and a refused caller are answered, never accepted", async () => {
  for (const body of [{ mode: "nope" }, { mode: "reland" }, { mode: "reland", ids: ["x"] }, { mode: "art_land", department: "mot-car" }]) {
    const plain = await ask(body), flagged = await ask({ ...body, background: true });
    assertEquals([plain.status, flagged.status, held.length, runs.length], [400, 400, 0, 0]);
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
