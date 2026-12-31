// Every observation write names its writer, whatever client the caller hands in.
import { writeObservation, withWriterHeader } from "./observationWriter.ts";

function assert(cond: unknown, msg: string) { if (!cond) throw new Error(msg); }

/** Records the x-nuke-writer header each PostgREST builder carries when it is awaited. */
function recordingClient() {
  const seen: { table: string; op: string; writer: string | null }[] = [];
  const builder = (table: string, op: string) => {
    const b: any = {
      headers: new Headers(),
      setHeader(n: string, v: string) { b.headers.set(n, v); return b; },
    };
    for (const m of ["select", "eq", "is", "in", "limit", "order", "maybeSingle", "single", "upsert", "insert", "update"]) {
      b[m] = (..._a: unknown[]) => { if (m === "insert" || m === "upsert" || m === "update") b.op = m; return b; };
    }
    b.then = (res: any, rej: any) => {
      seen.push({ table, op: b.op ?? op, writer: b.headers.get("x-nuke-writer") });
      const data = table === "observation_sources" ? { id: "src-1", base_trust_score: 0.5, supported_observations: ["listing"] }
        : table === "vehicle_observations" && (b.op ?? op) === "insert" ? { id: "obs-1" } : null;
      return Promise.resolve({ data, error: null }).then(res, rej);
    };
    return b;
  };
  const client = {
    from: (table: string) => builder(table, "select"),
    rpc: (_fn: string) => builder("rpc", "rpc"),
  };
  return { client, seen };
}

const base = {
  vehicleId: null, unresolved: true,
  source: { platform: "test", url: "https://example.test/x", trustScore: 0.5 },
  fields: { mileage: 1000 }, observationKind: "listing", extractionMethod: "dom_parse",
} as const;

Deno.test("writeObservation refuses a write that names no writer", async () => {
  const { client, seen } = recordingClient();
  let threw = false;
  try { await writeObservation(client, { ...base } as any); } catch (e) { threw = /requires params\.writer/.test(String(e)); }
  assert(threw, "missing writer must throw");
  assert(seen.length === 0, "no database call before the writer is checked");
});

Deno.test("writeObservation names the writer on its own database calls", async () => {
  const { client, seen } = recordingClient();
  await writeObservation(client, { ...base, writer: "extract-test" } as any);
  assert(seen.length > 0, "expected database calls");
  const unnamed = seen.filter((c) => c.writer !== "extract-test");
  assert(unnamed.length === 0, "unnamed calls: " + JSON.stringify(unnamed));
  assert(seen.some((c) => c.table === "vehicle_observations" && c.op === "insert"), "observation insert happened");
});

Deno.test("withWriterHeader leaves the caller's client untouched", () => {
  const { client } = recordingClient();
  const wrapped = withWriterHeader(client, "w");
  assert(wrapped !== client, "wrapper is separate");
  const own: any = client.from("t");
  assert(own.headers.get("x-nuke-writer") === null, "caller's own builders carry no writer");
});

// The real supabase-js client: from() returns a query builder without setHeader, so a wrapper that
// only tags from() sends nothing. This test uses the real client with a fake fetch.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

Deno.test("writeObservation names the writer on requests from the real supabase-js client", async () => {
  const seen: string[] = [];
  const fakeFetch = (input: any, init: any) => {
    const url = typeof input === "string" ? input : input.url;
    const h = new Headers(init?.headers ?? undefined);
    seen.push((init?.method ?? "GET") + " " + new URL(url).pathname + " writer=" + h.get("x-nuke-writer"));
    const body = url.includes("observation_sources")
      ? JSON.stringify({ id: "s1", base_trust_score: 0.5, supported_observations: ["listing"] })
      : JSON.stringify(null);
    return Promise.resolve(new Response(body, { status: 200, headers: { "content-type": "application/json" } }));
  };
  const c = createClient("https://example.supabase.co", "k", { global: { fetch: fakeFetch as any }, auth: { persistSession: false } });
  await writeObservation(c, { ...base, fields: { mileage: 1000 }, writer: "extract-mecum" } as any);
  assert(seen.some((x) => x.startsWith("POST /rest/v1/vehicle_observations")), "observation insert happened: " + seen.join("; "));
  const unnamed = seen.filter((x) => !x.endsWith("writer=extract-mecum"));
  assert(unnamed.length === 0, "unnamed requests: " + unnamed.join("; "));
  // the caller's own client still sends no writer
  seen.length = 0;
  await c.from("vehicle_observations").select("id");
  assert(seen.length === 1 && seen[0].endsWith("writer=null"), "caller client untouched: " + seen.join("; "));
});

Deno.test("an evidenceOnly value lands as evidence and never on the vehicle or the observation's fields", async () => {
  const writes: { table: string; body: any }[] = [];
  const b = (table: string) => {
    const q: any = { setHeader: () => q };
    for (const m of ["select", "eq", "neq", "is", "in", "limit", "order", "maybeSingle", "single"]) q[m] = () => q;
    for (const m of ["insert", "upsert", "update"]) q[m] = (body: any) => { writes.push({ table, body }); return q; };
    q.then = (res: any, rej: any) => Promise.resolve({ data: null, error: null }).then(res, rej);
    return q;
  };
  await writeObservation({ from: b, rpc: (fn: string) => b(`rpc:${fn}`) } as any, {
    ...base, vehicleId: "v1", unresolved: undefined, writer: "extract-test", evidenceOnly: { vin: "1ZZZZ00004Z000001" },
  } as any);
  const naming = writes.filter((w) => JSON.stringify(w.body).includes("1ZZZZ00004Z000001"));
  assert(naming.length === 1 && naming[0].table === "field_evidence", `the VIN went to ${naming.map((w) => w.table)}`);
  assert(naming[0].body.some((r: any) => r.field_name === "vin" && r.status === "pending" && r.vehicle_id === "v1"), "vin row is pending evidence");
});
