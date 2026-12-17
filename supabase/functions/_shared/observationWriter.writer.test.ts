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
