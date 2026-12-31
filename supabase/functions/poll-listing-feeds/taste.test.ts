import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { countPreferred, orderByTaste, readUrlTaste } from "./taste.ts";
import { planIngests } from "./ledger.ts";

const page = ["a-2014-subaru", "b-1982-blazer", "c-2012-pilot", "d-1973-k10", "e-unscored"];
const taste = new Map([["a-2014-subaru", 1], ["b-1982-blazer", 93], ["c-2012-pilot", 1], ["d-1973-k10", 89]]);

Deno.test("preferred listings move to the front and ties keep the page order", () => {
  assertEquals(orderByTaste(page, taste), ["b-1982-blazer", "d-1973-k10", "a-2014-subaru", "c-2012-pilot", "e-unscored"]);
});

Deno.test("an empty score map leaves the page as it was", () => {
  assertEquals(orderByTaste(page, new Map()), page);
});

Deno.test("the per-poll cap goes to preferred listings first", () => {
  const plan = planIngests(orderByTaste(page, taste), new Set(), new Map(), new Date(), 2);
  assertEquals(plan.toIngest, ["b-1982-blazer", "d-1973-k10"]);
  assertEquals(countPreferred(plan.toIngest, taste), 2);
  assertEquals(countPreferred(page, taste), 2);
});

Deno.test("a failed score read fails open", async () => {
  const db = { rpc: () => ({ abortSignal: () => Promise.resolve({ data: null, error: { message: "boom" } }) }) };
  const out = await readUrlTaste(db, page, 100);
  assertEquals(out.error, "boom");
  assertEquals(out.taste.size, 0);
});

Deno.test("score rows are read by url", async () => {
  const db = { rpc: (_n: string, args: { p_urls: string[] }) => ({ abortSignal: () => Promise.resolve({ data: args.p_urls.map((url, i) => ({ url, taste: i * 10 })), error: null }) }) };
  const out = await readUrlTaste(db, ["x", "y"], 100);
  assertEquals([...out.taste], [["x", 0], ["y", 10]]);
});
