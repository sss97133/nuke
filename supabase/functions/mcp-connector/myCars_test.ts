import { ADD_MY_CAR, callMyCars, MY_GARAGE } from "./myCars.ts";

const ME = "10000000-0000-4000-8000-000000000001";
const OTHER = "10000000-0000-4000-8000-000000000002";
function assert(ok: unknown, why: string) { if (!ok) throw new Error(why); }
const spy = (data: unknown, error: { message: string } | null = null) => {
  const calls: Array<{ fn: string; params: Record<string, unknown> }> = [];
  return { calls, rpc: (fn: string, params: Record<string, unknown>) => { calls.push({ fn, params }); return Promise.resolve({ data, error }); } };
};

Deno.test("the person is the one who signed in, whatever the arguments say", async () => {
  const s = spy({ status: "started", vehicle_id: "v" });
  await callMyCars(ADD_MY_CAR, { car: " 1978 Ford Bronco ", p_user: OTHER, user_id: OTHER }, { userId: ME }, s.rpc);
  await callMyCars(MY_GARAGE, { user_id: OTHER }, { userId: ME }, s.rpc);
  assert(s.calls.length === 2 && s.calls.every((c) => c.params.p_user === ME), JSON.stringify(s.calls));
  assert(s.calls[0].params.p_text === "1978 Ford Bronco", "the line is trimmed");
});
Deno.test("the service key and an agent without a person own no cars", async () => {
  const s = spy({});
  for (const userId of ["service-role", "agent:a1", undefined]) assert((await callMyCars(MY_GARAGE, {}, { userId }, s.rpc)).isError, `${userId} was answered`);
  assert(s.calls.length === 0, "a call went out without a person");
});
Deno.test("each answer says what to do next, and a failure says nothing was written", async () => {
  const r = await callMyCars(ADD_MY_CAR, { car: "Bronco" }, { userId: ME }, spy({ status: "needs_year" }).rpc);
  assert(!r.isError && /year/.test(JSON.parse(r.content[0].text).next), r.content[0].text);
  const failed = await callMyCars(ADD_MY_CAR, { car: "1978 Ford Bronco" }, { userId: ME }, spy(null, { message: "secret detail" }).rpc);
  assert(failed.isError && /Nothing was written/.test(failed.content[0].text) && !/secret/.test(failed.content[0].text), failed.content[0].text);
  const s = spy({}); assert((await callMyCars(ADD_MY_CAR, { car: 7 }, { userId: ME }, s.rpc)).isError && s.calls.length === 0, "a number is not a car");
});
