import { lotSaleForCar } from "../_shared/lotSale.ts";

const eq = (a: unknown, b: unknown) => {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${JSON.stringify(a)} is not ${JSON.stringify(b)}`);
};
const cited = { sale_provenance_corrections: [{ field: "sale_price", original: "104500", corrected: "75000" }] };
const sold = (usd: number | null, day: string | null, sameLot = false) => ({ sold: true, amount: usd, day, status: "sold", sameLot });
const car = (sale_price: number | null, sale_date: string | null, provenance_metadata: unknown = null, sale_status = "sold") =>
  ({ sale_price, sale_date, sale_status, provenance_metadata });

Deno.test("a newer sale moves price and day together, over a citation of the older sale", () =>
  eq(lotSaleForCar(car(75000, "2017-05-22", cited), sold(104500, "2018-08-03")),
    { sale_price: 104500, sale_date: "2018-08-03", sale_status: "sold" }));
Deno.test("an older sale leaves the car alone", () => {
  eq(lotSaleForCar(car(550000, "2025-05-22", cited), sold(687500, "2011-01-21")), {});
  eq(lotSaleForCar(car(550000, "2025-05-22"), sold(687500, "2011-01-21")), {});
  eq(lotSaleForCar(car(550000, "2025-05-22"), sold(687500, "2011-01-21", true)), {});
});
Deno.test("a lot sold in another currency flips nothing, not even the status", () => {
  eq(lotSaleForCar(car(null, null, null, "available"), sold(null, "2024-01-31")), {});
  eq(lotSaleForCar(car(75000, "2017-05-22"), sold(null, "2024-01-31")), {});
});
Deno.test("a sold lot without a day writes nothing", () => eq(lotSaleForCar(car(null, null, null, "available"), sold(9000, null)), {}));
Deno.test("a car without a sale takes the whole sale", () =>
  eq(lotSaleForCar(car(null, null, null, "available"), sold(9000, "2024-08-16")),
    { sale_price: 9000, sale_date: "2024-08-16", sale_status: "sold" }));
Deno.test("a sale that a citation took off the car does not come back by a re-read", () =>
  eq(lotSaleForCar(car(null, null, cited, "not_sold"), sold(9000, "2024-08-16")), {}));
Deno.test("the same sale is read again, unless its amount is cited", () => {
  eq(lotSaleForCar(car(9000, "2024-08-15"), sold(9500, "2024-08-16")), { sale_price: 9500, sale_date: "2024-08-16", sale_status: "sold" });
  eq(lotSaleForCar(car(9000, "2024-08-15", cited), sold(9500, "2024-08-16")), {});
});
Deno.test("an undated sale on the car is this lot only when the car's page is this lot", () => {
  eq(lotSaleForCar(car(9000, null), sold(9000, "2024-08-16")), {});
  eq(lotSaleForCar(car(9000, null), sold(9000, "2024-08-16", true)), { sale_price: 9000, sale_date: "2024-08-16", sale_status: "sold" });
});
Deno.test("an unsold or upcoming lot never touches a car that holds a sale", () => {
  const lot = { sold: false, amount: null, day: null, status: "not_sold", sameLot: true };
  eq(lotSaleForCar(car(43000, "2025-07-15"), lot), {});
  eq(lotSaleForCar(car(null, null, null, "available"), lot), { sale_status: "not_sold" });
});
Deno.test("a car that could not be read gets nothing", () => eq(lotSaleForCar(null, sold(9000, "2024-08-16")), {}));

Deno.test("both importers write a found car's sale only through this rule", async () => {
  const gooding = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  const update = gooding.slice(gooding.indexOf("const vehicleUpdate"), gooding.indexOf(".update(vehicleUpdate)"));
  if (!update.includes("...lotSaleForCar(") || /sale_(price|date|status)\s*[:=]/.test(update)) throw new Error("extract-gooding writes a sale column itself");
  const cab = await Deno.readTextFile(new URL("../../../scripts/cab-api-sync.mjs", import.meta.url));
  if (!/if \(vehicleId\) \{\s*await keepCarSale\(vehiclePayload/.test(cab)) throw new Error("cab-api-sync updates a found car without the rule");
});
Deno.test("cab-api-sync drops the sale columns the rule refuses and leaves a live lot's status", async () => {
  const src = await Deno.readTextFile(new URL("../../../scripts/cab-api-sync.mjs", import.meta.url));
  const body = src.slice(src.indexOf("async function keepCarSale("), src.indexOf("async function extractSingleAuctionGoldStandard("));
  const run = async (row: unknown, payload: Record<string, unknown>, lot: Record<string, unknown>) => {
    const db = { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve({ data: row, error: null }) }) }) }) };
    await new Function("supabase", "lotSaleForCar", `${body}; return keepCarSale;`)(db, lotSaleForCar)(payload, "car", { urls: ["u"], ...lot });
    return payload;
  };
  const sale = () => ({ sale_price: 31750, sale_date: "2025-07-30", sale_status: "sold", auction_outcome: "sold", winning_bid: 31750, make: "BMW" });
  const lot = { sold: true, ended: true, usd: 31750, day: "2025-07-30T19:00:00Z" };
  eq(await run(car(32000, "2026-01-10", cited), sale(), lot), { make: "BMW" });
  eq(await run(car(32000, "2024-01-10", cited), sale(), lot),
    { auction_outcome: "sold", winning_bid: 31750, make: "BMW", sale_price: 31750, sale_date: "2025-07-30", sale_status: "sold" });
  eq(await run(car(43000, "2025-07-15"), { sale_status: "not_sold", auction_outcome: "reserve_not_met" }, { ...lot, sold: false }), {});
  eq(await run(car(43000, "2025-07-15"), { sale_status: "auction_live" }, { ...lot, sold: false, ended: false }), { sale_status: "auction_live" });
});

Deno.test("a cited currency protects the amount beside it; a currency taken back does not", () => {
  const money = (corrected: string | null) => ({ sale_provenance_corrections: [{ field: "sale_price_currency", original: null, corrected }] });
  eq(lotSaleForCar(car(75000, "2018-08-03", money("EUR")), sold(104500, "2018-08-03", true)), {});
  eq(lotSaleForCar(car(75000, "2018-08-03", money(null)), sold(104500, "2018-08-03", true)).sale_price, 104500);
});
