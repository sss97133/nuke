// Who may read one car through the API, and with which client. The network is a stand-in for PostgREST.
//   deno test --no-check --allow-env supabase/functions/_shared/vehicleReader.test.ts
import { ownClosedRows, rowsForReader, type RowWords, vehicleIdForVin, vehicleReader, wordsForReader } from "./vehicleReader.ts";

const eq = (got: unknown, want: unknown, what: string) => {
  if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`${what}: expected ${JSON.stringify(want)}, got ${JSON.stringify(got)}`);
};
Deno.env.set("SUPABASE_URL", "https://db.test");
Deno.env.set("SUPABASE_ANON_KEY", "sb_publishable_test");
const ME = "00000000-0000-0000-0000-0000000000aa", OTHER = "00000000-0000-0000-0000-0000000000bb";
const CAR = "49bf7c61-5885-49ed-8190-fe679a75605f";
const OPTS = { sanitizeOps: false, sanitizeResources: false };
const base = { is_public: false, deleted_at: null, merged_into_vehicle_id: null, owner_id: OTHER, user_id: null, uploaded_by: null, created_by_user_id: null };

// deno-lint-ignore no-explicit-any
function service(car: any, opts: { access?: unknown; carError?: boolean; rpcError?: boolean } = {}): any {
  const calls: string[] = [];
  return {
    calls,
    from: (t: string) => ({ select: () => ({ eq: () => ({ maybeSingle: () => {
      calls.push(t);
      return Promise.resolve(opts.carError ? { data: null, error: { message: "down" } } : { data: car, error: null });
    } }) }) }),
    rpc: (name: string) => {
      calls.push(name);
      if (opts.rpcError) return Promise.resolve({ data: null, error: { message: "down" } });
      return Promise.resolve({ data: opts.access ?? false, error: null });
    },
  };
}
const throws = async (f: () => Promise<unknown>) => { try { await f(); return false; } catch { return true; } };

Deno.test("the service role reads any car with the service client, without a lookup", OPTS, async () => {
  const s = service(null);
  const r = await vehicleReader(s, { userId: "service-role", isServiceRole: true }, CAR);
  eq([r?.db === s, r?.tied, s.calls], [true, true, []], "service role");
});
Deno.test("a private car is null to a signed-in stranger", OPTS, async () => {
  eq(await vehicleReader(service(base), { userId: ME }, CAR), null, "stranger");
});
Deno.test("a private car opens for each person tied to it", OPTS, async () => {
  for (const key of ["owner_id", "user_id", "uploaded_by", "created_by_user_id"]) {
    const s = service({ ...base, [key]: ME });
    const r = await vehicleReader(s, { userId: ME }, CAR);
    eq([r?.db === s, r?.tied], [true, true], key);
  }
  const s = service(base, { access: true });
  eq((await vehicleReader(s, { userId: ME }, CAR))?.tied, true, "granted access");
});
Deno.test("a public car reads for a stranger through the publishable key, never the service client", OPTS, async () => {
  const s = service({ ...base, is_public: true });
  const r = await vehicleReader(s, { userId: ME }, CAR);
  eq([r?.tied, r?.db === s, r?.db.supabaseKey], [false, false, "sb_publishable_test"], "stranger on a public car");
});
Deno.test("a deleted car is null even to its owner; a folded one still reads", OPTS, async () => {
  const gone = { ...base, is_public: true, owner_id: ME, deleted_at: "2026-12-01T00:00:00Z" };
  eq(await vehicleReader(service(gone), { userId: ME }, CAR), null, "deleted");
  eq((await vehicleReader(service({ ...gone, merged_into_vehicle_id: OTHER }), { userId: ME }, CAR))?.tied, true, "folded");
});
Deno.test("no caller, or no such car, is null", OPTS, async () => {
  eq(await vehicleReader(service({ ...base, is_public: true }), { userId: null }, CAR), null, "no caller");
  eq(await vehicleReader(service(null), { userId: ME }, CAR), null, "no car");
});
Deno.test("a check that fails throws and never grants", OPTS, async () => {
  eq(await throws(() => vehicleReader(service(base, { carError: true }), { userId: ME }, CAR)), true, "car read");
  eq(await throws(() => vehicleReader(service({ ...base, is_public: true }, { rpcError: true }), { userId: ME }, CAR)), true, "access read");
  eq(await throws(() => vehicleIdForVin(service(null, { rpcError: true }), "X")), true, "vin lookup");
});
Deno.test("a row's words are the database's answer in one call for a stranger, whole for a tied person, and withheld when it fails", OPTS, async () => {
  // deno-lint-ignore no-explicit-any
  const db = (reply: (words: any[]) => unknown, calls: unknown[] = []): any => ({ calls, rpc: (name: string, a: any) => {
    calls.push([name, ...a.p_items.map((i: RowWords) => `${i.relation} ${i.id}`)]);
    const r = reply(a.p_items.map((i: RowWords) => i.words));
    return Promise.resolve(r === "down" ? { data: null, error: { message: "down" } } : { data: r, error: null });
  } });
  const rows = [{ id: "1", structured_data: { note: "call me" } }, { id: "2", structured_data: null }, { id: "3", structured_data: { vin: "x" } }];
  const good = db((items) => items.map((i) => i && { ...i, seen: true }));
  eq(await rowsForReader(good, { db: good, tied: true }, rows), rows, "tied");
  eq(good.calls, [], "a tied person's rows make no call");
  eq((await rowsForReader(good, { db: good, tied: false }, rows)).map((r) => [r.id, r.structured_data]), [["1", { note: "call me", seen: true }], ["2", null], ["3", { vin: "x", seen: true }]], "stranger");
  eq(good.calls, [["public_words_read", "vehicle_observations 1", "vehicle_observations 2", "vehicle_observations 3"]], "one call names every row");
  for (const bad of ["down", null, [{}]]) {
    const s = db(() => bad);
    eq((await rowsForReader(s, { db: s, tied: false }, rows)).map((r) => r.structured_data), [null, null, null], "withheld");
  }
  const text = [{ words: "call me", relation: "vehicles", id: CAR }, { words: undefined, relation: "comment_discoveries" }];
  eq(await wordsForReader(good, { db: good, tied: true }, text), ["call me", null], "a tied person reads the text");
  eq(await wordsForReader(db(() => ["masked", null]), { db: good, tied: false }, text), ["masked", null], "a stranger reads the answer");
  const none = db(() => "down");
  eq(await wordsForReader(none, { db: none, tied: false }, [{ words: null, relation: "vehicles" }]), [null], "no words");
  eq(none.calls, [], "no words, no call");
  eq(await rowsForReader(good, { db: good, tied: false }, null), [], "no rows");
});

