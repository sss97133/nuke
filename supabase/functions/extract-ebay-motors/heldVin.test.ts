// An unlinked listing whose VIN only a deleted vehicle holds goes to ingest without the VIN; the claim and the pair are filed on the car ingest gives.
// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";
import { emptyReport, landItem } from "./browseSweep.ts";
import { onLiveVehicles } from "./liveEpisodes.ts";
import { pageVehicle } from "./pageVehicle.ts";

const VIN = "1ABCD12E3FG100001", LIVE = "11111111-1111-4111-8111-111111111111", DEAD = "22222222-2222-4222-8222-222222222222";
const holder = { id: DEAD, year: 1993, make: "Chevrolet", model: "Corvette", vin: VIN };
const item = {
  itemId: "v1|123456789012|0", legacyItemId: "123456789012", title: "1993 Chevrolet Corvette", itemWebUrl: "https://www.ebay.com/itm/123456789012",
  buyingOptions: ["FIXED_PRICE"], price: { value: "8500.00", currency: "USD" }, categoryPath: "eBay Motors|Cars & Trucks|Chevrolet|Corvette",
  image: { imageUrl: "https://i.ebayimg.com/images/g/AAA/s-l1600.jpg" },
  localizedAspects: [{ name: "Year", value: "1993" }, { name: "Make", value: "Chevrolet" }, { name: "Model", value: "Corvette" }, { name: "VIN", value: VIN }],
};

async function land(vehicles: any[], events: any[] = [], opts: Parameters<typeof fakeVehicleDb>[1] = {}) {
  const db = fakeVehicleDb(vehicles, { events, ...opts }), rep = emptyReport("sweep"), sent: any[] = [];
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

const episode = (vehicle_id: string) => ({ id: `on-${vehicle_id}`, vehicle_id, source_platform: "ebay_motors", source_listing_id: "123456789012", metadata: null });
const DELETED = { id: DEAD, year: 1993, make: "Chevrolet", model: "Corvette", status: "inactive", deleted_at: "2026-03-10T00:00:00Z" };

Deno.test("a listing linked to a deleted vehicle: nothing lands on it, no car is made or picked by VIN, the capture is kept and filed", async () => {
  // A live car even holds the VIN: the listing's own link was to a vehicle someone deleted, so a person decides.
  const { db, rep, sent } = await land([{ ...DELETED }, { ...holder, id: LIVE, status: "active" }], [episode(DEAD)]);
  assertEquals([sent.length, rep.rejected, rep.landed, rep.linked_by_vin, db.touching(DEAD), db.touching(LIVE)], [0, 1, 0, undefined, [], []]);
  assertEquals(db.writes.filter((w) => w.table === "vehicle_observations").map((w) => w.values.vehicle_id ?? null), [null]);
  assertEquals(db.revisions().map((r) => [r.p_vehicle_id, r.p_detail.reason]), [[DEAD, "lot_on_deleted_vehicle"]]);
});

Deno.test("a listing linked to a merged vehicle lands on its keeper; a live episode beats a deleted one", async () => {
  const merged = { ...DELETED, status: "merged", deleted_at: null, merged_into_vehicle_id: LIVE }, live = { id: LIVE, year: 1993, make: "Chevrolet", model: "Corvette", status: "active" };
  for (const [vehicles, events] of [[[merged, live], [episode(DEAD)]], [[{ ...DELETED }, live], [episode(DEAD), episode(LIVE)]]]) {
    const { db, rep, sent } = await land(vehicles, events, { terminals: { [DEAD]: LIVE } });
    assertEquals([sent.length, rep.landed, rep.rejected, db.revisions()], [0, 1, 0, []]);
    assertEquals(db.writes.filter((w) => w.table === "vehicle_observations").map((w) => w.values.vehicle_id), [LIVE]);
  }
});

Deno.test("the linked vehicle cannot be read: the listing waits, nothing is written", async () => {
  const { db, rep, sent } = await land([{ ...DELETED }], [episode(DEAD)], { failRead: "canceling statement" });
  assertEquals([sent.length, rep.errors.length, db.writes.filter((w) => ["vehicles", "vehicle_events", "vehicle_observations"].includes(w.table))], [0, 1, []]);
});

Deno.test("onLiveVehicles: the keeper's own episode wins, a chain ending in a deleted keeper is dead, a missing vehicle is dead", async () => {
  const merged = { id: DEAD, status: "merged", merged_into_vehicle_id: LIVE }, live = { id: LIVE, status: null }, GONE = "33333333-3333-4333-8333-333333333333";
  const own = { ...episode(LIVE), own: true };
  assertEquals(await onLiveVehicles(fakeVehicleDb([merged, live], { terminals: { [DEAD]: LIVE } }).client, [episode(DEAD), own]), { live: [own], dead: [] });
  const ends = await onLiveVehicles(fakeVehicleDb([merged], { terminals: { [DEAD]: null } }).client, [episode(DEAD), episode(GONE), { vehicle_id: null }]);
  assertEquals([ends.live, ends.dead.map((d) => d.vehicleId)], [[{ vehicle_id: null }], [DEAD, GONE]]);
});

Deno.test("the listing's VIN on the car itself settles how the make is spelled; a merged row's VIN does not settle it for a keeper with another", async () => {
  const same = await land([{ ...holder, make: "Chevrolét", status: null }]);
  assertEquals([same.rep.linked_by_vin, same.db.revisions()], [1, []]);
  const merged = { ...holder, status: "merged", merged_into_vehicle_id: LIVE };
  const keeper = { ...holder, id: LIVE, make: "Chevrolét", vin: "1ABCD12E3FG100009", status: "active" };
  const { db, rep, sent } = await land([merged, keeper], [], { terminals: { [DEAD]: LIVE } });
  assertEquals([sent.length, rep.linked_by_vin, rep.vin_conflicts], [0, undefined, 1]);
  assertEquals(db.revisions().map((r) => [r.p_vehicle_id, r.p_detail.reason]), [[LIVE, "different_car"]]);
});
