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
