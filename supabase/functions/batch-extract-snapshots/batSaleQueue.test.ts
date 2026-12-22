import { drainBatSaleQueue } from "./batSaleQueue.ts";
const assert = (ok: unknown) => { if (!ok) throw new Error("assertion failed"); };
const uuid = (n: number) => `11111111-1111-4111-8111-${String(n).padStart(12, "0")}`;
const rows = (n: number) => Array.from({ length: n }, (_, i) => ({
  id: uuid(i), source_snapshot_id: uuid(i + 100), source_vehicle_id: uuid(i + 200),
}));
const input = { mode: "source_sale_qualification", use_source_queue: true,
  qualification_version: "v1", dry_run: false, batch_size: 40 };
async function run(body: Record<string, unknown>, work: unknown, options: {
  legacy?: boolean; completionRejected?: boolean; badAck?: boolean; aborted?: boolean;
  completionThrows?: boolean; rejectFirst?: boolean; onAdmit?: (snapshotId: string) => Promise<void>;
  rejectTail?: boolean; readFailed?: boolean; rejectSecond?: boolean;
} = {}) {
  const calls: { name: string; args: any }[] = [], selectors: any[] = [];
  const db = { rpc(name: string, args: any) {
    calls.push({ name, args });return { abortSignal() {
     if(name === "finish_bat_sale_snapshot" && options.completionThrows)return Promise.reject(new Error("offline finish unavailable"));
     if (options.rejectTail && args.p_reason === "batch_budget_deferred") return Promise.resolve({ data: true, error: "timeout" });
     if (options.rejectSecond && args.p_id === uuid(1)) return Promise.resolve({ data: false, error: null });
     return Promise.resolve({
      data: name === "claim_bat_sale_snapshots" ? work : !options.completionRejected && !(options.rejectFirst && args.p_id === uuid(0)), error: null,
    }); } };
  } };
  const abort = new AbortController();if (options.aborted) abort.abort();
  const request = new Request("https://db.test/ingest-observation", { method: "POST",
    headers: { Authorization: "Bearer service-test" }, signal: abort.signal });
  const canonical = { request, admit: async (req: Request) => {
    assert(req.headers.get("authorization") === "Bearer service-test");
    const selector = await req.json();selectors.push(selector);
    await options.onAdmit?.(selector.snapshot_id);
    if (options.readFailed) return Response.json({
      reason: selector.snapshot_id === uuid(100) ? "snapshot_read_failed" : "current_sourced_sale_unknown",
    }, { status: 422 });
    return Response.json({ success: true, dry_run: false, model_calls: 0, writes: 1,
      observation_id: options.badAck ? "bad" : uuid(999), receipt: {
        method: "protected_archived_sale_observation_v1", snapshot_id: selector.snapshot_id,
        vehicle_id: selector.vehicle_id,
      } });
  } };
  const response = await drainBatSaleQueue(db, body, options.legacy ? undefined : canonical);
  return { status: response.status, body: await response.json(), calls, selectors };
}
Deno.test("canonical40 source claims reuse the exact protected leaf and verify every persisted completion", async () => {
  const r = await run(input, rows(40));assert(r.status === 200 && r.body.claimed === 40);
  assert(r.body.stored === 40 && r.body.writes === 40 && r.body.model_calls === 0);
  assert(r.body.retries === 0 && r.body.completion_failures === 0 && r.calls.length === 41);
  r.selectors.forEach((s, i) => assert(JSON.stringify(s) === JSON.stringify({
    mode: input.mode, qualification_version: "v1", dry_run: false,
    vehicle_id: rows(40)[i].source_vehicle_id, snapshot_id: rows(40)[i].source_snapshot_id,
  })));
});
Deno.test("canonical input remains source-only; legacy outer request ceiling stays20", async () => {
  for (const patch of [{ batch_size: 121 }, { batch_size: null }, { batch_size: 0 }, { batch_size: 1.5 },
    { dry_run: true }, { use_source_queue: false }, { mode: "other" }, { observations: [] },
    { snapshot_id: uuid(100) }, { qualification_version: "episode_v2" }, { force: true }]) {
    const r = await run({ ...input, ...patch }, []);assert(r.status === 400 && r.calls.length === 0);
  }
  const legacy = await run({ ...input, batch_size: 21 }, [], { legacy: true });
  assert(legacy.status === 400 && legacy.calls.length === 0);
  const { batch_size: _limit, ...defaultInput } = input;
  const defaultResult = await run(defaultInput, []);
  assert(defaultResult.status === 200 && defaultResult.calls[0].args.p_limit === 20);
});
Deno.test("overclaimed and duplicate leased work cannot enter canonical intake", async () => {
  for (const work of [rows(41), [rows(1)[0], rows(1)[0]]]) {
    const r = await run(input, work);assert(r.status === 503 && r.selectors.length === 0 && r.calls.length === 1);
  }
});
Deno.test("invalid record acknowledgement and failed custody never count verified new writes", async () => {
  const malformed = await run(input, rows(2), { badAck: true });
  assert(malformed.body.writes === 0 && malformed.body.retries === 2);
  const failed = await run(input, rows(20), { completionRejected: true });
  assert(failed.status === 503 && failed.body.writes === 0 && failed.body.writes_reported === 2);
  assert(failed.body.completion_failures === 2 && failed.selectors.length === 2);
});
Deno.test("canonical120 overlaps exactly two records and settles120 ordered protected completions", async () => {
  let active=0, maximum=0;
  const r=await run({...input,batch_size:120},rows(120),{onAdmit:async()=>{
    active++;maximum=Math.max(maximum,active);await Promise.resolve();active--;
  }});
  assert(maximum===2 && active===0 && r.body.record_concurrency===2);
  assert(r.status===200 && r.body.stored===120 && r.body.writes===120 && r.calls.length===121);
  assert(r.body.completion_failures===0 && r.body.results.every((v:any,i:number)=>v.id===uuid(i)));
});
Deno.test("failed completion stops new admissions, verifies the other result and refunds only unstarted leases", async()=>{
  const r=await run({...input,batch_size:120},rows(120),{rejectFirst:true});
  assert(r.status===503 && !r.body.success && r.selectors.length===2 && r.calls.length===121);
  assert(r.body.completion_failures===1 && r.body.writes_reported===2 && r.body.writes===1 && r.body.stored===1);
  assert(r.body.results[0].status==='completion_unverified' && r.body.results[1].status==='done');
  assert(r.body.retries === 118 && r.body.unattempted_finishes === 0);
  assert(r.calls.slice(3).every(({name, args}, i) => name === "finish_bat_sale_snapshot"
    && args.p_id === uuid(i + 2) && args.p_worker === r.calls[0].args.p_worker
    && args.p_status === "retry" && args.p_observation === null && args.p_reason === "batch_budget_deferred"));
  assert(r.body.results.every((v: any, i: number) => v.id === uuid(i)));
});
Deno.test("snapshot read failure and unverified refusal leave only the untouched tail eligible for refund", async () => {
  const r = await run({ ...input, batch_size: 120 }, rows(120), { readFailed: true, rejectSecond: true,
    onAdmit: async id => { if (id === uuid(100)) await new Promise(resolve => setTimeout(resolve, 0)); } });
  assert(r.status === 503 && r.selectors.length === 2 && r.body.completion_failures === 1);
  assert(r.body.stored === 0 && r.body.refused === 0 && r.body.writes_reported === 0 && r.body.writes === 0);
  assert(r.body.retries === 119 && r.body.results[0].reason === "snapshot_read_failed");
  assert(r.body.results[1].status === "completion_unverified");
  assert(r.body.results.slice(2).every((v: any) => v.status === "retry" && v.reason === "batch_budget_deferred"));
});
Deno.test("a third admission already in flight when the second finish fails cannot be refunded", async () => {
  const r = await run(input, rows(20), { rejectSecond: true });
  assert(r.selectors.length === 3 && r.body.stored === 2 && r.body.retries === 17);
  assert(r.body.results[2].status === "done" && r.body.results[3].reason === "batch_budget_deferred");
  assert(new Set(r.calls.slice(1).map(c => c.args.p_id)).size === 20 && r.calls.length === 21);
});
Deno.test("refund stops after a single miss, including a transport error with data=true", async () => {
  const r = await run(input, rows(20), { rejectFirst: true, rejectTail: true });
  assert(r.status === 503 && r.calls.length === 4 && r.selectors.length === 2);
  assert(r.body.completion_failures === 2 && r.body.unattempted_finishes === 17 && r.body.retries === 0);
  assert(r.body.results[2].status === "completion_unverified" && r.body.results[2].id === uuid(2));
  const aborted = await run(input, rows(20), { aborted: true, rejectFirst: true });
  assert(aborted.calls.length === 3 && aborted.selectors.length === 0 && aborted.body.unattempted_finishes === 18);
});
Deno.test("no refund requests after the completion budget or for an invalid lease id", async () => {
  const invalid = rows(20);
  invalid[2].id = "invalid";
  const r = await run(input, invalid, { rejectFirst: true });
  assert(r.calls.length === 3 && r.body.unattempted_finishes === 18);
  const original = Date.now;
  let time = 0;
  Date.now = () => time;
  try {
    const late = await run(input, rows(20), { rejectFirst: true, onAdmit: async () => { time = 55000; } });
    assert(late.calls.length === 3 && late.body.completion_failures === 1 && late.body.unattempted_finishes === 18);
  } finally { Date.now = original; }
});
Deno.test("thrown finish requests are settled and never escape or become verified writes",async()=>{
  const r=await run(input,rows(20),{completionThrows:true});
  assert(r.status===503 && r.selectors.length===2 && r.body.completion_failures===2);
  assert(r.body.writes===0 && r.body.writes_reported===2);
  assert(r.calls.length === 3 && r.body.unattempted_finishes === 18);
});
Deno.test("cancelled canonical request preserves unstarted budget deferrals without source reads", async () => {
  const r = await run(input, rows(40), { aborted: true });
  assert(r.status === 200 && r.selectors.length === 0 && r.body.writes === 0);
  assert(r.body.results.every((x: any) => x.reason === "batch_budget_deferred"));
  assert(r.calls.slice(1).every(c => c.args.p_reason === "batch_budget_deferred"));
});
Deno.test("same40s stop-new-record boundary defers the rest of a40-item batch", async () => {
  const original = Date.now;let calls = 0;Date.now = () => calls++ < 20 ? 0 : 41000;
  try {
    const r = await run(input, rows(40));
    assert(r.body.stored > 0 && r.body.stored < 40 && r.body.completion_failures === 0);
    const deferred = r.body.results.filter((x: any) => x.reason === "batch_budget_deferred").length;
    assert(deferred > 0 && deferred + r.body.stored === 40);
  } finally { Date.now = original; }
});