Deno.test("a caller's own closed rows: asked for by their account alone, not for an agent, a tied person or the service", OPTS, async () => {
  type Row = { id: string };
  const asked: string[] = [];
  const answer = (rows: Row[], error: { message: string } | null = null) => Promise.resolve({ data: error ? null : rows, error });
  // deno-lint-ignore no-explicit-any
  const visitor = (open: Row[], error?: { message: string }): any => ({ from: () => ({ select: () => ({ in: (_: string, ids: string[]) => { asked.push(`open ${ids}`); return answer(open, error); } }) }) });
  const query = (mine: Row[], error?: { message: string }) => () => ({ eq: (column: string, who: string) => { asked.push(`${column} ${who}`); return { order: () => ({ range: () => answer(mine, error) }) }; } });
  const read = (userId: string | null, tied: boolean, mine: Row[], open: Row[] = []) => ownClosedRows<Row>({}, { db: visitor(open), tied }, { userId }, query(mine));

  eq(await read(ME, false, [{ id: "a" }, { id: "b" }], [{ id: "b" }]), [{ id: "a" }], "the closed one");
  eq(asked.splice(0), [`submitted_by_user_id ${ME}`, "open a,b"], "what was asked");
  eq(await read(ME, false, []), [], "nothing sent");
  eq(asked.splice(0), [`submitted_by_user_id ${ME}`], "nothing to look up");
  for (const [who, tied] of [["agent:a1", false], ["service-role", false], [null, false], [ME, true]] as const) eq(await read(who, tied, [{ id: "a" }]), [], `${who}`);
  eq(asked, [], "no question for them");
  const down = { message: "down" };
  for (const failing of [() => ownClosedRows({}, { db: visitor([]), tied: false }, { userId: ME }, query([], down)),
    () => ownClosedRows({}, { db: visitor([], down), tied: false }, { userId: ME }, query([{ id: "a" }]))]) {
    let threw = false;
    try { await failing(); } catch { threw = true; }
    eq(threw, true, "a read that fails is not an empty one");
  }
});
