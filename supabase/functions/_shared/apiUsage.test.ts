// Run: deno test --node-modules-dir=none --allow-env supabase/functions/_shared/apiUsage.test.ts
// A call made with a key is reported once, on the row the limiter opened, whatever path the function left by. The
// database half of the contract (which rows open, what finishing one may change) is supabase/sql/test_api_usage_per_call.sql.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { authenticateRequest, logApiUsage, noteUsage, reportUsage } from "./apiUsage.ts";

const PERSON = "10000000-0000-4000-8000-000000000001";
const ROW = "20000000-0000-4000-8000-000000000002";
type Call = { fn: string; args: Record<string, unknown> };

/** A stand-in client: the limiter's answer is given, and what was asked of the database is recorded. */
function database(answer: Record<string, unknown> | null, finish: () => unknown = () => ({ data: true, error: null })) {
  const calls: Call[] = [], rows: Array<Record<string, unknown>> = [];
  return {
    calls, rows,
    finished: () => calls.filter((c) => c.fn === "finish_api_usage").map((c) => c.args),
    auth: { getUser: (token: string) => Promise.resolve(token === "person" ? { data: { user: { id: PERSON } }, error: null } : { data: { user: null }, error: {} }) },
    rpc(fn: string, args: Record<string, unknown>) {
      calls.push({ fn, args });
      if (fn === "check_api_key_rate_limit") return Promise.resolve({ data: answer, error: null });
      if (fn === "finish_api_usage") return Promise.resolve(finish());
      return Promise.resolve({ data: 1, error: null });
    },
    from: (table: string) => ({ insert: (row: Record<string, unknown>) => { rows.push({ table, ...row }); return Promise.resolve({ error: null }); } }),
  };
}
const ALLOWED = { allowed: true, remaining: 9, scopes: ["read"], user_id: PERSON, usage_id: ROW, agent: "claude" };
const keyed = () => new Request("https://example.invalid/", { headers: { "X-API-Key": "nk_live_test" } });

Deno.test("a call with a key is finished once, with its outcome, what it did and how long it took", async () => {
  const db = database(ALLOWED);
  const res = await reportUsage(async (req) => {
    const auth = await authenticateRequest(req, db, { endpoint: "vehicles" });
    assertEquals([auth.userId, auth.agent, auth.scopes], [PERSON, "claude", ["read"]]);
    await logApiUsage(req, db, auth.userId!, "vehicles", "create", "car-1");
    return new Response("made", { status: 201 });
  })(keyed());
  assertEquals([res.status, await res.text()], [201, "made"]);
  const [row, ...more] = db.finished();
  assertEquals(more.length, 0);
  assert(typeof row.p_ms === "number" && row.p_ms >= 0);
  assertEquals({ ...row, p_ms: 0 }, {
    p_usage_id: ROW, p_outcome: "done", p_action: "create", p_resource_id: "car-1",
    p_unit: null, p_units: null, p_units_done: null, p_model: null, p_ms: 0,
  });
  assertEquals(db.rows, [], "the call was written a second time");
});

Deno.test("a refusal after the limiter, an error answer and a thrown error are all reported as failed", async () => {
  const scopes = database(ALLOWED);
  const refused = await reportUsage(async (req) => {
    const auth = await authenticateRequest(req, scopes, { endpoint: "vehicles", requiredScopes: ["write"] });
    assertEquals(auth.status, 403);
    return new Response(null, { status: auth.status });
  })(keyed());
  assertEquals([refused.status, scopes.finished().map((r) => r.p_outcome)], [403, ["failed"]]);

  const thrown = database(ALLOWED);
  let message = "";
  await reportUsage(async (req) => {
    await authenticateRequest(req, thrown, { endpoint: "vehicles" });
    throw new Error("boom");
  })(keyed()).catch((e) => { message = e.message; });
  assertEquals([message, thrown.finished().map((r) => r.p_outcome)], ["boom", ["failed"]], "the error was swallowed or not reported");
});

