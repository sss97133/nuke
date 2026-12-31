import { assertEquals, assertRejects } from "jsr:@std/assert";
import { type HouseDb, sourcesByPlatform } from "./house.ts";

const SLUG: Record<string, string> = { bat: "bat", sbx_cars: "sbx-cars", cars_and_bids: "cars-and-bids", new_house: "new-house" };
const ROWS = [
  { id: "b", slug: "bat", base_trust_score: "0.85" },
  { id: "s", slug: "sbx-cars", base_trust_score: "0.80" },
  { id: "c", slug: "cars-and-bids", base_trust_score: "0.80" },
];
const db = (fail?: "rpc" | "table"): HouseDb => ({
  rpc: (_fn, a) => Promise.resolve(fail === "rpc" ? { data: null, error: { message: "down" } } : { data: SLUG[a.raw as string] ?? null, error: null }),
  from: () => ({ select: () => ({ in: (_c, v) => Promise.resolve(fail === "table" ? { data: null, error: { message: "down" } } : { data: ROWS.filter((r) => v.includes(r.slug)), error: null }) }) }),
});

Deno.test("each comment keeps its own house and that house's trust", async () => {
  const m = await sourcesByPlatform(db(), ["sbx_cars", "bat", "cars_and_bids", "bat"]);
  assertEquals([...m].map(([p, h]) => [p, h.id, h.slug, h.trust]), [["sbx_cars", "s", "sbx-cars", 0.8], ["bat", "b", "bat", 0.85], ["cars_and_bids", "c", "cars-and-bids", 0.8]]);
});

Deno.test("no house, or a house without a source row, is absent and never Bring a Trailer", async () => {
  assertEquals((await sourcesByPlatform(db(), [null, "new_house"])).size, 0);
});

Deno.test("a failed read stops the copy", async () => {
  await assertRejects(() => sourcesByPlatform(db("rpc"), ["bat"]));
  await assertRejects(() => sourcesByPlatform(db("table"), ["bat"]));
});
