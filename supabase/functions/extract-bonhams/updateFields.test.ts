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
