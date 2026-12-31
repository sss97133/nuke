import { drainRetainedListingProperties, RETAINED_LISTING_DRAIN_MODE, RETAINED_LISTING_DRAIN_ROUNDS, RetainedBatchLookups } from "./retainedListingDrain.ts";
const assert = (ok: unknown) => { if (!ok) throw new Error("assertion failed"); };
const source = "11111111-1111-4111-8111-111111111111", interior = "514cacd3-82b4-4330-b3df-e292612ee718";
const rows = (n: number) => Array.from({ length: n }, (_, i) => ({
  source_observation_id: `11111111-1111-4111-8111-${String(i).padStart(12, "0")}`,
  property_id: interior, mode: "retained_listing_interior_color_v1",
}));
const request = (signal?: AbortSignal) => new Request("https://db.test/functions/v1/ingest-observation", {
  method: "POST", headers: { Authorization: "Bearer test-key" }, signal,
});
/** later: what the second and following claims return (default: nothing left). */
async function run(input: Record<string, unknown>, claimed: unknown, scenario = "new", signal?: AbortSignal, later: unknown[] = []) {
  const calls: { name: string; args: any }[] = [], selectors: any[] = [];
  let claims = 0;
  const db = { rpc(name: string, args: any) {
    calls.push({ name, args });
    return { abortSignal() {
      if (name === "claim_retained_listing_properties") {
        const data = claims++ === 0 ? claimed : later.shift() ?? [];
        return Promise.resolve({ data, error: scenario === "claim_error" || data === "error" ? {} : null });
      }
      assert(name === "finish_retained_listing_properties" && args.p_items.length >= 1 && args.p_items.length <= 20);
      if (scenario === "completion_throw") throw Error("private RPC detail");
      if (scenario === "completion_error" && args.p_items[0].status === "done") {
        return Promise.resolve({ data: null, error: { message: "private RPC error" } });
      }
      return Promise.resolve({ error: null, data: args.p_items.map((item: any, i: number) =>
        scenario === "item_error" && i === 1 && item.status === "done" ? null
          : !(["bad_custody","retry_refused"].includes(scenario) && item.status === "done") && scenario !== "retry_refused") }); } };
  } };
  const response = await drainRetainedListingProperties(request(signal), input, db, async req => {
    assert(req.headers.get("authorization") === "Bearer test-key");
    selectors.push(await req.json());
    if (scenario === "throw") throw new Error("private provider detail");
    if (scenario === "malformed") return new Response("private malformed response");
    if (scenario === "missing_receipt") return new Response(JSON.stringify({ success: true }));
    const status = scenario === "refused" ? 400 : scenario === "error" ? 503 : 200;
    return new Response(JSON.stringify(status === 200 ? { success: true,
      observation_id: source, duplicate: scenario === "duplicate" } :
      { error: scenario === "refused" ? "Retained source ineligible" : "private source error" }), { status });
  });
  return { response, body: await response.json(), calls, selectors };
}
const input = { mode: RETAINED_LISTING_DRAIN_MODE, batch_size: 60 };
Deno.test("powertrain replay drains all four exact existing property selectors", async () => {
  const properties = [
    ["c0f743ae-dc94-4dfd-98ef-514b76f74a9b", "engine_configuration"],
    ["66b2f1f6-b714-4ac0-85b6-60ba89529c1a", "engine_displacement_l"],
    ["235aed17-9bd3-4886-90be-9b1a8e2d1844", "transmission_type"],
    ["32b51f19-e5cf-4f67-81d9-96c2d30885a1", "drivetrain_layout"],
  ];
  const work = properties.map(([property_id, key]) => ({ source_observation_id: source,
    property_id, mode: `retained_listing_${key}_v1` }));
  const r = await run(input, work);
  assert(r.body.stored === 4 && r.body.writes === 4 && r.body.completion_failures === 0);
  assert(r.selectors.every((s, i) => s.mode === work[i].mode && s.source_observation_id === source));
  for (const row of work) {
    const invalid = await run(input, [{ ...row, mode: "retained_listing_interior_color_v1" }]);
    assert(invalid.response.status === 503 && invalid.selectors.length === 0);
  }
});
Deno.test("listing drain refuses arbitrary input before claim", async () => {
  for (const patch of [{ batch_size: 121 }, { batch_size: 0 }, { batch_size: null }, { batch_size: 1.5 },
    { observations: [] }, { source_observation_id: source }, { dry_run: false }]) {
    const r = await run({ ...input, ...patch }, []);assert(r.response.status === 400 && r.calls.length === 0);
  }
});
Deno.test("drain dispatches only the exact registered VIN label key",async()=>{
 const work={source_observation_id:source,property_id:"9fc93dd3-3639-439a-8eed-3e9a0f846334",mode:"retained_listing_vin_v1"};
 const r=await run(input,[work]);assert(r.body.stored===1 && r.body.writes===1 && r.selectors[0].mode===work.mode);
 const forged=await run(input,[{...work,mode:"retained_vin_reference_v1"}]);assert(forged.response.status===503 && forged.selectors.length===0);
});
Deno.test("sixty claims use exact existing selectors and require verified completion", async () => {
  const r = await run(input, rows(60));assert(r.body.writes === 60 && r.body.stored === 60 && r.body.retries === 0);
  assert(r.calls.length === 1 + 3 && r.selectors.length === 60);
  assert(new Set(r.calls.slice(1).flatMap(c => c.args.p_items.map((i: any) => i.source))).size === 60);
  assert(r.body.model_calls === 0 && r.body.provider_calls === 0);
  r.selectors.forEach((s, i) => assert(JSON.stringify(s) === JSON.stringify({
    mode: rows(60)[i].mode, source_observation_id: rows(60)[i].source_observation_id })));
});
Deno.test("duplicate acknowledges custody without counting new writes", async () => {
  const r = await run(input, rows(2), "duplicate");assert(r.body.stored === 2 && r.body.duplicates === 2 && r.body.writes === 0);
});
Deno.test("120 claims retain exact selectors, verified custody and zero inference", async () => {
  const r = await run({ ...input, batch_size: 120 }, rows(120));
  assert(r.body.claimed === 120 && r.body.stored === 120 && r.body.writes === 120);
  assert(r.calls.length === 1 + 6 + 1 && r.selectors.length === 120 && r.body.completion_failures === 0);
  assert(r.body.model_calls === 0 && r.body.provider_calls === 0);
  r.selectors.forEach((s, i) => assert(JSON.stringify(s) === JSON.stringify({
    mode: rows(120)[i].mode, source_observation_id: rows(120)[i].source_observation_id })));
});
Deno.test("admissions overlap by at most two and completion stays source-bound", async () => {
  let active = 0, peak = 0;
  const admitted = new Set<string>(), finished = new Set<string>();
  const work = rows(12);
  const db = { rpc(name: string, args: any) { return { abortSignal() {
    if (name === "claim_retained_listing_properties") return Promise.resolve({ data: work, error: null });
    for (const item of args.p_items) {
      assert(admitted.has(item.source) && !finished.has(item.source));
      assert(item.status === "done" && item.result === item.source);
      finished.add(item.source);
    }
    return Promise.resolve({ data: args.p_items.map(() => true), error: null });
  } }; } };
  const response = await drainRetainedListingProperties(request(), input, db, async req => {
    const selector = await req.json();
    active++;peak = Math.max(peak, active);
    await new Promise(resolve => setTimeout(resolve, 5));
    active--;admitted.add(selector.source_observation_id);
    return new Response(JSON.stringify({ success: true, observation_id: selector.source_observation_id, duplicate: false }));
  });
  const receipt = await response.json();
  assert(peak === 2 && active === 0 && finished.size === 12 && receipt.writes === 12);
  assert(receipt.completion_failures === 0 && receipt.model_calls === 0 && receipt.provider_calls === 0);
});
Deno.test("120-cap drain still defers unstarted records at the existing35s boundary", async () => {
  const original = Date.now;let calls = 0;
  Date.now = () => calls++ < 100 ? 0 : 36000;
  try {
    const r = await run({ ...input, batch_size: 120 }, rows(120));
    assert(r.body.stored > 0 && r.body.deferred > 0 && r.body.stored + r.body.deferred === 120);
    assert(r.body.completion_failures === 0 && r.calls.length === 1 + 6);
  } finally { Date.now = original; }
});
const others = (n: number) => rows(n).map(row => ({ ...row, source_observation_id: row.source_observation_id.replace("-8111-", "-9111-") }));
const full = { ...input, batch_size: 120 };
Deno.test("a clean full scheduled batch takes one more claim, and never a third", async () => {
  assert(RETAINED_LISTING_DRAIN_ROUNDS === 2);
  const r = await run(full, rows(120), "new", undefined, [others(120), rows(120)]);
  assert(r.body.success && r.body.rounds === 2 && r.body.claimed === 240 && r.body.writes === 240);
  const claims = r.calls.filter(c => c.name === "claim_retained_listing_properties");
  assert(claims.length === 2 && claims.every(c => c.args.p_limit === 120 && c.args.p_worker === claims[0].args.p_worker));
  // The first claim is completed before the second is taken, so at most 120 leases are ever held.
  assert(r.calls.findIndex((c, i) => i > 0 && c.name === claims[1].name) === 7 && r.calls.length === 2 + 12);
});
Deno.test("no second claim after a short batch, a smaller requested batch, or any failure", async () => {
  for (const [body, work, scenario] of [[full, rows(119), "new"], [input, rows(60), "new"],
    [full, rows(120), "error"], [full, rows(120), "bad_custody"], [full, rows(120), "completion_error"]] as const) {
    const r = await run(body, work, scenario, undefined, [others(120)]);
    assert(r.body.rounds === 1 && r.calls.filter(c => c.name === "claim_retained_listing_properties").length === 1);
  }
});
Deno.test("no second claim when a round as long as the first would pass the 35s boundary", async () => {
  const original = Date.now;let elapsed = 0;
  Date.now = () => elapsed;
  let claims = 0;
  const db = { rpc: (name: string, args: any) => ({ abortSignal: () => {
    if (name === "claim_retained_listing_properties") { claims++;return Promise.resolve({ data: rows(120), error: null }); }
    return Promise.resolve({ data: args.p_items.map(() => true), error: null });
  } }) };
  try {
    const response = await drainRetainedListingProperties(request(), full, db, async () => {
      elapsed += 150;
      return Response.json({ success: true, observation_id: source, duplicate: false });
    });
    assert((await response.json()).stored === 120 && elapsed === 18000 && claims === 1);
  } finally { Date.now = original; }
});
Deno.test("a failed or repeated second claim keeps the first round's counts and is not healthy", async () => {
  for (const [second, error] of [["error", "listing_work_unavailable"], [rows(120), "invalid_claimed_listing_work"]]) {
    const r = await run(full, rows(120), "new", undefined, [second]);
    assert(r.body.success === false && r.body.error === error && r.body.writes === 120 && r.selectors.length === 120);
  }
});
Deno.test("one errored completion in a batch retries only that item", async () => {
  const r = await run(input, rows(3), "item_error");
  assert(r.body.stored === 2 && r.body.retries === 1 && r.body.completion_failures === 1 && r.body.failure_stages.completion_rpc === 1);
  assert(r.calls.length === 3 && r.calls[2].args.p_items.length === 1 &&
    r.calls[2].args.p_items[0].source === r.calls[1].args.p_items[1].source);
});
Deno.test("malformed, duplicate, overclaimed and wrong-property server work is refused", async () => {
  for (const work of [rows(61), [rows(1)[0], rows(1)[0]], [{ ...rows(1)[0], mode: "invented" }],
    [{ ...rows(1)[0], property_id: source }], [{ ...rows(1)[0], source_observation_id: "invalid" }]]) {
    const r = await run(input, work);assert(r.response.status === 503 && r.selectors.length === 0 && r.calls.length === 1);
  }
});
Deno.test("canonical refusal and transient errors retain distinct work states and sanitized output", async () => {
  const refusal = await run(input, rows(1), "refused");assert(refusal.body.refused === 1 && refusal.calls[1].args.p_items[0].status === "refused");
  for (const scenario of ["error", "throw"]) {
    const r = await run(input, rows(1), scenario);assert(r.body.retries === 1 && r.body.writes === 0);
    assert(r.calls[1].args.p_items[0].status === "retry" && !JSON.stringify(r.body).includes("private"));
  }
});
Deno.test("false persisted-result CAS cannot count writes or done", async () => {
  const r = await run(input, rows(1), "bad_custody");assert(r.body.stored === 0 && r.body.writes === 0 && r.body.completion_failures === 1);
  assert(r.body.retries === 1 && r.calls[2].args.p_items[0].status === "retry" && r.calls[2].args.p_items[0].result === null);
});
Deno.test("failure feedback distinguishes admission from persisted custody without exposing source details or changing retry states", async () => {
  for (const [scenario,stage] of [["error","admission_http"],["throw","admission_exception"],
    ["malformed","admission_exception"],["missing_receipt","admission_receipt"],
    ["bad_custody","completion_custody"],["completion_error","completion_rpc"],
    ["completion_throw","completion_exception"],["retry_refused","completion_custody"]]) {
    const r=await run(input,rows(1),scenario);
    assert(r.body.stored===0 && r.body.writes===0 && r.body.failure_stages[stage]===1);
    assert(!JSON.stringify(r.body).includes("private") && r.body.model_calls===0 && r.body.provider_calls===0);
    if (stage.startsWith("admission")) assert(r.calls[1].args.p_items[0].status==="retry" && r.body.retries===1);
    else if (scenario!=="completion_throw") {
      assert(r.calls[1].args.p_items[0].status==="done" && r.calls[2].args.p_items[0].status==="retry" && r.calls[2].args.p_items[0].result===null);
      assert(r.body.retries===(scenario==="retry_refused"?0:1));
    }
    assert(r.body.failure_stages.completion_retry===(scenario==="retry_refused"?1:0));
    assert(JSON.stringify(r.body.admission_http_statuses)===(scenario==="error"?'\u007b"503":1\u007d':'\u007b\u007d'));
  }
  for(const scenario of ["new","duplicate","refused"]){
    const r=await run(input,rows(1),scenario);
    assert(Object.values(r.body.failure_stages).every(n=>n===0));
  }
});
Deno.test("aborted and elapsed-budget records defer before admission", async () => {
  const c = new AbortController();c.abort();
  const r = await run(input, rows(2), "new", c.signal);assert(r.body.deferred === 2 && r.selectors.length === 0);
  const original = Date.now;let calls = 0;
  Date.now = () => calls++ < 2 ? 0 : 36000;
  try { const b = await run(input, rows(2));assert(b.body.deferred === 2 && b.selectors.length === 0); }
  finally { Date.now = original; }
});
Deno.test("elapsed completion budget is reported without an RPC or an unproved completion", async()=>{
  const original=Date.now;let elapsed=0;
  Date.now=()=>elapsed;
  const calls:string[]=[];
  const db={rpc(name:string){calls.push(name);return {abortSignal(){return Promise.resolve({data:rows(1),error:null});}};}};
  try{
    const response=await drainRetainedListingProperties(request(),input,db,async()=>{
      elapsed=56000;
      return new Response(JSON.stringify({success:true,observation_id:source,duplicate:false}));
    });
    const body=await response.json();
    assert(body.success===false && body.stored===0 && body.writes===0 && body.completion_failures===1);
    assert(body.failure_stages.completion_budget===1 && calls.length===1 && calls[0]==="claim_retained_listing_properties");
  }finally{Date.now=original;}
});
Deno.test("claim failure is unavailable rather than healthy empty", async () => {
  const r = await run(input, [], "claim_error");assert(r.response.status === 503 && r.selectors.length === 0);
});

