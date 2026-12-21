import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert@1";
import { checkedIdentity, forcedVehicleId, ForcedVehicleMissing, pickVehicleTarget, resolveVehicleTarget } from "./vehicleTarget.ts";

const A = "0f8fad5b-d9cb-469f-a165-70867728950e";
const B = "7c9e6679-7425-40de-944b-e07fc1f90ae7";

Deno.test("a forced vehicle id wins over the queue, URL and VIN lookups", () => {
  assertEquals(pickVehicleTarget({ forced: A, queue: B, url: B, vin: B }), { kind: "forced", id: A });
});

Deno.test("a forced vehicle id never yields a new vehicle", () => {
  for (const others of [{}, { queue: null, url: null, vin: null }, { url: B }]) {
    const t = pickVehicleTarget({ forced: A, ...others });
    assertEquals(t.kind, "forced");
  }
});

Deno.test("without a forced id: queue, then URL, then VIN, else new", () => {
  assertEquals(pickVehicleTarget({ queue: A, url: B }), { kind: "found", id: A });
  assertEquals(pickVehicleTarget({ url: B, vin: A }), { kind: "found", id: B });
  assertEquals(pickVehicleTarget({ vin: A }), { kind: "found", id: A });
  assertEquals(pickVehicleTarget({}), { kind: "new" });
});

Deno.test("only a uuid vehicle_id forces a vehicle", () => {
  assertEquals(forcedVehicleId({ vehicle_id: A }), A);
  assertEquals(forcedVehicleId({ vehicle_id: A.toUpperCase() }), A);
  assertEquals(forcedVehicleId({ vehicle_id: "not-a-uuid" }), undefined);
  assertEquals(forcedVehicleId({ vehicle_id: 42 }), undefined);
  assertEquals(forcedVehicleId({}), undefined);
  assertEquals(forcedVehicleId(null), undefined);
});

Deno.test("only successful empty reads can fall through to a lower priority target", async () => {
  const no = () => Promise.resolve({ data: null, error: null });
  const bad = () => Promise.resolve({ data: null, error: "unavailable" });
  const found = () => Promise.resolve({ data: { id: A }, error: null });
  const queued = () => Promise.resolve({ data: { vehicle_id: B }, error: null });
  assertEquals(await resolveVehicleTarget(A, bad, bad, bad), { kind: "forced", id: A });
  assertEquals(await resolveVehicleTarget(undefined, queued, bad, bad), { kind: "found", id: B });
  assertEquals(await resolveVehicleTarget(undefined, no, found, bad), { kind: "found", id: A });
  assertEquals(await resolveVehicleTarget(undefined, no, no, found), { kind: "found", id: A });
  assertEquals(await resolveVehicleTarget(undefined, no, no, no), { kind: "new" });
  await assertRejects(() => resolveVehicleTarget(undefined, bad, found, found), Error, "queue lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, bad, found), Error, "URL lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, no, bad), Error, "VIN lookup");
  await assertRejects(() => resolveVehicleTarget(undefined, no, no, () =>
    Promise.resolve({ data: { id: "" }, error: null })), Error, "VIN lookup");
});

Deno.test("a selected vehicle requires a readable identity before any lot or photo can attach", () => {
  const forced = pickVehicleTarget({ forced: A }), found = pickVehicleTarget({ url: A });
  assertThrows(() => checkedIdentity(forced, { data: null, error: null }), ForcedVehicleMissing);
  assertThrows(() => checkedIdentity(found, { data: null, error: null }), Error, "no longer available");
  assertThrows(() => checkedIdentity(forced, { data: null, error: "read failed" }), Error, "lookup unavailable");
  const row = { year: 1978, make: "Ford", sale_price: 13000 };
  assertEquals(checkedIdentity(found, { data: row, error: null }), row);
});