Deno.test("notes say what the status does not, and the last word wins", async () => {
  const db = database(ALLOWED);
  await reportUsage(async (req) => {
    await authenticateRequest(req, db, { endpoint: "vision" });
    noteUsage(req, { action: "batch", unit: "photo", units: 20, unitsDone: 0, model: "yono" });
    noteUsage(req, { unitsDone: 18 });
    return new Response("{}");
  })(keyed());
  const [row] = db.finished();
  assertEquals([row.p_outcome, row.p_action, row.p_unit, row.p_units, row.p_units_done, row.p_model], ["done", "batch", "photo", 20, 18, "yono"]);

  const rpc = database(ALLOWED);
  await reportUsage(async (req) => {
    await authenticateRequest(req, rpc, { endpoint: "x" });
    noteUsage(req, { outcome: "failed" });
    return new Response("{}"); // a JSON-RPC error travels in a 200
  })(keyed());
  assertEquals(rpc.finished().map((r) => r.p_outcome), ["failed"]);
});

Deno.test("two requests served together keep their own rows", async () => {
  const serve = (usage: string, wait: number) => {
    const db = database({ ...ALLOWED, usage_id: usage });
    return reportUsage(async (req) => {
      await authenticateRequest(req, db, { endpoint: "vehicles" });
      await new Promise((done) => setTimeout(done, wait));
      noteUsage(req, { action: usage });
      return new Response(null);
    })(keyed()).then(() => db.finished().map((r) => [r.p_usage_id, r.p_action]));
  };
  assertEquals(await Promise.all([serve("row-a", 15), serve("row-b", 1)]), [[["row-a", "row-a"]], [["row-b", "row-b"]]]);
});

Deno.test("no key, no row to finish: a person's request is written as before, the service key's is not written", async () => {
  const person = database(null);
  await reportUsage(async (req) => {
    const auth = await authenticateRequest(req, person, { endpoint: "search" });
    assertEquals([auth.userId, auth.agent], [PERSON, undefined]);
    noteUsage(req, { outcome: "failed" });
    await logApiUsage(req, person, auth.userId!, "search", "query");
    return new Response("[]");
  })(new Request("https://example.invalid/", { headers: { Authorization: "Bearer person" } }));
  assertEquals(person.finished(), []);
  assertEquals(person.rows.map((r) => [r.table, r.user_id, r.resource, r.action]), [["api_usage_logs", PERSON, "search", "query"]]);

  const service = database(null);
  await logApiUsage(keyed(), service, "service-role", "search", "query");
  assertEquals(service.rows, []);

  const refused = database({ allowed: false, error: "key_expired" });
  const res = await reportUsage(async (req) => new Response(null, { status: (await authenticateRequest(req, refused, { endpoint: "search" })).status }))(keyed());
  assertEquals([res.status, refused.finished()], [401, []]);
});

Deno.test("a limiter that opens no row yet, and a row that cannot be finished, change nothing for the caller", async () => {
  // The functions and the migration deploy minutes apart.
  const before = database({ allowed: true, scopes: ["read"], user_id: PERSON });
  await reportUsage(async (req) => {
    const auth = await authenticateRequest(req, before, { endpoint: "search" });
    await logApiUsage(req, before, auth.userId!, "search", "query");
    return new Response("[]");
  })(keyed());
  assertEquals([before.finished().length, before.rows.length], [0, 1]);

  const warn = console.warn;
  console.warn = () => {};
  try {
    for (const finish of [() => ({ data: null, error: { message: "down" } }), () => { throw new Error("network"); }]) {
      const db = database(ALLOWED, finish);
      const res = await reportUsage(async (req) => {
        await authenticateRequest(req, db, { endpoint: "search" });
        return new Response("[]");
      })(keyed());
      assertEquals([res.status, db.finished().length], [200, 1]);
    }
  } finally {
    console.warn = warn;
  }
});

Deno.test("in the edge runtime the answer does not wait for the row", async () => {
  const held: Promise<unknown>[] = [];
  (globalThis as Record<string, unknown>).EdgeRuntime = { waitUntil: (work: Promise<unknown>) => { held.push(work); } };
  try {
    let release = () => {};
    const gate = new Promise<void>((done) => { release = done; });
    const db = database(ALLOWED, () => gate.then(() => ({ data: true, error: null })));
    const res = await reportUsage(async (req) => {
      await authenticateRequest(req, db, { endpoint: "search" });
      return new Response("first");
    })(keyed());
    assertEquals([await res.text(), held.length], ["first", 1]);
    release();
    await Promise.all(held);
  } finally {
    delete (globalThis as Record<string, unknown>).EdgeRuntime;
  }
});

