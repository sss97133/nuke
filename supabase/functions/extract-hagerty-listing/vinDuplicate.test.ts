import { vinDuplicateRefusal } from "./vinDuplicate.ts";
function equal(a: unknown, b: unknown) { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`Expected ${JSON.stringify(b)}, received ${JSON.stringify(a)}`); }

Deno.test("the unique index refusal on VIN is a VIN duplicate (1969 Rolls-Royce Silver Shadow II)", () => {
  equal(vinDuplicateRefusal({ code: "23505", message: 'duplicate key value violates unique constraint "vehicles_vin_unique_short_v2"' }), { vinDuplicate: true, namedVehicleId: null });
});

Deno.test("the VIN guard trigger names the vehicle that holds the VIN (1967 Chevelle Malibu)", () => {
  equal(vinDuplicateRefusal({ code: "P0001", message: "VIN or chassis identifier 136177B176517 already exists on vehicle 500a546c-fb39-45ef-a9e0-dcae309c4099" }),
    { vinDuplicate: true, namedVehicleId: "500a546c-fb39-45ef-a9e0-dcae309c4099" });
});

Deno.test("a duplicate listing URL or listing key is not a VIN duplicate, and no error is none", () => {
  equal(vinDuplicateRefusal({ code: "23505", message: 'duplicate key value violates unique constraint "idx_vehicles_listing_url_unique"' }).vinDuplicate, false);
  equal(vinDuplicateRefusal({ code: "23505", message: 'duplicate key value violates unique constraint "idx_vehicles_source_listing_key_unique"' }).vinDuplicate, false);
  equal(vinDuplicateRefusal(null).vinDuplicate, false);
});
