import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { updateFields } from "./updateFields.ts";

const lot = { year: 1965, make: "ferrari", vin: null, color: null, engine_type: "3,286cc V12 Engine", mileage: null, description: "", sale_status: "sold", auction_outcome: null };
Deno.test("a field the lot did not read is left out of the update", () => {
  assertEquals(updateFields(lot, { color: "Rosso" }, true), { year: 1965, make: "ferrari", engine_type: "3,286cc V12 Engine", sale_status: "sold", auction_outcome: null } as unknown as typeof lot);
});
Deno.test("the lot's own vehicle takes its new value; another listing's vehicle only fills blanks", () => {
  const inc = { engine_type: "V12", color: "Red", mileage: 100, odometer_reading: 161, odometer_unit: "km" };
  assertEquals(updateFields(inc, { engine_type: "old", mileage: 5 }, true), inc);
  assertEquals(updateFields(inc, { engine_type: "old", mileage: 5 }, false), { color: "Red" } as unknown as typeof inc);
  assertEquals(updateFields(inc, { engine_type: " ", mileage: null, color: "Blue" }, false), { engine_type: "V12", mileage: 100, odometer_reading: 161, odometer_unit: "km" } as unknown as typeof inc);
});

const page = { listing_url: "https://www.bonhams.com/auction/1/lot/2/a", discovery_url: "https://www.bonhams.com/auction/1/lot/2/a", discovery_source: "bonhams",
  profile_origin: "bonhams_import", origin_metadata: { lot_number: "2" }, is_public: true, status: "active", primary_image_url: "https://img/b.jpg" };
const sale = { sale_price: 60000, sale_date: "2018-06-03", sale_status: "sold", auction_end_date: "2018-06-03", auction_outcome: "sold" };
const home = { discovery_url: "https://bringatrailer.com/listing/x", primary_image_url: "https://img/a.jpg" };
Deno.test("a lot joined by VIN leaves the car's home page, visibility and lead photo alone", () => {
  assertEquals(updateFields({ ...page, color: "Red" }, home, false) as Record<string, unknown>, { color: "Red" });
  assertEquals(updateFields(page, home, true), page);
});
Deno.test("a car with no home page takes the lot's, but is never republished by it", () => {
  const { is_public: _p, status: _s, ...rest } = page;
  assertEquals(updateFields(page, {}, false) as Record<string, unknown>, rest);
});
Deno.test("only a later sale replaces the sale another listing recorded", () => {
  assertEquals(updateFields(sale, { ...home, sale_price: 80000, sale_date: "2023-01-10" }, false) as Record<string, unknown>, {});
  assertEquals(updateFields(sale, { ...home, sale_price: 80000, sale_date: null }, false) as Record<string, unknown>, {});
  assertEquals(updateFields(sale, { ...home, sale_price: 40000, sale_date: "2015-01-10" }, false), sale);
  assertEquals(updateFields(sale, home, false), sale);
  assertEquals(updateFields({ ...sale, sale_price: null, sale_status: "not_sold", auction_outcome: "reserve_not_met" }, home, false) as Record<string, unknown>, {});
});

// The car's own page is the Bonhams lot; it sold again elsewhere later (4abf66c3, 688d6138: 21 such writes from 2026-12-26 to 30).
const own = { discovery_url: page.discovery_url, sale_status: "sold" };
const cited = { sale_provenance_corrections: [{ field: "sale_price", corrected: "386000" }] };
const run = (inc: Record<string, unknown>, car: Record<string, unknown>, sameLot = true) => updateFields(inc, car, sameLot) as Record<string, unknown>;
Deno.test("a re-read of the car's own lot does not replace a later sale, cited or not", () => {
  const old = { ...sale, sale_price: 190000, sale_date: "2015-01-15", auction_end_date: "2015-01-15" };
  assertEquals(run(old, { ...own, sale_price: 386000, sale_date: "2026-02-13", provenance_metadata: cited }), {});
  assertEquals(run(old, { ...own, sale_price: 386000, sale_date: "2026-02-13" }), {});
  assertEquals(run({ ...old, color: "Red" }, { ...own, sale_price: 386000, sale_date: "2026-02-13" }), { color: "Red" });
});
Deno.test("a later lot brings its price and day together, also over a citation of the older sale", () => {
  assertEquals(run(sale, { ...own, sale_price: 40000, sale_date: "2015-01-10", provenance_metadata: cited }), sale);
});
Deno.test("the lot's own sale is read again, unless its amount was corrected with a citation", () => {
  assertEquals(run(sale, { ...own, sale_price: 59000, sale_date: "2018-06-02" }), sale);
  assertEquals(run(sale, { ...own, sale_price: 59000, sale_date: "2018-06-02", provenance_metadata: cited }), {});
});
Deno.test("an own lot without a published price says sold only on a car that holds no sale", () => {
  const withheld = { ...sale, sale_price: null };
  assertEquals(run(withheld, { discovery_url: page.discovery_url }), { sale_date: "2018-06-03", sale_status: "sold", auction_end_date: "2018-06-03", auction_outcome: "sold" });
  assertEquals(run(withheld, { ...own, sale_price: 80000, sale_date: "2023-01-10" }), {});
  assertEquals(run(withheld, { discovery_url: page.discovery_url, provenance_metadata: cited }), {});
});
Deno.test("an unsold own lot leaves a car's sale alone and never writes an amount", () => {
  const unsold = { sale_price: 50000, sale_status: "available", auction_outcome: null, auction_end_date: "2018-06-03" };
  assertEquals(run(unsold, { ...own, sale_price: 80000, sale_date: "2023-01-10" }), {});
  assertEquals(run(unsold, { discovery_url: page.discovery_url }), { sale_status: "available", auction_outcome: null, auction_end_date: "2018-06-03" });
});
Deno.test("the catalog names only the auction day: price and that day are written together", () => {
  const { sale_date: _d, ...catalog } = sale;
  assertEquals(run(catalog, { discovery_url: page.discovery_url }), sale);
});
Deno.test("every vehicle update hands the rule the car's own row", async () => {
  const src = await Deno.readTextFile(new URL("./index.ts", import.meta.url));
  assertEquals(/updateFields\(vehicleData, \{\}/.test(src), false);
});
Deno.test("lot, carry job, lot again: the newer sale stays and nothing is left to write", () => {
  const lot = { ...sale, sale_price: 190000, sale_date: "2015-01-15", auction_end_date: "2015-01-15" };
  let car: Record<string, unknown> = { discovery_url: page.discovery_url };
  car = { ...car, ...run(lot, car) };
  assertEquals([car.sale_price, car.sale_date, car.sale_status], [190000, "2015-01-15", "sold"]);
  const carried = { ...car, sale_price: 386000, sale_date: "2026-02-13", provenance_metadata: cited }; // vehicle_sale_carry_tick
  car = carried;
  for (let pass = 0; pass < 3; pass++) car = { ...car, ...run(lot, car) };
  assertEquals(car, carried);
});
