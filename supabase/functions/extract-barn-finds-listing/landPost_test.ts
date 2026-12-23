// A post whose VIN or own vehicle is deleted or merged, through landPost over an in-memory vehicles table.
// deno-lint-ignore-file no-explicit-any
import { assert, assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { fakeVehicleDb } from "../_shared/fakeVehicleDb.ts";

const serve = Deno.serve;
(Deno as any).serve = () => ({});
const { landPost } = await import("./index.ts");
(Deno as any).serve = serve;

const URL1 = "https://barnfinds.com/shed-find-2002-ford-mustang-gt", VIN = "1FAFP42X62F212138", DEAD = "00000000-0000-4000-8000-00000000dead", KEEPER = "22222222-2222-4222-8222-222222222222";
const gone = { deleted_at: "2026-03-10T00:00:00Z" };
const HTML = `<html><head><title>Shed Find: 2002 Ford Mustang GT | Barn Finds</title><meta property="og:title" content="Shed Find: 2002 Ford Mustang GT"/></head>
<body><article><h1 class="entry-title">Shed Find: 2002 Ford Mustang GT</h1><div class="entry-content"><p>This 2002 Ford Mustang GT has been parked in a shed for years. VIN: ${VIN}. The seller says it runs and drives well.</p></div></article></body></html>`;
const options = { sanitizeOps: false, sanitizeResources: false };

Deno.test({ name: "a VIN a deleted vehicle holds: the post makes its own car without it, and the second read updates that car", ...options, fn: async () => {
  const db = fakeVehicleDb([{ id: DEAD, vin: VIN, ...gone }]);
  const first = await landPost(db.client as any, URL1, HTML);
  assertEquals([first.status, first.body.success], [200, true], JSON.stringify(first.body));
  const own = db.vehicles.find((v) => v.id === first.body.vehicle_id)!;
  assertEquals([own.discovery_url, own.vin], [URL1, undefined]);
  assertEquals(db.revisions().map((r) => r.p_detail.reason), ["vin_held_by_deleted_vehicle"]);
  const second = await landPost(db.client as any, URL1, HTML);
  assertEquals([second.body.vehicle_id, db.vehicles.length], [own.id, 2]);
  assertEquals(db.touching(DEAD), []);
} });

Deno.test({ name: "the post's own vehicle is deleted: refused and filed, nothing written", ...options, fn: async () => {
  const db = fakeVehicleDb([{ id: DEAD, discovery_url: URL1, ...gone }]);
  const out = await landPost(db.client as any, URL1, HTML);
  assertEquals(out.status, 409);
  assert(/^identity refused/.test(out.body.error), out.body.error);
  assertEquals([db.vehicles.length, db.touching(DEAD), db.revisions().map((r) => r.p_detail.reason)], [1, [], ["lot_on_deleted_vehicle"]]);
} });

Deno.test({ name: "the post's own vehicle was merged: its keeper gets the post", ...options, fn: async () => {
  const db = fakeVehicleDb([{ id: DEAD, discovery_url: URL1, status: "merged", merged_into_vehicle_id: KEEPER, ...gone }, { id: KEEPER, year: 2002, make: "Ford", model: "Mustang" }], { terminals: { [DEAD]: KEEPER } });
  const out = await landPost(db.client as any, URL1, HTML);
  assertEquals(out.body.vehicle_id, KEEPER, JSON.stringify(out.body));
  assertEquals(db.touching(DEAD), []);
} });