// ---- Anonymous reads (public-data endpoints opt in with `anonymous`) ----
const LIMITS = { perIpPerMinute: 10, perIpPerHour: 100, allPerMinute: 50 };
/** A client whose rate_limit_increment answers `count` (or an error), recording the keys it was asked to count. */
function counter(count: number | "error") {
  const keys: string[] = [], calls: string[] = [];
  return {
    keys, calls,
    auth: { getUser: () => Promise.resolve({ data: { user: null }, error: {} }) },
    rpc(fn: string, args: Record<string, unknown>) {
      calls.push(fn);
      if (fn === "rate_limit_increment") {
        keys.push(String(args.p_key));
        return Promise.resolve(count === "error" ? { data: null, error: { message: "down" } } : { data: count, error: null });
      }
      return Promise.resolve({ data: { allowed: false, error: "invalid_key" }, error: null });
    },
  };
}
const fromIp = (headers: Record<string, string> = {}) =>
  new Request("https://example.invalid/", { headers: { "cf-connecting-ip": "203.0.113.7", ...headers } });

Deno.test("anonymous: no credential on an opted-in endpoint is let in under three counters, and checks no key", async () => {
  const db = counter(1);
  const auth = await authenticateRequest(fromIp(), db, { endpoint: "search", anonymous: LIMITS });
  assertEquals([auth.anonymous, auth.userId, auth.error], [true, null, undefined]);
  assertEquals(db.calls.includes("check_api_key_rate_limit"), false);
  assertEquals(db.keys.map((k) => k.split(":").slice(0, 2).join(":")).sort(),
    ["api-v1-anon-hour:203.0.113.7", "api-v1-search-anon-all:all", "api-v1-search-anon:203.0.113.7"]);
});

Deno.test("anonymous: the publishable key or a legacy anon JWT is no credential", async () => {
  const anonJwt = `x.${btoa(JSON.stringify({ role: "anon" })).replace(/=+$/, "")}.y`;
  for (const bearer of ["sb_publishable_example", anonJwt]) {
    const auth = await authenticateRequest(fromIp({ Authorization: `Bearer ${bearer}` }), counter(1), { endpoint: "search", anonymous: LIMITS });
    assertEquals(auth.anonymous, true, bearer);
  }
});

Deno.test("anonymous: an endpoint that does not opt in still answers 401", async () => {
  const auth = await authenticateRequest(fromIp(), counter(1), { endpoint: "vin-lookup" });
  assertEquals([auth.anonymous, auth.status], [undefined, 401]);
});

Deno.test("anonymous: a wrong key or a bad bearer is refused, never treated as anonymous", async () => {
  const wrongKey = await authenticateRequest(fromIp({ "X-API-Key": "nk_live_revoked" }), counter(1), { endpoint: "search", anonymous: LIMITS });
  assertEquals([wrongKey.anonymous, wrongKey.status], [undefined, 401]);
  const badJwt = await authenticateRequest(fromIp({ Authorization: "Bearer not.a-user.token" }), counter(1), { endpoint: "search", anonymous: LIMITS });
  assertEquals([badJwt.anonymous, badJwt.status], [undefined, 401]);
});

Deno.test("anonymous: over a counter is 429 with Retry-After; a counter that cannot be read is 503 (fails closed)", async () => {
  const over = await authenticateRequest(fromIp(), counter(51), { endpoint: "search", anonymous: LIMITS });
  assertEquals([over.anonymous, over.status, typeof over.headers?.["Retry-After"]], [undefined, 429, "string"]);
  const down = await authenticateRequest(fromIp(), counter("error"), { endpoint: "search", anonymous: LIMITS });
  assertEquals([down.anonymous, down.status], [undefined, 503]);
});

Deno.test("a key's id is kept beside the caller", async () => {
  const db = database({ ...ALLOWED, key_id: "30000000-0000-4000-8000-000000000003" });
  const auth = await authenticateRequest(keyed(), db, { endpoint: "observations" });
  assertEquals(auth.keyId, "30000000-0000-4000-8000-000000000003");
});
