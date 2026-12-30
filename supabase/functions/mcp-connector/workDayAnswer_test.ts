// Run: deno test --allow-read supabase/functions/mcp-connector/workDayAnswer_test.ts
// Every id here is invented. The database side is proven in supabase/sql/test_work_day_refusals.sql.
import { REFUSAL_REASONS, refusalReason, refuseWorkDay, whoAnswers, yesFields } from "./workDayAnswer.ts";

const ME = "11111111-1111-4111-8111-111111111111", OTHER = "22222222-2222-4222-8222-222222222222";
const DAY = "aaaaaaaa-aaaa-4aaa-8aaa-000000000001", REFUSAL = "bbbbbbbb-bbbb-4bbb-8bbb-000000000001";
const eq = (a: unknown, b: unknown, what: string) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: ${JSON.stringify(a)} is not ${JSON.stringify(b)}`);
};
const mine = { user_id: ME, refusal_id: null }, refused = { user_id: null, refusal_id: REFUSAL };
const refusedCall = "error" as const;

Deno.test("a person answers for their own day; nobody answers for someone else's", () => {
  for (const decision of ["confirm", "amend", "reject"]) {
    eq(whoAnswers(mine, decision, { userId: ME }), { person: ME }, `${decision}, own day`);
    for (const caller of [{ userId: OTHER }, { userId: "agent:anon" }, {}, undefined]) {
      eq(refusedCall in whoAnswers(mine, decision, caller), true, `${decision} by ${caller?.userId}`);
    }
  }
});

Deno.test("the service key answers for the person whose day it is", () => {
  eq(whoAnswers(mine, "reject", { userId: "service-role" }), { person: ME }, "person");
});

Deno.test("a day marked wrong is not confirmed over the person's no", () => {
  for (const decision of ["confirm", "amend"]) {
    for (const userId of [ME, OTHER, "service-role"]) eq(refusedCall in whoAnswers(refused, decision, { userId }), true, `${decision} by ${userId}`);
  }
  eq(whoAnswers(refused, "reject", { userId: ME }), { person: ME }, "its person may still give another reason; the database checks whose it is");
  eq(whoAnswers(refused, "reject", { userId: "service-role" }), { error: "This work day is already marked wrong." }, "the key does not know whose it was");
});

Deno.test("no reason means no work was done; an unknown one is refused, not guessed", () => {
  eq([undefined, null, ""].map(refusalReason), ["work", "work", "work"], "default");
  eq(REFUSAL_REASONS.map(refusalReason), ["work", "car", "date"], "known");
  eq(["boring", "Car", 1, {}].map(refusalReason), [null, null, null, null], "unknown");
});

Deno.test("a yes is written where readers look", () => {
  eq(yesFields(ME, "2026-12-30T05:00:00.000Z"), { owner_confirmed_at: "2026-12-30T05:00:00.000Z", owner_confirmed_by: ME }, "fields");
});

Deno.test("a no goes to the one writer, naming the person and the reason", async () => {
  const calls: unknown[] = [];
  const rpc = (fn: string, args: Record<string, unknown>) => { calls.push([fn, args]); return Promise.resolve({ data: { sessions: [{ session_id: DAY, status: "refused" }] }, error: null }); };
  eq(await refuseWorkDay(rpc, DAY.toUpperCase(), "car", ME), { status: "refused" }, "answer");
  eq(calls, [["refuse_work_sessions", { p_session_ids: [DAY.toUpperCase()], p_reason: "car", p_person: ME }]], "call");
});

Deno.test("only what was written, or already stood, counts as recorded", async () => {
  const answer = (data: unknown, error: unknown = null) => refuseWorkDay(() => Promise.resolve({ data, error }), DAY, "work", ME);
  const one = (status: string, session_id = DAY) => ({ sessions: [{ session_id, status }] });
  for (const s of ["refused", "changed", "already_refused"]) eq(await answer(one(s)), { status: s }, s);
  for (const s of ["finalized", "not_yours", "older", "replaced", "not_refused", "something new"]) eq(refusedCall in await answer(one(s)), true, s);
  for (const d of [null, {}, { sessions: [] }, one("refused", OTHER)]) eq(refusedCall in await answer(d), true, JSON.stringify(d));
  eq(await answer(null, { message: "canceling statement due to lock timeout" }), { error: "The refusal was not recorded: canceling statement due to lock timeout" }, "error");
});
