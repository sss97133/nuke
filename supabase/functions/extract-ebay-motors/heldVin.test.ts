// An unlinked listing whose VIN only a deleted vehicle holds goes to ingest without the VIN; the claim and the pair are filed on the car ingest gives.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { emptyReport, landItem } from "./browseSweep.ts";
import { pageVehicle } from "./pageVehicle.ts";

const VIN = "1ABCD12E3FG100001", LIVE = "11111111-1111-4111-8111-111111111111", DEAD = "22222222-2222-4222-8222-222222222222";
const holder = { id: DEAD, year: 1993, make: "Chevrolet", model: "Corvette", vin: VIN };
const item = {
  itemId: "v1|123456789012|0", legacyItemId: "123456789012", title: "1993 Chevrolet Corvette", itemWebUrl: "https://www.ebay.com/itm/123456789012",
  buyingOptions: ["FIXED_PRICE"], price: { value: "8500.00", currency: "USD" }, categoryPath: "eBay Motors|Cars & Trucks|Chevrolet|Corvette",
  image: { imageUrl: "https://i.ebayimg.com/images/g/AAA/s-l1600.jpg" },
  localizedAspects: [{ name: "Year", value: "1993" }, { name: "Make", value: "Chevrolet" }, { name: "Model", value: "Corvette" }, { name: "VIN", value: VIN }],
};

async function land(vehicles: any[], events: any[] = []) {
  const db = fakeVehicleDb(vehicles, { events }), rep = emptyReport("sweep"), sent: any[] = [];
  const real = globalThis.fetch;
  globalThis.fetch = ((_u: unknown, init: RequestInit) => { sent.push(JSON.parse(String(init.body))); return Promise.resolve(Response.json({ status: "created", vehicle_id: LIVE })); }) as any;
  try { await landItem(db.client, item, rep, "2026-12-23T00:00:00.000Z", { snapshotId: "page", lookup: async () => new Set() }); } finally { globalThis.fetch = real; }
  return { db, rep, sent };
}

Deno.test("held by a deleted vehicle: ingest makes the car, the VIN is evidence on it and the pair is filed", async () => {
  const { db, rep, sent } = await land([{ ...holder, status: "inactive", deleted_at: "2026-03-10T00:00:00Z" }]);
  assertEquals([sent.length, JSON.stringify(sent).includes(VIN), rep.linked_by_vin], [1, false, undefined]);
  assertEquals(db.touching(DEAD), []);
  assertEquals(db.writes.filter((w) => w.table === "field_evidence").flatMap((w) => w.values).filter((e) => e.field_name === "vin").map((e) => [e.vehicle_id, e.proposed_value]), [[LIVE, VIN]]);
  assertEquals(db.revisions().map((r) => [r.p_vehicle_id, r.p_detail]), [[LIVE, { reason: "vin_held_by_deleted_vehicle", vin: VIN, vin_held_by_vehicle_id: DEAD }]]);
});

Deno.test("held by a live vehicle: the listing links to it and ingest is not called", async () => {
  const { db, rep, sent } = await land([{ ...holder, status: null }]);
  assertEquals([sent.length, rep.linked_by_vin, db.revisions()], [0, 1, []]);
});

Deno.test("second capture of that listing: only the VIN is withheld, the other fields still land and no rival is reported", async () => {
  const live = { id: LIVE, year: 1993, make: null, model: null, vin: null, status: "active" };
  const { db, rep, sent } = await land([live, { ...holder, status: "inactive", deleted_at: "2026-03-10T00:00:00Z" }],
    [{ id: "episode", vehicle_id: LIVE, source_platform: "ebay_motors", source_listing_id: "123456789012", metadata: null }]);
  assertEquals([sent.length, rep.vin_conflicts, rep.linked_vin_conflicts, rep.errors], [0, undefined, undefined, []]);
  const fields = db.writes.filter((w) => w.table === "field_evidence").flatMap((w) => w.values).map((e) => e.field_name);
  assertEquals([fields.includes("vin"), fields.includes("make")], [true, true]);
  assertEquals([db.vehicles[0].make, db.vehicles[0].vin, db.refused, db.touching(DEAD)], ["Chevrolet", null, [], []]);
  assertEquals(db.revisions().map((r) => r.p_detail.reason), ["vin_held_by_deleted_vehicle"]);
});

Deno.test("page extractor: a page read twice finds the car its first read made; a deleted one is refused and filed", async () => {
  const url = item.itemWebUrl, dead = { ...holder, status: "inactive", deleted_at: "2026-03-10T00:00:00Z" }, heldVin = { vin: VIN, heldBy: DEAD };
  assertEquals(await pageVehicle(fakeVehicleDb([{ ...dead }]).client, url, VIN), { id: null, heldVin });
  assertEquals(await pageVehicle(fakeVehicleDb([{ ...dead }, { id: LIVE, discovery_url: url, status: "active" }]).client, url, VIN), { id: LIVE, heldVin });
  assertEquals(await pageVehicle(fakeVehicleDb([{ ...holder, status: null }]).client, url, VIN), { id: DEAD, heldVin: null });
  const db = fakeVehicleDb([{ ...dead, discovery_url: url }]);
  await assertRejects(() => pageVehicle(db.client, url, VIN), Error, "is deleted");
  assertEquals(db.revisions().map((r) => r.p_detail.reason), ["lot_on_deleted_vehicle"]);
});
