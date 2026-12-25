import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { findBatLotEvent } from "./lotEvent.ts";

const URL_ = "https://bringatrailer.com/listing/2003-pontiac-sunfire-custom", VIN = "3G2JB12F63S100001";
const ev = (id: string, vehicle_id: string, at: string, more = {}) =>
  ({ id, vehicle_id, source_url: URL_, duplicate_of: null, created_at: `2026-12-23T${at}Z`, ...more });
const run = (events: unknown[], vehicles = [{ id: "owner", vin: VIN }, { id: "stub", vin: null }] as Record<string, unknown>[]) =>
  findBatLotEvent(fakeVehicleDb(vehicles, { rows: { auction_events: events as never[] } }).client,
    { url: URL_, vehicleId: "owner", vin: VIN, otherVehicleIds: ["stub", "owner", null] }).then((e) => e?.id ?? null);

Deno.test("the live writer's event on the monitor's car is the lot's event", async () => {
  assertEquals(await run([ev("live", "stub", "18:37:21")]), "live");
});
Deno.test("the trailing-slash form on the same car is the same lot", async () => {
  assertEquals(await run([ev("slash", "owner", "18:00:00", { source_url: URL_ + "/" })]), "slash");
});
Deno.test("the first event wins, and one marked a duplicate only when it is the only one", async () => {
  assertEquals(await run([ev("b", "owner", "18:37:22"), ev("a", "stub", "18:37:21")]), "a");
  assertEquals(await run([ev("b", "owner", "18:37:22"), ev("a", "stub", "18:37:21", { duplicate_of: "b" })]), "b");
  assertEquals(await run([ev("a", "stub", "18:37:21", { duplicate_of: "x" })]), "a");
});
Deno.test("another lot, an unrelated car, a deleted car and a car with another VIN are not used", async () => {
  assertEquals(await run([ev("x", "owner", "18:00:00", { source_url: URL_ + "-2" }), ev("y", "stranger", "18:00:00")]), null);
  assertEquals(await run([ev("a", "stub", "18:00:00")], [{ id: "owner", vin: VIN }, { id: "stub", vin: null, deleted_at: "2026-12-01" }]), null);
  assertEquals(await run([ev("a", "stub", "18:00:00")], [{ id: "owner", vin: VIN }, { id: "stub", vin: "3G2JB12F63S100009" }]), null);
});
Deno.test("a failed read throws instead of answering none", async () => {
  await assertRejects(() => findBatLotEvent(fakeVehicleDb([], { failRead: "timeout" }).client,
    { url: URL_, vehicleId: "owner", vin: VIN, otherVehicleIds: ["stub"] }), Error, "timeout");
});
