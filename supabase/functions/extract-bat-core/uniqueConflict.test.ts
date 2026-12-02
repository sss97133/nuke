import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { uniqueConflictFields } from "./uniqueConflict.ts";

const payload = { listing_url: "https://bringatrailer.com/listing/x/", discovery_url: "https://bringatrailer.com/listing/x/", vin: "1HGCM82633A004352", title: "t" };

Deno.test("a listing_url clash drops listing_url, not discovery_url", () => {
  const err = { code: "23505", message: 'duplicate key value violates unique constraint "idx_vehicles_listing_url_unique"' };
  assertEquals(uniqueConflictFields(err, payload), ["listing_url"]);
});
Deno.test("discovery_url and vin clashes are named precisely", () => {
  assertEquals(uniqueConflictFields({ code: "23505", message: 'violates unique constraint "vehicles_discovery_url_unique"' }, payload), ["discovery_url"]);
  assertEquals(uniqueConflictFields({ code: "23505", message: 'violates unique constraint "vehicles_vin_unique_17char_v2"' }, payload), ["vin"]);
  assertEquals(uniqueConflictFields({ code: "23505", message: 'violates unique constraint "vehicles_vin_unique_short_v2"' }, payload), ["vin"]);
});
Deno.test("a named field that is not in the payload is not reported", () => {
  const { listing_url: _, ...rest } = payload;
  assertEquals(uniqueConflictFields({ code: "23505", message: "idx_vehicles_listing_url_unique" }, rest), []);
});
Deno.test("an unnamed 23505 keeps the prior vin/discovery_url fallback", () => {
  assertEquals(uniqueConflictFields({ code: "23505", message: "duplicate key" }, payload), ["vin", "discovery_url"]);
});
Deno.test("non-unique errors drop nothing", () => {
  assertEquals(uniqueConflictFields({ code: "57014", message: "canceling statement due to statement timeout" }, payload), []);
  assertEquals(uniqueConflictFields(null, payload), []);
});