Deno.test("batch inputs omit failures and stop retaining rows at the byte/entry bounds",()=>{
 const lookups=new RetainedBatchLookups();
 lookups.remember("missing",{data:null,error:null});lookups.remember("error",{data:{id:source},error:{}});
 assert(lookups.get("missing")===undefined && lookups.get("error")===undefined);
 lookups.remember("oversize",{data:"x".repeat(4*1024*1024),error:null});assert(lookups.get("oversize")===undefined);
 for(let i=0;i<257;i++)lookups.remember(`row:${i}`,{data:{id:i},error:null});
 assert(lookups.get("row:255").data.id===255 && lookups.get("row:256")===undefined);
 assert(new RetainedBatchLookups().get("row:0")===undefined);
});

Deno.test("overlapping input reads share work but only qualified results are retained", async () => {
 const lookups = new RetainedBatchLookups();let reads = 0;
 let release!: (value: any) => void;
 const result = { data: { id: source }, error: null };
 const load = () => { reads++;return new Promise(resolve => { release = resolve; }); };
 const first = lookups.read("parent", load), second = lookups.read("parent", load);
 const unrelated = await lookups.read("different-parent", async () => ({ data: { id: interior }, error: null }));
 assert(reads === 1 && unrelated.data.id === interior);
 release(result);
 assert((await first) === result && (await second) === result);
 assert(lookups.get("parent") === undefined); // Reading alone is not qualification.
 lookups.remember("parent", result);
 assert(await lookups.read("parent", load) === result && reads === 1);
 assert(JSON.stringify(lookups.stats()) === JSON.stringify({ reads_started: 2, cache_hits: 1, in_flight_shares: 1 }));
 assert(new RetainedBatchLookups().get("parent") === undefined);
});

Deno.test("missing, failed, cancelled and thrown shared reads can be retried", async () => {
 for (const result of [{ data: null, error: null }, { data: null, error: { message: "private failure" } }]) {
  const lookups = new RetainedBatchLookups();let reads = 0;
  const load = async () => { reads++;return result; };
  await Promise.all([lookups.read("parent", load), lookups.read("parent", load)]);
  lookups.remember("parent", result);
  await lookups.read("parent", load);
  assert(reads === 2 && lookups.get("parent") === undefined);
 }
 for (const synchronous of [true, false]) {
  const lookups = new RetainedBatchLookups();
  const controller = new AbortController();
  const load = () => {
   if (synchronous) throw new Error("private failure");
   return new Promise((_resolve, reject) => controller.signal.addEventListener("abort", () => reject(controller.signal.reason), { once: true }));
  };
  const pending = Promise.allSettled([lookups.read("parent", load), lookups.read("parent", load)]);
  await Promise.resolve();controller.abort();
  assert((await pending).every(result => result.status === "rejected"));
  assert((await lookups.read("parent", async () => ({ data: { id: source }, error: null }))).data.id === source);
  assert(lookups.stats().reads_started === 2 && lookups.stats().in_flight_shares === 1);
 }
});
