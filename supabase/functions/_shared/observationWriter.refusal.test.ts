// One value field_evidence cannot take costs that value, not the rows beside it, and leaves a row a check can count.
import { EVIDENCE_REFUSED, writeFieldEvidence, writeObservation } from "./observationWriter.ts";

function assert(cond: unknown, msg: string) { if (!cond) throw new Error(msg); }

const TOO_LONG = { code: "54000", message: 'index row size 3168 exceeds btree version 4 maximum 2704 for index "field_evidence_vehicle_id_field_name_source_type_proposed_v_key"' };
const URL = "https://house.test/lot/1";
const LONG = "x".repeat(3000);

/** In memory: field_evidence refuses a whole request when `refuse` names an error for one of its rows. */
function db(refuse: (row: any) => { code: string; message: string } | null) {
  const evidence: any[] = [], kept: any[] = [];
  let requests = 0;
  const client = {
    from(table: string) {
      const eq: Record<string, unknown> = {};
      let run = () => ({ data: kept.filter((r) => Object.entries(eq).every(([k, v]) => r[k] === v)) as any, error: null as any });
      const b: any = {
        select: () => b, limit: () => b,
        eq(k: string, v: unknown) { eq[k] = v; return b; },
        upsert(rows: any[]) {
          assert(table === "field_evidence", `upsert on ${table}`);
          run = () => {
            requests++;
            const error = rows.map(refuse).find(Boolean) ?? null;
            if (error) return { data: null, error };
            evidence.push(...rows);
            return { data: rows.map((_r, i) => ({ id: `ev-${evidence.length - rows.length + i}` })), error: null };
          };
          return b;
        },
        insert(row: any) {
          assert(table === "bat_quarantine", `insert on ${table}`);
          run = () => row.listing_url == null ? { data: null, error: { code: "23502", message: "listing_url" } } : (kept.push(row), { data: null, error: null });
          return b;
        },
        then: (res: any, rej: any) => Promise.resolve().then(() => run()).then(res, rej),
      };
      return b;
    },
  };
  return { client, evidence, kept, requests: () => requests };
}

const tooLong = (r: any) => r.proposed_value.length > 2704 ? TOO_LONG : null;
const write = (client: any, fields: Record<string, any>, url: string | undefined = URL) =>
  writeFieldEvidence(client, "car-1", { platform: "house", url, trustScore: 0.8 }, fields, "dom_parse");
const refusal = async (p: Promise<unknown>) => { try { await p; } catch (e: any) { return String(e.message); } return null; };

Deno.test("a description too long for the key is lost alone and recorded once", async () => {
  const t = db(tooLong);
  const ids = await write(t.client, { year: 1967, description: LONG, vin: "124379N618377" });
  assert(ids.length === 2, `two rows land, got ${ids.length}`);
  assert(t.evidence.map((r) => r.field_name).sort().join() === "vin,year", `landed: ${t.evidence.map((r) => r.field_name)}`);
  assert(t.kept.length === 1, `one refusal recorded, got ${t.kept.length}`);
  const [k] = t.kept;
  assert(k.vehicle_id === "car-1" && k.listing_url === URL && k.field_name === "description" && k.proposed_value === LONG, "the refused value is kept whole");
  assert(k.resolution === EVIDENCE_REFUSED && k.resolved === true, "countable, and not an open conflict");
  assert(k.issues[0].startsWith("54000: index row size 3168"), `says why: ${k.issues[0]}`);

  await write(t.client, { year: 1967, description: LONG, vin: "124379N618377" });
  assert(t.kept.length === 1, "the next read of the same lot adds no second record");
});

Deno.test("a batch the table takes is one request", async () => {
  const t = db(tooLong);
  await write(t.client, { year: 1967, vin: "124379N618377" });
  assert(t.requests() === 1 && t.kept.length === 0, `requests ${t.requests()}`);
});

Deno.test("a refused value without an address is recorded too", async () => {
  const t = db(tooLong);
  await writeFieldEvidence(t.client, "car-1", { platform: "house", trustScore: 0.8 }, { year: 1967, description: LONG }, "dom_parse");
  assert(t.kept.length === 1, "recorded");
});

Deno.test("a write of which nothing lands still fails for its caller", async () => {
  const t = db(tooLong);
  const why = await refusal(write(t.client, { description: LONG }));
  assert(why?.includes("index row size"), `got ${why}`);
  assert(t.kept.length === 1, "and is recorded");
});

Deno.test("a database that is not answering is no refused value", async () => {
  const t = db(() => ({ code: "57014", message: "canceling statement due to statement timeout" }));
  const why = await refusal(write(t.client, { year: 1967, vin: "124379N618377" }));
  assert(why?.includes("statement timeout"), `got ${why}`);
  assert(t.requests() === 1 && t.kept.length === 0, "no row-by-row retry, nothing recorded");
});

/** The same client with the writer's other tables answering: a registered source, an observation that lands, a car with these fields. */
function whole(t: ReturnType<typeof db>, car: Record<string, unknown>) {
  const other = (table: string) => {
    let inserted = false;
    const b: any = new Proxy({}, {
      get(_t, m) {
        if (m === "then") {
          const data = table === "observation_sources" ? { id: "src-1", base_trust_score: 0.5, supported_observations: ["listing"] }
            : table === "vehicles" ? car : table === "vehicle_observations" && inserted ? { id: "obs-1" } : null;
          return (res: any, rej: any) => Promise.resolve({ data, error: null }).then(res, rej);
        }
        return () => { if (m === "insert") inserted = true; return b; };
      },
    });
    return b;
  };
  return { from: (table: string) => table === "field_evidence" || table === "bat_quarantine" ? t.client.from(table) : other(table), rpc: () => other("rpc") };
}

Deno.test("the reader's answer names the refused field beside the ids that landed", async () => {
  const observe = (t: ReturnType<typeof db>, description: string) => writeObservation(whole(t, { id: "car-1", year: 1967, vin: "124379N618377", description }), {
    writer: "test", vehicleId: "car-1", source: { platform: "house", url: URL, trustScore: 0.8 },
    fields: { year: 1967, description, vin: "124379N618377" }, observationKind: "listing", extractionMethod: "dom_parse",
  });
  const lost = await observe(db(tooLong), LONG);
  assert(lost.observationId === "obs-1" && lost.evidenceIds.length === 2, `landed: ${JSON.stringify(lost)}`);
  assert(lost.errors.join() === "field-evidence: description refused, 54000", `errors: ${JSON.stringify(lost.errors)}`);
  const full = await observe(db(tooLong), "short");
  assert(full.evidenceIds.length === 3 && full.errors.length === 0, `a whole write has no errors: ${JSON.stringify(full.errors)}`);
});
