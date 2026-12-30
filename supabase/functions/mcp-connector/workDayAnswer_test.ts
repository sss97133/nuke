// Run: deno test --allow-read supabase/functions/mcp-connector/workDayAnswer_test.ts
// Every id here is invented. The database side is proven in supabase/sql/test_work_day_refusals.sql.
import { workDayRequest, REFUSAL_REASONS, refusalReason, refuseWorkDay, whoAnswers, yesFields } from "./workDayAnswer.ts";

const ME = "11111111-1111-4111-8111-111111111111", OTHER = "22222222-2222-4222-8222-222222222222";
const DAY = "aaaaaaaa-aaaa-4aaa-8aaa-000000000001", REFUSAL = "bbbbbbbb-bbbb-4bbb-8bbb-000000000001";
const eq = (a: unknown, b: unknown, what: string) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: ${JSON.stringify(a)} is not ${JSON.stringify(b)}`);
};
const mine = { user_id: ME, refusal_id: null, status: "derived" };
const refused = { user_id: null, refusal_id: REFUSAL, status: "derived" };
const refusedCall = "error" as const;
const WHEN = "2026-01-03T00:00:00Z";
const login = { userId: ME, oauthToken: "fixture", agent: "demo", scopes: ["write:canonical"] };

Deno.test("a service key, a token with insufficient scope or an API key cannot name a person", () => {
  for (const caller of [undefined, {}, { userId: "service-role", scopes: ["admin"] }, { ...login, userId: "agent:anon" },
    { ...login, oauthToken: undefined, apiKey: "fixture" }, { ...login, scopes: ["read"] },
    { ...login, scopes: ["write:observations"] }]) {
    eq(refusedCall in workDayRequest({ decision: "confirm" }, caller), true, "no personal write grant");
  }
  eq(workDayRequest({ decision: "confirm", agent: "forged" }, login),
    { person: ME, decision: "confirm", reason: null, saidAt: null, operator: { via: "mcp-connector", agent: "demo" } }, "operator");
});

Deno.test("silence, a false speaker and ambiguous amendments never default to a yes or no", () => {
  for (const args of [{}, { decision: null }, { decision: ["confirm"] }, { decision: "confirm", confirmed_by: "someone" },
    { decision: "reject" }, { decision: "reject", reason: "unknown", said_at: WHEN }, { decision: "reject", reason: "work" },
    { decision: "reject", reason: "car", said_at: "tomorrow" }, { decision: "reject", reason: "car", said_at: "2999-01-01T00:00:00Z" }, { decision: "confirm", reason: "work" },
    { decision: "confirm", total_parts_cost: 23 }, { decision: "amend" }, { decision: "amend", labor_hours: "three" },
    { decision: "amend", labor_rate: 1 }, { decision: "amend", labor_hours: 1, total_labor_cost: 20 },
    { decision: "amend", total_parts_cost: -1 }, { decision: "amend", total_parts_cost: Infinity }]) {
    eq(refusedCall in workDayRequest(args, login), true, JSON.stringify(args));
  }
  for (const args of [{ decision: "confirm" }, { decision: "reject", reason: "date", said_at: WHEN },
    { decision: "amend", total_parts_cost: 0 }, { decision: "amend", labor_hours: 2, labor_rate: 20 }]) {
    eq(refusedCall in workDayRequest(args, login), false, JSON.stringify(args));
  }
});

Deno.test("the current worker may answer for an open day only", () => {
  for (const decision of ["confirm", "amend", "reject"]) {
    eq(whoAnswers(mine, decision, ME), { person: ME }, "mine");
    eq(refusedCall in whoAnswers(mine, decision, OTHER), true, "other");
    for (const status of ["finalized", "unknown", "cancelled"]) {
      eq(refusedCall in whoAnswers({ ...mine, status }, decision, ME), true, status);
    }
  }
  for (const decision of ["confirm", "amend"]) eq(refusedCall in whoAnswers(refused, decision, ME), true, decision);
  eq(whoAnswers(refused, "reject", ME), { person: ME }, "the database checks whose refusal it is");
  eq([undefined, null, "", "Car", 1, {}].map(refusalReason), Array(6).fill(null), "never guess a reason");
  eq(REFUSAL_REASONS.map(refusalReason), ["work", "car", "date"], "known");
});

Deno.test("a yes is written where readers look", () => {
  eq(yesFields(ME, "2026-12-30T05:00:00.000Z"), { owner_confirmed_at: "2026-12-30T05:00:00.000Z", owner_confirmed_by: ME }, "fields");
});

Deno.test("a no goes to the one writer, naming the person and the reason", async () => {
  const calls: unknown[] = [];
  const rpc = (fn: string, args: Record<string, unknown>) => { calls.push([fn, args]); return Promise.resolve({ data: { sessions: [{ session_id: DAY, status: "refused" }] }, error: null }); };
  eq(await refuseWorkDay(rpc, DAY.toUpperCase(), "car", ME, WHEN), { status: "refused" }, "answer");
  eq(calls, [["refuse_work_sessions", { p_session_ids: [DAY.toUpperCase()], p_reason: "car", p_person: ME, p_said_at: WHEN }]], "call");
});

Deno.test("only what was written, or already stood, counts as recorded", async () => {
  const answer = (data: unknown, error: unknown = null) => refuseWorkDay(() => Promise.resolve({ data, error }), DAY, "work", ME, WHEN);
  const one = (status: string, session_id = DAY) => ({ sessions: [{ session_id, status }] });
  for (const s of ["refused", "changed", "already_refused"]) eq(await answer(one(s)), { status: s }, s);
  for (const s of ["finalized", "not_yours", "older", "replaced", "not_refused", "something new"]) eq(refusedCall in await answer(one(s)), true, s);
  for (const d of [null, {}, { sessions: [] }, one("refused", OTHER)]) eq(refusedCall in await answer(d), true, JSON.stringify(d));
  eq(await answer(null, { message: "canceling statement due to lock timeout" }), { error: "The refusal was not recorded: canceling statement due to lock timeout" }, "error");
});

// Run the actual handler with a recording client. Like oauth_test.ts, load only
// the relevant function so the test cannot open a server or contact production.
Deno.test("no confirmation or audit event when the day changes during the call", async () => {
  const source = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const handler = source.slice(source.indexOf("async function handleConfirmWorkSession("), source.indexOf("async function handleProjectInvoice("));
  const row = { ...mine, id: DAY, updated_at: "2026-01-03T00:00:00Z", finalized_at: null as string | null, total_tool_depreciation: 3, total_job_cost: 24, total_parts_cost: 1, total_labor_cost: 20 };
  const where: Record<string, unknown> = {};
  let reads = 0, audits = 0;
  let changed: Record<string, unknown> = {};
  let receipt: Record<string, unknown> | null = null;
  const sb = () => ({
    from(table: string) {
      if (table !== "work_sessions") {
        audits++;
        throw new Error("audit unavailable");
      }
      const update = {
        eq: (k: string, v: unknown) => { where[k] = v; return update; },
        is: (k: string, v: unknown) => { where[k] = v; return update; },
        select: () => ({ maybeSingle: () => ({ data: receipt }) }),
      };
      return {
        select: () => ({ eq: () => ({ maybeSingle: () => { reads++; return { data: row }; } }) }),
        update: (values: Record<string, unknown>) => { changed = values; return update; },
      };
    },
  });
  const test = "export function bind({workDayRequest,whoAnswers,yesFields,sb,toolErr,toolOk}) {" + handler +
    "return handleConfirmWorkSession;}";
  const { bind } = await import("data:application/typescript," + encodeURIComponent(test));
  const call = bind({ workDayRequest, whoAnswers, yesFields, sb, toolErr: (error: string) => ({ error }), toolOk: (v: unknown) => v });
  const confirm = { work_session_id: DAY, decision: "confirm" };
  eq("error" in await call({ work_session_id: DAY }, login), true, "omitted answer");
  eq("error" in await call(confirm, { userId: "service-role" }), true, "service caller");
  eq(reads, 0, "no lookup");
  for (receipt of [null, { id: OTHER }, { id: DAY, owner_confirmed_by: OTHER, owner_confirmed_at: row.updated_at }]) {
    eq("error" in await call(confirm, login), true, "missing or mismatched returned row");
    eq(audits, 0, "no side effects after a failed update");
  }
  eq(where, { id: DAY, user_id: ME, refusal_id: null, finalized_at: null, status: row.status, updated_at: row.updated_at }, "mutation predicates");
  receipt = { id: DAY, owner_confirmed_by: ME, owner_confirmed_at: row.updated_at };
  row.finalized_at = row.updated_at;
  eq("error" in await call(confirm, login), true, "closed by clock");
  row.finalized_at = null;
  const amend = { ...confirm, decision: "amend", labor_hours: 2, labor_rate: 14 };
  row.total_job_cost = 25;
  eq("error" in await call(amend, login), true, "unexplained dollar");
  row.total_job_cost = 24;
  eq("error" in await call({ ...amend, labor_hours: 1.125, labor_rate: 1 }, login), true, "fractional cent");
  eq("error" in await call({ ...amend, total_parts_cost: 99999999 }, login), true, "overflow");
  const result = await call(amend, login);
  eq([Object.hasOwn(changed, "finalized_at"), result.finalized_at, result.confirmed_at],
    [false, null, changed.owner_confirmed_at], "confirmation leaves finalization to its own writer");
  eq([changed.owner_confirmed_by, result.total_job_cost, audits], [ME, 32, 1], "the matching receipt preserves tool costs and permits an audit attempt");
  eq(result.operator, { via: "mcp-connector", agent: "demo" }, "recording operator");
  eq(result.confirmation_event_id, null, "an audit outage cannot produce an event id");
  eq(JSON.stringify(changed).includes(login.oauthToken), false, "no raw credential");
});
